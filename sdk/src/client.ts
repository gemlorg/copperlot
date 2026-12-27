import {
  zeroAddress,
  type Account,
  type Address,
  type Chain,
  type Hash,
  type Hex,
  type PublicClient,
  type Transport,
  type WalletClient,
} from "viem";
import { auctionHouseAbi, exchangeAbi, feeRegistryAbi, poolAbi } from "./abi/index.js";
import { hashTerms } from "./auctions.js";
import { unitPriceAt } from "./orders.js";
import type { Deployment, Order, SignedOrder, SignedTerms } from "./types.js";

type Wallet = WalletClient<Transport, Chain, Account>;

/** Thin wrapper that sends the transactions. Everything is simulated first, so reverts come with their reason. */
export class CopperlotClient {
  constructor(
    readonly deployment: Deployment,
    private readonly client: PublicClient,
  ) {}

  counterOf(maker: Address): Promise<bigint> {
    return this.client.readContract({
      address: this.deployment.exchange,
      abi: exchangeAbi,
      functionName: "counterOf",
      args: [maker],
    });
  }

  /** What the seller gets for `units` of a bid if it is filled now, after protocol fee and royalty. */
  async quoteProceeds(bid: Order, tokenId: bigint, units = 1n): Promise<bigint> {
    const gross = unitPriceAt(bid, await this.now()) * units;
    const quote = await this.client.readContract({
      address: this.deployment.registry,
      abi: feeRegistryAbi,
      functionName: "quote",
      args: [bid.collection, tokenId, gross],
    });
    return gross - quote.protocolFee - quote.royalty;
  }

  async buy(wallet: Wallet, ask: SignedOrder, units = 1n, recipient: Address = zeroAddress): Promise<Hash> {
    const { request } = await this.client.simulateContract({
      account: wallet.account,
      address: this.deployment.exchange,
      abi: exchangeAbi,
      functionName: "buy",
      args: [ask, units, recipient],
      value: await this.ethFor([{ ask, units }]),
    });
    return wallet.writeContract(request);
  }

  async sweep(
    wallet: Wallet,
    items: readonly { ask: SignedOrder; units: bigint }[],
    minUnits: bigint,
    recipient: Address = zeroAddress,
  ): Promise<Hash> {
    const { request } = await this.client.simulateContract({
      account: wallet.account,
      address: this.deployment.exchange,
      abi: exchangeAbi,
      functionName: "sweep",
      args: [items, recipient, minUnits],
      value: await this.ethFor(items),
    });
    return wallet.writeContract(request);
  }

  async acceptBid(
    wallet: Wallet,
    bid: SignedOrder,
    params: { tokenId: bigint; units?: bigint; criteriaProof?: readonly Hex[]; minProceeds: bigint },
  ): Promise<Hash> {
    const { request } = await this.client.simulateContract({
      account: wallet.account,
      address: this.deployment.exchange,
      abi: exchangeAbi,
      functionName: "acceptBid",
      args: [bid, params.tokenId, params.units ?? 1n, params.criteriaProof ?? [], params.minProceeds],
    });
    return wallet.writeContract(request);
  }

  async cancel(wallet: Wallet, orders: readonly Order[]): Promise<Hash> {
    const { request } = await this.client.simulateContract({
      account: wallet.account,
      address: this.deployment.exchange,
      abi: exchangeAbi,
      functionName: "cancel",
      args: [orders],
    });
    return wallet.writeContract(request);
  }

  async cancelAll(wallet: Wallet): Promise<Hash> {
    const { request } = await this.client.simulateContract({
      account: wallet.account,
      address: this.deployment.exchange,
      abi: exchangeAbi,
      functionName: "cancelAll",
    });
    return wallet.writeContract(request);
  }

  async deposit(wallet: Wallet, value: bigint): Promise<Hash> {
    const { request } = await this.client.simulateContract({
      account: wallet.account,
      address: this.deployment.pool,
      abi: poolAbi,
      functionName: "deposit",
      value,
    });
    return wallet.writeContract(request);
  }

  /** @param value ETH to send along, the rest of the bid comes from the pool */
  async openAuction(
    wallet: Wallet,
    { terms, signature }: SignedTerms,
    amount: bigint,
    value = amount,
  ): Promise<{ hash: Hash; auctionId: Hex }> {
    const { request } = await this.client.simulateContract({
      account: wallet.account,
      address: this.deployment.auctionHouse,
      abi: auctionHouseAbi,
      functionName: "openAuction",
      args: [terms, signature, amount],
      value,
    });
    return { hash: await wallet.writeContract(request), auctionId: hashTerms(terms) };
  }

  async bid(wallet: Wallet, auctionId: Hex, amount: bigint, value = amount): Promise<Hash> {
    const { request } = await this.client.simulateContract({
      account: wallet.account,
      address: this.deployment.auctionHouse,
      abi: auctionHouseAbi,
      functionName: "bid",
      args: [auctionId, amount],
      value,
    });
    return wallet.writeContract(request);
  }

  async settle(wallet: Wallet, auctionId: Hex): Promise<Hash> {
    const { request } = await this.client.simulateContract({
      account: wallet.account,
      address: this.deployment.auctionHouse,
      abi: auctionHouseAbi,
      functionName: "settle",
      args: [auctionId],
    });
    return wallet.writeContract(request);
  }

  /** Asks only get cheaper, so the price in the latest block is always enough. */
  private async ethFor(items: readonly { ask: SignedOrder; units: bigint }[]): Promise<bigint> {
    const now = await this.now();
    return items
      .filter(({ ask }) => ask.order.currency === zeroAddress)
      .reduce((sum, { ask, units }) => sum + unitPriceAt(ask.order, now) * units, 0n);
  }

  private async now(): Promise<bigint> {
    return (await this.client.getBlock()).timestamp;
  }
}
