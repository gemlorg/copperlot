// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Order} from "./OrderTypes.sol";

library OrderHash {
    bytes32 internal constant ORDER_TYPEHASH = keccak256(
        "Order(uint8 side,uint8 tokenKind,uint8 matchKind,address maker,address taker,address collection,uint256 identifier,address currency,uint256 startPrice,uint256 endPrice,uint128 amount,uint64 startTime,uint64 endTime,uint16 maxFeeBps,bytes32 group,uint256 counter,uint256 salt)"
    );

    bytes32 internal constant BATCH_TYPEHASH = keccak256("OrderBatch(bytes32 root)");

    /// @dev Same as keccak256(abi.encode(ORDER_TYPEHASH, order)), without unpacking 17 fields to memory one by one.
    function hash(
        Order calldata order
    ) internal pure returns (bytes32 result) {
        bytes32 typeHash = ORDER_TYPEHASH;
        assembly ("memory-safe") {
            let m := mload(0x40)
            mstore(m, typeHash)
            calldatacopy(add(m, 0x20), order, 0x220) // 17 words
            result := keccak256(m, 0x240)
        }
    }

    function hashBatch(
        bytes32 root
    ) internal pure returns (bytes32 result) {
        bytes32 typeHash = BATCH_TYPEHASH;
        assembly ("memory-safe") {
            mstore(0x00, typeHash)
            mstore(0x20, root)
            result := keccak256(0x00, 0x40)
        }
    }
}
