// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IERC20Minimal} from "@uniswap/v4-core/src/interfaces/external/IERC20Minimal.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {Currency, CurrencyLibrary} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {ModifyLiquidityParams, SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";

/// @title LaunchShieldTerminal
/// @notice Simple public terminal for seeding and testing LaunchShield v4 pools.
contract LaunchShieldTerminal {
    using CurrencyLibrary for Currency;

    enum Action {
        AddLiquidity,
        SwapExactInput
    }

    struct AddLiquidityRequest {
        address payer;
        address dustRecipient;
        PoolKey key;
        int24 tickLower;
        int24 tickUpper;
        int128 liquidityDelta;
        uint256 amount0Max;
        uint256 amount1Max;
        bytes32 salt;
        bytes hookData;
    }

    struct SwapExactInputRequest {
        address payer;
        address recipient;
        PoolKey key;
        bool zeroForOne;
        uint128 amountIn;
        uint128 amountOutMinimum;
        bytes hookData;
    }

    struct CallbackData {
        Action action;
        bytes payload;
    }

    IPoolManager public immutable poolManager;
    address public immutable owner;

    event LiquiditySeeded(bytes32 indexed poolId, address indexed payer, int128 liquidityDelta, uint256 amount0, uint256 amount1);
    event SwapExecuted(bytes32 indexed poolId, address indexed trader, bool zeroForOne, uint256 amountIn, uint256 amountOut);

    error DeadlineExpired();
    error InsufficientOutput(uint256 received, uint256 minimum);
    error InsufficientNative(uint256 required, uint256 available);
    error OnlyPoolManager();
    error OnlyOwner();
    error TooMuchToken0(uint256 required, uint256 maximum);
    error TooMuchToken1(uint256 required, uint256 maximum);

    constructor(IPoolManager _poolManager) {
        poolManager = _poolManager;
        owner = msg.sender;
    }

    receive() external payable {}

    function initializePool(PoolKey calldata key, uint160 sqrtPriceX96) external returns (int24 tick) {
        tick = poolManager.initialize(key, sqrtPriceX96);
    }

    function addLiquidity(AddLiquidityRequest calldata request, uint256 deadline)
        external
        payable
        returns (BalanceDelta callerDelta)
    {
        if (block.timestamp > deadline) revert DeadlineExpired();
        AddLiquidityRequest memory normalized = request;
        if (normalized.payer == address(0)) normalized.payer = msg.sender;
        if (normalized.dustRecipient == address(0)) normalized.dustRecipient = msg.sender;

        callerDelta = abi.decode(
            poolManager.unlock(abi.encode(CallbackData(Action.AddLiquidity, abi.encode(normalized)))), (BalanceDelta)
        );
        _refundNative(normalized.dustRecipient);
    }

    function swapExactInput(SwapExactInputRequest calldata request, uint256 deadline)
        external
        payable
        returns (uint256 amountOut)
    {
        if (block.timestamp > deadline) revert DeadlineExpired();
        SwapExactInputRequest memory normalized = request;
        if (normalized.payer == address(0)) normalized.payer = msg.sender;
        if (normalized.recipient == address(0)) normalized.recipient = msg.sender;
        if (normalized.hookData.length == 0) normalized.hookData = abi.encode(msg.sender);

        amountOut = abi.decode(
            poolManager.unlock(abi.encode(CallbackData(Action.SwapExactInput, abi.encode(normalized)))), (uint256)
        );
        _refundNative(normalized.recipient);
    }

    function rescueToken(Currency currency, address to, uint256 amount) external {
        if (msg.sender != owner) revert OnlyOwner();
        currency.transfer(to, amount);
    }

    function unlockCallback(bytes calldata rawData) external returns (bytes memory) {
        if (msg.sender != address(poolManager)) revert OnlyPoolManager();
        CallbackData memory data = abi.decode(rawData, (CallbackData));
        if (data.action == Action.AddLiquidity) {
            return abi.encode(_handleAddLiquidity(abi.decode(data.payload, (AddLiquidityRequest))));
        }
        return abi.encode(_handleSwapExactInput(abi.decode(data.payload, (SwapExactInputRequest))));
    }

    function _handleAddLiquidity(AddLiquidityRequest memory request) internal returns (BalanceDelta callerDelta) {
        (callerDelta,) = poolManager.modifyLiquidity(
            request.key,
            ModifyLiquidityParams({
                tickLower: request.tickLower,
                tickUpper: request.tickUpper,
                liquidityDelta: request.liquidityDelta,
                salt: request.salt
            }),
            request.hookData
        );

        uint256 amount0 = _settleOrTake(request.key.currency0, callerDelta.amount0(), request.payer, request.dustRecipient);
        uint256 amount1 = _settleOrTake(request.key.currency1, callerDelta.amount1(), request.payer, request.dustRecipient);

        if (amount0 > request.amount0Max) revert TooMuchToken0(amount0, request.amount0Max);
        if (amount1 > request.amount1Max) revert TooMuchToken1(amount1, request.amount1Max);

        emit LiquiditySeeded(_poolId(request.key), request.payer, request.liquidityDelta, amount0, amount1);
    }

    function _handleSwapExactInput(SwapExactInputRequest memory request) internal returns (uint256 amountOut) {
        BalanceDelta swapDelta = poolManager.swap(
            request.key,
            SwapParams({
                zeroForOne: request.zeroForOne,
                amountSpecified: -int256(uint256(request.amountIn)),
                sqrtPriceLimitX96: request.zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
            }),
            request.hookData
        );

        if (request.zeroForOne) {
            _settle(request.key.currency0, request.payer, uint256(uint128(-swapDelta.amount0())));
            amountOut = uint256(uint128(swapDelta.amount1()));
            _take(request.key.currency1, request.recipient, amountOut);
        } else {
            _settle(request.key.currency1, request.payer, uint256(uint128(-swapDelta.amount1())));
            amountOut = uint256(uint128(swapDelta.amount0()));
            _take(request.key.currency0, request.recipient, amountOut);
        }

        if (amountOut < request.amountOutMinimum) revert InsufficientOutput(amountOut, request.amountOutMinimum);
        emit SwapExecuted(_poolId(request.key), request.payer, request.zeroForOne, request.amountIn, amountOut);
    }

    function _settleOrTake(Currency currency, int128 delta, address payer, address recipient)
        internal
        returns (uint256 settledAmount)
    {
        if (delta < 0) {
            settledAmount = uint256(uint128(-delta));
            _settle(currency, payer, settledAmount);
        } else if (delta > 0) {
            _take(currency, recipient, uint256(uint128(delta)));
        }
    }

    function _settle(Currency currency, address payer, uint256 amount) internal {
        if (amount == 0) return;
        if (currency.isAddressZero()) {
            if (address(this).balance < amount) revert InsufficientNative(amount, address(this).balance);
            poolManager.settle{value: amount}();
            return;
        }

        poolManager.sync(currency);
        if (payer == address(this)) {
            IERC20Minimal(Currency.unwrap(currency)).transfer(address(poolManager), amount);
        } else {
            IERC20Minimal(Currency.unwrap(currency)).transferFrom(payer, address(poolManager), amount);
        }
        poolManager.settle();
    }

    function _take(Currency currency, address recipient, uint256 amount) internal {
        if (amount == 0) return;
        poolManager.take(currency, recipient, amount);
    }

    function _poolId(PoolKey memory key) internal pure returns (bytes32) {
        return keccak256(abi.encode(key));
    }

    function _refundNative(address recipient) internal {
        uint256 balance = address(this).balance;
        if (balance == 0) return;
        (bool ok,) = recipient.call{value: balance}("");
        require(ok, "native refund failed");
    }
}
