import type { Address, Hex } from "viem";

// Order, SignedOrder and AuctionTerms are type aliases because viem does not accept interfaces as contract args.

export const Side = { Ask: 0, Bid: 1 } as const;
export type Side = (typeof Side)[keyof typeof Side];

export const TokenKind = { ERC721: 0, ERC1155: 1 } as const;
export type TokenKind = (typeof TokenKind)[keyof typeof TokenKind];

export const MatchKind = { Exact: 0, Collection: 1, Criteria: 2 } as const;
export type MatchKind = (typeof MatchKind)[keyof typeof MatchKind];

/** Mirrors `Order` in src/lib/OrderTypes.sol. Prices are per unit, times are unix seconds. */
export type Order = {
  side: Side;
  tokenKind: TokenKind;
  matchKind: MatchKind;
  maker: Address;
  taker: Address;
  collection: Address;
  identifier: bigint;
  currency: Address;
  startPrice: bigint;
  endPrice: bigint;
  amount: bigint;
  startTime: bigint;
  endTime: bigint;
  maxFeeBps: number;
  group: Hex;
  counter: bigint;
  salt: bigint;
};

export type SignedOrder = {
  order: Order;
  signature: Hex;
  batchProof: readonly Hex[];
};

/** Mirrors `AuctionTerms` in src/lib/AuctionTypes.sol. */
export type AuctionTerms = {
  tokenKind: TokenKind;
  seller: Address;
  collection: Address;
  tokenId: bigint;
  amount: bigint;
  reservePrice: bigint;
  duration: number;
  extension: number;
  minIncrementBps: number;
  maxFeeBps: number;
  startTime: bigint;
  openBefore: bigint;
  counter: bigint;
  salt: bigint;
};

export interface SignedTerms {
  terms: AuctionTerms;
  signature: Hex;
}

export interface Deployment {
  chainId: number;
  exchange: Address;
  auctionHouse: Address;
  pool: Address;
  registry: Address;
  lens?: Address;
}
