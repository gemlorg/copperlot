import {
  bytesToBigInt,
  hashStruct,
  zeroAddress,
  zeroHash,
  type Account,
  type Address,
  type Hex,
  type LocalAccount,
  type WalletClient,
} from "viem";
import { MerkleTree, TokenSet } from "./merkle.js";
import { batchTypes, exchangeDomain, orderTypes } from "./typedData.js";
import { MatchKind, Side, TokenKind, type Order, type SignedOrder } from "./types.js";

const DEFAULT_DURATION = 30n * 24n * 60n * 60n;

interface CommonParams {
  maker: Address;
  collection: Address;
  tokenKind?: TokenKind;
  /** Per unit. Where the price starts if `endPrice` is given. */
  price: bigint;
  endPrice?: bigint;
  /** Zero address (default) is ETH. For bids that means the maker's pool balance. */
  currency?: Address;
  amount?: bigint;
  startTime?: bigint;
  endTime?: bigint;
  taker?: Address;
  group?: Hex;
  /** Read it from the exchange with `CopperlotClient.counterOf`. */
  counter: bigint;
  salt?: bigint;
}

export interface AskParams extends CommonParams {
  tokenId: bigint;
  /** Protocol fee plus royalty. */
  maxFeeBps: number;
}

export interface BidParams extends CommonParams {
  /** One token id, a set of ids, or everything in the collection. */
  accepts: bigint | TokenSet | "collection";
}

export function buildAsk(params: AskParams): Order {
  const order = {
    ...common(params),
    side: Side.Ask,
    matchKind: MatchKind.Exact,
    identifier: params.tokenId,
    maxFeeBps: params.maxFeeBps,
  };
  if (order.endPrice > order.startPrice) throw new Error("the price of an ask can only go down");
  return checked(order);
}

export function buildBid(params: BidParams): Order {
  const { accepts } = params;
  const target =
    accepts === "collection"
      ? { matchKind: MatchKind.Collection, identifier: 0n }
      : accepts instanceof TokenSet
        ? { matchKind: MatchKind.Criteria, identifier: accepts.identifier }
        : { matchKind: MatchKind.Exact, identifier: accepts };
  const order = { ...common(params), side: Side.Bid, ...target, maxFeeBps: 0 };
  if (order.endPrice < order.startPrice) throw new Error("the price of a bid can only go up");
  return checked(order);
}

function common(p: CommonParams) {
  const startTime = p.startTime ?? BigInt(Math.floor(Date.now() / 1000));
  return {
    tokenKind: p.tokenKind ?? TokenKind.ERC721,
    maker: p.maker,
    taker: p.taker ?? zeroAddress,
    collection: p.collection,
    currency: p.currency ?? zeroAddress,
    startPrice: p.price,
    endPrice: p.endPrice ?? p.price,
    amount: p.amount ?? 1n,
    startTime,
    endTime: p.endTime ?? startTime + DEFAULT_DURATION,
    group: p.group ?? zeroHash,
    counter: p.counter,
    salt: p.salt ?? randomSalt(),
  };
}

function checked(order: Order): Order {
  if (order.startPrice <= 0n) throw new Error("price must be positive");
  if (order.amount <= 0n) throw new Error("amount must be positive");
  if (order.endTime <= order.startTime) throw new Error("order ends before it starts");
  if (
    order.tokenKind === TokenKind.ERC721 &&
    order.matchKind === MatchKind.Exact &&
    order.amount !== 1n
  ) {
    throw new Error("amount must be 1 for a single ERC-721");
  }
  return order;
}

export function randomSalt(): bigint {
  return bytesToBigInt(crypto.getRandomValues(new Uint8Array(32)));
}

/** Same value as `hashOrder` on the exchange. */
export function hashOrder(order: Order): Hex {
  return hashStruct({ data: order, types: orderTypes, primaryType: "Order" });
}

/** Unit price at `timestamp`, rounded like the exchange does. */
export function unitPriceAt(order: Order, timestamp: bigint): bigint {
  const { startPrice, endPrice, startTime, endTime } = order;
  if (startPrice === endPrice || timestamp <= startTime) return startPrice;
  const elapsed = (timestamp > endTime ? endTime : timestamp) - startTime;
  const duration = endTime - startTime;
  return startPrice > endPrice
    ? startPrice - ((startPrice - endPrice) * elapsed) / duration
    : startPrice + ((endPrice - startPrice) * elapsed) / duration;
}

/** A local account, or a wallet client that has an account. */
export type Signer = LocalAccount | WalletClient;

export interface ExchangeRef {
  chainId: number;
  exchange: Address;
}

export async function signOrder(signer: Signer, ref: ExchangeRef, order: Order): Promise<SignedOrder> {
  const signature = await signTypedData(signer, {
    domain: exchangeDomain(ref.chainId, ref.exchange),
    types: orderTypes,
    primaryType: "Order",
    message: order,
  });
  return { order, signature, batchProof: [] };
}

/** Sign many orders with one signature. Every order can still be filled and cancelled on its own. */
export async function signOrders(
  signer: Signer,
  ref: ExchangeRef,
  orders: readonly Order[],
): Promise<SignedOrder[]> {
  if (orders.length === 1) return [await signOrder(signer, ref, orders[0]!)];
  const tree = new MerkleTree(orders.map(hashOrder));
  const signature = await signTypedData(signer, {
    domain: exchangeDomain(ref.chainId, ref.exchange),
    types: batchTypes,
    primaryType: "OrderBatch",
    message: { root: tree.root },
  });
  return orders.map((order, i) => ({ order, signature, batchProof: tree.proof(i) }));
}

// viem's generics don't survive the union of the two signers
export async function signTypedData(signer: Signer, data: any): Promise<Hex> {
  if ("getAddresses" in signer) {
    const account: Account | undefined = signer.account;
    if (!account) throw new Error("wallet client has no account");
    return signer.signTypedData({ ...data, account });
  }
  return signer.signTypedData(data);
}
