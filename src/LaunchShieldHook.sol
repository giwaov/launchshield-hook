// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {BaseHook} from "@openzeppelin/uniswap-hooks/src/base/BaseHook.sol";

import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {LPFeeLibrary} from "@uniswap/v4-core/src/libraries/LPFeeLibrary.sol";
import {IPoolManager, SwapParams, ModifyLiquidityParams} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {BeforeSwapDelta, BeforeSwapDeltaLibrary} from "@uniswap/v4-core/src/types/BeforeSwapDelta.sol";

/// @title LaunchShieldHook
/// @notice Uniswap v4 hook for protected launches: decaying launch fees, buy cooldowns, and whale limits.
contract LaunchShieldHook is BaseHook {
    using PoolIdLibrary for PoolKey;

    address public immutable owner;

    uint24 public constant DEFAULT_BASE_FEE = 3000; // 0.30%
    uint24 public constant DEFAULT_OPENING_FEE = 30_000; // 3.00%
    uint24 public constant DEFAULT_SHIELD_FEE = 50_000; // 5.00%
    uint256 public constant PRESSURE_UNIT = 1e16;
    uint256 public constant SHIELD_PRESSURE = 300;
    uint64 public constant RAPID_WINDOW = 45 seconds;

    struct LaunchConfig {
        bool enabled;
        bool launchTokenIsCurrency0;
        uint64 launchStart;
        uint64 shieldDuration;
        uint64 feeDecayDuration;
        uint64 buyCooldown;
        uint24 baseFee;
        uint24 openingFee;
        uint24 shieldFee;
        uint256 maxBuyScore;
    }

    struct LaunchState {
        uint64 lastSwapTime;
        uint64 lastBuyTime;
        uint32 buyCount;
        uint32 sellCount;
        uint32 activeBuyers;
        uint32 blockedAttempts;
        uint16 rapidBuyStreak;
        uint8 shieldLevel;
        uint24 currentFee;
        uint256 buyPressure;
        uint256 sellPressure;
        uint256 volumeScore;
    }

    struct WalletState {
        uint64 lastBuyTime;
        uint32 buys;
        uint256 buyScore;
        bool seen;
    }

    mapping(PoolId => LaunchConfig) public launchConfigs;
    mapping(PoolId => LaunchState) internal launchStates;
    mapping(PoolId => mapping(address => WalletState)) public walletStates;

    event LaunchConfigured(
        PoolId indexed poolId,
        bool launchTokenIsCurrency0,
        uint64 launchStart,
        uint64 shieldDuration,
        uint64 feeDecayDuration,
        uint256 maxBuyScore
    );
    event LaunchFee(PoolId indexed poolId, uint24 fee, uint8 shieldLevel, bytes32 reason);
    event LaunchSwap(
        PoolId indexed poolId,
        address indexed trader,
        bool isBuy,
        uint256 amountScore,
        uint8 shieldLevel,
        uint24 fee
    );
    event ShieldBlocked(PoolId indexed poolId, address indexed trader, bytes32 reason, uint256 amountScore);
    event LaunchLiquidity(PoolId indexed poolId, address indexed provider, bool added);

    error NotOwner();
    error LaunchNotConfigured();
    error BuyCooldownActive();
    error MaxEarlyBuyExceeded();
    error LaunchNotStarted();

    constructor(IPoolManager _poolManager, address _owner) BaseHook(_poolManager) {
        owner = _owner;
    }

    function getHookPermissions() public pure override returns (Hooks.Permissions memory) {
        return Hooks.Permissions({
            beforeInitialize: false,
            afterInitialize: false,
            beforeAddLiquidity: true,
            afterAddLiquidity: false,
            beforeRemoveLiquidity: true,
            afterRemoveLiquidity: false,
            beforeSwap: true,
            afterSwap: true,
            beforeDonate: false,
            afterDonate: false,
            beforeSwapReturnDelta: false,
            afterSwapReturnDelta: false,
            afterAddLiquidityReturnDelta: false,
            afterRemoveLiquidityReturnDelta: false
        });
    }

    function configureLaunch(PoolKey calldata key, LaunchConfig calldata config) external {
        if (msg.sender != owner) revert NotOwner();
        PoolId poolId = key.toId();

        LaunchConfig memory next = config;
        if (next.baseFee == 0) next.baseFee = DEFAULT_BASE_FEE;
        if (next.openingFee == 0) next.openingFee = DEFAULT_OPENING_FEE;
        if (next.shieldFee == 0) next.shieldFee = DEFAULT_SHIELD_FEE;
        if (next.launchStart == 0) next.launchStart = uint64(block.timestamp);
        if (next.shieldDuration == 0) next.shieldDuration = 30 minutes;
        if (next.feeDecayDuration == 0) next.feeDecayDuration = 20 minutes;
        if (next.buyCooldown == 0) next.buyCooldown = 30 seconds;
        if (next.maxBuyScore == 0) next.maxBuyScore = 100;
        next.enabled = true;

        launchConfigs[poolId] = next;
        emit LaunchConfigured(
            poolId,
            next.launchTokenIsCurrency0,
            next.launchStart,
            next.shieldDuration,
            next.feeDecayDuration,
            next.maxBuyScore
        );
    }

    function getLaunchState(PoolId poolId) external view returns (LaunchState memory) {
        return launchStates[poolId];
    }

    function previewLaunchFee(PoolId poolId, bool isBuy, int256 amountSpecified)
        external
        view
        returns (uint24 fee, uint8 shieldLevel, bytes32 reason)
    {
        return _quoteFee(launchConfigs[poolId], launchStates[poolId], isBuy, _amountScore(amountSpecified));
    }

    function phaseLabel(PoolId poolId) external view returns (string memory) {
        LaunchConfig memory config = launchConfigs[poolId];
        LaunchState memory state = launchStates[poolId];
        if (!config.enabled) return "Unconfigured";
        if (block.timestamp < config.launchStart) return "Scheduled";
        if (state.shieldLevel >= 3) return "Shielded";
        if (block.timestamp <= config.launchStart + config.feeDecayDuration) return "Opening";
        if (block.timestamp <= config.launchStart + config.shieldDuration) return "Cooling";
        return "Open Market";
    }

    function _beforeSwap(address sender, PoolKey calldata key, SwapParams calldata params, bytes calldata hookData)
        internal
        override
        returns (bytes4, BeforeSwapDelta, uint24)
    {
        PoolId poolId = key.toId();
        LaunchConfig memory config = launchConfigs[poolId];
        if (!config.enabled) revert LaunchNotConfigured();
        if (block.timestamp < config.launchStart) revert LaunchNotStarted();

        bool isBuy = _isBuy(config, params.zeroForOne);
        uint256 amountScore = _amountScore(params.amountSpecified);
        address trader = _resolveTrader(sender, hookData);

        if (isBuy && block.timestamp <= config.launchStart + config.shieldDuration) {
            WalletState memory wallet = walletStates[poolId][trader];
            if (wallet.lastBuyTime != 0 && block.timestamp - wallet.lastBuyTime < config.buyCooldown) {
                launchStates[poolId].blockedAttempts += 1;
                emit ShieldBlocked(poolId, trader, "COOLDOWN", amountScore);
                revert BuyCooldownActive();
            }
            if (wallet.buyScore + amountScore > config.maxBuyScore) {
                launchStates[poolId].blockedAttempts += 1;
                emit ShieldBlocked(poolId, trader, "MAX_BUY", amountScore);
                revert MaxEarlyBuyExceeded();
            }
        }

        (uint24 fee, uint8 shieldLevel, bytes32 reason) =
            _quoteFee(config, launchStates[poolId], isBuy, amountScore);
        emit LaunchFee(poolId, fee, shieldLevel, reason);

        return (BaseHook.beforeSwap.selector, BeforeSwapDeltaLibrary.ZERO_DELTA, fee | LPFeeLibrary.OVERRIDE_FEE_FLAG);
    }

    function _afterSwap(address sender, PoolKey calldata key, SwapParams calldata params, BalanceDelta, bytes calldata hookData)
        internal
        override
        returns (bytes4, int128)
    {
        PoolId poolId = key.toId();
        LaunchConfig memory config = launchConfigs[poolId];
        LaunchState storage state = launchStates[poolId];

        bool isBuy = _isBuy(config, params.zeroForOne);
        uint256 amountScore = _amountScore(params.amountSpecified);
        address trader = _resolveTrader(sender, hookData);

        if (isBuy) {
            if (state.lastBuyTime != 0 && block.timestamp - state.lastBuyTime <= RAPID_WINDOW) {
                state.rapidBuyStreak += 1;
            } else {
                state.rapidBuyStreak = 1;
            }
            state.buyCount += 1;
            state.buyPressure += amountScore;
            state.lastBuyTime = uint64(block.timestamp);

            WalletState storage wallet = walletStates[poolId][trader];
            if (!wallet.seen) {
                wallet.seen = true;
                state.activeBuyers += 1;
            }
            wallet.lastBuyTime = uint64(block.timestamp);
            wallet.buys += 1;
            wallet.buyScore += amountScore;
        } else {
            state.sellCount += 1;
            state.sellPressure += amountScore;
        }

        state.lastSwapTime = uint64(block.timestamp);
        state.volumeScore += amountScore;

        (uint24 fee, uint8 shieldLevel,) = _quoteFee(config, state, isBuy, 0);
        state.currentFee = fee;
        state.shieldLevel = shieldLevel;

        emit LaunchSwap(poolId, trader, isBuy, amountScore, shieldLevel, fee);
        return (BaseHook.afterSwap.selector, 0);
    }

    function _beforeAddLiquidity(address sender, PoolKey calldata key, ModifyLiquidityParams calldata, bytes calldata)
        internal
        override
        returns (bytes4)
    {
        emit LaunchLiquidity(key.toId(), sender, true);
        return BaseHook.beforeAddLiquidity.selector;
    }

    function _beforeRemoveLiquidity(address sender, PoolKey calldata key, ModifyLiquidityParams calldata, bytes calldata)
        internal
        override
        returns (bytes4)
    {
        emit LaunchLiquidity(key.toId(), sender, false);
        return BaseHook.beforeRemoveLiquidity.selector;
    }

    function _quoteFee(LaunchConfig memory config, LaunchState memory state, bool isBuy, uint256 amountScore)
        internal
        view
        returns (uint24 fee, uint8 shieldLevel, bytes32 reason)
    {
        if (!config.enabled) return (DEFAULT_BASE_FEE, 0, "UNCONFIGURED");

        uint256 projectedBuyPressure = isBuy ? state.buyPressure + amountScore : state.buyPressure;
        bool inShieldWindow = block.timestamp <= config.launchStart + config.shieldDuration;
        bool rapidBuys = isBuy && state.rapidBuyStreak >= 3;

        if (inShieldWindow && (projectedBuyPressure >= SHIELD_PRESSURE || rapidBuys)) {
            return (config.shieldFee, 3, "SHIELDED");
        }

        fee = _decayedFee(config);
        if (block.timestamp <= config.launchStart + config.feeDecayDuration) {
            return (fee, 2, "OPENING");
        }
        if (inShieldWindow) {
            return (fee, 1, "COOLING");
        }
        return (config.baseFee, 0, "OPEN");
    }

    function _decayedFee(LaunchConfig memory config) internal view returns (uint24) {
        if (block.timestamp <= config.launchStart) return config.openingFee;
        uint256 elapsed = block.timestamp - config.launchStart;
        if (elapsed >= config.feeDecayDuration) return config.baseFee;

        uint256 spread = config.openingFee - config.baseFee;
        return uint24(config.openingFee - ((spread * elapsed) / config.feeDecayDuration));
    }

    function _isBuy(LaunchConfig memory config, bool zeroForOne) internal pure returns (bool) {
        return zeroForOne != config.launchTokenIsCurrency0;
    }

    function _amountScore(int256 amountSpecified) internal pure returns (uint256) {
        uint256 amount = amountSpecified < 0 ? uint256(-amountSpecified) : uint256(amountSpecified);
        uint256 score = amount / PRESSURE_UNIT;
        return score == 0 ? 1 : score;
    }

    function _resolveTrader(address sender, bytes calldata hookData) internal pure returns (address) {
        if (hookData.length == 32) return abi.decode(hookData, (address));
        return sender;
    }
}
