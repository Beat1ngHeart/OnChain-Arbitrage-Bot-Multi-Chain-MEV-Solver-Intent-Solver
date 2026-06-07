// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

interface IERC20 {
    function balanceOf(address account) external view returns (uint256);
    function allowance(address owner, address spender) external view returns (uint256);
    function approve(address spender, uint256 amount) external returns (bool);
    function transfer(address to, uint256 amount) external returns (bool);
    function transferFrom(address from, address to, uint256 amount) external returns (bool);
}

interface IUniswapV2Router02 {
    function swapExactTokensForTokens(
        uint256 amountIn,
        uint256 amountOutMin,
        address[] calldata path,
        address to,
        uint256 deadline
    ) external returns (uint256[] memory amounts);
}

interface ISwapRouter02 {
    struct ExactInputParams {
        bytes path;
        address recipient;
        uint256 amountIn;
        uint256 amountOutMinimum;
    }

    function exactInput(ExactInputParams calldata params)
        external
        payable
        returns (uint256 amountOut);
}

interface IUniswapV2Pair {
    function token0() external view returns (address);
    function token1() external view returns (address);
    function getReserves() external view returns (uint112 reserve0, uint112 reserve1, uint32);
    function swap(uint256 amount0Out, uint256 amount1Out, address to, bytes calldata data) external;
}

interface IUniswapV3Pool {
    function token0() external view returns (address);
    function token1() external view returns (address);
    function swap(
        address recipient,
        bool zeroForOne,
        int256 amountSpecified,
        uint160 sqrtPriceLimitX96,
        bytes calldata data
    ) external returns (int256 amount0, int256 amount1);
}

interface IAavePool {
    function flashLoanSimple(
        address receiverAddress,
        address asset,
        uint256 amount,
        bytes calldata params,
        uint16 referralCode
    ) external;
}

interface IFlashLoanSimpleReceiver {
    function executeOperation(
        address asset,
        uint256 amount,
        uint256 premium,
        address initiator,
        bytes calldata params
    ) external returns (bool);
}

contract ArbExecutor is IFlashLoanSimpleReceiver {
    struct SwapStep {
        address router;
        address tokenIn;
        address tokenOut;
        uint256 amountOutMin;
    }

    struct MixedSwapStep {
        uint8 protocol;
        address router;
        address tokenIn;
        address tokenOut;
        uint24 fee;
        uint256 amountOutMin;
    }

    struct DirectSwapStep {
        uint8 protocol;
        address pool;
        address tokenIn;
        address tokenOut;
        uint16 feeBps;
        uint256 amountOutMin;
    }

    address public immutable OWNER;
    mapping(address router => bool allowed) public approvedRouter;
    mapping(address pool => bool allowed) public approvedPool;

    bool private locked;
    address private callbackPool;
    address private callbackToken;

    event RouterSet(address indexed router, bool allowed);
    event PoolSet(address indexed pool, bool allowed);
    event TokenRouterApprovalSet(address indexed token, address indexed router, bool allowed);
    event ArbitrageExecuted(
        address indexed caller,
        address indexed profitToken,
        uint256 amountIn,
        uint256 profit,
        uint256 stepCount
    );
    event TokenRescued(address indexed token, address indexed to, uint256 amount);

    error NotOwner();
    error Reentered();
    error InvalidAmount();
    error InvalidRoute();
    error RouterNotApproved(address router);
    error PoolNotApproved(address pool);
    error TransferFailed();
    error ApprovalFailed();
    error ProfitTooLow(uint256 actualProfit, uint256 requiredProfit);
    error DeadlineExpired();
    error InvalidCallback();
    error SlippageExceeded(uint256 amountOut, uint256 amountOutMin);

    error FlashLoanFailed();
    error InvalidFlashLoanCaller();

    modifier onlyOwner() {
        _onlyOwner();
        _;
    }

    modifier nonReentrant() {
        _nonReentrantBefore();
        _;
        _nonReentrantAfter();
    }

    constructor() {
        OWNER = msg.sender;
    }

    function setRouter(address router, bool allowed) external onlyOwner {
        approvedRouter[router] = allowed;
        emit RouterSet(router, allowed);
    }

    function setPool(address pool, bool allowed) external onlyOwner {
        approvedPool[pool] = allowed;
        emit PoolSet(pool, allowed);
    }

    function setTokenRouterApproval(address token, address router, bool allowed)
        external
        onlyOwner
        nonReentrant
    {
        if (token == address(0)) revert InvalidRoute();
        if (!approvedRouter[router]) revert RouterNotApproved(router);
        _safeApprove(token, router, 0);
        if (allowed) _safeApprove(token, router, type(uint256).max);
        emit TokenRouterApprovalSet(token, router, allowed);
    }

    function executeCycle(
        SwapStep[] calldata steps,
        uint256 amountIn,
        uint256 minProfit,
        uint256 deadline
    ) external onlyOwner nonReentrant returns (uint256 profit) {
        if (amountIn == 0) revert InvalidAmount();
        _validateCycle(steps);

        address profitToken = steps[0].tokenIn;
        uint256 balanceBefore = IERC20(profitToken).balanceOf(address(this));

        _safeTransferFrom(profitToken, msg.sender, address(this), amountIn);

        uint256 currentAmount = amountIn;
        for (uint256 i = 0; i < steps.length; i++) {
            SwapStep calldata step = steps[i];
            if (!approvedRouter[step.router]) revert RouterNotApproved(step.router);

            _approveIfNeeded(step.tokenIn, step.router, currentAmount);

            address[] memory path = new address[](2);
            path[0] = step.tokenIn;
            path[1] = step.tokenOut;

            uint256[] memory amounts = IUniswapV2Router02(step.router)
                .swapExactTokensForTokens(
                    currentAmount, step.amountOutMin, path, address(this), deadline
                );
            currentAmount = amounts[amounts.length - 1];
        }

        uint256 balanceAfter = IERC20(profitToken).balanceOf(address(this));
        uint256 requiredBalance = balanceBefore + amountIn + minProfit;
        if (balanceAfter < requiredBalance) {
            uint256 actualProfit = balanceAfter > balanceBefore + amountIn
                ? balanceAfter - balanceBefore - amountIn
                : 0;
            revert ProfitTooLow(actualProfit, minProfit);
        }

        profit = balanceAfter - balanceBefore - amountIn;
        _safeTransfer(profitToken, msg.sender, amountIn + profit);

        emit ArbitrageExecuted(msg.sender, profitToken, amountIn, profit, steps.length);
    }

    function executeV3Cycle(
        address router,
        address profitToken,
        bytes calldata path,
        uint256 amountIn,
        uint256 amountOutMinimum,
        uint256 minProfit
    ) external onlyOwner nonReentrant returns (uint256 profit) {
        if (amountIn == 0) revert InvalidAmount();
        if (!approvedRouter[router]) revert RouterNotApproved(router);
        uint256 stepCount = _validateV3Cycle(path, profitToken);

        uint256 balanceBefore = IERC20(profitToken).balanceOf(address(this));
        _safeTransferFrom(profitToken, msg.sender, address(this), amountIn);
        _approveIfNeeded(profitToken, router, amountIn);

        ISwapRouter02(router)
            .exactInput(
                ISwapRouter02.ExactInputParams({
                    path: path,
                    recipient: address(this),
                    amountIn: amountIn,
                    amountOutMinimum: amountOutMinimum
                })
            );

        uint256 balanceAfter = IERC20(profitToken).balanceOf(address(this));
        uint256 requiredBalance = balanceBefore + amountIn + minProfit;
        if (balanceAfter < requiredBalance) {
            uint256 actualProfit = balanceAfter > balanceBefore + amountIn
                ? balanceAfter - balanceBefore - amountIn
                : 0;
            revert ProfitTooLow(actualProfit, minProfit);
        }

        profit = balanceAfter - balanceBefore - amountIn;
        _safeTransfer(profitToken, msg.sender, amountIn + profit);

        emit ArbitrageExecuted(msg.sender, profitToken, amountIn, profit, stepCount);
    }

    function executeMixedCycle(
        MixedSwapStep[] calldata steps,
        uint256 amountIn,
        uint256 minProfit,
        uint256 deadline
    ) external onlyOwner nonReentrant returns (uint256 profit) {
        if (amountIn == 0) revert InvalidAmount();
        _validateMixedCycle(steps);

        address profitToken = steps[0].tokenIn;
        uint256 balanceBefore = IERC20(profitToken).balanceOf(address(this));
        _safeTransferFrom(profitToken, msg.sender, address(this), amountIn);

        uint256 currentAmount = amountIn;
        for (uint256 i = 0; i < steps.length; i++) {
            MixedSwapStep calldata step = steps[i];
            if (!approvedRouter[step.router]) revert RouterNotApproved(step.router);
            _approveIfNeeded(step.tokenIn, step.router, currentAmount);

            if (step.protocol == 0) {
                address[] memory path = new address[](2);
                path[0] = step.tokenIn;
                path[1] = step.tokenOut;
                uint256[] memory amounts = IUniswapV2Router02(step.router)
                    .swapExactTokensForTokens(
                        currentAmount, step.amountOutMin, path, address(this), deadline
                    );
                currentAmount = amounts[amounts.length - 1];
            } else {
                currentAmount = ISwapRouter02(step.router)
                    .exactInput(
                        ISwapRouter02.ExactInputParams({
                            path: abi.encodePacked(step.tokenIn, step.fee, step.tokenOut),
                            recipient: address(this),
                            amountIn: currentAmount,
                            amountOutMinimum: step.amountOutMin
                        })
                    );
            }
        }

        uint256 balanceAfter = IERC20(profitToken).balanceOf(address(this));
        uint256 requiredBalance = balanceBefore + amountIn + minProfit;
        if (balanceAfter < requiredBalance) {
            uint256 actualProfit = balanceAfter > balanceBefore + amountIn
                ? balanceAfter - balanceBefore - amountIn
                : 0;
            revert ProfitTooLow(actualProfit, minProfit);
        }

        profit = balanceAfter - balanceBefore - amountIn;
        _safeTransfer(profitToken, msg.sender, amountIn + profit);
        emit ArbitrageExecuted(msg.sender, profitToken, amountIn, profit, steps.length);
    }

    function executeDirectCycle(
        DirectSwapStep[] calldata steps,
        uint256 amountIn,
        uint256 minProfit,
        uint256 deadline
    ) external onlyOwner nonReentrant returns (uint256 profit) {
        if (amountIn == 0) revert InvalidAmount();
        if (block.timestamp > deadline) revert DeadlineExpired();
        _validateDirectCycle(steps);

        address profitToken = steps[0].tokenIn;
        uint256 balanceBefore = IERC20(profitToken).balanceOf(address(this));
        _safeTransferFrom(profitToken, msg.sender, address(this), amountIn);

        uint256 currentAmount = amountIn;
        for (uint256 i = 0; i < steps.length; i++) {
            DirectSwapStep calldata step = steps[i];
            if (!approvedPool[step.pool]) revert PoolNotApproved(step.pool);
            currentAmount = step.protocol == 0
                ? _swapV2Direct(step, currentAmount)
                : _swapV3Direct(step, currentAmount);
        }

        uint256 balanceAfter = IERC20(profitToken).balanceOf(address(this));
        uint256 requiredBalance = balanceBefore + amountIn + minProfit;
        if (balanceAfter < requiredBalance) {
            uint256 actualProfit = balanceAfter > balanceBefore + amountIn
                ? balanceAfter - balanceBefore - amountIn
                : 0;
            revert ProfitTooLow(actualProfit, minProfit);
        }

        profit = balanceAfter - balanceBefore - amountIn;
        _safeTransfer(profitToken, msg.sender, amountIn + profit);
        emit ArbitrageExecuted(msg.sender, profitToken, amountIn, profit, steps.length);
    }

    function uniswapV3SwapCallback(int256 amount0Delta, int256 amount1Delta, bytes calldata)
        external
    {
        if (!locked || msg.sender != callbackPool || callbackToken == address(0)) {
            revert InvalidCallback();
        }
        uint256 amountToPay =
            amount0Delta > 0 ? uint256(amount0Delta) : amount1Delta > 0 ? uint256(amount1Delta) : 0;
        if (amountToPay == 0) revert InvalidCallback();
        _safeTransfer(callbackToken, msg.sender, amountToPay);
    }

    /// @notice Execute an arbitrage using an Aave flash loan. No upfront capital needed.
    /// @param aavePool The Aave V3 pool address
    /// @param asset The token to borrow
    /// @param amount The amount to borrow
    /// @param arbCalldata The encoded calldata for executeMixedCycle (or executeCycle/executeV3Cycle)
    function executeFlashLoanArb(
        address aavePool,
        address asset,
        uint256 amount,
        bytes calldata arbCalldata
    ) external onlyOwner nonReentrant {
        if (amount == 0) revert InvalidAmount();
        if (aavePool == address(0) || asset == address(0)) revert InvalidRoute();
        IAavePool(aavePool)
            .flashLoanSimple(address(this), asset, amount, abi.encode(arbCalldata), 0);
    }

    function executeOperation(
        address asset,
        uint256 amount,
        uint256 premium,
        address initiator,
        bytes calldata params
    ) external override nonReentrant returns (bool) {
        if (initiator != address(this)) revert InvalidFlashLoanCaller();

        bytes memory arbCalldata = abi.decode(params, (bytes));
        (bool ok,) = address(this).call(arbCalldata);
        if (!ok) revert FlashLoanFailed();

        uint256 amountOwed = amount + premium;
        _safeApprove(asset, msg.sender, amountOwed);
        return true;
    }

    function rescueToken(address token, address to, uint256 amount)
        external
        onlyOwner
        nonReentrant
    {
        _safeTransfer(token, to, amount);
        emit TokenRescued(token, to, amount);
    }

    function _onlyOwner() private view {
        if (msg.sender != OWNER) revert NotOwner();
    }

    function _nonReentrantBefore() private {
        if (locked) revert Reentered();
        locked = true;
    }

    function _nonReentrantAfter() private {
        locked = false;
    }

    function _validateCycle(SwapStep[] calldata steps) private pure {
        if (steps.length < 2) revert InvalidRoute();
        if (steps[0].tokenIn == address(0)) revert InvalidRoute();

        for (uint256 i = 0; i < steps.length; i++) {
            if (
                steps[i].router == address(0) || steps[i].tokenIn == address(0)
                    || steps[i].tokenOut == address(0) || steps[i].tokenIn == steps[i].tokenOut
            ) {
                revert InvalidRoute();
            }
            if (i + 1 < steps.length && steps[i].tokenOut != steps[i + 1].tokenIn) {
                revert InvalidRoute();
            }
        }

        if (steps[steps.length - 1].tokenOut != steps[0].tokenIn) revert InvalidRoute();
    }

    function _validateV3Cycle(bytes calldata path, address profitToken)
        private
        pure
        returns (uint256 stepCount)
    {
        if (profitToken == address(0) || path.length < 66 || (path.length - 20) % 23 != 0) {
            revert InvalidRoute();
        }
        if (_pathAddress(path, 0) != profitToken) revert InvalidRoute();
        if (_pathAddress(path, path.length - 20) != profitToken) revert InvalidRoute();
        stepCount = (path.length - 20) / 23;
    }

    function _validateMixedCycle(MixedSwapStep[] calldata steps) private pure {
        if (steps.length < 2 || steps[0].tokenIn == address(0)) revert InvalidRoute();
        for (uint256 i = 0; i < steps.length; i++) {
            MixedSwapStep calldata step = steps[i];
            if (
                step.protocol > 1 || step.router == address(0) || step.tokenIn == address(0)
                    || step.tokenOut == address(0) || step.tokenIn == step.tokenOut
                    || (step.protocol == 1 && step.fee == 0)
            ) {
                revert InvalidRoute();
            }
            if (i + 1 < steps.length && step.tokenOut != steps[i + 1].tokenIn) {
                revert InvalidRoute();
            }
        }
        if (steps[steps.length - 1].tokenOut != steps[0].tokenIn) revert InvalidRoute();
    }

    function _validateDirectCycle(DirectSwapStep[] calldata steps) private pure {
        if (steps.length < 2 || steps[0].tokenIn == address(0)) revert InvalidRoute();
        for (uint256 i = 0; i < steps.length; i++) {
            DirectSwapStep calldata step = steps[i];
            if (
                step.protocol > 1 || step.pool == address(0) || step.tokenIn == address(0)
                    || step.tokenOut == address(0) || step.tokenIn == step.tokenOut
                    || (step.protocol == 0 && step.feeBps >= 10_000)
            ) {
                revert InvalidRoute();
            }
            if (i + 1 < steps.length && step.tokenOut != steps[i + 1].tokenIn) {
                revert InvalidRoute();
            }
        }
        if (steps[steps.length - 1].tokenOut != steps[0].tokenIn) revert InvalidRoute();
    }

    function _swapV2Direct(DirectSwapStep calldata step, uint256 amountIn)
        private
        returns (uint256 amountOut)
    {
        IUniswapV2Pair pair = IUniswapV2Pair(step.pool);
        address token0 = pair.token0();
        address token1 = pair.token1();
        bool zeroForOne;
        if (step.tokenIn == token0 && step.tokenOut == token1) {
            zeroForOne = true;
        } else if (step.tokenIn == token1 && step.tokenOut == token0) {
            zeroForOne = false;
        } else {
            revert InvalidRoute();
        }

        (uint112 reserve0, uint112 reserve1,) = pair.getReserves();
        uint256 reserveIn = zeroForOne ? uint256(reserve0) : uint256(reserve1);
        uint256 reserveOut = zeroForOne ? uint256(reserve1) : uint256(reserve0);
        uint256 amountInWithFee = amountIn * (10_000 - step.feeBps);
        amountOut = amountInWithFee * reserveOut / (reserveIn * 10_000 + amountInWithFee);
        if (amountOut < step.amountOutMin) {
            revert SlippageExceeded(amountOut, step.amountOutMin);
        }

        _safeTransfer(step.tokenIn, step.pool, amountIn);
        pair.swap(zeroForOne ? 0 : amountOut, zeroForOne ? amountOut : 0, address(this), "");
    }

    function _swapV3Direct(DirectSwapStep calldata step, uint256 amountIn)
        private
        returns (uint256 amountOut)
    {
        if (amountIn > uint256(type(int256).max)) revert InvalidAmount();
        IUniswapV3Pool pool = IUniswapV3Pool(step.pool);
        address token0 = pool.token0();
        address token1 = pool.token1();
        bool zeroForOne;
        if (step.tokenIn == token0 && step.tokenOut == token1) {
            zeroForOne = true;
        } else if (step.tokenIn == token1 && step.tokenOut == token0) {
            zeroForOne = false;
        } else {
            revert InvalidRoute();
        }

        callbackPool = step.pool;
        callbackToken = step.tokenIn;
        (int256 amount0, int256 amount1) = pool.swap(
            address(this),
            zeroForOne,
            int256(amountIn),
            zeroForOne
                ? uint160(4_295_128_740)
                : uint160(1_461_446_703_485_210_103_287_273_052_203_988_822_378_723_970_341),
            ""
        );
        callbackPool = address(0);
        callbackToken = address(0);

        int256 outputDelta = zeroForOne ? amount1 : amount0;
        if (outputDelta >= 0) revert InvalidRoute();
        amountOut = uint256(-outputDelta);
        if (amountOut < step.amountOutMin) {
            revert SlippageExceeded(amountOut, step.amountOutMin);
        }
    }

    function _pathAddress(bytes calldata path, uint256 offset)
        private
        pure
        returns (address token)
    {
        assembly {
            token := shr(96, calldataload(add(path.offset, offset)))
        }
    }

    function _approveIfNeeded(address token, address spender, uint256 amount) private {
        if (IERC20(token).allowance(address(this), spender) >= amount) return;
        _safeApprove(token, spender, 0);
        _safeApprove(token, spender, type(uint256).max);
    }

    function _safeTransfer(address token, address to, uint256 amount) private {
        (bool ok, bytes memory data) = token.call(abi.encodeCall(IERC20.transfer, (to, amount)));
        if (!ok || (data.length != 0 && !abi.decode(data, (bool)))) revert TransferFailed();
    }

    function _safeTransferFrom(address token, address from, address to, uint256 amount) private {
        (bool ok, bytes memory data) =
            token.call(abi.encodeCall(IERC20.transferFrom, (from, to, amount)));
        if (!ok || (data.length != 0 && !abi.decode(data, (bool)))) revert TransferFailed();
    }

    function _safeApprove(address token, address spender, uint256 amount) private {
        (bool ok, bytes memory data) = token.call(abi.encodeCall(IERC20.approve, (spender, amount)));
        if (!ok || (data.length != 0 && !abi.decode(data, (bool)))) revert ApprovalFailed();
    }
}
