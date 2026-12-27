import { concat, encodeAbiParameters, keccak256, zeroAddress, type Hex } from "viem";
import { privateKeyToAccount } from "viem/accounts";
import { describe, expect, it } from "vitest";
import {
  MatchKind,
  MerkleTree,
  TokenKind,
  TokenSet,
  buildAsk,
  buildBid,
  signOrders,
  unitPriceAt,
} from "../src/index.js";

const maker = "0x00000000000000000000000000000000000000a1";
const collection = "0x00000000000000000000000000000000000000c1";
const base = { maker, collection, counter: 0n, startTime: 1000n, endTime: 2000n } as const;

function leafOf(id: bigint): Hex {
  return keccak256(encodeAbiParameters([{ type: "uint256" }], [id]));
}

function rootFrom(leaf: Hex, proof: readonly Hex[]): Hex {
  return proof.reduce(
    (node, s) => keccak256(BigInt(node) < BigInt(s) ? concat([node, s]) : concat([s, node])),
    leaf,
  );
}

describe("buildAsk / buildBid", () => {
  it("fills in defaults", () => {
    const ask = buildAsk({ ...base, tokenId: 5n, price: 10n, maxFeeBps: 300 });
    expect(ask).toMatchObject({
      endPrice: 10n,
      amount: 1n,
      currency: zeroAddress,
      matchKind: MatchKind.Exact,
    });
    expect(ask.salt).toBeGreaterThan(0n);
  });

  it("maps what a bid accepts", () => {
    const set = new TokenSet([1n, 2n]);
    expect(buildBid({ ...base, price: 1n, accepts: 0n }).matchKind).toBe(MatchKind.Exact);
    expect(buildBid({ ...base, price: 1n, accepts: "collection" }).matchKind).toBe(MatchKind.Collection);
    expect(buildBid({ ...base, price: 1n, accepts: set })).toMatchObject({
      matchKind: MatchKind.Criteria,
      identifier: set.identifier,
    });
  });

  it("rejects orders the exchange would reject", () => {
    expect(() => buildAsk({ ...base, tokenId: 1n, price: 1n, endPrice: 2n, maxFeeBps: 0 })).toThrow(
      /go down/,
    );
    expect(() => buildBid({ ...base, accepts: "collection", price: 2n, endPrice: 1n })).toThrow(/go up/);
    expect(() => buildAsk({ ...base, tokenId: 1n, price: 1n, amount: 2n, maxFeeBps: 0 })).toThrow(/ERC-721/);
    expect(() => buildAsk({ ...base, tokenId: 1n, price: 0n, maxFeeBps: 0 })).toThrow(/positive/);
    buildAsk({ ...base, tokenId: 1n, price: 1n, amount: 2n, maxFeeBps: 0, tokenKind: TokenKind.ERC1155 });
  });
});

describe("unitPriceAt", () => {
  it("interpolates and rounds for the maker", () => {
    const ask = buildAsk({ ...base, tokenId: 1n, price: 100n, endPrice: 90n, maxFeeBps: 0 });
    expect(unitPriceAt(ask, 0n)).toBe(100n);
    expect(unitPriceAt(ask, 1099n)).toBe(100n);
    expect(unitPriceAt(ask, 1100n)).toBe(99n);
    expect(unitPriceAt(ask, 9999n)).toBe(90n);
    const bid = buildBid({ ...base, accepts: "collection", price: 90n, endPrice: 100n });
    expect(unitPriceAt(bid, 1199n)).toBe(91n);
  });
});

describe("merkle", () => {
  it("proves every leaf for all small sizes", () => {
    for (let n = 1; n <= 17; n++) {
      const leaves = Array.from({ length: n }, (_, i) => leafOf(BigInt(i)));
      const tree = new MerkleTree(leaves);
      leaves.forEach((leaf, i) => expect(rootFrom(leaf, tree.proof(i))).toBe(tree.root));
    }
  });

  it("token sets ignore order and duplicates", () => {
    expect(new TokenSet([3n, 1n, 2n, 3n]).identifier).toBe(new TokenSet([1n, 2n, 3n]).identifier);
    expect(() => new TokenSet([])).toThrow();
    expect(() => new TokenSet([1n]).proof(2n)).toThrow(/not in the set/);
  });
});

describe("signOrders", () => {
  const signer = privateKeyToAccount(`0x${"11".repeat(32)}`);
  const ref = { chainId: 1, exchange: collection } as const;
  const make = (id: bigint) => buildAsk({ ...base, tokenId: id, price: 1n, maxFeeBps: 0 });

  it("uses one signature for a batch and none of the batch path for a single order", async () => {
    const [a, b, c] = await signOrders(signer, ref, [make(1n), make(2n), make(3n)]);
    expect(a!.signature).toBe(b!.signature);
    expect(c!.batchProof.length).toBeGreaterThan(0);
    const [single] = await signOrders(signer, ref, [make(1n)]);
    expect(single!.batchProof).toEqual([]);
  });
});
