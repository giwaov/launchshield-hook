// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {LPFeeLibrary} from "@uniswap/v4-core/src/libraries/LPFeeLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {HookMiner} from "@uniswap/v4-periphery/src/utils/HookMiner.sol";

import {Script, console2} from "forge-std/Script.sol";

import {LaunchShieldHook} from "../src/LaunchShieldHook.sol";
import {LaunchShieldTerminal} from "../src/LaunchShieldTerminal.sol";
import {LaunchToken} from "../src/LaunchToken.sol";

/// @notice One-shot demo deployment for LaunchShield on X Layer mainnet.
contract DeployLaunchShieldDemoScript is Script {
    address internal constant XLAYER_POOL_MANAGER = 0x360E68faCcca8cA495c1B759Fd9EEe466db9FB32;
    uint160 internal constant SQRT_PRICE_1_1 = 79228162514264337593543950336;

    struct Deployment {
        LaunchToken token;
        LaunchShieldHook hook;
        LaunchShieldTerminal terminal;
        PoolKey key;
    }

    struct Config {
        address deployer;
        uint160 sqrtPriceX96;
        int128 liquidity;
        uint256 okbMax;
        uint256 tokenMax;
        uint64 shieldDuration;
        uint64 feeDecayDuration;
        uint64 buyCooldown;
        uint256 maxBuyScore;
    }

    function run() external {
        uint256 deployerKey = vm.envUint("PRIVATE_KEY");
        IPoolManager manager = IPoolManager(vm.envOr("POOL_MANAGER", XLAYER_POOL_MANAGER));
        Config memory config = Config({
            deployer: vm.addr(deployerKey),
            sqrtPriceX96: uint160(vm.envOr("STARTING_SQRT_PRICE_X96", uint256(SQRT_PRICE_1_1))),
            liquidity: int128(int256(vm.envOr("SEED_LIQUIDITY", uint256(1e16)))),
            okbMax: vm.envOr("SEED_OKB_MAX", uint256(0.01 ether)),
            tokenMax: vm.envOr("SEED_TOKEN_MAX", uint256(1_000_000e18)),
            shieldDuration: uint64(vm.envOr("SHIELD_DURATION", uint256(30 minutes))),
            feeDecayDuration: uint64(vm.envOr("FEE_DECAY_DURATION", uint256(20 minutes))),
            buyCooldown: uint64(vm.envOr("BUY_COOLDOWN", uint256(30 seconds))),
            maxBuyScore: vm.envOr("MAX_BUY_SCORE", uint256(250))
        });

        vm.startBroadcast(deployerKey);

        Deployment memory deployment;
        deployment.token = new LaunchToken("LaunchShield Demo", "SHIELD", 1_000_000_000e18);
        deployment.hook = _deployOrReuseHook(manager, config.deployer);
        deployment.terminal = new LaunchShieldTerminal(manager);
        deployment.key = PoolKey({
            currency0: Currency.wrap(address(0)),
            currency1: Currency.wrap(address(deployment.token)),
            fee: LPFeeLibrary.DYNAMIC_FEE_FLAG,
            tickSpacing: 60,
            hooks: IHooks(deployment.hook)
        });

        _configureAndSeed(deployment, config);

        vm.stopBroadcast();
        _logDeployment(manager, deployment);
    }

    function _deployOrReuseHook(IPoolManager manager, address owner) internal returns (LaunchShieldHook hook) {
        uint160 flags = uint160(
            Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG
                | Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG
        );
        bytes memory constructorArgs = abi.encode(manager, owner);
        (address expectedHook, bytes32 salt) =
            HookMiner.find(CREATE2_FACTORY, flags, type(LaunchShieldHook).creationCode, constructorArgs);

        if (expectedHook.code.length == 0) {
            hook = new LaunchShieldHook{salt: salt}(manager, owner);
            require(address(hook) == expectedHook, "hook address mismatch");
        } else {
            hook = LaunchShieldHook(expectedHook);
        }
    }

    function _configureAndSeed(Deployment memory deployment, Config memory config) internal {
        deployment.terminal.initializePool(deployment.key, config.sqrtPriceX96);
        deployment.hook.configureLaunch(
            deployment.key,
            LaunchShieldHook.LaunchConfig({
                enabled: true,
                launchTokenIsCurrency0: false,
                launchStart: uint64(block.timestamp),
                shieldDuration: config.shieldDuration,
                feeDecayDuration: config.feeDecayDuration,
                buyCooldown: config.buyCooldown,
                baseFee: 3000,
                openingFee: 30_000,
                shieldFee: 50_000,
                maxBuyScore: config.maxBuyScore
            })
        );

        deployment.token.approve(address(deployment.terminal), config.tokenMax);
        deployment.terminal.addLiquidity{value: config.okbMax}(
            LaunchShieldTerminal.AddLiquidityRequest({
                payer: config.deployer,
                dustRecipient: config.deployer,
                key: deployment.key,
                tickLower: TickMath.minUsableTick(deployment.key.tickSpacing),
                tickUpper: TickMath.maxUsableTick(deployment.key.tickSpacing),
                liquidityDelta: config.liquidity,
                amount0Max: config.okbMax,
                amount1Max: config.tokenMax,
                salt: bytes32(0),
                hookData: abi.encode(config.deployer)
            }),
            block.timestamp + 30 minutes
        );
    }

    function _logDeployment(IPoolManager manager, Deployment memory deployment) internal pure {
        console2.log("PoolManager", address(manager));
        console2.log("LaunchToken", address(deployment.token));
        console2.log("LaunchShieldHook", address(deployment.hook));
        console2.log("LaunchShieldTerminal", address(deployment.terminal));
        console2.log("currency0 native OKB", Currency.unwrap(deployment.key.currency0));
        console2.log("currency1 launch token", Currency.unwrap(deployment.key.currency1));
        console2.logBytes32(keccak256(abi.encode(deployment.key)));
    }
}
