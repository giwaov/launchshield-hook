// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {LPFeeLibrary} from "@uniswap/v4-core/src/libraries/LPFeeLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {CurrencyLibrary, Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {LiquidityAmounts} from "@uniswap/v4-core/test/utils/LiquidityAmounts.sol";
import {IPositionManager} from "@uniswap/v4-periphery/src/interfaces/IPositionManager.sol";
import {Constants} from "@uniswap/v4-core/test/utils/Constants.sol";

import {EasyPosm} from "./utils/libraries/EasyPosm.sol";

import {LaunchShieldHook} from "../src/LaunchShieldHook.sol";
import {BaseTest} from "./utils/BaseTest.sol";

contract LaunchShieldHookTest is BaseTest {
    using EasyPosm for IPositionManager;
    using PoolIdLibrary for PoolKey;
    using CurrencyLibrary for Currency;
    using StateLibrary for IPoolManager;

    Currency currency0;
    Currency currency1;
    PoolKey poolKey;
    PoolId poolId;
    LaunchShieldHook hook;

    address buyer = address(0xBEEF);

    function setUp() public {
        deployArtifactsAndLabel();
        (currency0, currency1) = deployCurrencyPair();

        address flags = address(
            uint160(
                Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG
                    | Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG
            ) ^ (0x5555 << 144)
        );
        deployCodeTo("LaunchShieldHook.sol:LaunchShieldHook", abi.encode(poolManager, address(this)), flags);
        hook = LaunchShieldHook(flags);

        poolKey = PoolKey(currency0, currency1, LPFeeLibrary.DYNAMIC_FEE_FLAG, 60, IHooks(hook));
        poolId = poolKey.toId();
        poolManager.initialize(poolKey, Constants.SQRT_PRICE_1_1);

        hook.configureLaunch(
            poolKey,
            LaunchShieldHook.LaunchConfig({
                enabled: true,
                launchTokenIsCurrency0: true,
                launchStart: uint64(block.timestamp),
                shieldDuration: 30 minutes,
                feeDecayDuration: 20 minutes,
                buyCooldown: 30 seconds,
                baseFee: 3000,
                openingFee: 30_000,
                shieldFee: 50_000,
                maxBuyScore: 250
            })
        );

        _seedLiquidity();
    }

    function testOpeningFeeDecaysTowardBaseFee() public {
        (uint24 openingFee, uint8 openingLevel,) = hook.previewLaunchFee(poolId, true, -1e18);
        assertEq(openingFee, 30_000);
        assertEq(openingLevel, 2);

        vm.warp(block.timestamp + 10 minutes);
        (uint24 midFee, uint8 midLevel,) = hook.previewLaunchFee(poolId, true, -1e18);
        assertLt(midFee, openingFee);
        assertGt(midFee, 3000);
        assertEq(midLevel, 2);

        vm.warp(block.timestamp + 11 minutes);
        (uint24 cooledFee, uint8 cooledLevel,) = hook.previewLaunchFee(poolId, true, -1e18);
        assertEq(cooledFee, 3000);
        assertEq(cooledLevel, 1);
    }

    function testBuyRecordsLaunchTelemetry() public {
        BalanceDelta delta = _buyLaunchToken(buyer, 1e18);
        assertEq(int256(delta.amount1()), -1e18);

        LaunchShieldHook.LaunchState memory state = hook.getLaunchState(poolId);
        assertEq(state.buyCount, 1);
        assertEq(state.activeBuyers, 1);
        assertEq(state.currentFee, 30_000);

        (uint64 lastBuyTime, uint32 buys, uint256 buyScore, bool seen) = hook.walletStates(poolId, buyer);
        assertEq(lastBuyTime, block.timestamp);
        assertEq(buys, 1);
        assertEq(buyScore, 100);
        assertTrue(seen);
    }

    function testCooldownBlocksSpamBuys() public {
        _buyLaunchToken(buyer, 1e18);

        vm.expectRevert();
        _buyLaunchToken(buyer, 1e18);

        assertEq(hook.getLaunchState(poolId).buyCount, 1);
    }

    function testMaxEarlyBuyBlocksWhales() public {
        _buyLaunchToken(buyer, 2e18);
        vm.warp(block.timestamp + 31 seconds);

        vm.expectRevert();
        _buyLaunchToken(buyer, 1e18);

        assertEq(hook.getLaunchState(poolId).buyCount, 1);
    }

    function testRapidBuyPressureEntersShieldedMode() public {
        _buyLaunchToken(address(0xA11CE), 1e18);
        _buyLaunchToken(address(0xB0B), 1e18);
        _buyLaunchToken(address(0xCA11), 1e18);

        LaunchShieldHook.LaunchState memory state = hook.getLaunchState(poolId);
        assertEq(state.shieldLevel, 3);
        assertEq(state.currentFee, 50_000);
    }

    function _seedLiquidity() internal {
        int24 tickLower = TickMath.minUsableTick(poolKey.tickSpacing);
        int24 tickUpper = TickMath.maxUsableTick(poolKey.tickSpacing);
        uint128 liquidityAmount = 100e18;

        (uint256 amount0Expected, uint256 amount1Expected) = LiquidityAmounts.getAmountsForLiquidity(
            Constants.SQRT_PRICE_1_1,
            TickMath.getSqrtPriceAtTick(tickLower),
            TickMath.getSqrtPriceAtTick(tickUpper),
            liquidityAmount
        );

        positionManager.mint(
            poolKey,
            tickLower,
            tickUpper,
            liquidityAmount,
            amount0Expected + 1,
            amount1Expected + 1,
            address(this),
            block.timestamp,
            Constants.ZERO_BYTES
        );
    }

    function _buyLaunchToken(address trader, uint256 amountIn) internal returns (BalanceDelta) {
        return swapRouter.swapExactTokensForTokens({
            amountIn: amountIn,
            amountOutMin: 0,
            zeroForOne: false,
            poolKey: poolKey,
            hookData: abi.encode(trader),
            receiver: address(this),
            deadline: block.timestamp + 1
        });
    }
}
