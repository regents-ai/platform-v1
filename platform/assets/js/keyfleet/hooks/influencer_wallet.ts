import {
  decodeEventLog,
  decodeFunctionResult,
  encodeFunctionData,
  type Address,
  type Hex,
} from "viem"

import type {Hook} from "../../hook_composition"
import {activeEthereumWallet, type EthereumProvider} from "../../wallet_actions/connected_wallet"

const BASE_CHAIN_ID = 8453
const BASE_CHAIN_HEX = "0x2105"
const BASE_RPC_URL = "https://mainnet.base.org"
const DEFAULT_SLIPPAGE_BPS = 200n
const DEADLINE_SECONDS = 1200n

const FACTORY_ABI = [
  {
    type: "function",
    name: "createInfluencerFleet",
    stateMutability: "nonpayable",
    inputs: [
      {
        name: "params",
        type: "tuple",
        components: [
          {name: "basePrice", type: "uint256"},
          {name: "quadSlope", type: "uint256"},
          {
            name: "profile",
            type: "tuple",
            components: [
              {name: "name", type: "string"},
              {name: "description", type: "string"},
              {name: "imageLink", type: "string"},
            ],
          },
          {name: "personalFleetSlug", type: "string"},
        ],
      },
    ],
    outputs: [{name: "fleet", type: "address"}],
  },
  {
    type: "event",
    name: "InfluencerFleetCreated",
    anonymous: false,
    inputs: [
      {indexed: true, name: "influencerId", type: "uint256"},
      {indexed: true, name: "fleet", type: "address"},
      {indexed: true, name: "creator", type: "address"},
      {indexed: false, name: "basePrice", type: "uint256"},
      {indexed: false, name: "quadSlope", type: "uint256"},
      {indexed: false, name: "personalFleetSlug", type: "string"},
    ],
  },
] as const

const INFLUENCER_ABI = [
  {
    type: "function",
    name: "quoteBuy",
    stateMutability: "view",
    inputs: [{name: "amount", type: "uint256"}],
    outputs: [
      {name: "principal", type: "uint256"},
      {name: "creatorFee", type: "uint256"},
      {name: "holdersFee", type: "uint256"},
      {name: "stakersFee", type: "uint256"},
      {name: "totalCost", type: "uint256"},
    ],
  },
  {
    type: "function",
    name: "quoteSell",
    stateMutability: "view",
    inputs: [{name: "amount", type: "uint256"}],
    outputs: [
      {name: "principal", type: "uint256"},
      {name: "creatorFee", type: "uint256"},
      {name: "holdersFee", type: "uint256"},
      {name: "stakersFee", type: "uint256"},
      {name: "netPayout", type: "uint256"},
    ],
  },
  {
    type: "function",
    name: "buyKeys",
    stateMutability: "nonpayable",
    inputs: [
      {name: "amount", type: "uint256"},
      {name: "maxTotalCost", type: "uint256"},
      {name: "receiver", type: "address"},
      {name: "deadline", type: "uint256"},
    ],
    outputs: [{name: "totalCost", type: "uint256"}],
  },
  {
    type: "function",
    name: "sellKeys",
    stateMutability: "nonpayable",
    inputs: [
      {name: "amount", type: "uint256"},
      {name: "minNetPayout", type: "uint256"},
      {name: "recipient", type: "address"},
      {name: "deadline", type: "uint256"},
    ],
    outputs: [{name: "netPayout", type: "uint256"}],
  },
  {
    type: "function",
    name: "claimRewards",
    stateMutability: "nonpayable",
    inputs: [{name: "recipient", type: "address"}],
    outputs: [{name: "amount", type: "uint256"}],
  },
  {
    type: "function",
    name: "flushStakerFees",
    stateMutability: "nonpayable",
    inputs: [],
    outputs: [{name: "amount", type: "uint256"}],
  },
] as const

const ERC20_ABI = [
  {
    type: "function",
    name: "allowance",
    stateMutability: "view",
    inputs: [
      {name: "owner", type: "address"},
      {name: "spender", type: "address"},
    ],
    outputs: [{name: "", type: "uint256"}],
  },
  {
    type: "function",
    name: "approve",
    stateMutability: "nonpayable",
    inputs: [
      {name: "spender", type: "address"},
      {name: "amount", type: "uint256"},
    ],
    outputs: [{name: "", type: "bool"}],
  },
] as const

type TxReceipt = {
  status?: string
  transactionHash?: string
  logs?: Array<{address?: string; topics?: string[]; data?: string}>
}

type WalletHookInstance = Hook & {
  el: HTMLElement
  pushEvent?: (event: string, payload: Record<string, unknown>) => void
  onClick?: (event: Event) => void
  busy?: boolean
}

function getInjectedProvider(): EthereumProvider | null {
  const win = window as Window & {ethereum?: EthereumProvider}
  return win.ethereum ?? null
}

async function resolveProviderAndAccount(): Promise<{provider: EthereumProvider; account: Address}> {
  const privyWallet = activeEthereumWallet()
  if (privyWallet) {
    return {provider: privyWallet.provider, account: privyWallet.address as Address}
  }

  const injected = getInjectedProvider()
  if (!injected) {
    throw new Error("No EVM browser wallet found. Connect MetaMask, Rabby, or Coinbase Wallet on Base.")
  }

  const accounts = (await injected.request({method: "eth_requestAccounts"})) as unknown
  if (!Array.isArray(accounts) || typeof accounts[0] !== "string" || !/^0x[0-9a-fA-F]{40}$/.test(accounts[0])) {
    throw new Error("Wallet did not return an account address.")
  }

  return {provider: injected, account: accounts[0].toLowerCase() as Address}
}

async function ensureBaseChain(provider: EthereumProvider): Promise<void> {
  const current = (await provider.request({method: "eth_chainId"})) as unknown
  if (typeof current === "string" && current.toLowerCase() === BASE_CHAIN_HEX) return

  const privyWallet = activeEthereumWallet()
  if (privyWallet && privyWallet.provider === provider) {
    await privyWallet.switchChain(BASE_CHAIN_ID)
    return
  }

  try {
    await provider.request({
      method: "wallet_switchEthereumChain",
      params: [{chainId: BASE_CHAIN_HEX}],
    })
  } catch (err: unknown) {
    const code = (err as {code?: number} | null)?.code
    if (code === 4902) {
      await provider.request({
        method: "wallet_addEthereumChain",
        params: [
          {
            chainId: BASE_CHAIN_HEX,
            chainName: "Base",
            nativeCurrency: {name: "Ether", symbol: "ETH", decimals: 18},
            rpcUrls: [BASE_RPC_URL],
            blockExplorerUrls: ["https://basescan.org"],
          },
        ],
      })
    } else {
      throw err
    }
  }
}

async function waitForReceipt(provider: EthereumProvider, txHash: string): Promise<TxReceipt> {
  const deadline = Date.now() + 180_000
  while (Date.now() < deadline) {
    const receipt = (await provider.request({
      method: "eth_getTransactionReceipt",
      params: [txHash],
    })) as TxReceipt | null

    if (receipt && typeof receipt === "object") {
      if (receipt.status === "0x0") {
        throw new Error(`Transaction reverted on Base (${txHash.slice(0, 10)}…).`)
      }
      return receipt
    }
    await new Promise(resolve => setTimeout(resolve, 1500))
  }
  throw new Error(`Timed out waiting for Base confirmation (${txHash.slice(0, 10)}…).`)
}

async function ethCall(provider: EthereumProvider, to: Address, data: Hex): Promise<Hex> {
  const raw = (await provider.request({
    method: "eth_call",
    params: [{to, data}, "latest"],
  })) as unknown
  if (typeof raw !== "string" || !raw.startsWith("0x")) {
    throw new Error("Unexpected eth_call response from wallet provider.")
  }
  return raw as Hex
}

async function sendTransaction(
  provider: EthereumProvider,
  from: Address,
  to: Address,
  data: Hex,
): Promise<string> {
  const hash = (await provider.request({
    method: "eth_sendTransaction",
    params: [{from, to, data, value: "0x0"}],
  })) as unknown
  if (typeof hash !== "string" || !/^0x[0-9a-fA-F]{64}$/.test(hash)) {
    throw new Error("Wallet did not return a valid transaction hash.")
  }
  return hash
}

function setStatus(root: HTMLElement, message: string, tone: "info" | "error" | "done" = "info"): void {
  const box = root.querySelector<HTMLElement>("[data-influencer-wallet-status]")
  if (!box) return
  box.textContent = message
  box.dataset.tone = tone
  box.hidden = false
}

function readInput(root: HTMLElement, selector: string, fallback = ""): string {
  const el = root.querySelector<HTMLInputElement | HTMLTextAreaElement | HTMLSelectElement>(selector)
  return (el?.value ?? fallback).trim()
}

function parseMicroUsdc(raw: string, fallback: bigint): bigint {
  const cleaned = raw.trim().replace(/^\$/, "").replace(/,/g, "")
  const match = /^(\d+)(?:\.(\d*))?$/.exec(cleaned)
  if (!match) return fallback
  const whole = BigInt(match[1]) * 1_000_000n
  const frac = (match[2] ?? "").padEnd(6, "0").slice(0, 6)
  return whole + BigInt(frac || "0")
}

function formatError(err: unknown): string {
  if (err && typeof err === "object") {
    const maybe = err as {shortMessage?: unknown; message?: unknown; code?: unknown}
    if (maybe.code === 4001) return "Transaction rejected in wallet."
    if (typeof maybe.shortMessage === "string" && maybe.shortMessage.trim()) return maybe.shortMessage
    if (typeof maybe.message === "string" && maybe.message.trim()) return maybe.message
  }
  return "Wallet transaction failed."
}

async function handleDeploy(hook: WalletHookInstance, button: HTMLElement): Promise<void> {
  const root = hook.el
  const factoryAddress = (button.dataset.factory ?? root.dataset.factory ?? "") as Address
  const create2Deployer = (button.dataset.create2Deployer ?? root.dataset.create2Deployer ?? "") as Address
  const create2Calldata = (button.dataset.create2Calldata ?? root.dataset.create2Calldata ?? "") as Hex

  if (!/^0x[0-9a-fA-F]{40}$/.test(factoryAddress)) {
    throw new Error("Missing pinned Base KeyfleetInfluencerFactory address.")
  }

  const name = readInput(root, "[data-deploy-name]", button.dataset.deployName ?? "")
  const description = readInput(root, "[data-deploy-description]", button.dataset.deployDescription ?? "")
  const imageLink = readInput(root, "[data-deploy-image]", button.dataset.deployImage ?? "")
  const slug = readInput(root, "[data-deploy-slug]", button.dataset.deploySlug ?? "")
  const personalFleetSlug = readInput(
    root,
    "[data-deploy-personal-slug]",
    button.dataset.deployPersonalSlug ?? "",
  )
  const basePriceMicro = button.dataset.basePriceMicro
    ? BigInt(button.dataset.basePriceMicro)
    : parseMicroUsdc(readInput(root, "[data-deploy-base-price]", "1.00"), 1_000_000n)
  const quadSlopeMicro = button.dataset.quadSlopeMicro
    ? BigInt(button.dataset.quadSlopeMicro)
    : parseMicroUsdc(readInput(root, "[data-deploy-quad-slope]", "0.01"), 10_000n)

  if (!name) {
    throw new Error("Enter a fleet name (1–100 characters) before deploying on Base.")
  }

  setStatus(root, "Connecting wallet on Base (chain 8453)…")
  const {provider, account} = await resolveProviderAndAccount()
  await ensureBaseChain(provider)

  const existingCode = (await provider.request({
    method: "eth_getCode",
    params: [factoryAddress, "latest"],
  })) as unknown

  if (typeof existingCode !== "string" || existingCode === "0x" || existingCode.length <= 2) {
    if (!/^0x[0-9a-fA-F]{40}$/.test(create2Deployer) || !create2Calldata.startsWith("0x")) {
      throw new Error("Missing deterministic CREATE2 factory payload.")
    }
    setStatus(
      root,
      "Step 1/2: Deploying permissionless KeyfleetInfluencerFactory on Base via deterministic CREATE2…",
    )
    const factoryTx = await sendTransaction(provider, account, create2Deployer, create2Calldata)
    setStatus(root, `Waiting for Base CREATE2 factory confirmation (${factoryTx.slice(0, 10)}…)…`)
    await waitForReceipt(provider, factoryTx)

    const deployedCode = (await provider.request({
      method: "eth_getCode",
      params: [factoryAddress, "latest"],
    })) as unknown
    if (typeof deployedCode !== "string" || deployedCode === "0x" || deployedCode.length <= 2) {
      throw new Error("Factory CREATE2 transaction confirmed, but code was not found at predicted address.")
    }
  }

  setStatus(root, "Sending createInfluencerFleet transaction on Base…")
  const calldata = encodeFunctionData({
    abi: FACTORY_ABI,
    functionName: "createInfluencerFleet",
    args: [
      {
        basePrice: basePriceMicro,
        quadSlope: quadSlopeMicro,
        profile: {name, description, imageLink},
        personalFleetSlug,
      },
    ],
  })

  const txHash = await sendTransaction(provider, account, factoryAddress, calldata)
  setStatus(root, `Waiting for Base confirmation (${txHash.slice(0, 10)}…)…`)
  const receipt = await waitForReceipt(provider, txHash)

  let deployedFleetAddress: string | null = null
  let influencerId: string | null = null
  let creatorAddress: string = account

  for (const log of receipt.logs ?? []) {
    if (!log.topics || log.topics.length === 0 || typeof log.data !== "string") continue
    if (log.address && log.address.toLowerCase() !== factoryAddress.toLowerCase()) continue
    try {
      const decoded = decodeEventLog({
        abi: FACTORY_ABI,
        data: log.data as Hex,
        topics: log.topics as [Hex, ...Hex[]],
      })
      if (decoded.eventName === "InfluencerFleetCreated") {
        deployedFleetAddress = decoded.args.fleet.toLowerCase()
        influencerId = decoded.args.influencerId.toString()
        creatorAddress = decoded.args.creator.toLowerCase()
        break
      }
    } catch {
      // Ignore unrelated logs in the receipt.
    }
  }

  if (!deployedFleetAddress) {
    throw new Error("Transaction confirmed on Base, but InfluencerFleetCreated event was not found.")
  }

  setStatus(root, `Deployed ${deployedFleetAddress}! Verifying on-chain and registering…`, "done")
  hook.pushEvent?.("register_deployed_influencer", {
    fleet_address: deployedFleetAddress,
    influencer_id: influencerId,
    creator_address: creatorAddress,
    tx_hash: txHash,
    slug,
    personal_fleet_slug: personalFleetSlug,
  })
}

async function handleBuy(hook: WalletHookInstance, button: HTMLElement): Promise<void> {
  const root = hook.el
  const fleetAddress = (button.dataset.fleetAddress ?? root.dataset.fleetAddress ?? "") as Address
  const usdcAddress = (button.dataset.usdc ?? root.dataset.usdc ?? "") as Address
  const amountRaw = readInput(root, "[data-trade-amount]", button.dataset.amount ?? "1")
  const amount = BigInt(Math.max(1, Number.parseInt(amountRaw, 10) || 1))

  setStatus(root, "Connecting wallet on Base…")
  const {provider, account} = await resolveProviderAndAccount()
  await ensureBaseChain(provider)

  const quoteData = encodeFunctionData({
    abi: INFLUENCER_ABI,
    functionName: "quoteBuy",
    args: [amount],
  })
  const quoteRaw = await ethCall(provider, fleetAddress, quoteData)
  const quote = decodeFunctionResult({
    abi: INFLUENCER_ABI,
    functionName: "quoteBuy",
    data: quoteRaw,
  })
  const totalCost = quote[4]
  const maxTotalCost = totalCost + (totalCost * DEFAULT_SLIPPAGE_BPS) / 10_000n

  const allowanceData = encodeFunctionData({
    abi: ERC20_ABI,
    functionName: "allowance",
    args: [account, fleetAddress],
  })
  const allowanceRaw = await ethCall(provider, usdcAddress, allowanceData)
  const allowance = decodeFunctionResult({
    abi: ERC20_ABI,
    functionName: "allowance",
    data: allowanceRaw,
  })

  if (allowance < maxTotalCost) {
    setStatus(root, "Step 1/2: Approving Base USDC allowance…")
    const approveData = encodeFunctionData({
      abi: ERC20_ABI,
      functionName: "approve",
      args: [fleetAddress, maxTotalCost],
    })
    const approveTx = await sendTransaction(provider, account, usdcAddress, approveData)
    setStatus(root, `Waiting for USDC approval (${approveTx.slice(0, 10)}…)…`)
    await waitForReceipt(provider, approveTx)
  }

  const deadline = BigInt(Math.floor(Date.now() / 1000)) + DEADLINE_SECONDS
  setStatus(root, `Buying ${amount.toString()} Key(s) on Base…`)
  const buyData = encodeFunctionData({
    abi: INFLUENCER_ABI,
    functionName: "buyKeys",
    args: [amount, maxTotalCost, account, deadline],
  })
  const txHash = await sendTransaction(provider, account, fleetAddress, buyData)
  setStatus(root, `Waiting for Base confirmation (${txHash.slice(0, 10)}…)…`)
  await waitForReceipt(provider, txHash)

  setStatus(root, `Bought ${amount.toString()} Key(s)! Refreshing live state…`, "done")
  hook.pushEvent?.("influencer_trade_confirmed", {
    action: "buy",
    amount: amount.toString(),
    tx_hash: txHash,
    wallet: account,
  })
}

async function handleSell(hook: WalletHookInstance, button: HTMLElement): Promise<void> {
  const root = hook.el
  const fleetAddress = (button.dataset.fleetAddress ?? root.dataset.fleetAddress ?? "") as Address
  const amountRaw = readInput(root, "[data-trade-amount]", button.dataset.amount ?? "1")
  const amount = BigInt(Math.max(1, Number.parseInt(amountRaw, 10) || 1))

  setStatus(root, "Connecting wallet on Base…")
  const {provider, account} = await resolveProviderAndAccount()
  await ensureBaseChain(provider)

  const quoteData = encodeFunctionData({
    abi: INFLUENCER_ABI,
    functionName: "quoteSell",
    args: [amount],
  })
  const quoteRaw = await ethCall(provider, fleetAddress, quoteData)
  const quote = decodeFunctionResult({
    abi: INFLUENCER_ABI,
    functionName: "quoteSell",
    data: quoteRaw,
  })
  const netPayout = quote[4]
  const minNetPayout = netPayout - (netPayout * DEFAULT_SLIPPAGE_BPS) / 10_000n
  const deadline = BigInt(Math.floor(Date.now() / 1000)) + DEADLINE_SECONDS

  setStatus(root, `Selling ${amount.toString()} Key(s) on Base…`)
  const sellData = encodeFunctionData({
    abi: INFLUENCER_ABI,
    functionName: "sellKeys",
    args: [amount, minNetPayout, account, deadline],
  })
  const txHash = await sendTransaction(provider, account, fleetAddress, sellData)
  setStatus(root, `Waiting for Base confirmation (${txHash.slice(0, 10)}…)…`)
  await waitForReceipt(provider, txHash)

  setStatus(root, `Sold ${amount.toString()} Key(s)! Refreshing live state…`, "done")
  hook.pushEvent?.("influencer_trade_confirmed", {
    action: "sell",
    amount: amount.toString(),
    tx_hash: txHash,
    wallet: account,
  })
}

async function handleClaim(hook: WalletHookInstance, button: HTMLElement): Promise<void> {
  const root = hook.el
  const fleetAddress = (button.dataset.fleetAddress ?? root.dataset.fleetAddress ?? "") as Address

  setStatus(root, "Connecting wallet on Base…")
  const {provider, account} = await resolveProviderAndAccount()
  await ensureBaseChain(provider)

  setStatus(root, "Claiming accrued USDC rewards on Base…")
  const claimData = encodeFunctionData({
    abi: INFLUENCER_ABI,
    functionName: "claimRewards",
    args: [account],
  })
  const txHash = await sendTransaction(provider, account, fleetAddress, claimData)
  setStatus(root, `Waiting for Base confirmation (${txHash.slice(0, 10)}…)…`)
  await waitForReceipt(provider, txHash)

  setStatus(root, "Rewards claimed! Refreshing live state…", "done")
  hook.pushEvent?.("influencer_trade_confirmed", {
    action: "claim",
    tx_hash: txHash,
    wallet: account,
  })
}

async function handleFlush(hook: WalletHookInstance, button: HTMLElement): Promise<void> {
  const root = hook.el
  const fleetAddress = (button.dataset.fleetAddress ?? root.dataset.fleetAddress ?? "") as Address

  setStatus(root, "Connecting wallet on Base…")
  const {provider, account} = await resolveProviderAndAccount()
  await ensureBaseChain(provider)

  setStatus(root, "Flushing accrued 1% REGENT staker fees on Base…")
  const flushData = encodeFunctionData({
    abi: INFLUENCER_ABI,
    functionName: "flushStakerFees",
  })
  const txHash = await sendTransaction(provider, account, fleetAddress, flushData)
  setStatus(root, `Waiting for Base confirmation (${txHash.slice(0, 10)}…)…`)
  await waitForReceipt(provider, txHash)

  setStatus(root, "Staker fees flushed to RegentRevenueStaking!", "done")
  hook.pushEvent?.("influencer_trade_confirmed", {
    action: "flush",
    tx_hash: txHash,
    wallet: account,
  })
}

export const InfluencerWallet: Hook = {
  mounted(this: WalletHookInstance) {
    const onClick = (event: Event) => {
      const target = event.target as HTMLElement | null
      const button = target?.closest<HTMLElement>("[data-influencer-action]")
      if (!button || this.busy) return

      event.preventDefault()
      const action = button.dataset.influencerAction
      this.busy = true
      button.setAttribute("aria-busy", "true")

      const run = async () => {
        try {
          if (action === "deploy-influencer") await handleDeploy(this, button)
          else if (action === "buy-keys") await handleBuy(this, button)
          else if (action === "sell-keys") await handleSell(this, button)
          else if (action === "claim-rewards") await handleClaim(this, button)
          else if (action === "flush-staker-fees") await handleFlush(this, button)
        } catch (err) {
          setStatus(this.el, formatError(err), "error")
        } finally {
          this.busy = false
          button.removeAttribute("aria-busy")
        }
      }

      void run()
    }

    this.onClick = onClick
    this.el.addEventListener("click", onClick)
  },

  destroyed(this: WalletHookInstance) {
    if (this.onClick) this.el.removeEventListener("click", this.onClick)
  },
}
