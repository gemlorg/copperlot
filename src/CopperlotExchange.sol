// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {ReentrancyGuard} from "solady/utils/ReentrancyGuard.sol";
import {SafeTransferLib} from "solady/utils/SafeTransferLib.sol";
import {OrderBook} from "./base/OrderBook.sol";
import {Settlement} from "./base/Settlement.sol";
import {ICopperlotPool} from "./interfaces/ICopperlotPool.sol";
import {IFeeRegistry} from "./interfaces/IFeeRegistry.sol";
import {OrderHash} from "./lib/OrderHash.sol";
import {MatchKind, Order, Side, SignedOrder, SweepItem} from "./lib/OrderTypes.sol";

/// @title CopperlotExchange
/// @notice Settles signed asks and bids for ERC-721 and ERC-1155 tokens. Tokens and money stay with their
/// owners until the sale, the exchange only needs approvals.
contract CopperlotExchange is OrderBook, Settlement, Ownable2Step, Pausable, ReentrancyGuard {
    constructor(
        address owner_,
        IFeeRegistry registry_,
        ICopperlotPool pool_
    ) Ownable(owner_) Settlement(registry_, pool_) {}

    /// @dev Pool balances arrive here on their way to the seller.
    receive() external payable {
        if (msg.sender != address(pool)) revert OnlyPool();
    }

    /// @notice Buy `units` from an ask. Reverts if there are fewer left. ETH that isn't needed comes back.
    /// @param recipient Gets the token, zero for the caller. Must be able to hold it: ERC-721s are not sent
    /// with a safe transfer.
    function buy(
        SignedOrder calldata ask,
        uint256 units,
        address recipient
    ) external payable nonReentrant whenNotPaused {
        if (recipient == address(0)) recipient = msg.sender;
        uint256 spent = _buy(ask, units, msg.sender, recipient, msg.value);
        _payEth(msg.sender, msg.value - spent);
    }

    /// @notice Buy from many asks in one go. Items that can't be filled are skipped, and items with fewer
    /// units left than asked for are filled with what is there.
    /// @param minUnits Reverts if fewer units than this are bought in total
    function sweep(
        SweepItem[] calldata items,
        address recipient,
        uint256 minUnits
    ) external payable nonReentrant whenNotPaused returns (uint256 bought) {
        if (recipient == address(0)) recipient = msg.sender;
        uint256 ethLeft = msg.value;
        for (uint256 i; i < items.length; ++i) {
            // External call to ourselves, so that a failing item is rolled back as a whole.
            try this.sweepItem(items[i], msg.sender, recipient, ethLeft) returns (
                uint256 units, uint256 spent
            ) {
                bought += units;
                ethLeft -= spent;
            } catch (bytes memory reason) {
                emit SweepItemSkipped(i, reason);
            }
        }
        if (bought < minUnits) revert SweepTooSmall(bought, minUnits);
        _payEth(msg.sender, ethLeft);
    }

    /// @dev One step of `sweep`, not for anyone else.
    function sweepItem(
        SweepItem calldata item,
        address buyer,
        address recipient,
        uint256 ethLeft
    ) external returns (uint256 units, uint256 spent) {
        if (msg.sender != address(this)) revert OnlySelf();
        Order calldata order = item.ask.order;
        uint256 left = order.amount - orderStatus[OrderHash.hash(order)].filled;
        units = item.units < left ? item.units : left;
        spent = _buy(item.ask, units, buyer, recipient, ethLeft);
    }

    /// @notice Sell into a bid. The caller has to own the token and approve the exchange.
    /// @param criteriaProof Proof that `tokenId` is one of the ids the bid accepts, for criteria bids only
    /// @param minProceeds Least the caller wants to receive after protocol fee and royalty
    function acceptBid(
        SignedOrder calldata bid,
        uint256 tokenId,
        uint256 units,
        bytes32[] calldata criteriaProof,
        uint256 minProceeds
    ) external nonReentrant whenNotPaused {
        Order calldata order = bid.order;
        bytes32 orderHash = _fill(bid, Side.Bid, msg.sender, units);
        _checkMatch(order, tokenId, criteriaProof);

        uint256 gross = _unitPrice(order) * units;
        _transferToken(order.tokenKind, order.collection, msg.sender, order.maker, tokenId, units);

        if (order.currency == address(0)) pool.pull(order.maker, gross);
        uint256 proceeds = _pay(order, gross, order.maker, msg.sender);
        if (proceeds < minProceeds) revert ProceedsTooLow(proceeds, minProceeds);

        emit OrderFilled(orderHash, order.maker, msg.sender, tokenId, units, gross);
    }

    function pause() external onlyOwner {
        _pause();
    }

    function unpause() external onlyOwner {
        _unpause();
    }

    /// @return spent ETH used, zero if the ask is priced in an ERC-20
    function _buy(
        SignedOrder calldata ask,
        uint256 units,
        address buyer,
        address recipient,
        uint256 ethLeft
    ) internal returns (uint256 spent) {
        Order calldata order = ask.order;
        if (order.matchKind != MatchKind.Exact) revert TokenNotAccepted();
        bytes32 orderHash = _fill(ask, Side.Ask, buyer, units);

        uint256 gross = _unitPrice(order) * units;
        if (order.currency == address(0)) {
            if (gross > ethLeft) revert ValueTooLow();
            spent = gross;
        }

        _transferToken(order.tokenKind, order.collection, order.maker, recipient, order.identifier, units);
        _pay(order, gross, buyer, order.maker);

        emit OrderFilled(orderHash, order.maker, buyer, order.identifier, units, gross);
    }

    /// @dev Splits `gross` between protocol, creator and seller. ETH must be here already, ERC-20s are taken
    /// from `payer` directly.
    function _pay(
        Order calldata order,
        uint256 gross,
        address payer,
        address seller
    ) internal returns (uint256 proceeds) {
        IFeeRegistry.FeeQuote memory q = registry.quote(order.collection, order.identifier, gross);
        uint256 fees = q.protocolFee + q.royalty;
        if (order.side == Side.Ask && fees * BPS > gross * order.maxFeeBps) revert FeesAboveMax();
        proceeds = gross - fees;

        address currency = order.currency;
        if (currency == address(0)) {
            _payEth(q.protocolRecipient, q.protocolFee);
            _payEth(q.royaltyReceiver, q.royalty);
            _payEth(seller, proceeds);
        } else {
            if (!registry.isCurrencyAllowed(currency)) revert CurrencyNotAllowed();
            if (q.protocolFee != 0) {
                SafeTransferLib.safeTransferFrom(currency, payer, q.protocolRecipient, q.protocolFee);
            }
            if (q.royalty != 0) {
                SafeTransferLib.safeTransferFrom(currency, payer, q.royaltyReceiver, q.royalty);
            }
            SafeTransferLib.safeTransferFrom(currency, payer, seller, proceeds);
        }
    }
}
