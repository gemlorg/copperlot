// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {AuctionTerms} from "../lib/AuctionTypes.sol";

interface ICopperlotAuctionHouse {
    event AuctionOpened(
        bytes32 indexed auctionId,
        address indexed seller,
        address indexed collection,
        uint256 tokenId,
        uint256 amount,
        uint256 endTime
    );
    event BidPlaced(bytes32 indexed auctionId, address indexed bidder, uint256 amount, uint256 endTime);
    event AuctionSettled(bytes32 indexed auctionId, address indexed winner, uint256 price, uint256 proceeds);
    event TermsVoided(bytes32 indexed auctionId, address indexed seller);
    event LotHeld(bytes32 indexed auctionId, address indexed winner);
    event LotClaimed(bytes32 indexed auctionId, address indexed to);

    error BadTerms();
    error BadSignature();
    error StaleCounter();
    error TermsAreVoid();
    error NotSeller();
    error NotWinner();
    error AuctionAlreadyOpen();
    error AuctionNotFound();
    error AuctionEnded();
    error AuctionNotEnded();
    error BidTooLow(uint256 minimum);
    error ValueTooHigh();
    error FeesAboveMax();
    error OnlyPool();

    function openAuction(
        AuctionTerms calldata terms,
        bytes calldata signature,
        uint128 amount
    ) external payable returns (bytes32 auctionId);

    function bid(
        bytes32 auctionId,
        uint128 amount
    ) external payable;

    function settle(
        bytes32 auctionId
    ) external;

    function claimLot(
        bytes32 auctionId,
        address to
    ) external;

    function voidTerms(
        AuctionTerms[] calldata terms
    ) external;

    function minimumBid(
        bytes32 auctionId
    ) external view returns (uint256);

    function hashTerms(
        AuctionTerms calldata terms
    ) external pure returns (bytes32);
}
