/**
 * Global RPC rate limiter to prevent 429 errors.
 * Ensures we never exceed the RPC provider's rate limit.
 */

const DEFAULT_RATE_LIMIT = 5; // requests per second
const DEFAULT_BURST = 2;      // max concurrent requests

export class RpcRateLimiter {
  private queue: Array<() => void> = [];
  private active = 0;
  private readonly maxConcurrent: number;
  private readonly minIntervalMs: number;
  private lastRequestTime = 0;

  constructor(
    maxRequestsPerSecond = DEFAULT_RATE_LIMIT,
    maxConcurrent = DEFAULT_BURST,
  ) {
    this.maxConcurrent = maxConcurrent;
    this.minIntervalMs = Math.ceil(1000 / maxRequestsPerSecond);
  }

  async acquire(): Promise<void> {
    if (this.active < this.maxConcurrent) {
      const now = Date.now();
      const elapsed = now - this.lastRequestTime;
      if (elapsed >= this.minIntervalMs) {
        this.active++;
        this.lastRequestTime = Date.now();
        return;
      }
    }

    return new Promise<void>((resolve) => {
      this.queue.push(() => {
        this.active++;
        this.lastRequestTime = Date.now();
        resolve();
      });
      this._processQueue();
    });
  }

  release(): void {
    this.active--;
    this._processQueue();
  }

  private _processQueue(): void {
    if (this.queue.length === 0 || this.active >= this.maxConcurrent) return;

    const now = Date.now();
    const elapsed = now - this.lastRequestTime;
    if (elapsed < this.minIntervalMs) {
      setTimeout(() => this._processQueue(), this.minIntervalMs - elapsed);
      return;
    }

    const next = this.queue.shift();
    if (next) next();
  }
}

// Singleton rate limiter per RPC endpoint
const limiters = new Map<string, RpcRateLimiter>();

export function getRateLimiter(rpcUrl: string): RpcRateLimiter {
  let limiter = limiters.get(rpcUrl);
  if (!limiter) {
    // Extract base URL for grouping
    const baseUrl = new URL(rpcUrl).origin;
    limiter = limiters.get(baseUrl) ?? new RpcRateLimiter(5, 2);
    limiters.set(baseUrl, limiter);
    limiters.set(rpcUrl, limiter);
  }
  return limiter;
}

/**
 * Execute an async function with rate limiting and retry for 429 errors.
 */
export async function withRateLimit<T>(
  rpcUrl: string,
  fn: () => Promise<T>,
  maxRetries = 5,
): Promise<T> {
  const limiter = getRateLimiter(rpcUrl);

  for (let attempt = 0; attempt <= maxRetries; attempt++) {
    await limiter.acquire();
    try {
      return await fn();
    } catch (error) {
      const isRateLimit = error instanceof Error && (
        error.message.includes("429") ||
        error.message.includes("rate limit") ||
        error.message.includes("compute units") ||
        error.message.includes("cu limit") ||
        error.message.includes("Too Many Requests")
      );

      if (isRateLimit && attempt < maxRetries) {
        const delay = Math.min(2000 * Math.pow(2, attempt), 30000);
        await new Promise(r => setTimeout(r, delay));
        continue;
      }
      throw error;
    } finally {
      limiter.release();
    }
  }
  throw new Error("Max retries exceeded");
}
