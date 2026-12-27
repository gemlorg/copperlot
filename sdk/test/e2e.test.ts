// Runs the SDK against the real contracts on a local anvil. Needs `anvil` in PATH and `forge build` to have run.
import { spawn, type ChildProcess } from "node:child_process";
import { readFileSync } from "node:fs";
import {
  createPublicClient,
  createTestClient,
  createWalletClient,
  http,
  parseEther,
  zeroAddress,
  type Abi,
  type Address,
  type Hex,
} from "viem";
import { mnemonicToAccount } from "viem/accounts";
import { foundry } from "viem/chains";
import { afterAll, beforeAll, describe, expect, it, vi } from "vitest";
import {
  CopperlotClient,
  TokenKind,
  TokenSet,
  auctionHouseAbi,
  buildAsk,
  buildBid,
  buildTerms,
  feeRegistryAbi,
  poolAbi,
  signOrder,
  signOrders,
  signTerms,
  type Deployment,
} from "../src/index.js";

const port = 18_545 + (process.pid % 1000);
const transport = http(`http://127.0.0.1:${port}`);
const publicClient = createPublicClient({ chain: foundry, transport, pollingInterval: 50 });
const testClient = createTestClient({ chain: foundry, transport, mode: "anvil" });

const wallet = (addressIndex: number) =>
  createWalletClient({
    account: mnemonicToAccount("test test test test test test test test test test test junk", {
      addressIndex,
    }),
    chain: foundry,
    transport,
  });
const [admin, seller, buyer, rival] = [wallet(0), wallet(1), wallet(2), wallet(3)];
const treasury = "0x00000000000000000000000000000000000fee01";

let anvil: ChildProcess;
let deployment: Deployment;
let sdk: CopperlotClient;
let nft: Contract;
let multi: Contract;

interface Contract {
  address: Address;
  abi: Abi;
}

function artifact(name: string): { abi: Abi; bytecode: Hex } {
  const url = new URL(`../../out/${name}.sol/${name}.json`, import.meta.url);
  const json = JSON.parse(readFileSync(url, "utf8"));
  return { abi: json.abi, bytecode: json.bytecode.object };
}

async function deploy(name: string, args: unknown[] = []): Promise<Contract> {
  const { abi, bytecode } = artifact(name);
  const hash = await admin!.deployContract({ abi, bytecode, args });
  const receipt = await publicClient.waitForTransactionReceipt({ hash });
  return { address: receipt.contractAddress!, abi };
}

async function send(from: ReturnType<typeof wallet>, to: Contract, functionName: string, args: unknown[]) {
  await done(from.writeContract({ ...to, functionName, args }));
}

async function done(tx: Promise<Hex>) {
  const receipt = await publicClient.waitForTransactionReceipt({ hash: await tx });
  expect(receipt.status).toBe("success");
}

const read = (from: Contract, functionName: string, args: unknown[]) =>
  publicClient.readContract({ ...from, functionName, args });

beforeAll(async () => {
  anvil = spawn("anvil", ["--port", String(port), "--silent"], { stdio: "inherit" });
  await vi.waitFor(() => publicClient.getChainId(), { timeout: 20_000, interval: 100 });

  const owner = admin!.account.address;
  const registry = await deploy("FeeRegistry", [owner, treasury, 100]);
  const pool = await deploy("CopperlotPool", [owner]);
  const exchange = await deploy("CopperlotExchange", [owner, registry.address, pool.address]);
  const house = await deploy("CopperlotAuctionHouse", [
    owner,
    registry.address,
    pool.address,
    exchange.address,
  ]);
  await send(admin!, pool, "bootstrapSpenders", [[exchange.address, house.address]]);
  deployment = {
    chainId: foundry.id,
    exchange: exchange.address,
    auctionHouse: house.address,
    pool: pool.address,
    registry: registry.address,
  };
  sdk = new CopperlotClient(deployment, publicClient);

  nft = await deploy("MockERC721");
  multi = await deploy("MockERC1155");
  for (const who of [seller!, buyer!, rival!]) {
    for (const token of [nft, multi]) {
      await send(who, token, "setApprovalForAll", [exchange.address, true]);
      await send(who, token, "setApprovalForAll", [house.address, true]);
    }
  }
});

afterAll(() => {
  anvil?.kill();
});

describe("against anvil", () => {
  it("sells through a signed ask", async () => {
    await send(admin!, nft, "mintId", [seller!.account.address, 1n]);
    const counter = await sdk.counterOf(seller!.account.address);
    const ask = buildAsk({
      maker: seller!.account.address,
      collection: nft.address,
      tokenId: 1n,
      price: parseEther("1"),
      maxFeeBps: 100,
      counter,
      startTime: 0n,
      endTime: 2n ** 40n,
    });
    await done(sdk.buy(buyer!, await signOrder(seller!, deployment, ask)));
    expect(await read(nft, "ownerOf", [1n])).toBe(buyer!.account.address);
    expect(await publicClient.getBalance({ address: treasury })).toBe(parseEther("0.01"));
  });

  it("sweeps a batch signed once", async () => {
    await send(admin!, multi, "mint", [seller!.account.address, 1n, 10n]);
    await send(admin!, multi, "mint", [seller!.account.address, 2n, 10n]);
    const asks = [1n, 2n].map((tokenId) =>
      buildAsk({
        maker: seller!.account.address,
        collection: multi.address,
        tokenKind: TokenKind.ERC1155,
        tokenId,
        amount: 10n,
        price: parseEther("0.2"),
        endPrice: parseEther("0.1"),
        maxFeeBps: 100,
        counter: 0n,
        startTime: 0n,
        endTime: 2n ** 33n,
      }),
    );
    const signed = await signOrders(seller!, deployment, asks);
    await done(
      sdk.sweep(
        buyer!,
        signed.map((ask) => ({ ask, units: 4n })),
        8n,
      ),
    );
    expect(await read(multi, "balanceOf", [buyer!.account.address, 2n])).toBe(4n);
  });

  it("fills a criteria bid from the pool", async () => {
    await send(admin!, nft, "mintId", [seller!.account.address, 21n]);
    await done(sdk.deposit(buyer!, parseEther("3")));
    const accepts = new TokenSet([20n, 21n, 22n]);
    const bid = buildBid({
      maker: buyer!.account.address,
      collection: nft.address,
      accepts,
      amount: 3n,
      price: parseEther("1"),
      counter: 0n,
      startTime: 0n,
      endTime: 2n ** 40n,
    });
    const signed = await signOrder(buyer!, deployment, bid);
    const minProceeds = await sdk.quoteProceeds(bid, 21n);
    expect(minProceeds).toBe(parseEther("0.99"));
    await done(
      sdk.acceptBid(seller!, signed, { tokenId: 21n, criteriaProof: accepts.proof(21n), minProceeds }),
    );
    expect(await read(nft, "ownerOf", [21n])).toBe(buyer!.account.address);
  });

  it("cancels", async () => {
    const order = buildBid({
      maker: rival!.account.address,
      collection: nft.address,
      accepts: "collection",
      price: 1n,
      counter: 0n,
    });
    await done(sdk.cancel(rival!, [order]));
    await done(sdk.cancelAll(rival!));
    expect(await sdk.counterOf(rival!.account.address)).toBe(1n);
  });

  it("runs an auction from signed terms", async () => {
    await send(admin!, nft, "mintId", [seller!.account.address, 30n]);
    const terms = buildTerms({
      seller: seller!.account.address,
      collection: nft.address,
      tokenId: 30n,
      reservePrice: parseEther("1"),
      maxFeeBps: 100,
      counter: 0n,
      startTime: 0n,
      openBefore: 2n ** 40n,
    });
    const signed = await signTerms(seller!, deployment, terms);
    const { hash, auctionId } = await sdk.openAuction(buyer!, signed, parseEther("1"));
    await done(Promise.resolve(hash));

    await done(sdk.bid(rival!, auctionId, parseEther("2")));
    const balance = await publicClient.readContract({
      address: deployment.pool,
      abi: poolAbi,
      functionName: "balanceOf",
      args: [buyer!.account.address],
    });
    expect(balance).toBe(parseEther("3")); // 2 left from the bid above, and the refund

    await testClient.increaseTime({ seconds: 86_400 });
    await testClient.mine({ blocks: 1 });
    await done(sdk.settle(buyer!, auctionId));
    expect(await read(nft, "ownerOf", [30n])).toBe(rival!.account.address);
  });
});
