// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/**
 * @title EscrowListings
 * @notice Fixed price ERC-721 sales. The token sits in this contract while it is listed.
 * @custom:deprecated Replaced by signed orders on CopperlotExchange, and not part of the deploy script.
 */
contract EscrowListings is ReentrancyGuard {
    struct Listing {
        address seller;
        uint256 price;
    }

    /// @notice collection => tokenId => listing
    mapping(address => mapping(uint256 => Listing)) public listings;

    /// @notice Sale proceeds waiting to be withdrawn
    mapping(address => uint256) public proceeds;

    event Listed(address indexed collection, uint256 indexed tokenId, address indexed seller, uint256 price);
    event PriceUpdated(address indexed collection, uint256 indexed tokenId, uint256 price);
    event Unlisted(address indexed collection, uint256 indexed tokenId);
    event Sold(address indexed collection, uint256 indexed tokenId, address indexed buyer, uint256 price);

    /**
     * @notice List a token. The caller must own it and have approved this contract.
     */
    function list(
        address collection,
        uint256 tokenId,
        uint256 price
    ) external nonReentrant {
        require(price > 0, "EscrowListings: zero price");
        require(listings[collection][tokenId].seller == address(0), "EscrowListings: already listed");

        listings[collection][tokenId] = Listing({seller: msg.sender, price: price});
        IERC721(collection).transferFrom(msg.sender, address(this), tokenId);

        emit Listed(collection, tokenId, msg.sender, price);
    }

    function updatePrice(
        address collection,
        uint256 tokenId,
        uint256 price
    ) external {
        require(price > 0, "EscrowListings: zero price");
        require(listings[collection][tokenId].seller == msg.sender, "EscrowListings: not seller");

        listings[collection][tokenId].price = price;
        emit PriceUpdated(collection, tokenId, price);
    }

    function unlist(
        address collection,
        uint256 tokenId
    ) external nonReentrant {
        require(listings[collection][tokenId].seller == msg.sender, "EscrowListings: not seller");

        delete listings[collection][tokenId];
        IERC721(collection).transferFrom(address(this), msg.sender, tokenId);

        emit Unlisted(collection, tokenId);
    }

    /**
     * @notice Buy a listed token. msg.value has to match the price exactly, so a buyer who races a price
     * change gets a revert and not a worse deal.
     */
    function buy(
        address collection,
        uint256 tokenId
    ) external payable nonReentrant {
        Listing memory listing = listings[collection][tokenId];
        require(listing.seller != address(0), "EscrowListings: not listed");
        require(msg.value == listing.price, "EscrowListings: wrong value");

        delete listings[collection][tokenId];
        proceeds[listing.seller] += msg.value;
        IERC721(collection).transferFrom(address(this), msg.sender, tokenId);

        emit Sold(collection, tokenId, msg.sender, msg.value);
    }

    function withdrawProceeds() external nonReentrant {
        uint256 amount = proceeds[msg.sender];
        require(amount > 0, "EscrowListings: nothing to withdraw");

        proceeds[msg.sender] = 0;
        (bool ok,) = msg.sender.call{value: amount}("");
        require(ok, "EscrowListings: transfer failed");
    }
}
