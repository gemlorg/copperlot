import type { Address, TypedDataDomain } from "viem";

// Field order matters, it has to be the one in OrderHash.sol and AuctionTypes.sol.

export const orderTypes = {
  Order: [
    { name: "side", type: "uint8" },
    { name: "tokenKind", type: "uint8" },
    { name: "matchKind", type: "uint8" },
    { name: "maker", type: "address" },
    { name: "taker", type: "address" },
    { name: "collection", type: "address" },
    { name: "identifier", type: "uint256" },
    { name: "currency", type: "address" },
    { name: "startPrice", type: "uint256" },
    { name: "endPrice", type: "uint256" },
    { name: "amount", type: "uint128" },
    { name: "startTime", type: "uint64" },
    { name: "endTime", type: "uint64" },
    { name: "maxFeeBps", type: "uint16" },
    { name: "group", type: "bytes32" },
    { name: "counter", type: "uint256" },
    { name: "salt", type: "uint256" },
  ],
} as const;

export const batchTypes = {
  OrderBatch: [{ name: "root", type: "bytes32" }],
} as const;

export const auctionTypes = {
  AuctionTerms: [
    { name: "tokenKind", type: "uint8" },
    { name: "seller", type: "address" },
    { name: "collection", type: "address" },
    { name: "tokenId", type: "uint256" },
    { name: "amount", type: "uint128" },
    { name: "reservePrice", type: "uint128" },
    { name: "duration", type: "uint32" },
    { name: "extension", type: "uint32" },
    { name: "minIncrementBps", type: "uint16" },
    { name: "maxFeeBps", type: "uint16" },
    { name: "startTime", type: "uint64" },
    { name: "openBefore", type: "uint64" },
    { name: "counter", type: "uint256" },
    { name: "salt", type: "uint256" },
  ],
} as const;

export function exchangeDomain(chainId: number, exchange: Address) {
  return {
    name: "Copperlot Exchange",
    version: "1",
    chainId,
    verifyingContract: exchange,
  } as const satisfies TypedDataDomain;
}

export function auctionDomain(chainId: number, auctionHouse: Address) {
  return {
    name: "Copperlot Auctions",
    version: "1",
    chainId,
    verifyingContract: auctionHouse,
  } as const satisfies TypedDataDomain;
}
