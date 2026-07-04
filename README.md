<div align="center">

# 🏦 Chain Arbitrage Engine

### 多链 MEV 套利引擎 / Multi-Chain MEV Arbitrage Engine

[![TypeScript](https://img.shields.io/badge/TypeScript-5.7-blue?logo=typescript)](https://www.typescriptlang.org/)
[![Ethers.js](https://img.shields.io/badge/Ethers.js-6.x-purple?logo=ethereum)](https://docs.ethers.org/)
[![Solana](https://img.shields.io/badge/Solana-Web3.js-9945FF?logo=solana)](https://solana.com/)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](./LICENSE)

---

<p>
  <strong>English</strong> | <a href="#-中文">中文</a>
</p>

</div>

## 🇬🇧 English

### Overview

A personal, safety-first multi-chain MEV arbitrage engine that explores on-chain profit opportunities across **22+ EVM chains** and **Solana**. The system includes an intent solver, DEX scanner, MEV protection, and trade simulation — all designed to work with minimal capital.

### Architecture

```
┌─────────────────────────────────────────────────────────────┐
│                    Chain Arbitrage Engine                     │
├──────────────┬──────────────┬──────────────┬─────────────────┤
│ Intent       │ EVM Multi-   │ Solana       │ MEV             │
│ Solver       │ Chain Scanner│ Scanner      │ Protection      │
│              │              │              │                 │
│ CoW Swap     │ Uniswap V2/V3│ Orca         │ Flashbots       │
│ Quote Compare│ 22+ Chains   │ Whirlpool    │ MEV Blocker     │
│ Multi-hop    │ Multicall    │ Raydium      │ Jito Bundles    │
│ Routing      │ Auto-Discovery│ sqrtPriceX64│ Circuit Breaker │
├──────────────┴──────────────┴──────────────┴─────────────────┤
│              Shared Infrastructure                           │
│  Rate Limiter · Token Safety · Nonce Manager · Gas Oracle    │
└─────────────────────────────────────────────────────────────┘
```

### Core Modules

| Module | File | Description |
|--------|------|-------------|
| **Intent Solver** | [`src/intent-solver.ts`](src/intent-solver.ts) | CoW Swap quote comparison across Ethereum, Arbitrum, Base, Gnosis |
| **Trade Simulator** | [`src/simulate-50.ts`](src/simulate-50.ts) | $50 capital simulation with compound profit tracking |
| **MEV Protection** | [`src/private-submit.ts`](src/private-submit.ts) | Flashbots / MEV Blocker private mempool submission |
| **Rate Limiter** | [`src/rate-limited-provider.ts`](src/rate-limited-provider.ts) | Global rate limiting with exponential backoff |
| **Solana Scanner** | [`src/solana-scan.ts`](src/solana-scan.ts) | Orca Whirlpool concentrated liquidity scanner |
| **Token Safety** | [`src/token-safety.ts`](src/token-safety.ts) | Honeypot & rug-pull detection |
| **Config** | [`src/config.ts`](src/config.ts) | Multi-chain RPC & token pair configuration |
| **Math Utils** | [`src/math.ts`](src/math.ts) | BigNumber arithmetic helpers |

### Supported Chains

<details>
<summary><strong>EVM Chains (22+)</strong></summary>

| Chain | DEX |
|-------|-----|
| Ethereum | Uniswap V2/V3, SushiSwap |
| Arbitrum | SushiSwap, Camelot |
| Base | Uniswap V2/V3 |
| Polygon | QuickSwap, SushiSwap |
| BSC | PancakeSwap |
| Optimism | Velodrome |
| Avalanche | Trader Joe |
| Fantom | SpookySwap |
| Gnosis | SushiSwap |
| zkSync | SyncSwap |
| Linea | Nile |
| Scroll | ScrollSwap |
| Mantle | FusionX |
| Celo | Ubeswap |
| Metis | Netswap |
| Cronos | VVS Finance |
| Sonic | Beets |
| Berachain | Bex |

</details>

<details>
<summary><strong>Solana</strong></summary>

| DEX | Protocol |
|-----|----------|
| Orca Whirlpool | Concentrated Liquidity |
| Raydium | AMM + CLMM |

</details>

### Quick Start

```bash
# 1. Install dependencies
npm install

# 2. Configure environment
cp .env.example .env
# Edit .env with your RPC URLs

# 3. Run the intent solver
npm run intent:solve

# 4. Simulate with $50 capital
npm run sim50

# 5. Type check
npm run build
```

### Key Findings

| Metric | Value |
|--------|-------|
| WETH/USDC Spread (Ethereum) | ~50-85 bps |
| WETH/USDC Spread (Arbitrum) | ~359 bps |
| Simulated $50 → 5 trades | ~$82 |
| Solana Pools Discovered | 18+ across 5 pairs |

### Safety First

- **Read-only scanning** — scanner never submits transactions
- **Fork simulation** — test every candidate on a local fork before execution
- **Private mempool** — prefer Flashbots / MEV Blocker for mainnet
- **Token safety** — honeypot and rug-pull checks before buying
- **Circuit breaker** — automatic cooldown after 3 consecutive failures

---

## 🇨🇳 中文

### 项目概述

一个个人化、安全优先的多链 MEV 套利引擎，覆盖 **22+ EVM 链** 和 **Solana**。系统包含意图求解器、DEX 扫描器、MEV 防护和交易模拟模块，以最小资金探索链上盈利机会。

### 系统架构

```
┌─────────────────────────────────────────────────────────────┐
│                     链上套利引擎                               │
├──────────────┬──────────────┬──────────────┬─────────────────┤
│ 意图求解器    │ EVM 多链     │ Solana       │ MEV             │
│              │ 扫描器       │ 扫描器       │ 防护             │
│              │              │              │                 │
│ CoW Swap     │ Uniswap V2/V3│ Orca         │ Flashbots       │
│ 报价对比     │ 22+ 条链     │ Whirlpool    │ MEV Blocker     │
│ 多跳路由     │ Multicall    │ Raydium      │ Jito Bundles    │
│              │ 自动发现     │ sqrtPriceX64 │ 熔断器           │
├──────────────┴──────────────┴──────────────┴─────────────────┤
│                    共享基础设施                                 │
│  速率限制 · 代币安全检测 · Nonce 管理 · Gas 预言机              │
└─────────────────────────────────────────────────────────────┘
```

### 核心模块

| 模块 | 文件 | 说明 |
|------|------|------|
| **意图求解器** | [`src/intent-solver.ts`](src/intent-solver.ts) | CoW Swap 跨链报价对比，支持以太坊、Arbitrum、Base、Gnosis |
| **交易模拟器** | [`src/simulate-50.ts`](src/simulate-50.ts) | $50 资金模拟，含复利收益追踪 |
| **MEV 防护** | [`src/private-submit.ts`](src/private-submit.ts) | Flashbots / MEV Blocker 私有内存池提交 |
| **速率限制器** | [`src/rate-limited-provider.ts`](src/rate-limited-provider.ts) | 全局速率限制，含指数退避 |
| **Solana 扫描器** | [`src/solana-scan.ts`](src/solana-scan.ts) | Orca Whirlpool 集中流动性扫描 |
| **代币安全检测** | [`src/token-safety.ts`](src/token-safety.ts) | 蜜罐和跑路风险检测 |
| **配置管理** | [`src/config.ts`](src/config.ts) | 多链 RPC 和代币对配置 |
| **数学工具** | [`src/math.ts`](src/math.ts) | BigNumber 算术辅助函数 |

### 支持的链

<details>
<summary><strong>EVM 链 (22+)</strong></summary>

| 链 | DEX |
|----|-----|
| Ethereum | Uniswap V2/V3, SushiSwap |
| Arbitrum | SushiSwap, Camelot |
| Base | Uniswap V2/V3 |
| Polygon | QuickSwap, SushiSwap |
| BSC | PancakeSwap |
| Optimism | Velodrome |
| Avalanche | Trader Joe |
| Fantom | SpookySwap |
| Gnosis | SushiSwap |
| zkSync | SyncSwap |
| Linea | Nile |
| Scroll | ScrollSwap |
| Mantle | FusionX |
| Celo | Ubeswap |
| Metis | Netswap |
| Cronos | VVS Finance |
| Sonic | Beets |
| Berachain | Bex |

</details>

<details>
<summary><strong>Solana</strong></summary>

| DEX | 协议 |
|-----|------|
| Orca Whirlpool | 集中流动性 |
| Raydium | AMM + CLMM |

</details>

### 快速开始

```bash
# 1. 安装依赖
npm install

# 2. 配置环境变量
cp .env.example .env
# 编辑 .env 填入你的 RPC URL

# 3. 运行意图求解器
npm run intent:solve

# 4. $50 资金模拟
npm run sim50

# 5. 类型检查
npm run build
```

### 关键数据

| 指标 | 数值 |
|------|------|
| WETH/USDC 价差 (以太坊) | ~50-85 bps |
| WETH/USDC 价差 (Arbitrum) | ~359 bps |
| $50 模拟 5 笔交易 | ~$82 |
| 发现的 Solana 池子 | 18+ (5 个交易对) |

### 安全设计

- **只读扫描** — 扫描器不会提交任何交易
- **Fork 模拟** — 执行前在本地 Fork 上测试每个候选机会
- **私有内存池** — 优先使用 Flashbots / MEV Blocker
- **代币安全** — 购买前进行蜜罐和跑路检测
- **熔断器** — 连续 3 次失败自动冷却 5 分钟

---

## 📄 License

MIT

---

<div align="center">

**Built with curiosity, secured by design.**

*以好奇心构建，以安全为本。*

</div>
