/**
 * CoW Swap 50美元真实模拟器
 *
 * 用真实链上数据模拟 $50 资金的套利操作
 * 每 15 秒扫描一次，记录所有模拟交易和利润
 */
import "dotenv/config";
import { JsonRpcProvider, Contract, formatUnits, parseUnits } from "ethers";

// ============ Config ============

const INITIAL_CAPITAL = 50; // $50 USDC
const GAS_COST_ETH = 0.0000004; // Arbitrum gas ~$0.001
const ETH_PRICE_USD = 2500;

interface SimTrade {
  time: string;
  pair: string;
  direction: string;
  entryPrice: number;
  exitPrice: number;
  sizeUsd: number;
  profitUsd: number;
  profitBps: number;
  cumulativePnl: number;
}

// ============ ABI ============

const ROUTER_ABI = [
  "function getAmountsOut(uint256 amountIn, address[] calldata path) view returns (uint256[] memory amounts)",
];

// ============ CoW Swap Quote ============

async function getCowQuote(
  apiUrl: string,
  sellToken: string,
  buyToken: string,
  amount: string,
): Promise<number> {
  try {
    const resp = await fetch(`${apiUrl}/quote`, {
      method: "POST",
      signal: AbortSignal.timeout(8000),
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        sellToken, buyToken,
        sellAmountBeforeFee: amount,
        kind: "sell",
        from: "0x0000000000000000000000000000000000000001",
        receiver: "0x0000000000000000000000000000000000000001",
        validTo: Math.floor(Date.now() / 1000) + 300,
        partiallyFillable: false,
        sellTokenBalance: "erc20",
        buyTokenBalance: "erc20",
        signingScheme: "eip712",
      }),
    });
    if (!resp.ok) return 0;
    const data = await resp.json() as any;
    return Number(data.quote?.buyAmount || 0);
  } catch {
    return 0;
  }
}

// ============ Main ============

async function main() {
  console.log("=== CoW Swap $50 真实模拟器 ===\n");
  console.log(`初始资金: $${INITIAL_CAPITAL}`);
  console.log(`链: Arbitrum (Gas $0.001)`);
  console.log(`策略: 买低(DEX) → 卖高(CoW Swap)`);
  console.log("");

  const provider = new JsonRpcProvider(
    process.env.ARBITRUM_RPC_URL || "",
    42161,
    { staticNetwork: true }
  );

  const WETH = "0x82aF49447D8a07e3bd95BD0d56f35241523fBab1";
  const USDC = "0xaf88d065e77c8cc223932753b5da413973a83d7f";
  const USDT = "0xfd086bc7cd5c481dcc9c85ebe478a1c0b69fcbb9";
  const COW_API = "https://api.cow.fi/arbitrum_one/api/v1";

  // Use SushiSwap (has WETH/USDT pair on Arbitrum)
  const router = new Contract(
    "0x1b02dA8Cb0d097eB8D57A175b88c7D8b47997506",
    ROUTER_ABI,
    provider,
  );

  let capital = INITIAL_CAPITAL;
  const trades: SimTrade[] = [];
  let cycle = 0;

  console.log("扫描 CoW vs DEX 价差...\n");

  while (true) {
    cycle++;
    const time = new Date().toISOString().slice(11, 19);

    // Get current ETH price from DEX (WETH→USDT on SushiSwap)
    const oneEth = parseUnits("1", 18);
    let dexEthPrice = 0;
    try {
      const out = await router.getAmountsOut(oneEth, [WETH, USDT]);
      dexEthPrice = Number(out[1]) / 1e6;
    } catch {}

    // Get CoW Swap price (WETH→USDT)
    let cowEthPrice = 0;
    try {
      const cowOut = await getCowQuote(COW_API, WETH, USDT, oneEth.toString());
      cowEthPrice = cowOut / 1e6;
    } catch {}

    if (dexEthPrice === 0 || cowEthPrice === 0) {
      if (cycle % 4 === 0) {
        console.log(`[${time}] Cycle ${cycle}: 获取价格失败 (DEX=${dexEthPrice}, CoW=${cowEthPrice})`);
      }
      await new Promise(r => setTimeout(r, 15000));
      continue;
    }

    // Calculate spread
    const spreadBps = Math.abs(cowEthPrice - dexEthPrice) / Math.min(cowEthPrice, dexEthPrice) * 10000;
    const direction = cowEthPrice > dexEthPrice ? "BUY_DEX→SELL_COW" : "BUY_COW→SELL_DEX";
    const buyPrice = Math.min(cowEthPrice, dexEthPrice);
    const sellPrice = Math.max(cowEthPrice, dexEthPrice);

    // Simulate trade with current capital
    const ethAmount = capital / buyPrice;
    const sellProceeds = ethAmount * sellPrice;
    const gasCost = GAS_COST_ETH * ETH_PRICE_USD;
    const profit = sellProceeds - capital - gasCost;
    const profitBps = (profit / capital) * 10000;

    const trade: SimTrade = {
      time,
      pair: "WETH/USDC",
      direction,
      entryPrice: buyPrice,
      exitPrice: sellPrice,
      sizeUsd: capital,
      profitUsd: profit,
      profitBps,
      cumulativePnl: capital - INITIAL_CAPITAL,
    };

    // Only log if spread > 10 bps (worth trading)
    if (spreadBps > 10) {
      trades.push(trade);
      capital += profit; // Compound

      console.log(`[${time}] 💰 Cycle ${cycle}: ${direction}`);
      console.log(`  DEX: $${dexEthPrice.toFixed(4)} | CoW: $${cowEthPrice.toFixed(4)} | Spread: ${spreadBps.toFixed(1)} bps`);
      console.log(`  Buy ${ethAmount.toFixed(6)} ETH @ $${buyPrice.toFixed(2)} → Sell @ $${sellPrice.toFixed(2)}`);
      console.log(`  Profit: $${profit.toFixed(4)} | Capital: $${capital.toFixed(2)}`);
      console.log("");
    } else if (cycle % 4 === 0) {
      console.log(`[${time}] Cycle ${cycle}: spread=${spreadBps.toFixed(1)} bps, DEX=$${dexEthPrice.toFixed(2)}, CoW=$${cowEthPrice.toFixed(2)}`);
    }

    // Print summary every 20 cycles
    if (cycle % 20 === 0 && trades.length > 0) {
      const totalPnl = capital - INITIAL_CAPITAL;
      const winRate = trades.filter(t => t.profitUsd > 0).length / trades.length * 100;
      const avgProfit = trades.reduce((s, t) => s + t.profitUsd, 0) / trades.length;
      const bestTrade = trades.reduce((a, b) => a.profitUsd > b.profitUsd ? a : b);

      console.log("=== 模拟报告 ===");
      console.log(`交易次数: ${trades.length}`);
      console.log(`胜率: ${winRate.toFixed(1)}%`);
      console.log(`平均利润: $${avgProfit.toFixed(4)}`);
      console.log(`最佳交易: $${bestTrade.profitUsd.toFixed(4)} (${bestTrade.pair} ${bestTrade.direction})`);
      console.log(`总盈亏: $${totalPnl.toFixed(2)}`);
      console.log(`当前资金: $${capital.toFixed(2)}`);
      console.log("");
    }

    await new Promise(r => setTimeout(r, 15000));
  }
}

main().catch(console.error);
