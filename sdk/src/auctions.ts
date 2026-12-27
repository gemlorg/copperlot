import { hashStruct, type Address, type Hex } from "viem";
import { randomSalt, signTypedData, type Signer } from "./orders.js";
import { auctionDomain, auctionTypes } from "./typedData.js";
import { TokenKind, type AuctionTerms, type SignedTerms } from "./types.js";

const DAY = 24 * 60 * 60;

export interface TermsParams {
  seller: Address;
  collection: Address;
  tokenId: bigint;
  tokenKind?: TokenKind;
  amount?: bigint;
  /** In total for all units, unlike order prices. */
  reservePrice: bigint;
  maxFeeBps: number;
  duration?: number;
  extension?: number;
  minIncrementBps?: number;
  startTime?: bigint;
  openBefore?: bigint;
  /** The seller's counter on the exchange. */
  counter: bigint;
  salt?: bigint;
}

export function buildTerms(p: TermsParams): AuctionTerms {
  const startTime = p.startTime ?? BigInt(Math.floor(Date.now() / 1000));
  const terms: AuctionTerms = {
    tokenKind: p.tokenKind ?? TokenKind.ERC721,
    seller: p.seller,
    collection: p.collection,
    tokenId: p.tokenId,
    amount: p.amount ?? 1n,
    reservePrice: p.reservePrice,
    duration: p.duration ?? DAY,
    extension: p.extension ?? 600,
    minIncrementBps: p.minIncrementBps ?? 500,
    maxFeeBps: p.maxFeeBps,
    startTime,
    openBefore: p.openBefore ?? startTime + BigInt(14 * DAY),
    counter: p.counter,
    salt: p.salt ?? randomSalt(),
  };
  if (terms.duration < 3600 || terms.duration > 30 * DAY)
    throw new Error("duration must be 1 hour to 30 days");
  if (terms.extension > 3600) throw new Error("extension can be 1 hour at most");
  if (terms.minIncrementBps < 100 || terms.minIncrementBps > 5000) {
    throw new Error("minIncrementBps must be 100 to 5000");
  }
  if (terms.openBefore <= terms.startTime) throw new Error("openBefore must be after startTime");
  return terms;
}

/** Also the id of the auction once it is open. */
export function hashTerms(terms: AuctionTerms): Hex {
  return hashStruct({ data: terms, types: auctionTypes, primaryType: "AuctionTerms" });
}

export async function signTerms(
  signer: Signer,
  ref: { chainId: number; auctionHouse: Address },
  terms: AuctionTerms,
): Promise<SignedTerms> {
  const signature = await signTypedData(signer, {
    domain: auctionDomain(ref.chainId, ref.auctionHouse),
    types: auctionTypes,
    primaryType: "AuctionTerms",
    message: terms,
  });
  return { terms, signature };
}
