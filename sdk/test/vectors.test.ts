// Keeps test/fixtures/sdk-vectors.json in step with the SDK. test/SdkVectors.t.sol replays the file against the
// contracts. After a change on purpose: UPDATE_VECTORS=1 npm run test:unit
import { existsSync, readFileSync, writeFileSync } from "node:fs";
import { encodeFunctionData, zeroAddress } from "viem";
import { mnemonicToAccount } from "viem/accounts";
import { expect, it } from "vitest";
import {
  TokenKind,
  TokenSet,
  auctionHouseAbi,
  buildAsk,
  buildBid,
  buildTerms,
  exchangeAbi,
  hashOrder,
  hashTerms,
  signOrder,
  signOrders,
  signTerms,
} from "../src/index.js";

const file = new URL("../../test/fixtures/sdk-vectors.json", import.meta.url);
const maker = mnemonicToAccount("test test test test test test test test test test test junk");
const ref = {
  chainId: 31337,
  exchange: "0x00000000000000000000000000000000000e0001",
  auctionHouse: "0x00000000000000000000000000000000000e0002",
} as const;
const erc721 = "0x00000000000000000000000000000000000e0003";
const erc1155 = "0x00000000000000000000000000000000000e0004";
const startTime = 1_750_000_000n;

it("matches the checked in vectors", async () => {
  const common = { maker: maker.address, counter: 0n, startTime, collection: erc721 } as const;

  const ask = buildAsk({ ...common, tokenId: 1n, price: 10n ** 18n, maxFeeBps: 250, salt: 1n });
  const batch = [2n, 3n, 4n].map((tokenId) =>
    buildAsk({ ...common, tokenId, price: 10n ** 17n * tokenId, maxFeeBps: 250, salt: tokenId }),
  );
  const set = new TokenSet([11n, 12n, 15n, 40n, 41n]);
  const bid = buildBid({ ...common, accepts: set, price: 5n * 10n ** 17n, amount: 2n, salt: 5n });
  const terms = buildTerms({
    seller: maker.address,
    collection: erc1155,
    tokenKind: TokenKind.ERC1155,
    tokenId: 7n,
    amount: 25n,
    reservePrice: 10n ** 18n,
    maxFeeBps: 250,
    startTime,
    counter: 0n,
    salt: 6n,
  });

  const signedBatch = await signOrders(maker, ref, batch);
  const signedTerms = await signTerms(maker, ref, terms);
  const vectors = {
    maker: maker.address,
    timestamp: Number(startTime),
    askHash: hashOrder(ask),
    termsHash: hashTerms(terms),
    buy: encodeFunctionData({
      abi: exchangeAbi,
      functionName: "buy",
      args: [await signOrder(maker, ref, ask), 1n, zeroAddress],
    }),
    sweep: encodeFunctionData({
      abi: exchangeAbi,
      functionName: "sweep",
      args: [signedBatch.map((signed) => ({ ask: signed, units: 1n })), zeroAddress, 3n],
    }),
    acceptBid: encodeFunctionData({
      abi: exchangeAbi,
      functionName: "acceptBid",
      args: [await signOrder(maker, ref, bid), 15n, 1n, set.proof(15n), 0n],
    }),
    openAuction: encodeFunctionData({
      abi: auctionHouseAbi,
      functionName: "openAuction",
      args: [signedTerms.terms, signedTerms.signature, 10n ** 18n],
    }),
  };

  if (process.env.UPDATE_VECTORS || !existsSync(file))
    writeFileSync(file, JSON.stringify(vectors, null, 2) + "\n");
  expect(vectors).toEqual(JSON.parse(readFileSync(file, "utf8")));
});
