// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {EIP712} from "solady/utils/EIP712.sol";
import {MerkleProofLib} from "solady/utils/MerkleProofLib.sol";
import {SignatureCheckerLib} from "solady/utils/SignatureCheckerLib.sol";
import {ICopperlotExchange} from "../interfaces/ICopperlotExchange.sol";
import {OrderHash} from "../lib/OrderHash.sol";
import {MatchKind, Order, Side, SignedOrder, TokenKind} from "../lib/OrderTypes.sol";

/// @title OrderBook
/// @notice State of signed orders: how much of them is filled, and what their makers took back.
abstract contract OrderBook is ICopperlotExchange, EIP712 {
    struct OrderStatus {
        uint128 filled;
        bool cancelled;
    }

    /// @notice Order hash => status
    mapping(bytes32 => OrderStatus) public orderStatus;

    /// @notice Orders and auction terms carry the counter of their maker, see `cancelAll`
    mapping(address => uint256) public counterOf;

    /// @notice maker => group => hash of the order that was filled first
    mapping(address => mapping(bytes32 => bytes32)) public groupWinner;

    /// @notice Cancel single orders. Works on orders that are partly filled, expired or not even started.
    function cancel(
        Order[] calldata orders
    ) external {
        for (uint256 i; i < orders.length; ++i) {
            if (orders[i].maker != msg.sender) revert NotMaker();
            bytes32 orderHash = OrderHash.hash(orders[i]);
            orderStatus[orderHash].cancelled = true;
            emit OrderCancelled(orderHash, msg.sender);
        }
    }

    /// @notice Cancel everything the caller has signed so far, auction terms included.
    function cancelAll() external returns (uint256 counter) {
        unchecked {
            counter = ++counterOf[msg.sender];
        }
        emit CounterIncremented(msg.sender, counter);
    }

    function hashOrder(
        Order calldata order
    ) external pure returns (bytes32) {
        return OrderHash.hash(order);
    }

    function domainSeparator() external view returns (bytes32) {
        return _domainSeparator();
    }

    /// @dev Checks everything about an order that doesn't depend on the token, and books `units` as filled.
    function _fill(
        SignedOrder calldata signed,
        Side side,
        address filler,
        uint256 units
    ) internal returns (bytes32 orderHash) {
        Order calldata order = signed.order;
        if (order.side != side) revert WrongSide();
        if (block.timestamp < order.startTime || block.timestamp >= order.endTime) revert OrderNotActive();
        if (order.taker != address(0) && order.taker != filler) revert NotTaker();
        if (units == 0) revert BadUnits();
        if (order.tokenKind == TokenKind.ERC721) {
            // One token is one unit. Only collection and criteria bids can ask for several.
            if (units != 1) revert BadUnits();
            if (order.matchKind == MatchKind.Exact && order.amount != 1) revert BadUnits();
        }

        orderHash = OrderHash.hash(order);
        OrderStatus storage status = orderStatus[orderHash];
        if (status.cancelled) revert OrderIsCancelled();

        uint256 filled = status.filled;
        // An order that is partly filled has been through this already, no need to pay for ecrecover again.
        if (filled == 0) _authorize(signed, orderHash);

        if (units > order.amount - filled) revert NotEnoughUnits();
        unchecked {
            status.filled = uint128(filled + units);
        }
    }

    function _authorize(
        SignedOrder calldata signed,
        bytes32 orderHash
    ) private {
        Order calldata order = signed.order;
        address maker = order.maker;

        if (order.counter != counterOf[maker]) revert StaleCounter();

        if (order.group != bytes32(0)) {
            if (groupWinner[maker][order.group] != bytes32(0)) revert GroupAlreadyFilled();
            groupWinner[maker][order.group] = orderHash;
        }

        bytes32 structHash = orderHash;
        if (signed.batchProof.length != 0) {
            // Orders hash 18 words and nodes 2, so a node can't be passed off as an order.
            structHash = OrderHash.hashBatch(_processProof(signed.batchProof, orderHash));
        }
        if (!SignatureCheckerLib.isValidSignatureNowCalldata(
                maker, _hashTypedData(structHash), signed.signature
            )) {
            revert BadSignature();
        }
    }

    function _checkMatch(
        Order calldata order,
        uint256 tokenId,
        bytes32[] calldata proof
    ) internal pure {
        if (order.matchKind == MatchKind.Exact) {
            if (tokenId != order.identifier) revert TokenNotAccepted();
        } else if (order.matchKind == MatchKind.Criteria) {
            bytes32 leaf = keccak256(abi.encode(tokenId));
            if (!MerkleProofLib.verifyCalldata(proof, bytes32(order.identifier), leaf)) {
                revert TokenNotAccepted();
            }
        }
    }

    /// @dev Price of one unit right now. Only valid while the order is active, so `endTime > startTime`.
    /// Rounds in favour of the maker on both sides.
    function _unitPrice(
        Order calldata order
    ) internal view returns (uint256) {
        uint256 startPrice = order.startPrice;
        uint256 endPrice = order.endPrice;
        if (startPrice == endPrice) return startPrice;

        uint256 elapsed = block.timestamp - order.startTime;
        uint256 duration = order.endTime - order.startTime;
        if (order.side == Side.Ask) {
            if (endPrice > startPrice) revert BadPriceRange();
            return startPrice - (startPrice - endPrice) * elapsed / duration;
        }
        if (endPrice < startPrice) revert BadPriceRange();
        return startPrice + (endPrice - startPrice) * elapsed / duration;
    }

    /// @dev Root of a merkle tree with sorted pairs, the same trees MerkleProofLib verifies.
    function _processProof(
        bytes32[] calldata proof,
        bytes32 leaf
    ) private pure returns (bytes32 root) {
        root = leaf;
        assembly ("memory-safe") {
            let end := add(proof.offset, shl(5, proof.length))
            for { let o := proof.offset } lt(o, end) { o := add(o, 0x20) } {
                let sibling := calldataload(o)
                let s := shl(5, gt(root, sibling))
                mstore(s, root)
                mstore(xor(s, 0x20), sibling)
                root := keccak256(0x00, 0x40)
            }
        }
    }

    function _domainNameAndVersion()
        internal
        pure
        override
        returns (string memory name, string memory version)
    {
        name = "Copperlot Exchange";
        version = "1";
    }
}
