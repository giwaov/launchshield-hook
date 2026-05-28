// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";

import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {LPFeeLibrary} from "@uniswap/v4-core/src/libraries/LPFeeLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency, CurrencyLibrary} from "@uniswap/v4-core/src/types/Currency.sol";
import {Constants} from "@uniswap/v4-core/test/utils/Constants.sol";

import {LaunchShieldHook} from "../src/LaunchShieldHook.sol";
import {LaunchShieldTerminal} from "../src/LaunchShieldTerminal.sol";
import {BaseTest} from "./utils/BaseTest.sol";

contract LaunchShieldTerminalTest is BaseTest {
    using PoolIdLibrary for PoolKey;
    using CurrencyLibrary for Currency;

    LaunchShieldHook hook;
    LaunchShieldTerminal terminal;
    PoolKey poolKey;
    PoolId poolId;
    MockERC20 launchToken;

    address buyer = address(0xA11CE);

    receive() external payable {}

    function setUp() public {
        deployArtifactsAndLabel();

        address flags = address(
            uint160(
                Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG
                    | Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG
            ) ^ (0x7777 << 144)
        );
        deployCodeTo("LaunchShieldHook.sol:LaunchShieldHook", abi.encode(poolManager, address(this)), flags);
        hook = LaunchShieldHook(flags);
        terminal = new LaunchShieldTerminal(poolManager);

        launchToken = new MockERC20("Launch", "LAUNCH", 18);
        launchToken.mint(address(this), 10_000_000 ether);
        launchToken.approve(address(terminal), type(uint256).max);

        poolKey = PoolKey(
            Currency.wrap(address(0)),
            Currency.wrap(address(launchToken)),
            LPFeeLibrary.DYNAMIC_FEE_FLAG,
            60,
            IHooks(hook)
        );
        poolId = poolKey.toId();
        terminal.initializePool(poolKey, Constants.SQRT_PRICE_1_1);
        hook.configureLaunch(
            poolKey,
            LaunchShieldHook.LaunchConfig({
                enabled: true,
                launchTokenIsCurrency0: false,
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
    }

    function testNativeBuyThroughTerminalTriggersLaunchShield() public {
        vm.deal(address(this), 10 ether);
        terminal.addLiquidity{value: 2 ether}(
            LaunchShieldTerminal.AddLiquidityRequest({
                payer: address(this),
                dustRecipient: address(this),
                key: poolKey,
                tickLower: TickMath.minUsableTick(poolKey.tickSpacing),
                tickUpper: TickMath.maxUsableTick(poolKey.tickSpacing),
                liquidityDelta: 1e18,
                amount0Max: 2 ether,
                amount1Max: type(uint256).max,
                salt: bytes32(0),
                hookData: abi.encode(address(this))
            }),
            block.timestamp + 1
        );

        vm.deal(buyer, 1 ether);
        vm.prank(buyer);
        uint256 amountOut = terminal.swapExactInput{value: 0.01 ether}(
            LaunchShieldTerminal.SwapExactInputRequest({
                payer: buyer,
                recipient: buyer,
                key: poolKey,
                zeroForOne: true,
                amountIn: 0.01 ether,
                amountOutMinimum: 0,
                hookData: abi.encode(buyer)
            }),
            block.timestamp + 1
        );

        assertGt(amountOut, 0);
        assertEq(hook.getLaunchState(poolId).buyCount, 1);
        assertEq(hook.getLaunchState(poolId).activeBuyers, 1);
    }
}
