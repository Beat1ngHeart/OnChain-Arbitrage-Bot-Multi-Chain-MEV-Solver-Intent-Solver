/**
 * Private transaction submission with MEV protection.
 * Routes transactions through private mempools to prevent sandwich attacks.
 *
 * Supported networks:
 * - Ethereum/Arbitrum/Base/Optimism: Flashbots Protect (protect.flashbots.net)
 * - BSC: MEV Blocker (bsc.mevblocker.io)
 * - Other chains: standard submission with max fee cap
 */
import {
  JsonRpcProvider,
  Wallet,
  Transaction,
  parseEther,
  formatEther,
  type TransactionResponse,
  type TransactionReceipt,
} from "ethers";

// ============ Private RPC Endpoints ============

const PRIVATE_RPCS: Record<number, { url: string; name: string }> = {
  1:     { url: "https://protect.flashbots.net", name: "Flashbots Protect" },
  10:    { url: "https://protect.flashbots.net", name: "Flashbots Protect" },
  8453:  { url: "https://protect.flashbots.net", name: "Flashbots Protect" },
  42161: { url: "https://protect.flashbots.net", name: "Flashbots Protect" },
  56:    { url: "https://bsc.mevblocker.io",    name: "MEV Blocker" },
};

// ============ Types ============

export interface SubmitResult {
  hash: string;
  nonce: number;
  submittedAt: number;
  confirmedAt?: number;
  receipt?: TransactionReceipt;
  success: boolean;
  gasUsed?: bigint;
  effectiveGasPrice?: bigint;
  error?: string;
  privateSubmission: boolean;
}

export interface SubmitOptions {
  /** Maximum fee per gas (EIP-1559) */
  maxFeePerGas?: bigint;
  /** Maximum priority fee per gas (EIP-1559) */
  maxPriorityFeePerGas?: bigint;
  /** Gas limit for the transaction */
  gasLimit: bigint;
  /** Timeout in ms to wait for receipt (default: 60000) */
  confirmTimeoutMs?: number;
  /** Whether to use private submission (default: true) */
  usePrivate?: boolean;
}

export interface SimulateResult {
  success: boolean;
  gasUsed?: bigint;
  returnData?: string;
  error?: string;
}

// ============ Nonce Manager ============

export class NonceManager {
  private nonce: number | null = null;
  private provider: JsonRpcProvider;
  private address: string;

  constructor(provider: JsonRpcProvider, address: string) {
    this.provider = provider;
    this.address = address;
  }

  async getNext(): Promise<number> {
    if (this.nonce === null) {
      this.nonce = await this.provider.getTransactionCount(this.address, "pending");
    }
    return this.nonce++;
  }

  async sync(): Promise<void> {
    this.nonce = await this.provider.getTransactionCount(this.address, "pending");
  }

  reset(): void {
    this.nonce = null;
  }
}

// ============ Circuit Breaker ============

export class CircuitBreaker {
  private consecutiveFailures = 0;
  private readonly maxFailures: number;
  private readonly cooldownMs: number;
  private trippedAt: number | null = null;

  constructor(maxFailures = 3, cooldownMs = 300_000) {
    this.maxFailures = maxFailures;
    this.cooldownMs = cooldownMs;
  }

  recordSuccess(): void {
    this.consecutiveFailures = 0;
    this.trippedAt = null;
  }

  recordFailure(): void {
    this.consecutiveFailures++;
    if (this.consecutiveFailures >= this.maxFailures) {
      this.trippedAt = Date.now();
      console.error(`[circuit-breaker] TRIPPED after ${this.consecutiveFailures} consecutive failures. Cooling down for ${this.cooldownMs / 1000}s`);
    }
  }

  isTripped(): boolean {
    if (!this.trippedAt) return false;
    if (Date.now() - this.trippedAt > this.cooldownMs) {
      console.log(`[circuit-breaker] Cooldown expired, resetting`);
      this.trippedAt = null;
      this.consecutiveFailures = 0;
      return false;
    }
    return true;
  }

  get failures(): number {
    return this.consecutiveFailures;
  }
}

// ============ Simulation ============

/**
 * Simulate a transaction before submitting.
 * Returns success status and estimated gas used.
 */
export async function simulateTransaction(
  provider: JsonRpcProvider,
  tx: {
    to: string;
    data: string;
    value?: bigint;
    from?: string;
  },
): Promise<SimulateResult> {
  try {
    const result = await provider.call({
      to: tx.to,
      data: tx.data,
      value: tx.value ?? 0n,
      from: tx.from,
    });

    return {
      success: true,
      returnData: result,
    };
  } catch (error: any) {
    return {
      success: false,
      error: error.message?.slice(0, 200) || "Simulation failed",
    };
  }
}

// ============ Private Submission ============

/**
 * Submit a transaction through a private mempool.
 * Falls back to standard submission if no private RPC is available.
 */
export async function submitPrivate(
  provider: JsonRpcProvider,
  wallet: Wallet,
  tx: Transaction,
  options: SubmitOptions,
): Promise<SubmitResult> {
  const chainId = Number((await provider.getNetwork()).chainId);
  const usePrivate = options.usePrivate !== false;
  const privateRpc = usePrivate ? PRIVATE_RPCS[chainId] : undefined;
  const confirmTimeout = options.confirmTimeoutMs ?? 60_000;

  // Build the transaction
  const nonce = await provider.getTransactionCount(wallet.address, "pending");
  const txRequest = {
    type: 2,
    chainId,
    to: await tx.to,
    data: tx.data,
    value: tx.value ?? 0n,
    nonce,
    gasLimit: options.gasLimit,
    maxFeePerGas: options.maxFeePerGas ?? parseEther("0.000000050"), // 50 gwei fallback
    maxPriorityFeePerGas: options.maxPriorityFeePerGas ?? parseEther("0.000000001"), // 1 gwei
  };

  let txResponse: TransactionResponse;
  let privateSubmission = false;

  if (privateRpc) {
    try {
      // Create a provider pointing to the private RPC
      const privateProvider = new JsonRpcProvider(privateRpc.url, chainId, { staticNetwork: true });

      // Sign with original wallet, submit through private provider
      const signedTx = await wallet.signTransaction(txRequest);
      txResponse = await privateProvider.broadcastTransaction(signedTx);
      privateSubmission = true;

      console.log(`[submit] Private via ${privateRpc.name}: ${txResponse.hash}`);
    } catch (error: any) {
      console.warn(`[submit] Private submission failed (${error.message?.slice(0, 80)}), falling back to standard`);
      txResponse = await wallet.sendTransaction(txRequest);
    }
  } else {
    // Standard submission (no private RPC for this chain)
    txResponse = await wallet.sendTransaction(txRequest);
    console.log(`[submit] Standard submission: ${txResponse.hash}`);
  }

  const submittedAt = Date.now();

  // Wait for receipt
  try {
    const receipt = await Promise.race([
      txResponse.wait(),
      new Promise<never>((_, reject) =>
        setTimeout(() => reject(new Error("Transaction confirmation timeout")), confirmTimeout)
      ),
    ]);

    if (!receipt) {
      return {
        hash: txResponse.hash,
        nonce,
        submittedAt,
        success: false,
        error: "No receipt returned",
        privateSubmission,
      };
    }

    const confirmedAt = Date.now();
    const success = receipt.status === 1;

    if (success) {
      console.log(`[submit] Confirmed in ${confirmedAt - submittedAt}ms, gas used: ${receipt.gasUsed}`);
    } else {
      console.error(`[submit] REVERTED: ${txResponse.hash}`);
    }

    return {
      hash: txResponse.hash,
      nonce,
      submittedAt,
      confirmedAt,
      receipt,
      success,
      gasUsed: receipt.gasUsed,
      effectiveGasPrice: receipt.gasPrice,
      privateSubmission,
    };
  } catch (error: any) {
    // Timeout or error waiting for receipt
    console.error(`[submit] Confirmation error: ${error.message?.slice(0, 100)}`);

    // Try to get receipt anyway
    try {
      const receipt = await provider.getTransactionReceipt(txResponse.hash);
      if (receipt) {
        return {
          hash: txResponse.hash,
          nonce,
          submittedAt,
          confirmedAt: Date.now(),
          receipt,
          success: receipt.status === 1,
          gasUsed: receipt.gasUsed,
          effectiveGasPrice: receipt.gasPrice,
          error: error.message,
          privateSubmission,
        };
      }
    } catch {}

    return {
      hash: txResponse.hash,
      nonce,
      submittedAt,
      success: false,
      error: error.message?.slice(0, 200),
      privateSubmission,
    };
  }
}

// ============ High-level Submit with Safety ============

/**
 * Submit an arbitrage transaction with full safety checks:
 * 1. Simulate before submitting
 * 2. Submit through private mempool
 * 3. Wait for confirmation
 * 4. Log result
 */
export async function submitArbitrageSafe(
  provider: JsonRpcProvider,
  wallet: Wallet,
  executorAddress: string,
  calldata: string,
  options: SubmitOptions,
  circuitBreaker: CircuitBreaker,
): Promise<SubmitResult> {
  // Check circuit breaker
  if (circuitBreaker.isTripped()) {
    return {
      hash: "",
      nonce: -1,
      submittedAt: Date.now(),
      success: false,
      error: "Circuit breaker tripped",
      privateSubmission: false,
    };
  }

  // Step 1: Simulate
  console.log("[submit] Simulating transaction...");
  const sim = await simulateTransaction(provider, {
    to: executorAddress,
    data: calldata,
    from: wallet.address,
  });

  if (!sim.success) {
    console.error(`[submit] Simulation failed: ${sim.error}`);
    circuitBreaker.recordFailure();
    return {
      hash: "",
      nonce: -1,
      submittedAt: Date.now(),
      success: false,
      error: `Simulation failed: ${sim.error}`,
      privateSubmission: false,
    };
  }

  console.log("[submit] Simulation passed, submitting...");

  // Step 2: Submit through private mempool
  const tx: Transaction = new Transaction();
  tx.to = executorAddress;
  tx.data = calldata;

  const result = await submitPrivate(provider, wallet, tx, options);

  // Step 3: Record result
  if (result.success) {
    circuitBreaker.recordSuccess();
    const gasCost = (result.gasUsed ?? 0n) * (result.effectiveGasPrice ?? 0n);
    console.log(`[submit] SUCCESS: ${result.hash}, gas cost: ${formatEther(gasCost)} ETH`);
  } else {
    circuitBreaker.recordFailure();
    console.error(`[submit] FAILED: ${result.hash}, error: ${result.error}`);
  }

  return result;
}
