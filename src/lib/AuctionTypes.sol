// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {TokenKind} from "./OrderTypes.sol";

/// @dev What a seller signs. Same layout rule as `Order`: static fields only, one word each.
struct AuctionTerms {
    TokenKind tokenKind;
    address seller;
    address collection;
    uint256 tokenId;
    uint128 amount;
    // Lowest first bid, in total for all units
    uint128 reservePrice;
    // Runs from the first bid
    uint32 duration;
    // A bid in the last `extension` seconds moves the end to `extension` seconds from then
    uint32 extension;
    uint16 minIncrementBps;
    uint16 maxFeeBps;
    // The first bid has to come in this window
    uint64 startTime;
    uint64 openBefore;
    // Counter of the seller on the exchange, so `cancelAll` there covers auctions too
    uint256 counter;
    uint256 salt;
}

struct Auction {
    address seller;
    uint64 endTime;
    uint32 extension;
    address bidder;
    uint16 minIncrementBps;
    uint16 maxFeeBps;
    // Protocol fee at the time the auction opened
    uint16 feeBps;
    TokenKind tokenKind;
    address collection;
    uint256 tokenId;
    uint128 amount;
    uint128 highestBid;
}

/// @dev A lot that was sold but could not be delivered.
struct HeldLot {
    address winner;
    TokenKind tokenKind;
    address collection;
    uint256 tokenId;
    uint128 amount;
}

library AuctionTermsHash {
    bytes32 internal constant TYPEHASH = keccak256(
        "AuctionTerms(uint8 tokenKind,address seller,address collection,uint256 tokenId,uint128 amount,uint128 reservePrice,uint32 duration,uint32 extension,uint16 minIncrementBps,uint16 maxFeeBps,uint64 startTime,uint64 openBefore,uint256 counter,uint256 salt)"
    );

    function hash(
        AuctionTerms calldata terms
    ) internal pure returns (bytes32 result) {
        bytes32 typeHash = TYPEHASH;
        assembly ("memory-safe") {
            let m := mload(0x40)
            mstore(m, typeHash)
            calldatacopy(add(m, 0x20), terms, 0x1c0) // 14 words
            result := keccak256(m, 0x1e0)
        }
    }
}
