module liquid_staking_sup::liquid_staking {

    use std::signer;
    use std::string::String;
    use std::table::{Self, Table};

    use supra_framework::account::{Self};
    use supra_framework::supra_coin::SupraCoin;
    use supra_framework::coin::{Self};
    use supra_framework::event::{Self, EventHandle};

    use liquid_staking_sup::events;
    use liquid_staking_sup::fees;
    use liquid_staking_sup::storage;
    use liquid_staking_sup::liquid_staking_token;

    // --- Errors ---
    const E_NOT_AUTHORIZED: u64 = 1;
    const E_ALREADY_INITIALIZED: u64 = 2;
    const E_SYSTEM_PAUSED: u64 = 5;
    const E_ZERO_LST_MINTED: u64 = 6;
    const E_NO_REDEEM_REQUEST: u64 = 11;

    // --- Structs ---

    struct RedeemRequest has store, drop {
        amount: u64,
    }

    struct LiquidStakingInfo has key {
        version: u64,
        admin: address,
        // The object representing the LST token itself.
        lst_token_address: address,

        // Capability to sign transactions on behalf of the resource account.
        signer_cap: account::SignerCapability,

        // Configuration and aggregated data
        fee_config: fees::FeeConfig,
        fees: u64, // Accumulated fees in SupraCoin
        accrued_spread_fees: u64,
        storage: storage::Storage,
        flash_stake_lst: u64,
        is_paused: bool,

        // Event handles for emitting events
        mint_event_handle: EventHandle<events::MintEvent>,
        redeem_requested_event_handle: EventHandle<events::RedeemRequestedEvent>,
        claim_redeem_event_handle: EventHandle<events::ClaimRedeemEvent>,
        epoch_changed_event_handle: EventHandle<events::EpochChangedEvent>,
        redeem_requests: Table<address, RedeemRequest>,
    }

    struct AdminCap has key, store {
    }

    // --- Internal "Refresh" Function ---

    fun refresh_internal(staking_info: &mut LiquidStakingInfo) {
        let old_sup_supply = storage::total_sup_supply(&staking_info.storage);
        // 1. Refresh the stake pool state, processing rewards and withdrawals.
        storage::refresh(&mut staking_info.storage);

        let new_sup_supply = storage::total_sup_supply(&staking_info.storage);

        // 2. Calculate and collect spread fee if there were rewards.
        if (new_sup_supply > old_sup_supply) {
            let rewards = new_sup_supply - old_sup_supply;
            let spread_fee = fees::calculate_spread_fee(&staking_info.fee_config, rewards);
            if (spread_fee > 0) {
                staking_info.fees = staking_info.fees + spread_fee;
                // The fee is conceptually subtracted from the total supply.
            };
            let lst_supply = liquid_staking_token::get_total_supply(staking_info.lst_token_address);
            // 3. Emit an epoch changed event.
            let event = events::new_epoch_changed_event(
                old_sup_supply,
                new_sup_supply - spread_fee,
                lst_supply,
                spread_fee,
            );
            event::emit_event(&mut staking_info.epoch_changed_event_handle, event);
        }
    }

    // --- Initialization Function (Entry) ---

    public entry fun initialize(
        deployer: &signer,
        token_name: String,
        token_symbol: String,
        token_uri: String,
        project_uri: String,
        sup_mint_fee_bps: u64,
        redeem_fee_bps: u64,
        spread_fee_bps: u64,
        flash_stake_fee_bps: u64,
        redeem_fee_distribution_component_bps: u64,
    ) {
        let deployer_address = signer::address_of(deployer);
        assert!(!exists<AdminCap>(deployer_address), E_ALREADY_INITIALIZED);

        // 1. Create a resource account for the protocol to hold and stake funds.
        let (resource_signer, resource_cap) = account::create_resource_account(deployer, b"liquid_staking_pool");

        // 2. Create the Fungible Asset for our LST (e.g., stSRA).
        let lst_token_address = liquid_staking_token::create_fa(
            token_name,
            token_symbol,
            8, // decimals
            token_uri,
            project_uri,
        );

        // 3. Create the fee configuration.
        let fee_config = fees::new_fee_config(
            sup_mint_fee_bps,
            redeem_fee_bps,
            spread_fee_bps,
            flash_stake_fee_bps,
            redeem_fee_distribution_component_bps,
        );

        // 5. Create and move the LiquidStakingInfo resource to the deployer's account.
        let liquid_staking_info = LiquidStakingInfo {
            version: 1,
            admin: deployer_address,
            lst_token_address,
            signer_cap: resource_cap,
            fee_config: fee_config,
            fees: 0,
            accrued_spread_fees: 0,
            storage: storage::new(),
            flash_stake_lst: 0,
            is_paused: false,
            mint_event_handle: account::new_event_handle<events::MintEvent>(&resource_signer),
            redeem_requested_event_handle: account::new_event_handle<events::RedeemRequestedEvent>(&resource_signer),
            claim_redeem_event_handle: account::new_event_handle<events::ClaimRedeemEvent>(&resource_signer),
            epoch_changed_event_handle: account::new_event_handle<events::EpochChangedEvent>(&resource_signer),
            redeem_requests: table::new(),
        };

        // 6. Move the AdminCap to the deployer.
        move_to(deployer, AdminCap {});

        // 7. Move the LiquidStakingInfo resource to the deployer's account.
        move_to(&resource_signer, liquid_staking_info);
    }

    // --- Public Entry Functions ---

    public entry fun mint(
        sender: &signer, 
        amount: u64
    ) acquires LiquidStakingInfo {
        let contract_address = @liquid_staking_admin;
        let staking_info = borrow_global_mut<LiquidStakingInfo>(contract_address);
        assert!(!staking_info.is_paused, E_SYSTEM_PAUSED);

        refresh_internal(staking_info);

        let fee_amount = fees::calculate_mint_fee(&staking_info.fee_config, amount);
        staking_info.fees = staking_info.fees + fee_amount;
        let amount_after_fee = amount - fee_amount;

        let lst_amount_to_mint = supra_to_lst_amount(staking_info, amount_after_fee);
        assert!(lst_amount_to_mint > 0, E_ZERO_LST_MINTED);

        let supra_coin = coin::withdraw<SupraCoin>(sender, amount);

        storage::deposit_to_pool(&mut staking_info.storage, supra_coin);

        liquid_staking_token::mint(
            staking_info.lst_token_address,
            signer::address_of(sender),
            lst_amount_to_mint,
        );

        let event = events::new_mint_event(amount, lst_amount_to_mint, fee_amount);
        event::emit_event(&mut staking_info.mint_event_handle, event);
    }

    // --- Admin Functions ---

    public entry fun add_validator(
        admin: &signer, 
        operator_address: address
    ) acquires LiquidStakingInfo {
        assert!(exists<AdminCap>(signer::address_of(admin)), E_NOT_AUTHORIZED);
        let contract_address = @liquid_staking_admin;
        let staking_info = borrow_global_mut<LiquidStakingInfo>(contract_address);

        let contract_signer = account::create_signer_with_capability(&staking_info.signer_cap);
        storage::add_validator(&mut staking_info.storage, &contract_signer, operator_address);
    }

    public entry fun rebalance(admin: &signer) acquires LiquidStakingInfo {
        assert!(exists<AdminCap>(signer::address_of(admin)), E_NOT_AUTHORIZED);
        let contract_address = @liquid_staking_admin;
        let staking_info = borrow_global_mut<LiquidStakingInfo>(contract_address);

        let contract_signer = account::create_signer_with_capability(&staking_info.signer_cap);
        storage::distribute_stake(&mut staking_info.storage, &contract_signer);
    }

    // --- Maintenance Functions ---

    /// Refreshes the stake pool state, processing rewards and withdrawals.
    public entry fun refresh(
        _sender: &signer, // Allow anyone to call this
    ) acquires LiquidStakingInfo {
        let contract_address = @liquid_staking_admin;
        let staking_info = borrow_global_mut<LiquidStakingInfo>(contract_address);
        refresh_internal(staking_info);
    }

    public entry fun request_redeem(
        sender: &signer, 
        amount_lst: u64
    ) acquires LiquidStakingInfo {

        let contract_address = @liquid_staking_admin;
        let staking_info = borrow_global_mut<LiquidStakingInfo>(contract_address);
        assert!(!staking_info.is_paused, E_SYSTEM_PAUSED);

        // 1. Refresh rewards and exchange rate first.
        refresh_internal(staking_info);

        // 2. Calculate how much SupraCoin to return based on the exchange rate.
        let amount_sup_to_return = lst_to_sup_amount(staking_info, amount_lst);
        let user_address = signer::address_of(sender);

        liquid_staking_token::burn(
            staking_info.lst_token_address,
            user_address,
            amount_lst,
        );
        // 4. Request the unstake from the storage module.
        let contract_signer = account::create_signer_with_capability(&staking_info.signer_cap);
        storage::request_unstake(
            &mut staking_info.storage,
            &contract_signer,
            amount_sup_to_return,
        );

        // 5. Log the redeem request for the user.
        if (table::contains(&staking_info.redeem_requests, user_address)) {
            let request = table::borrow_mut(&mut staking_info.redeem_requests, user_address);
            request.amount = request.amount + amount_sup_to_return;
        } else {
            table::add(&mut staking_info.redeem_requests, user_address, RedeemRequest { amount: amount_sup_to_return });
        };

        // 6. Emit a RedeemRequestedEvent.
        let event = events::new_redeem_requested_event(user_address, amount_lst, amount_sup_to_return);
        event::emit_event(&mut staking_info.redeem_requested_event_handle, event);
    }

    public entry fun claim_redeem(sender: &signer) acquires LiquidStakingInfo {
        let contract_address = @liquid_staking_admin;
        let staking_info = borrow_global_mut<LiquidStakingInfo>(contract_address);
        let user_address = signer::address_of(sender);

        // 1. Check if the user has a pending request.
        assert!(table::contains(&staking_info.redeem_requests, user_address), E_NO_REDEEM_REQUEST);

        // 2. Get the amount to claim and remove the request.
        let request = table::remove(&mut staking_info.redeem_requests, user_address);
        let amount_to_claim = request.amount;

        // 3. Withdraw the coin from the central pool.
        let contract_signer = account::create_signer_with_capability(&staking_info.signer_cap);
        let claimed_coin = storage::withdraw_from_pool(&mut staking_info.storage, &contract_signer, amount_to_claim);
        // 4. Deposit the coin to the user.
        coin::deposit(user_address, claimed_coin); // Usar el path completo

        // 5. Emit a ClaimRedeemEvent.
        let event = events::new_claim_redeem_event(user_address, amount_to_claim);
        event::emit_event(&mut staking_info.claim_redeem_event_handle, event);
    }

    // --- Internal View Functions ---

    fun supra_to_lst_amount(
        staking_info: &LiquidStakingInfo,
        supra_amount: u64
    ): u64 {
        let total_sup_supply = storage::total_sup_supply(&staking_info.storage);
        let total_lst_supply = liquid_staking_token::get_total_supply(staking_info.lst_token_address);

        if (total_sup_supply == 0 || total_lst_supply == 0) {
            return supra_amount
        };

        (((supra_amount as u128) * total_lst_supply / (total_sup_supply as u128)) as u64)
    }


    fun lst_to_sup_amount(
        staking_info: &LiquidStakingInfo,
        lst_amount: u64
    ): u64 {
        let total_sup_supply = storage::total_sup_supply(&staking_info.storage);
        let total_lst_supply = liquid_staking_token::get_total_supply(staking_info.lst_token_address);

        if (total_lst_supply == 0) {
            // Should not happen if LST has been minted, but as a safeguard.
            return lst_amount
        };

        (((lst_amount as u128) * (total_sup_supply as u128) / (total_lst_supply as u128)) as u64)
    }

}