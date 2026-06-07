export const BPS = 10_000n;

export function getAmountOut(
  amountIn: bigint,
  reserveIn: bigint,
  reserveOut: bigint,
  feeBps: number,
): bigint {
  if (amountIn <= 0n || reserveIn <= 0n || reserveOut <= 0n) return 0n;
  const feeMultiplier = BPS - BigInt(feeBps);
  const amountInWithFee = amountIn * feeMultiplier;
  const numerator = amountInWithFee * reserveOut;
  const denominator = reserveIn * BPS + amountInWithFee;
  return numerator / denominator;
}

export function applySlippage(amount: bigint, slippageBps: number): bigint {
  return (amount * (BPS - BigInt(slippageBps))) / BPS;
}

export function profitBps(profit: bigint, amountIn: bigint): bigint {
  if (amountIn === 0n) return 0n;
  return (profit * BPS) / amountIn;
}

export function maxBigint(values: bigint[]): bigint {
  return values.reduce((best, value) => (value > best ? value : best), 0n);
}
