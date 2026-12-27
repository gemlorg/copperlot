// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

enum Side {
    Ask,
    Bid
}

enum TokenKind {
    ERC721,
    ERC1155
}

enum MatchKind {
    // `identifier` is the token id
    Exact,
    // any token of the collection, `identifier` is ignored
    Collection,
    // `identifier` is the root of a merkle tree over the accepted token ids
    Criteria
}

/// @dev Every field is a static type and takes one word. `OrderHash` depends on it, and on the order of fields.
struct Order {
    Side side;
    TokenKind tokenKind;
    MatchKind matchKind;
    address maker;
    // Only this address can fill the order, zero for anyone
    address taker;
    address collection;
    uint256 identifier;
    // Zero is ETH. For bids that is ETH from the maker's pool balance
    address currency;
    // Prices are per unit. The price moves linearly from start to end: down for asks, up for bids
    uint256 startPrice;
    uint256 endPrice;
    uint128 amount;
    uint64 startTime;
    uint64 endTime;
    // Most the maker of an ask gives up in protocol fee and royalty together. Not used for bids
    uint16 maxFeeBps;
    // Orders of a maker sharing a non-zero group exclude each other, the first to be filled wins
    bytes32 group;
    uint256 counter;
    uint256 salt;
}

struct SignedOrder {
    Order order;
    bytes signature;
    // Path to the signed root if the order was signed as part of a batch, else empty
    bytes32[] batchProof;
}

struct SweepItem {
    SignedOrder ask;
    uint256 units;
}
