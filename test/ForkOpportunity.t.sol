// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {ArbExecutor, IERC20} from "../contracts/ArbExecutor.sol";

contract ForkOpportunityTest is Test {
    bool private enabled;
    string private fixture;
    ArbExecutor private executor;
    address private profitToken;
    uint256 private amountIn;
    uint256 private minProfit;
    uint256 private estimatedGasUnits;
    uint256 private estimatedGasCost;
    bytes private executionCalldata;

    function setUp() public {
        enabled = vm.envOr("RUN_FORK_TEST", false);
        if (!enabled) return;

        string memory fixturePath = vm.envString("OPPORTUNITY_FILE");
        fixture = vm.readFile(fixturePath);
        string memory rpcEnv = vm.parseJsonString(fixture, ".rpcUrlEnv");
        uint256 blockNumber = vm.parseJsonUint(fixture, ".blockNumber");
        vm.createSelectFork(vm.envString(rpcEnv), blockNumber);

        executor = new ArbExecutor();
        address[] memory routers = abi.decode(vm.parseJson(fixture, ".routers"), (address[]));
        for (uint256 i = 0; i < routers.length; i++) {
            executor.setRouter(routers[i], true);
        }
        address[] memory pools = abi.decode(vm.parseJson(fixture, ".pools"), (address[]));
        for (uint256 i = 0; i < pools.length; i++) {
            executor.setPool(pools[i], true);
        }
        address[] memory approvalTokens =
            abi.decode(vm.parseJson(fixture, ".approvalTokens"), (address[]));
        address[] memory approvalRouters =
            abi.decode(vm.parseJson(fixture, ".approvalRouters"), (address[]));
        assertEq(approvalTokens.length, approvalRouters.length, "approval fixture mismatch");
        for (uint256 i = 0; i < approvalTokens.length; i++) {
            executor.setTokenRouterApproval(approvalTokens[i], approvalRouters[i], true);
        }

        profitToken = vm.parseJsonAddress(fixture, ".profitToken");
        amountIn = vm.parseUint(vm.parseJsonString(fixture, ".amountIn"));
        minProfit = vm.parseUint(vm.parseJsonString(fixture, ".minProfit"));
        estimatedGasUnits = vm.parseUint(vm.parseJsonString(fixture, ".gasUnits"));
        estimatedGasCost = vm.parseUint(vm.parseJsonString(fixture, ".gasCost"));
        executionCalldata = vm.parseJsonBytes(fixture, ".calldata");

        deal(profitToken, address(this), amountIn);
        IERC20(profitToken).approve(address(executor), type(uint256).max);
    }

    function testCapturedOpportunityOnFork() public {
        if (!enabled) return;
        bool allowUnprofitable = vm.envOr("ALLOW_UNPROFITABLE_FORK", false);

        uint256 balanceBefore = IERC20(profitToken).balanceOf(address(this));
        (bool ok, bytes memory returnData) = address(executor).call(executionCalldata);
        Vm.Gas memory callGas = vm.lastCallGas();
        uint256 refunded = callGas.gasRefunded > 0 ? uint256(uint64(callGas.gasRefunded)) : 0;
        uint256 refundCap = uint256(callGas.gasTotalUsed) / 5;
        if (refunded > refundCap) refunded = refundCap;
        uint256 gasUsed =
            uint256(callGas.gasTotalUsed) - refunded + 21_000 + _calldataGas(executionCalldata);
        if (!ok) {
            assembly {
                revert(add(returnData, 32), mload(returnData))
            }
        }

        uint256 balanceAfter = IERC20(profitToken).balanceOf(address(this));
        uint256 actualProfit = balanceAfter - balanceBefore;
        uint256 scaledGasCost = estimatedGasCost * gasUsed / estimatedGasUnits;
        if (!allowUnprofitable) {
            assertGe(actualProfit, minProfit + scaledGasCost, "fork net profit below threshold");
        }
        emit log_named_uint("fork gas used", gasUsed);
        emit log_named_uint("fork token profit", actualProfit);
        emit log_named_uint("fork scaled gas cost", scaledGasCost);
        if (actualProfit < minProfit + scaledGasCost) {
            emit log_named_uint(
                "fork net-profit shortfall", minProfit + scaledGasCost - actualProfit
            );
        }
    }

    function _calldataGas(bytes memory data) private pure returns (uint256 gasCost) {
        for (uint256 i = 0; i < data.length; i++) {
            gasCost += data[i] == 0 ? 4 : 16;
        }
    }
}
