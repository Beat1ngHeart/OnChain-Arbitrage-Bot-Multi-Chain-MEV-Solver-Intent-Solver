// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {
    ArbExecutor,
    IERC20,
    ISwapRouter02,
    IUniswapV2Pair,
    IUniswapV2Router02
} from "../contracts/ArbExecutor.sol";

contract MockERC20 is IERC20 {
    mapping(address account => uint256 balance) public override balanceOf;
    mapping(address owner => mapping(address spender => uint256 amount)) public override allowance;

    function mint(address to, uint256 amount) external {
        balanceOf[to] += amount;
    }

    function approve(address spender, uint256 amount) external override returns (bool) {
        allowance[msg.sender][spender] = amount;
        return true;
    }

    function transfer(address to, uint256 amount) external override returns (bool) {
        _transfer(msg.sender, to, amount);
        return true;
    }

    function transferFrom(address from, address to, uint256 amount)
        external
        override
        returns (bool)
    {
        uint256 allowed = allowance[from][msg.sender];
        require(allowed >= amount, "allowance");
        if (allowed != type(uint256).max) allowance[from][msg.sender] = allowed - amount;
        _transfer(from, to, amount);
        return true;
    }

    function _transfer(address from, address to, uint256 amount) private {
        require(balanceOf[from] >= amount, "balance");
        balanceOf[from] -= amount;
        balanceOf[to] += amount;
    }
}

    contract MockV3Router is ISwapRouter02 {
        MockERC20 public immutable TOKEN;
        uint256 public amountOut;

        constructor(MockERC20 token_) {
            TOKEN = token_;
        }

        function setAmountOut(uint256 value) external {
            amountOut = value;
        }

        function exactInput(ExactInputParams calldata params)
            external
            payable
            override
            returns (uint256)
        {
            require(amountOut >= params.amountOutMinimum, "minimum");
            require(TOKEN.transferFrom(msg.sender, address(this), params.amountIn), "pull");
            require(TOKEN.transfer(params.recipient, amountOut), "send");
            return amountOut;
        }
    }

    contract MockMixedV3Router is ISwapRouter02 {
        MockERC20 public immutable INPUT;
        MockERC20 public immutable OUTPUT;
        uint256 public amountOut;

        constructor(MockERC20 input_, MockERC20 output_) {
            INPUT = input_;
            OUTPUT = output_;
        }

        function setAmountOut(uint256 value) external {
            amountOut = value;
        }

        function exactInput(ExactInputParams calldata params)
            external
            payable
            override
            returns (uint256)
        {
            require(amountOut >= params.amountOutMinimum, "minimum");
            require(INPUT.transferFrom(msg.sender, address(this), params.amountIn), "pull");
            require(OUTPUT.transfer(params.recipient, amountOut), "send");
            return amountOut;
        }
    }

    contract MockV2Router is IUniswapV2Router02 {
        MockERC20 public immutable INPUT;
        MockERC20 public immutable OUTPUT;
        uint256 public amountOut;

        constructor(MockERC20 input_, MockERC20 output_) {
            INPUT = input_;
            OUTPUT = output_;
        }

        function setAmountOut(uint256 value) external {
            amountOut = value;
        }

        function swapExactTokensForTokens(
            uint256 amountIn,
            uint256 amountOutMin,
            address[] calldata,
            address to,
            uint256
        ) external override returns (uint256[] memory amounts) {
            require(amountOut >= amountOutMin, "minimum");
            require(INPUT.transferFrom(msg.sender, address(this), amountIn), "pull");
            require(OUTPUT.transfer(to, amountOut), "send");
            amounts = new uint256[](2);
            amounts[0] = amountIn;
            amounts[1] = amountOut;
        }
    }

    contract MockV2Pair is IUniswapV2Pair {
        address public immutable override token0;
        address public immutable override token1;
        uint112 private immutable reserve0;
        uint112 private immutable reserve1;

        constructor(address token0_, address token1_, uint112 reserve0_, uint112 reserve1_) {
            token0 = token0_;
            token1 = token1_;
            reserve0 = reserve0_;
            reserve1 = reserve1_;
        }

        function getReserves() external view override returns (uint112, uint112, uint32) {
            return (reserve0, reserve1, uint32(block.timestamp));
        }

        function swap(uint256 amount0Out, uint256 amount1Out, address to, bytes calldata)
            external
            override
        {
            if (amount0Out > 0) require(IERC20(token0).transfer(to, amount0Out), "token0");
            if (amount1Out > 0) require(IERC20(token1).transfer(to, amount1Out), "token1");
        }
    }

        contract ArbExecutorTest {
            ArbExecutor private executor;
            MockERC20 private profitToken;
            MockERC20 private intermediateToken;
            MockV3Router private router;

            function setUp() public {
                profitToken = new MockERC20();
                intermediateToken = new MockERC20();
                router = new MockV3Router(profitToken);
                executor = new ArbExecutor();

                executor.setRouter(address(router), true);
                profitToken.mint(address(this), 1_000 ether);
                profitToken.mint(address(router), 1_000 ether);
                profitToken.approve(address(executor), type(uint256).max);
            }

            function testExecuteV3CycleReturnsProfit() public {
                router.setAmountOut(110 ether);
                bytes memory path = _cyclePath();

                uint256 profit = executor.executeV3Cycle(
                    address(router), address(profitToken), path, 100 ether, 109 ether, 5 ether
                );

                require(profit == 10 ether, "profit");
                require(profitToken.balanceOf(address(this)) == 1_010 ether, "owner balance");
                require(profitToken.balanceOf(address(executor)) == 0, "executor balance");
            }

            function testExecuteV3CycleRevertsBelowMinimumProfit() public {
                router.setAmountOut(103 ether);

                (bool ok,) = address(executor)
                    .call(
                        abi.encodeCall(
                            executor.executeV3Cycle,
                            (
                                address(router),
                                address(profitToken),
                                _cyclePath(),
                                100 ether,
                                100 ether,
                                5 ether
                            )
                        )
                    );

                require(!ok, "expected revert");
                require(
                    profitToken.balanceOf(address(this)) == 1_000 ether, "owner balance changed"
                );
            }

            function testExecuteV3CycleRejectsOpenPath() public {
                bytes memory openPath =
                    abi.encodePacked(address(profitToken), uint24(500), address(intermediateToken));

                (bool ok,) = address(executor)
                    .call(
                        abi.encodeCall(
                            executor.executeV3Cycle,
                            (
                                address(router),
                                address(profitToken),
                                openPath,
                                100 ether,
                                100 ether,
                                1 ether
                            )
                        )
                    );

                require(!ok, "expected revert");
            }

            function testExecuteMixedCycleReturnsProfit() public {
                MockMixedV3Router mixedV3Router = new MockMixedV3Router(
                    profitToken, intermediateToken
                );
                MockV2Router v2Router = new MockV2Router(intermediateToken, profitToken);
                mixedV3Router.setAmountOut(105 ether);
                v2Router.setAmountOut(110 ether);
                intermediateToken.mint(address(mixedV3Router), 1_000 ether);
                profitToken.mint(address(v2Router), 1_000 ether);
                executor.setRouter(address(mixedV3Router), true);
                executor.setRouter(address(v2Router), true);

                ArbExecutor.MixedSwapStep[] memory steps = new ArbExecutor.MixedSwapStep[](2);
                steps[0] = ArbExecutor.MixedSwapStep({
                    protocol: 1,
                    router: address(mixedV3Router),
                    tokenIn: address(profitToken),
                    tokenOut: address(intermediateToken),
                    fee: 500,
                    amountOutMin: 104 ether
                });
                steps[1] = ArbExecutor.MixedSwapStep({
                    protocol: 0,
                    router: address(v2Router),
                    tokenIn: address(intermediateToken),
                    tokenOut: address(profitToken),
                    fee: 0,
                    amountOutMin: 109 ether
                });

                uint256 profit =
                    executor.executeMixedCycle(steps, 100 ether, 5 ether, block.timestamp + 60);

                require(profit == 10 ether, "profit");
                require(profitToken.balanceOf(address(this)) == 1_010 ether, "owner balance");
                require(profitToken.balanceOf(address(executor)) == 0, "executor balance");
            }

            function testOwnerCanPrepareAndRevokeTokenRouterApproval() public {
                executor.setTokenRouterApproval(address(profitToken), address(router), true);
                require(
                    profitToken.allowance(address(executor), address(router)) == type(uint256).max,
                    "approval missing"
                );
                executor.setTokenRouterApproval(address(profitToken), address(router), false);
                require(
                    profitToken.allowance(address(executor), address(router)) == 0,
                    "approval remains"
                );
            }

            function testExecuteDirectV2CycleReturnsProfit() public {
                MockV2Pair firstPair = new MockV2Pair(
                    address(profitToken), address(intermediateToken), 1_000 ether, 1_200 ether
                );
                MockV2Pair secondPair = new MockV2Pair(
                    address(intermediateToken), address(profitToken), 1_000 ether, 1_300 ether
                );
                intermediateToken.mint(address(firstPair), 1_200 ether);
                profitToken.mint(address(secondPair), 1_300 ether);
                executor.setPool(address(firstPair), true);
                executor.setPool(address(secondPair), true);

                ArbExecutor.DirectSwapStep[] memory steps = new ArbExecutor.DirectSwapStep[](2);
                steps[0] = ArbExecutor.DirectSwapStep({
                    protocol: 0,
                    pool: address(firstPair),
                    tokenIn: address(profitToken),
                    tokenOut: address(intermediateToken),
                    feeBps: 30,
                    amountOutMin: 1
                });
                steps[1] = ArbExecutor.DirectSwapStep({
                    protocol: 0,
                    pool: address(secondPair),
                    tokenIn: address(intermediateToken),
                    tokenOut: address(profitToken),
                    feeBps: 30,
                    amountOutMin: 100 ether
                });

                uint256 balanceBefore = profitToken.balanceOf(address(this));
                uint256 profit =
                    executor.executeDirectCycle(steps, 100 ether, 1 ether, block.timestamp + 60);

                require(profit > 1 ether, "profit");
                require(
                    profitToken.balanceOf(address(this)) == balanceBefore + profit, "owner balance"
                );
                require(profitToken.balanceOf(address(executor)) == 0, "executor balance");
            }

            function testDirectCycleRejectsUnapprovedPool() public {
                ArbExecutor.DirectSwapStep[] memory steps = new ArbExecutor.DirectSwapStep[](2);
                steps[0] = ArbExecutor.DirectSwapStep({
                    protocol: 0,
                    pool: address(1),
                    tokenIn: address(profitToken),
                    tokenOut: address(intermediateToken),
                    feeBps: 30,
                    amountOutMin: 1
                });
                steps[1] = ArbExecutor.DirectSwapStep({
                    protocol: 0,
                    pool: address(2),
                    tokenIn: address(intermediateToken),
                    tokenOut: address(profitToken),
                    feeBps: 30,
                    amountOutMin: 1
                });

                (bool ok,) = address(executor)
                    .call(
                        abi.encodeCall(
                            executor.executeDirectCycle,
                            (steps, 100 ether, 1 ether, block.timestamp + 60)
                        )
                    );
                require(!ok, "expected revert");
            }

            function testExecuteMixedCycleRejectsUnknownProtocol() public {
                ArbExecutor.MixedSwapStep[] memory steps = new ArbExecutor.MixedSwapStep[](2);
                steps[0] = ArbExecutor.MixedSwapStep({
                    protocol: 2,
                    router: address(router),
                    tokenIn: address(profitToken),
                    tokenOut: address(intermediateToken),
                    fee: 500,
                    amountOutMin: 1
                });
                steps[1] = ArbExecutor.MixedSwapStep({
                    protocol: 0,
                    router: address(router),
                    tokenIn: address(intermediateToken),
                    tokenOut: address(profitToken),
                    fee: 0,
                    amountOutMin: 1
                });

                (bool ok,) = address(executor)
                    .call(
                        abi.encodeCall(
                            executor.executeMixedCycle,
                            (steps, 100 ether, 1 ether, block.timestamp + 60)
                        )
                    );
                require(!ok, "expected revert");
            }

            function _cyclePath() private view returns (bytes memory) {
                return abi.encodePacked(
                    address(profitToken),
                    uint24(500),
                    address(intermediateToken),
                    uint24(100),
                    address(profitToken)
                );
            }
        }
