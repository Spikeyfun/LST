module liquid_staking_sup::fees {
    // Using Supra standard libraries
    use std::error;
    friend liquid_staking_sup::liquid_staking;

    // --- Constants ---

    // Error codes
    const E_INVALID_FEE_CONFIG: u64 = 1;

    // Maximum fee values in basis points (bps)
    const MAX_BPS: u64 = 1_000; // Represents 10%
    const MAX_REDISTRIBUTE_BPS: u64 = 10_000; // Represents 100%
    const MAX_REDEEM_FEE_BPS: u64 = 500; // Represents 5%

    // --- Structs ---

    /// Configuration for fees. This will be stored as a resource in the contract's account.
    /// The `key` ability allows it to be stored directly under an account.
    struct FeeConfig has key, store {
        apt_mint_fee_bps: u64,
        redeem_fee_bps: u64,
        spread_fee_bps: u64,
        flash_stake_fee_bps: u64,
        redeem_fee_distribution_component_bps: u64,
    }

    // --- Public View Functions ---

    public fun apt_mint_fee_bps(fees: &FeeConfig): u64 {
        fees.apt_mint_fee_bps
    }

    public fun redeem_fee_bps(fees: &FeeConfig): u64 {
        fees.redeem_fee_bps
    }

    public fun spread_fee_bps(fees: &FeeConfig): u64 {
        fees.spread_fee_bps
    }

    public fun flash_stake_fee_bps(fees: &FeeConfig): u64 {
        fees.flash_stake_fee_bps
    }

    public fun redeem_fee_distribution_component_bps(fees: &FeeConfig): u64 {
        fees.redeem_fee_distribution_component_bps
    }

    // --- Internal and Friend (Package-Private) Functions ---

    /// Creates a new FeeConfig resource.
    /// This function is marked as `friend`, meaning only other modules within the
    /// `liquid_staking_supra` package can call it.
    public(friend) fun new_fee_config(
        apt_mint_fee_bps: u64,
        redeem_fee_bps: u64,
        spread_fee_bps: u64,
        flash_stake_fee_bps: u64,
        redeem_fee_distribution_component_bps: u64,
    ): FeeConfig {
        let fees = FeeConfig {
            apt_mint_fee_bps,
            redeem_fee_bps,
            spread_fee_bps,
            flash_stake_fee_bps,
            redeem_fee_distribution_component_bps,
        };
        validate_fees(&fees);
        fees
    }

    /// Validates that the fee values are within their allowed maximums.
    fun validate_fees(fees: &FeeConfig) {
        assert!(fees.apt_mint_fee_bps <= MAX_BPS, error::invalid_argument(E_INVALID_FEE_CONFIG));
        assert!(fees.redeem_fee_bps <= MAX_REDEEM_FEE_BPS, error::invalid_argument(E_INVALID_FEE_CONFIG));
        assert!(fees.spread_fee_bps <= MAX_BPS, error::invalid_argument(E_INVALID_FEE_CONFIG));
        assert!(fees.flash_stake_fee_bps <= MAX_BPS, error::invalid_argument(E_INVALID_FEE_CONFIG));
        assert!(fees.redeem_fee_distribution_component_bps <= MAX_REDISTRIBUTE_BPS, error::invalid_argument(E_INVALID_FEE_CONFIG));
    }

    // --- Fee Calculation Functions ---

    /// Calculates the fee for minting LST.
    public(friend) fun calculate_mint_fee(self: &FeeConfig, amount: u64): u64 {
        if (self.apt_mint_fee_bps == 0) {
            return 0
        };
        // Use u128 for intermediate calculations to prevent overflow, and round up.
        ((((amount as u128) * (self.apt_mint_fee_bps as u128) + 9999) / 10_000) as u64)
    }

    /// Calculates the fee for redeeming LST back to the native coin.
    public(friend) fun calculate_redeem_fee(self: &FeeConfig, amount: u64): u64 {
        if (self.redeem_fee_bps == 0) {
            return 0
        };
        ((((amount as u128) * (self.redeem_fee_bps as u128) + 9999) / 10_000) as u64)
    }

    /// Calculates the portion of the redeem fee that gets redistributed to other stakers.
    public(friend) fun calculate_distribution_component_fee(self: &FeeConfig, redeem_fee: u64): u64 {
        if (self.redeem_fee_distribution_component_bps == 0) {
            return 0
        };
        ((((redeem_fee as u128) * (self.redeem_fee_distribution_component_bps as u128) + 9999) / 10_000) as u64)
    }

    /// Calculates the fee for a flash stake.
    public(friend) fun calculate_flash_stake_fee(self: &FeeConfig, amount: u64): u64 {
        if (self.flash_stake_fee_bps == 0) {
            return 0
        };
        ((((amount as u128) * (self.flash_stake_fee_bps as u128) + 9999) / 10_000) as u64)
    }

    /// Calculates the spread fee on staking rewards.
    public(friend) fun calculate_spread_fee(self: &FeeConfig, rewards: u64): u64 {
        if (self.spread_fee_bps == 0) {
            return 0
        };
        ((((rewards as u128) * (self.spread_fee_bps as u128) + 9999) / 10_000) as u64)
    }
}
