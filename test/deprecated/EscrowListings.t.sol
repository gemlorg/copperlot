// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {EscrowListings} from "../../src/deprecated/EscrowListings.sol";
import {MockERC721} from "../mocks/MockERC721.sol";

contract EscrowListingsTest is Test {
    EscrowListings market;
    MockERC721 nft;

    address seller = address(0xA11CE);
    address buyer = address(0xB0B);
    uint256 id;

    function setUp() public {
        market = new EscrowListings();
        nft = new MockERC721();
        id = nft.mint(seller);
        vm.deal(buyer, 10 ether);

        vm.startPrank(seller);
        nft.setApprovalForAll(address(market), true);
        market.list(address(nft), id, 1 ether);
        vm.stopPrank();
    }

    function testBuy() public {
        vm.prank(buyer);
        market.buy{value: 1 ether}(address(nft), id);
        assertEq(nft.ownerOf(id), buyer);

        vm.prank(seller);
        market.withdrawProceeds();
        assertEq(seller.balance, 1 ether);
    }

    function testUnlist() public {
        vm.prank(seller);
        market.unlist(address(nft), id);
        assertEq(nft.ownerOf(id), seller);
    }

    function testCannotBuyTwice() public {
        vm.startPrank(buyer);
        market.buy{value: 1 ether}(address(nft), id);
        vm.expectRevert("EscrowListings: not listed");
        market.buy{value: 1 ether}(address(nft), id);
    }

    function testStalePriceReverts() public {
        vm.prank(seller);
        market.updatePrice(address(nft), id, 2 ether);
        vm.prank(buyer);
        vm.expectRevert("EscrowListings: wrong value");
        market.buy{value: 1 ether}(address(nft), id);
    }
}
