export type Address = `0x${string}`;

export interface TokenConfig {
  symbol: string;
  address: Address;
  decimals: number;
}

export interface RouterConfig {
  name: string;
  address: Address;
  factory?: Address;
  protocol?: "v2" | "v3";
  v3Fee?: number;
  v3RouterType?: "router02" | "router";
  directSwap?: boolean;
  feeBps: number;
}

export interface V3VenueConfig {
  name: string;
  factory: Address;
  quoter: Address;
  router: Address;
  routerType?: "router02" | "router";
  directSwap?: boolean;
  feeTiers: number[];
}

export interface PairConfig {
  router: string;
  pair: Address;
  token0?: string;
  token1?: string;
}

export interface ArbitrageConfig {
  network: string;
  chainId: number;
  rpcUrl?: string;
  rpcUrlEnv?: string;
  rpcWsUrl?: string;
  rpcWsUrlEnv?: string;
  multicallAddress?: Address;
  executor?: Address;
  executorOwnerAddress?: Address;
  baseToken: string;
  wrappedNativeSymbol: string;
  tradeSizes: string[];
  autoDiscoverPairs?: boolean;
  minDistinctRouters?: number;
  maxHops?: number;
  maxV3Hops?: number;
  maxV3PoolsPerPair?: number;
  minProfitBps: number;
  slippageBps: number;
  gasLimit: string;
  gasBaseLimit?: string;
  gasPerHop?: string;
  v2V3OverheadGas?: string;
  v3V3OverheadGas?: string;
  v3TriangleOverheadGas?: string;
  crossV3OverheadGas?: string;
  directGasBaseLimit?: string;
  directGasPerHop?: string;
  quoteBatchSize?: number;
  quoteBatchDelayMs?: number;
  quoteRefreshMs: number;
  priorityFeeGwei?: string;
  maxFeeMultiplierBps?: number;
  gasPriceCapGwei?: string;
  routers: RouterConfig[];
  v3Venues?: V3VenueConfig[];
  tokens: TokenConfig[];
  pairs: PairConfig[];
}

export interface Market {
  router: RouterConfig;
  pair: PairConfig;
  token0: TokenConfig;
  token1: TokenConfig;
  reserve0: bigint;
  reserve1: bigint;
}

export interface Quote {
  market: Market;
  tokenIn: TokenConfig;
  tokenOut: TokenConfig;
  amountIn: bigint;
  amountOut: bigint;
}

export interface Opportunity {
  route: Quote[];
  amountIn: bigint;
  grossProfit: bigint;
  gasUnits: bigint;
  gasCost: bigint;
  netProfit: bigint;
  minProfit: bigint;
  netProfitBps: bigint;
}
