# On-chain Arbitrage MVP

This project is a personal, safety-first starting point for same-chain DEX arbitrage.
It scans Uniswap V2-style and V3 pools, estimates two- and three-hop cycle profit after gas,
and prepares calldata for an owner-only Solidity executor.

## What is included

- `contracts/ArbExecutor.sol`: owner-only atomic executor for V2, Router02 V3, and mixed cycles.
- `src/scan.ts`: read-only scanner with Multicall, V3 spot prefiltering, and opportunity logs.
- `test/ForkOpportunity.t.sol`: captured-block fork replay with measured gas validation.
- `configs/`: Ethereum, Polygon, Base, and Arbitrum sample networks.
- `.env.example`: RPC/private-key placeholders.

The scanner does not submit transactions. Treat generated calldata as a candidate that still
needs fork simulation and private transaction handling before real use.

## Install

```bash
npm install
```

## Configure

```bash
cp .env.example .env
```

Fill:

```bash
ETHEREUM_RPC_URL=https://...
POLYGON_RPC_URL=https://...
BASE_RPC_URL=https://...
ARBITRUM_RPC_URL=https://...
PRIVATE_KEY=...
EXECUTOR_ADDRESS=...
```

For first scans, `PRIVATE_KEY` and `EXECUTOR_ADDRESS` are optional. The RPC URL for the
network you scan is required.

## Verify

```bash
npm run check
```

## Scan once

```bash
npm run scan -- --config configs/ethereum.sample.json --once
```

Polygon:

```bash
npm run scan -- --config configs/polygon.sample.json --once --top 10
```

Base:

```bash
npm run scan:base -- --once --top 10
```

Arbitrum One uses the official public RPC unless `ARBITRUM_RPC_URL` is set:

```bash
npm run scan:arbitrum -- --once --top 10
```

Show more candidate routes:

```bash
npm run scan -- --config configs/ethereum.sample.json --once --top 10
```

## Watch mode

```bash
npm run scan -- --config configs/ethereum.sample.json
```

Stop on the first scan that passes the net-profit threshold and save every profitable
candidate from that block:

```bash
npm run monitor:polygon
```

For Arbitrum:

```bash
npm run monitor:arbitrum
```

For Base:

```bash
npm run monitor:base
```

Run the slower three-hop V3 triangle search separately:

```bash
npm run scan:arbitrum:triangles -- --once --top 20
```

The records are appended to `logs/polygon-opportunities.jsonl`. Each record includes the
block number, gas price, route amounts, net profit, and executor calldata when the current
executor supports that route. The best executable record is also written to
`logs/polygon-opportunities.latest.json`.

Fork-test a captured executable opportunity at its original block:

```bash
npm run simulate:polygon
```

The fork test deploys a fresh executor, whitelists only the recorded routers, funds only the
recorded input amount with Foundry's test balance helper, pre-warms the recorded token-router
approvals, executes the captured calldata, and requires the token profit threshold to be met.
It does not use a private key or broadcast a transaction.

Calibrate the gas model with the best currently executable gross-positive near miss:

```bash
npm run calibrate:polygon
npm run simulate:polygon:calibration
```

Calibration permits an unprofitable result but still requires the atomic execution itself to
succeed, then prints measured gas, token profit, scaled gas cost, and the remaining shortfall.

When no trade passes the net-profit threshold, the scanner prints the closest candidates below
threshold so you can see whether the gap comes from price spread, gas, or trade size.

The sample config enables `autoDiscoverPairs`, so the scanner asks each V2 router factory for
all configured token combinations. `maxHops` controls the route length; `3` means it can scan
routes such as `USDC -> WETH -> DAI -> USDC`.

`minDistinctRouters` filters route plans by DEX diversity. For example, Polygon uses `2`, so
same-router loops such as `QuickSwap -> QuickSwap -> QuickSwap` are hidden and the scanner focuses
on cross-DEX routes. You can override it temporarily:

```bash
npm run scan:polygon -- --once --top 10 --min-distinct-routers 1
```

On startup, the scanner discovers markets, reads each pair's token ordering once, and precomputes
route plans. In watch mode, subsequent loops only refresh reserves, block data, and gas data.
When `multicallAddress` is set, reserve refreshes are batched through Multicall3 to reduce RPC
round trips.

The scanner supports QuoterV2-compatible V3 pools and evaluates V2-to-V3, same-router V3,
cross-DEX V3, and optional three-hop V3 cycles. It refreshes V3 `slot0` values first and only
sends spot-profitable routes to QuoterV2. V3 gas estimates come from QuoterV2 plus a configurable
execution overhead. Positive-gross routes also print the maximum gas price that would still
satisfy `minProfitBps`.

Use focused trade sizes without editing JSON:

```bash
npm run scan:polygon -- --once --top 20 --trade-sizes 0.25,0.5,0.75,1,1.25,1.5,2
```

## Deploy executor

```bash
forge create \
  --rpc-url "$ETHEREUM_RPC_URL" \
  --private-key "$PRIVATE_KEY" \
  contracts/ArbExecutor.sol:ArbExecutor
```

After deployment, approve routers:

```bash
cast send "$EXECUTOR_ADDRESS" \
  "setRouter(address,bool)" \
  0x7a250d5630B4cF539739dF2C5dAcb4c659F2488D \
  true \
  --rpc-url "$ETHEREUM_RPC_URL" \
  --private-key "$PRIVATE_KEY"

cast send "$EXECUTOR_ADDRESS" \
  "setRouter(address,bool)" \
  0xd9e1cE17f2641f24aE83637ab66a2cca9C378B9F \
  true \
  --rpc-url "$ETHEREUM_RPC_URL" \
  --private-key "$PRIVATE_KEY"
```

Approve the executor to pull the starting token from your wallet before execution. It supports
V2 cycles through `executeCycle`, Router02 V3 cycles through `executeV3Cycle`, and mixed
V2/Router02 V3 cycles through `executeMixedCycle`.

Pre-warm each token-router approval before live monitoring so approval writes are not paid inside
the time-sensitive arbitrage transaction:

```bash
cast send "$EXECUTOR_ADDRESS" \
  "setTokenRouterApproval(address,address,bool)" \
  "$TOKEN_ADDRESS" "$ROUTER_ADDRESS" true \
  --rpc-url "$POLYGON_RPC_URL" \
  --private-key "$PRIVATE_KEY"
```

## Safety checklist

- Start with read-only scanning.
- Run every candidate on a fork before submitting.
- Require scanner net profit to remain above `minProfitBps` after gas and slippage buffers.
- Prefer private transaction submission for mainnet execution.
- Use small size on L2 before attempting mainnet.
- Never leave large idle token balances in the executor contract.

## Next upgrades

- Add private bundle submission.
- Add original SwapRouter support for cross-DEX Sushi V3 execution.
- Add Aave flash-loan funded execution.
- Add failed-trade attribution.
