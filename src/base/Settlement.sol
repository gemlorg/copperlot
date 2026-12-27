// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import {IERC1155} from "@openzeppelin/contracts/token/ERC1155/IERC1155.sol";
import {SafeTransferLib} from "solady/utils/SafeTransferLib.sol";
import {ICopperlotPool} from "../interfaces/ICopperlotPool.sol";
import {IFeeRegistry} from "../interfaces/IFeeRegistry.sol";
import {TokenKind} from "../lib/OrderTypes.sol";

/// @notice Moving tokens and ETH, shared by everything that settles a sale.
abstract contract Settlement {
    error ZeroAddress();

    IFeeRegistry public immutable registry;
    ICopperlotPool public immutable pool;

    uint256 internal constant BPS = 10_000;

    constructor(
        IFeeRegistry registry_,
        ICopperlotPool pool_
    ) {
        if (address(registry_) == address(0) || address(pool_) == address(0)) revert ZeroAddress();
        registry = registry_;
        pool = pool_;
    }

    /// @dev Never reverts because of the receiver. What it doesn't take is credited to it in the pool.
    function _payEth(
        address to,
        uint256 amount
    ) internal {
        if (amount == 0) return;
        if (!SafeTransferLib.trySafeTransferETH(to, amount, SafeTransferLib.GAS_STIPEND_NO_GRIEF)) {
            pool.depositFor{value: amount}(to);
        }
    }

    /// @dev ERC-721 goes by `transferFrom`: buyers pick the recipient themselves, and it saves the callback.
    function _transferToken(
        TokenKind kind,
        address collection,
        address from,
        address to,
        uint256 tokenId,
        uint256 units
    ) internal {
        if (kind == TokenKind.ERC721) {
            IERC721(collection).transferFrom(from, to, tokenId);
        } else {
            IERC1155(collection).safeTransferFrom(from, to, tokenId, units, "");
        }
    }
}
