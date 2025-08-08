module liquid_staking_sup::events {


    // --- Event Structs ---
    // These structs define the data that will be emitted for each event type.
    // They need `drop` and `store` abilities to be emitted.


    struct MintEvent has drop, store {
        supra_amount_in: u64,
        lst_amount_out: u64,
        fee_amount: u64,
    }

    struct FlashStakeEvent has drop, store {
        supra_amount_in: u64,
        lst_amount_out: u64,
        fee_amount: u64,
    }

    struct RedeemEvent has drop, store {
        lst_amount_in: u64,
        supra_amount_out: u64,
        fee_amount: u64,
        fee_distributed: u64,
    }

    struct RedeemRequestedEvent has drop, store {
        user: address,
        lst_amount_in: u64,
        supra_amount_out: u64,
    }

    struct ClaimRedeemEvent has drop, store {
        user: address,
        claimed_sup_amount: u64,
    }

    struct CollectFeesEvent has drop, store {
        amount: u64,
    }

    struct EpochChangedEvent has drop, store {
        old_supra_supply: u64,
        new_supra_supply: u64,
        lst_supply: u128,
        spread_fee: u64,
    }

    struct DecreaseValidatorStakeEvent has drop, store {
        staking_pool_id: address,
        amount: u64
    }

    struct IncreaseValidatorStakeEvent has drop, store {
        staking_pool_id: address,
        amount: u64
    }

    public fun new_mint_event(supra_amount_in: u64, lst_amount_out: u64, fee_amount: u64): MintEvent {
        MintEvent { supra_amount_in, lst_amount_out, fee_amount }
    }

    public fun new_redeem_requested_event(user: address, lst_amount_in: u64, supra_amount_out: u64): RedeemRequestedEvent {
        RedeemRequestedEvent { user, lst_amount_in, supra_amount_out }
    }

    public fun new_claim_redeem_event(user: address, amount: u64): ClaimRedeemEvent {
        ClaimRedeemEvent { user: user, claimed_sup_amount: amount }
    }
    
    public fun new_epoch_changed_event(
        old_supra_supply: u64,
        new_supra_supply: u64,
        lst_supply: u128,
        spread_fee: u64
    ): EpochChangedEvent {
        EpochChangedEvent { old_supra_supply, new_supra_supply, lst_supply, spread_fee }
    }

}