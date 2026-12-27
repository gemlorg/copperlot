# Orders

An order is a signed `Order` struct (`src/lib/OrderTypes.sol`). Nothing is on chain until somebody fills it, or its
maker cancels it.

## Fields worth explaining

| Field                     |                                                                                                                                                             |
| ------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `matchKind`, `identifier` | `Exact`: the token id. `Collection`: any token, `identifier` is ignored. `Criteria`: `identifier` is a merkle root over token ids. Asks are always `Exact`. |
| `currency`                | Zero address is ETH. An ETH bid is paid from the maker's balance in `CopperlotPool`. ERC-20s have to be on the list in `FeeRegistry`.                       |
| `startPrice`, `endPrice`  | Per unit. Linear between `startTime` and `endTime`, asks can only go down and bids only up.                                                                 |
| `amount`                  | Units in total. An ERC-721 token is one unit, so a collection bid with `amount` 3 buys three tokens.                                                        |
| `maxFeeBps`               | For asks: the sale reverts if protocol fee and royalty add up to more. Sellers who accept a bid pass `minProceeds` instead.                                 |
| `group`                   | Orders of one maker with the same non-zero group exclude each other. The first one that is filled wins and can go on filling.                               |
| `counter`                 | Has to be the maker's counter on the exchange, see below.                                                                                                   |

## Lifecycle

```
signed ──fillAsk / acceptBid──▶ partly filled ──▶ filled
   │                                │
   └──────── cancel / cancelAll ────┴──▶ dead
```

- `cancel` takes the full orders and kills them one by one.
- `cancelAll` raises the caller's counter. Every order and all auction terms signed with the old counter are dead.
  This is the panic button: it costs the same no matter how many signatures are out there.
- Cancelling works while the exchange is paused.
- Cancelling the winner of a group does not bring the rest of the group back.

## Criteria bids

Leaves are `keccak256(abi.encode(tokenId))`, pairs are sorted before hashing. Build them with `TokenSet` from the SDK
and store the ids next to the bid, whoever accepts it needs them for the proof.

## Batches

`signOrders` in the SDK puts order hashes into a merkle tree and signs `OrderBatch(bytes32 root)`. The proof goes in
`SignedOrder.batchProof`. Wallets only show the root, so UIs should list what is in it.

## Fees

`FeeRegistry.quote` returns the protocol fee and the royalty for a sale. The royalty is what the collection reports
for the token through ERC-2981, at most 10%, unless the collection's owner has set an override in the registry.
Collections that revert or return garbage have no royalty.

## ETH

Payouts are sent with a gas limit. If the receiver doesn't take the ETH it is credited in the pool, where the receiver
can withdraw it to another address.

One pool balance can back many bids. A bid that isn't funded when somebody accepts it just reverts. That also means a
refund from an auction can bring older bids back to life, cancel the ones you don't want anymore.
