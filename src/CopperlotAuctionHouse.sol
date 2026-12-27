// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import {IERC1155} from "@openzeppelin/contracts/token/ERC1155/IERC1155.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {EIP712} from "solady/utils/EIP712.sol";
import {ReentrancyGuard} from "solady/utils/ReentrancyGuard.sol";
import {SignatureCheckerLib} from "solady/utils/SignatureCheckerLib.sol";
import {Settlement} from "./base/Settlement.sol";
import {ICopperlotAuctionHouse} from "./interfaces/ICopperlotAuctionHouse.sol";
import {ICopperlotExchange} from "./interfaces/ICopperlotExchange.sol";
import {ICopperlotPool} from "./interfaces/ICopperlotPool.sol";
import {IFeeRegistry} from "./interfaces/IFeeRegistry.sol";
import {Auction, AuctionTerms, AuctionTermsHash, HeldLot} from "./lib/AuctionTypes.sol";
import {TokenKind} from "./lib/OrderTypes.sol";

/// @title CopperlotAuctionHouse
/// @notice English auctions in ETH. The seller only signs the terms. The first bidder opens the auction on
/// chain, which is when the lot moves into escrow and the clock starts.
contract CopperlotAuctionHouse is
    ICopperlotAuctionHouse,
    Settlement,
    EIP712,
    Ownable2Step,
    Pausable,
    ReentrancyGuard
{
    uint256 public constant MIN_DURATION = 1 hours;
    uint256 public constant MAX_DURATION = 30 days;
    uint256 public constant MAX_EXTENSION = 1 hours;
    uint256 public constant MIN_INCREMENT_BPS = 100;
    uint256 public constant MAX_INCREMENT_BPS = 5000;

    /// @dev Gas for handing over the lot, so that a winner can't burn what is needed to pay the seller.
    uint256 internal constant DELIVERY_GAS = 500_000;

    /// @notice Keeps the counters that `AuctionTerms.counter` refers to
    ICopperlotExchange public immutable exchange;

    /// @notice Running auctions, the id is the hash of the terms
    mapping(bytes32 => Auction) public auctions;

    /// @notice Lots the winner has to pick up with `claimLot`
    mapping(bytes32 => HeldLot) public heldLots;

    /// @notice Terms their seller took back
    mapping(bytes32 => bool) public isVoid;

    constructor(
        address owner_,
        IFeeRegistry registry_,
        ICopperlotPool pool_,
        ICopperlotExchange exchange_
    ) Ownable(owner_) Settlement(registry_, pool_) {
        if (address(exchange_) == address(0)) revert ZeroAddress();
        exchange = exchange_;
    }

    /// @dev Pool balances arrive here when they are used for a bid.
    receive() external payable {
        if (msg.sender != address(pool)) revert OnlyPool();
    }

    /*//////////////////////////////////////////////////////////////
                                BIDDING
    //////////////////////////////////////////////////////////////*/

    /// @notice Open an auction with the first bid.
    /// @param amount The bid. What msg.value doesn't cover is taken from the caller's pool balance.
    function openAuction(
        AuctionTerms calldata terms,
        bytes calldata signature,
        uint128 amount
    ) external payable nonReentrant whenNotPaused returns (bytes32 auctionId) {
        _checkTerms(terms);
        auctionId = AuctionTermsHash.hash(terms);
        address seller = terms.seller;

        if (auctions[auctionId].seller != address(0)) revert AuctionAlreadyOpen();
        if (isVoid[auctionId]) revert TermsAreVoid();
        if (terms.counter != exchange.counterOf(seller)) revert StaleCounter();
        if (!SignatureCheckerLib.isValidSignatureNowCalldata(seller, _hashTypedData(auctionId), signature)) {
            revert BadSignature();
        }
        if (amount == 0 || amount < terms.reservePrice) revert BidTooLow(terms.reservePrice);

        uint256 feeBps = registry.protocolFeeBps(terms.collection);
        (, uint256 royalty) = registry.royaltyFor(terms.collection, terms.tokenId, amount);
        if (feeBps * amount + royalty * BPS > uint256(terms.maxFeeBps) * amount) revert FeesAboveMax();

        uint64 endTime = uint64(block.timestamp + terms.duration);
        auctions[auctionId] = Auction({
            seller: seller,
            endTime: endTime,
            extension: terms.extension,
            bidder: msg.sender,
            minIncrementBps: terms.minIncrementBps,
            maxFeeBps: terms.maxFeeBps,
            feeBps: uint16(feeBps),
            tokenKind: terms.tokenKind,
            collection: terms.collection,
            tokenId: terms.tokenId,
            amount: terms.amount,
            highestBid: amount
        });

        _transferToken(terms.tokenKind, terms.collection, seller, address(this), terms.tokenId, terms.amount);
        _collect(amount);

        emit AuctionOpened(auctionId, seller, terms.collection, terms.tokenId, terms.amount, endTime);
        emit BidPlaced(auctionId, msg.sender, amount, endTime);
    }

    /// @notice Outbid the current leader, whose ETH goes to its pool balance.
    /// @dev Leaders can raise their own bid. Their old bid is refunded first, so it counts towards the new one.
    function bid(
        bytes32 auctionId,
        uint128 amount
    ) external payable nonReentrant {
        Auction storage a = auctions[auctionId];
        if (a.seller == address(0)) revert AuctionNotFound();
        uint256 endTime = a.endTime;
        if (block.timestamp >= endTime) revert AuctionEnded();

        uint256 previousBid = a.highestBid;
        address previousBidder = a.bidder;
        uint256 minimum = _minimumBid(previousBid, a.minIncrementBps);
        if (amount < minimum) revert BidTooLow(minimum);

        a.bidder = msg.sender;
        a.highestBid = amount;
        uint256 extension = a.extension;
        if (endTime - block.timestamp < extension) {
            endTime = block.timestamp + extension;
            a.endTime = uint64(endTime);
        }

        pool.depositFor{value: previousBid}(previousBidder);
        _collect(amount);

        emit BidPlaced(auctionId, msg.sender, amount, endTime);
    }

    /*//////////////////////////////////////////////////////////////
                               SETTLEMENT
    //////////////////////////////////////////////////////////////*/

    /// @notice Finish an auction after its end. Anyone can call this.
    /// @dev The sale goes through even if the winner can't take the lot, it stays here for `claimLot` then.
    function settle(
        bytes32 auctionId
    ) external nonReentrant {
        Auction memory a = auctions[auctionId];
        if (a.seller == address(0)) revert AuctionNotFound();
        if (block.timestamp < a.endTime) revert AuctionNotEnded();

        // Clears five slots, the refund covers a good part of the transfers below.
        delete auctions[auctionId];

        _deliver(auctionId, a);

        uint256 price = a.highestBid;
        uint256 fee = price * a.feeBps / BPS;
        (address royaltyReceiver, uint256 royalty) = registry.royaltyFor(a.collection, a.tokenId, price);
        // The royalty can have changed since the auction opened. The seller's limit still holds.
        uint256 maxRoyalty = price * a.maxFeeBps / BPS - fee;
        if (royalty > maxRoyalty) royalty = maxRoyalty;

        _payEth(registry.protocolRecipient(), fee);
        _payEth(royaltyReceiver, royalty);
        _payEth(a.seller, price - fee - royalty);

        emit AuctionSettled(auctionId, a.bidder, price, price - fee - royalty);
    }

    /// @notice Pick up a lot that could not be delivered when the auction was settled.
    function claimLot(
        bytes32 auctionId,
        address to
    ) external nonReentrant {
        HeldLot memory lot = heldLots[auctionId];
        if (lot.winner != msg.sender) revert NotWinner();
        delete heldLots[auctionId];
        _transferToken(lot.tokenKind, lot.collection, address(this), to, lot.tokenId, lot.amount);
        emit LotClaimed(auctionId, to);
    }

    /*//////////////////////////////////////////////////////////////
                                 SELLER
    //////////////////////////////////////////////////////////////*/

    /// @notice Take back signed terms before anyone bids. A running auction can't be stopped.
    function voidTerms(
        AuctionTerms[] calldata terms
    ) external {
        for (uint256 i; i < terms.length; ++i) {
            if (terms[i].seller != msg.sender) revert NotSeller();
            bytes32 auctionId = AuctionTermsHash.hash(terms[i]);
            if (auctions[auctionId].seller != address(0)) revert AuctionAlreadyOpen();
            isVoid[auctionId] = true;
            emit TermsVoided(auctionId, msg.sender);
        }
    }

    /*//////////////////////////////////////////////////////////////
                              VIEWS, ADMIN
    //////////////////////////////////////////////////////////////*/

    /// @notice Lowest amount `bid` accepts right now
    function minimumBid(
        bytes32 auctionId
    ) external view returns (uint256) {
        Auction storage a = auctions[auctionId];
        if (a.seller == address(0)) revert AuctionNotFound();
        return _minimumBid(a.highestBid, a.minIncrementBps);
    }

    function hashTerms(
        AuctionTerms calldata terms
    ) external pure returns (bytes32) {
        return AuctionTermsHash.hash(terms);
    }

    function domainSeparator() external view returns (bytes32) {
        return _domainSeparator();
    }

    /// @notice Stops new auctions. Running ones go on, their clocks can't be paused.
    function pause() external onlyOwner {
        _pause();
    }

    function unpause() external onlyOwner {
        _unpause();
    }

    /// @dev Only takes tokens that this contract moves itself. Batch transfers are not supported.
    function onERC1155Received(
        address operator,
        address,
        uint256,
        uint256,
        bytes calldata
    ) external view returns (bytes4) {
        return operator == address(this) ? this.onERC1155Received.selector : bytes4(0);
    }

    /*//////////////////////////////////////////////////////////////
                                INTERNAL
    //////////////////////////////////////////////////////////////*/

    function _checkTerms(
        AuctionTerms calldata terms
    ) internal view {
        if (block.timestamp < terms.startTime || block.timestamp >= terms.openBefore) revert BadTerms();
        if (terms.duration < MIN_DURATION || terms.duration > MAX_DURATION) revert BadTerms();
        if (terms.extension > MAX_EXTENSION) revert BadTerms();
        if (terms.minIncrementBps < MIN_INCREMENT_BPS || terms.minIncrementBps > MAX_INCREMENT_BPS) {
            revert BadTerms();
        }
        if (terms.amount == 0 || (terms.tokenKind == TokenKind.ERC721 && terms.amount != 1)) {
            revert BadTerms();
        }
    }

    function _minimumBid(
        uint256 current,
        uint256 incrementBps
    ) internal pure returns (uint256) {
        // rounded up, so it is at least 1 wei
        return current + (current * incrementBps + BPS - 1) / BPS;
    }

    /// @dev Takes the caller's bid from msg.value and, for the rest, from the pool.
    function _collect(
        uint256 amount
    ) internal {
        if (msg.value > amount) revert ValueTooHigh();
        unchecked {
            uint256 missing = amount - msg.value;
            if (missing != 0) pool.pull(msg.sender, missing);
        }
    }

    function _deliver(
        bytes32 auctionId,
        Auction memory a
    ) internal {
        if (a.tokenKind == TokenKind.ERC721) {
            try IERC721(a.collection).transferFrom{gas: DELIVERY_GAS}(address(this), a.bidder, a.tokenId) {
                return;
            } catch {}
        } else {
            try IERC1155(a.collection).safeTransferFrom{gas: DELIVERY_GAS}(
                address(this), a.bidder, a.tokenId, a.amount, ""
            ) {
                return;
            } catch {}
        }

        heldLots[auctionId] = HeldLot({
            winner: a.bidder,
            tokenKind: a.tokenKind,
            collection: a.collection,
            tokenId: a.tokenId,
            amount: a.amount
        });
        emit LotHeld(auctionId, a.bidder);
    }

    function _domainNameAndVersion()
        internal
        pure
        override
        returns (string memory name, string memory version)
    {
        name = "Copperlot Auctions";
        version = "1";
    }
}
