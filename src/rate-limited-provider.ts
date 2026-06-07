/**
 * Rate-limited JsonRpcProvider wrapper.
 * Disables ethers.js built-in retry and applies our own rate limiting + retry.
 */
import { JsonRpcProvider, FetchRequest } from "ethers";
import { getRateLimiter } from "./rate-limit.js";

export class RateLimitedProvider extends JsonRpcProvider {
  private limiter = getRateLimiter(this._getConnection().url);

  constructor(url: string, network?: any, options?: any) {
    // Create a FetchRequest with no automatic retries
    const fetchReq = new FetchRequest(url);
    fetchReq.retryFunc = async (req, response, attempt) => {
      // Never let ethers retry - we handle retries ourselves
      return false;
    };
    super(fetchReq, network, options);
  }

  async _send(request: any): Promise<any> {
    await this.limiter.acquire();
    try {
      return await super._send(request);
    } catch (error) {
      const isRateLimit = error instanceof Error && (
        error.message.includes("429") ||
        error.message.includes("rate limit") ||
        error.message.includes("compute units") ||
        error.message.includes("cu limit") ||
        error.message.includes("Too Many Requests") ||
        error.message.includes("exceeded")
      );

      if (isRateLimit) {
        // Long exponential backoff: 5s, 15s, 30s
        for (let retry = 0; retry < 3; retry++) {
          const delay = 5000 * Math.pow(3, retry);
          console.log(`[rate-limit] 429 hit, waiting ${delay/1000}s before retry ${retry+1}/3...`);
          await new Promise(r => setTimeout(r, delay));
          await this.limiter.acquire();
          try {
            return await super._send(request);
          } catch (retryError) {
            if (retry === 2) throw retryError;
          } finally {
            this.limiter.release();
          }
        }
      }
      throw error;
    } finally {
      this.limiter.release();
    }
  }
}
