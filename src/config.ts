import { existsSync, readFileSync } from "node:fs";
import { resolve } from "node:path";
import { getAddress } from "ethers";
import type { ArbitrageConfig, RouterConfig, TokenConfig } from "./types.js";

export function loadConfig(path: string): ArbitrageConfig {
  const configPath = resolve(path);
  if (!existsSync(configPath)) {
    throw new Error(`Config file not found: ${configPath}`);
  }

  const config = JSON.parse(readFileSync(configPath, "utf8")) as ArbitrageConfig;
  validateConfig(config);

  config.tokens = config.tokens.map((token) => ({
    ...token,
    address: normalizeAddress(token.address),
  }));
  config.routers = config.routers.map((router) => ({
    ...router,
    address: normalizeAddress(router.address),
    factory: router.factory ? normalizeAddress(router.factory) : undefined,
    protocol: router.protocol ?? "v2",
  }));
  config.v3Venues = config.v3Venues?.map((venue) => ({
    ...venue,
    factory: normalizeAddress(venue.factory),
    quoter: normalizeAddress(venue.quoter),
    router: normalizeAddress(venue.router),
  }));
  if (config.multicallAddress) {
    config.multicallAddress = normalizeAddress(config.multicallAddress);
  }
  config.pairs = config.pairs.map((pair) => ({
    ...pair,
    pair: normalizeAddress(pair.pair),
  }));

  return config;
}

function normalizeAddress(address: string): `0x${string}` {
  // Strip any whitespace, ensure 0x prefix, lowercase hex digits
  const clean = address.trim();
  if (!clean.startsWith("0x") || clean.length !== 42) {
    throw new Error(`Invalid address format: ${clean}`);
  }
  // Verify all characters after 0x are valid hex
  const hex = clean.slice(2);
  if (!/^[0-9a-fA-F]{40}$/.test(hex)) {
    throw new Error(`Invalid hex in address: ${clean}`);
  }
  // Use ethers to compute the EIP-55 checksum from lowercase
  return getAddress("0x" + hex.toLowerCase()) as `0x${string}`;
}

export function getRpcUrl(config: ArbitrageConfig): string {
  if (config.rpcUrlEnv && process.env[config.rpcUrlEnv]) {
    return process.env[config.rpcUrlEnv]!;
  }
  if (config.rpcUrl) return config.rpcUrl;
  throw new Error(`Missing RPC URL. Set rpcUrl or ${config.rpcUrlEnv ?? "rpcUrlEnv"}.`);
}

export function getWsUrl(config: ArbitrageConfig): string | undefined {
  if (config.rpcWsUrlEnv && process.env[config.rpcWsUrlEnv]) {
    return process.env[config.rpcWsUrlEnv]!;
  }
  return config.rpcWsUrl;
}

export function hasWebSocket(config: ArbitrageConfig): boolean {
  return getWsUrl(config) !== undefined;
}

export function findToken(config: ArbitrageConfig, symbolOrAddress: string): TokenConfig {
  const normalized = symbolOrAddress.toLowerCase();
  const token = config.tokens.find(
    (item) =>
      item.symbol.toLowerCase() === normalized || item.address.toLowerCase() === normalized,
  );
  if (!token) throw new Error(`Unknown token: ${symbolOrAddress}`);
  return token;
}

export function findRouter(config: ArbitrageConfig, name: string): RouterConfig {
  const router = config.routers.find((item) => item.name === name);
  if (!router) throw new Error(`Unknown router: ${name}`);
  return router;
}

function validateConfig(config: ArbitrageConfig): void {
  const requiredStrings = [
    ["network", config.network],
    ["baseToken", config.baseToken],
    ["wrappedNativeSymbol", config.wrappedNativeSymbol],
    ["gasLimit", config.gasLimit],
  ];
  for (const [key, value] of requiredStrings) {
    if (!value) throw new Error(`Missing config field: ${key}`);
  }
  if (!Number.isSafeInteger(config.chainId) || config.chainId <= 0) {
    throw new Error("Config chainId must be a positive integer.");
  }

  if (!Array.isArray(config.tokens) || config.tokens.length < 2) {
    throw new Error("Config must include at least two tokens.");
  }
  if (!Array.isArray(config.routers) || config.routers.length < 1) {
    throw new Error("Config must include at least one V2 router.");
  }
  for (const venue of config.v3Venues ?? []) {
    if (!Array.isArray(venue.feeTiers) || venue.feeTiers.length === 0) {
      throw new Error(`V3 venue ${venue.name} must include feeTiers.`);
    }
  }
  if (!Array.isArray(config.pairs)) {
    throw new Error("Config pairs must be an array. Use [] with autoDiscoverPairs.");
  }
  if (!config.autoDiscoverPairs && config.pairs.length < 1) {
    throw new Error("Config must include at least one pair.");
  }
  if (!Array.isArray(config.tradeSizes) || config.tradeSizes.length === 0) {
    throw new Error("Config must include tradeSizes.");
  }
  for (const tradeSize of config.tradeSizes) {
    if (!Number.isFinite(Number(tradeSize)) || Number(tradeSize) <= 0) {
      throw new Error(`Invalid trade size: ${tradeSize}`);
    }
  }
  if (
    config.minDistinctRouters !== undefined
    && (config.minDistinctRouters < 1 || config.minDistinctRouters > config.routers.length)
  ) {
    throw new Error("Config minDistinctRouters must be between 1 and the router count.");
  }
  if (
    (config.gasBaseLimit && !config.gasPerHop)
    || (!config.gasBaseLimit && config.gasPerHop)
  ) {
    throw new Error("Config gasBaseLimit and gasPerHop must be provided together.");
  }
  if (
    (config.directGasBaseLimit && !config.directGasPerHop)
    || (!config.directGasBaseLimit && config.directGasPerHop)
  ) {
    throw new Error("Config directGasBaseLimit and directGasPerHop must be provided together.");
  }
  for (const [key, value] of [
    ["v2V3OverheadGas", config.v2V3OverheadGas],
    ["v3V3OverheadGas", config.v3V3OverheadGas],
    ["v3TriangleOverheadGas", config.v3TriangleOverheadGas],
    ["crossV3OverheadGas", config.crossV3OverheadGas],
  ] as const) {
    if (value !== undefined && BigInt(value) <= 0n) {
      throw new Error(`Config ${key} must be positive.`);
    }
  }
  if (
    config.maxV3Hops !== undefined
    && (!Number.isInteger(config.maxV3Hops) || config.maxV3Hops < 2 || config.maxV3Hops > 3)
  ) {
    throw new Error("Config maxV3Hops must be 2 or 3.");
  }
  if (
    config.maxV3PoolsPerPair !== undefined
    && (!Number.isInteger(config.maxV3PoolsPerPair) || config.maxV3PoolsPerPair < 1)
  ) {
    throw new Error("Config maxV3PoolsPerPair must be a positive integer.");
  }
  if (config.quoteBatchSize !== undefined && config.quoteBatchSize < 1) {
    throw new Error("Config quoteBatchSize must be positive.");
  }
  if (config.quoteBatchDelayMs !== undefined && config.quoteBatchDelayMs < 0) {
    throw new Error("Config quoteBatchDelayMs cannot be negative.");
  }
}
