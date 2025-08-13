module liquid_staking_sup::storage {

    use supra_framework::supra_coin::SupraCoin;
    use supra_framework::coin::{Self, Coin};
    use std::vector;
    use supra_framework::pbo_delegation_pool;
    use std::option::{Self}; 
    use std::signer;
    use std::bcs;

    friend liquid_staking_sup::liquid_staking;

    const E_NO_VALIDATORS_IN_POOL: u64 = 10;
    const E_INSUFFICIENT_LIQUIDITY: u64 = 12;
    const E_PBO_INITIALIZATION_FAILED: u64 = 13;

    // --- Structs ---

    /// The Storage resource holds all the delegated stake for the LST.
    /// This will be a resource nested inside LiquidStakingInfo.
    struct Storage has store {
        withdrawable_pool: Coin<SupraCoin>,
        delegation_pools: vector<address>,
        total_sup_supply: u64,
        last_refresh_epoch: u64,
        total_weight: u64,
    }

    // --- Public(friend) Functions ---

    /// Creates a new, empty Storage resource.
    public(friend) fun new(): Storage {
        Storage {
            withdrawable_pool: coin::zero<SupraCoin>(),
            delegation_pools: vector::empty(),
            total_sup_supply: 0,
            last_refresh_epoch: 0, // Will be set properly on first deposit
            total_weight: 0,
        }
    }

    public(friend) fun deposit_to_pool(
        storage: &mut Storage,
        supra_coin: Coin<SupraCoin>,
    ) {
        // 1. Update the total supply.
        storage.total_sup_supply = storage.total_sup_supply + coin::value(&supra_coin);

        // 2. Add the deposited coin to the withdrawable pool for future staking.
        coin::merge(&mut storage.withdrawable_pool, supra_coin);
    }

    /// Adds a new validator to the list of potential validators to stake to.
    public(friend) fun add_validator(
        storage: &mut Storage,
        contract_signer: &signer,
        operator_address: address,
    ) {
        let initial_commission = 0;
        let delegation_pool_creation_seed = b"pbo_pool_";
        vector::append(&mut delegation_pool_creation_seed, bcs::to_bytes(&operator_address));

        let unlock_numerators = vector[1];
        let unlock_denominator = 1; // 1/1 = 100% 
        let unlock_start_time = 0; 
        let unlock_duration = 1; 

        pbo_delegation_pool::initialize_delegation_pool(
            contract_signer,             // El signer del contrato (dueno del PBO pool)
            option::none(),              // No hay admin multisig para el PBO pool
            initial_commission,          // Comision para el operador del PBO pool
            delegation_pool_creation_seed, // Seed para la creacion
            vector[],                    // Delegadores iniciales (ninguno)
            vector[],                    // Stake principal inicial (ninguno)
            coin::zero<SupraCoin>(),     // Monedas iniciales (ninguno)
            unlock_numerators,           // Numeradores del schedule
            unlock_denominator,          // Denominador del schedule
            unlock_start_time,           // Tiempo de inicio del schedule
            unlock_duration,             // Duracion del periodo del schedule
        );

        let pool_address = pbo_delegation_pool::get_expected_stake_pool_address(
            signer::address_of(contract_signer),
            delegation_pool_creation_seed
        );

        vector::push_back(&mut storage.delegation_pools, pool_address);
        storage.total_weight = storage.total_weight + 100;

    }

    /// Rebalances the stake across all validators according to their assigned weights.
    public(friend) fun distribute_stake(
        storage: &mut Storage,
        contract_signer: &signer // El signer del Liquid Staking
    ) {
        let total_stake_to_distribute = coin::value(&storage.withdrawable_pool);

        if (total_stake_to_distribute == 0 || storage.total_weight == 0) {
            return
        };

        let i = 0;
        while (i < vector::length(&storage.delegation_pools)) {
            let current_pool_address = *vector::borrow(&storage.delegation_pools, i);

            let ideal_stake_for_pool = (total_stake_to_distribute as u128) * (100 as u128) / (storage.total_weight as u128);
            let amount_to_stake_in_pool = (ideal_stake_for_pool as u64);

            if (amount_to_stake_in_pool > 0) {
                let stake_coin = coin::extract(&mut storage.withdrawable_pool, amount_to_stake_in_pool);
                coin::deposit(signer::address_of(contract_signer), stake_coin);
                pbo_delegation_pool::add_stake(
                    contract_signer,
                    current_pool_address, 
                    amount_to_stake_in_pool
                );

            };
            i = i + 1;
        };
        let remaining_dust_value = coin::value(&storage.withdrawable_pool);
        if (remaining_dust_value > 0) {
            let dust_coin = coin::extract(&mut storage.withdrawable_pool, remaining_dust_value);
            let first_pool_address = *vector::borrow(&storage.delegation_pools, 0);
            coin::deposit(signer::address_of(contract_signer), dust_coin);
            pbo_delegation_pool::add_stake(
                contract_signer, 
                first_pool_address, 
                remaining_dust_value 
            );
        }
    }

    /// Refreshes the state of all validators in the pool.
    public(friend) fun refresh(storage: &mut Storage) {
        // Primero, sincroniza todos los pools para actualizar sus estados y recompensas
        let i = 0;
        while (i < vector::length(&storage.delegation_pools)) {
            let pool_addr = *vector::borrow(&storage.delegation_pools, i);
            pbo_delegation_pool::synchronize_delegation_pool(pool_addr);
            i = i + 1;
        };

        // Despues de sincronizar, recalcula el suministro total
        let new_total_supply = 0;
        let liquid_staking_contract_address = @liquid_staking_admin;
        i = 0;
        while (i < vector::length(&storage.delegation_pools)) {
            let pool_addr = *vector::borrow(&storage.delegation_pools, i);
            // pbo_delegation_pool::get_stake devuelve (active, inactive, pending_inactive)
            let (active_stake, inactive_stake, pending_inactive_stake) =
                pbo_delegation_pool::get_stake(pool_addr, liquid_staking_contract_address);
            new_total_supply = new_total_supply + active_stake + inactive_stake + pending_inactive_stake;
            i = i + 1;
        };

        storage.total_sup_supply = new_total_supply;
    }

    /// Withdraws a specific amount from the withdrawable_pool.
    public(friend) fun withdraw_from_pool(
        storage: &mut Storage,
        contract_signer: &signer,
        amount: u64,
    ): Coin<SupraCoin> {
        let available_liquidity = coin::value(&storage.withdrawable_pool);
        if (available_liquidity >= amount) {
            return coin::extract(&mut storage.withdrawable_pool, amount)
        };

        let remaining_to_withdraw = amount - available_liquidity;

        assert!(!vector::is_empty(&storage.delegation_pools), E_NO_VALIDATORS_IN_POOL);
        let target_pool_address = *vector::borrow(&storage.delegation_pools, 0);

        pbo_delegation_pool::withdraw(
            contract_signer,
            target_pool_address,
            remaining_to_withdraw,
        );

        let withdrawn_from_pbo = coin::withdraw<SupraCoin>(contract_signer, remaining_to_withdraw);

        coin::merge(&mut storage.withdrawable_pool, withdrawn_from_pbo);

        assert!(coin::value(&storage.withdrawable_pool) >= amount, E_INSUFFICIENT_LIQUIDITY);
        return coin::extract(&mut storage.withdrawable_pool, amount)
    }

    /// Returns the total amount of sup managed by the storage module.
    public(friend) fun total_sup_supply(storage: &Storage): u64 {
        storage.total_sup_supply
    }

    /// Requests to unstake a certain amount of SupraCoin from the pool.
    public(friend) fun request_unstake(
        storage: &mut Storage,
        contract_signer: &signer, 
        amount_to_unstake: u64,
    ) {
        let available_liquidity = coin::value(&storage.withdrawable_pool);
        if (available_liquidity >= amount_to_unstake) {
            return
        };

        let remaining_to_unstake = amount_to_unstake - available_liquidity;

        assert!(!vector::is_empty(&storage.delegation_pools), E_NO_VALIDATORS_IN_POOL);
        let target_pool_address = *vector::borrow(&storage.delegation_pools, 0);

        pbo_delegation_pool::unlock(
            contract_signer,
            target_pool_address,
            remaining_to_unstake,
        );

        storage.total_sup_supply = storage.total_sup_supply - remaining_to_unstake;
    }

}