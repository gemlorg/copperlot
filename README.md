# Copperlot

Contracts and SDK for an NFT marketplace where orders are signed off chain and only sales touch the chain.

> **Not audited and not for production use.** Nobody outside of this repo has reviewed the code. Don't put real
> funds behind it.

What it does:

- Asks and bids for ERC-721 and ERC-1155, signed with EIP-712 (EOAs and ERC-1271 wallets)
- Bids for one token, any token of a collection, or any token of a set (a trait, for example)
- Partial fills, prices that move over time, private orders, groups of orders where only one can fill
- One signature for many orders, and `sweep` to buy many asks in one transaction
- Timed auctions that need no transaction from the seller
- Protocol fee and ERC-2981 royalties, with an upper limit the seller signs

## Setup

You need [Foundry](https://getfoundry.sh) (v1.5.1 is what CI runs) and Node 20 or newer. `forge` and `anvil` have
to be in your `PATH`.

```sh
git submodule update --init   # not --recursive, the nested ones are not needed
npm ci
forge build
```

## Tests

```sh
forge test            # contracts: unit, fuzz, invariants
npm test -w sdk       # SDK, includes an end to end run against anvil. Needs `forge build` first
npm run lint          # solhint, forge fmt, prettier
make snapshot-check   # gas, `make snapshot` to update
```

`npm test` in the root runs both test suites. `make coverage` and `make slither` (if you have Slither) work too.

## Layout

```
src/
  CopperlotExchange.sol      asks, bids, sweep
  CopperlotAuctionHouse.sol  auctions, holds the lot and the leading bid while one is running
  CopperlotPool.sol          ETH balances: backs bids, takes refunds and payouts that bounced
  FeeRegistry.sol            protocol fee, royalties, accepted ERC-20s
  base/                      order state and validation, moving tokens and ETH
  lib/                       structs and their EIP-712 hashes
  periphery/                 CopperlotLens, order state for UIs
  deprecated/                EscrowListings, the first version. Kept for reference
sdk/                         TypeScript SDK (viem)
script/                      deployment
docs/                        orders.md, auctions.md
```

The exchange and the auction house are registered as spenders in the pool and can move the balances in it.
The auction house reads the counters of the exchange, so one `cancelAll` covers both.

## SDK

```ts
import { CopperlotClient, buildAsk, signOrder } from "@copperlot/sdk";

const copperlot = new CopperlotClient(deployment, publicClient);

const ask = buildAsk({
  maker: seller.account.address,
  collection,
  tokenId: 42n,
  price: parseEther("1.5"),
  maxFeeBps: 600, // protocol fee and royalty together
  counter: await copperlot.counterOf(seller.account.address),
});
const signed = await signOrder(seller, deployment, ask);

await copperlot.buy(buyer, signed);
```

The package isn't published. After a contract change run `make abi`, and if the hashes changed on purpose
`UPDATE_VECTORS=1 npm run test:unit -w sdk`.

## Deploying

Copy `.env.example` to `.env`, fill it in, then

```sh
source .env
forge script script/Deploy.s.sol --rpc-url $RPC_URL --broadcast --account <keystore account>
```

`OWNER` has to call `acceptOwnership` on the four ownable contracts afterwards. There are no public
deployments.

## License

MIT
