# Auctions

1. The seller signs `AuctionTerms` and approves the auction house for the token. No transaction besides the approval.
2. The first bidder calls `openAuction` with the terms and a bid of at least `reservePrice`. The token moves into the
   auction house and the clock starts. A signature opens one auction.
3. Others call `bid`. Each bid has to beat the last by `minIncrementBps`. The previous leader's ETH goes to their pool
   balance. A bid in the last `extension` seconds (15 minutes if you use the SDK's default) moves the end.
4. After the end anyone can call `settle`.

Bids are in ETH, from `msg.value`, the pool, or both. Leaders can raise their own bid and only pay the difference.

## Things to know

- Terms can be taken back with `voidTerms`, or with `cancelAll` on the exchange, until the first bid. After that the
  auction runs to its end. There is no way to cancel it, for the owner of the contracts neither.
- `openBefore` is the deadline for the first bid, not the end of the auction.
- The protocol fee is fixed when the auction opens. The royalty is looked up at the end. If both together would go
  over `maxFeeBps` the royalty is cut.
- If the winner can't receive the token the seller is paid anyway. The token waits in `heldLots` until the winner
  calls `claimLot`.
- `pause` only stops new auctions. A paused auction would go on ticking without anyone being able to bid.
- A token can have an ask on the exchange and signed terms at the same time. Whatever comes first wins.
