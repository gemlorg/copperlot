// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {BaseTest} from "./utils/BaseTest.sol";
import {ICopperlotAuctionHouse} from "../src/interfaces/ICopperlotAuctionHouse.sol";
import {AuctionTerms, AuctionTermsHash} from "../src/lib/AuctionTypes.sol";
import {TokenKind} from "../src/lib/OrderTypes.sol";

contract AuctionHouseTest is BaseTest {
    uint256 id;

    function setUp() public override {
        super.setUp();
        id = art.mint(maker);
    }

    function _terms() internal view returns (AuctionTerms memory t) {
        t.tokenKind = TokenKind.ERC721;
        t.seller = maker;
        t.collection = address(art);
        t.tokenId = id;
        t.amount = 1;
        t.reservePrice = 1 ether;
        t.duration = 1 days;
        t.extension = 10 minutes;
        t.minIncrementBps = 500;
        t.maxFeeBps = 1000;
        t.startTime = uint64(block.timestamp);
        t.openBefore = uint64(block.timestamp + 7 days);
        t.counter = exchange.counterOf(maker);
        t.salt = 1;
    }

    function _signTerms(
        AuctionTerms memory t
    ) internal view returns (bytes memory) {
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", house.domainSeparator(), house.hashTerms(t)));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(makerKey, digest);
        return abi.encodePacked(r, s, v);
    }

    function _open(
        AuctionTerms memory t,
        address bidder,
        uint128 amount
    ) internal returns (bytes32) {
        bytes memory sig = _signTerms(t);
        vm.prank(bidder);
        return house.openAuction{value: amount}(t, sig, amount);
    }

    function _endTime(
        bytes32 auction
    ) internal view returns (uint256 endTime) {
        (, endTime,,,,,,,,,,) = house.auctions(auction);
    }

    function test_hashMatchesAbiEncode() public view {
        AuctionTerms memory t = _terms();
        assertEq(house.hashTerms(t), keccak256(abi.encode(AuctionTermsHash.TYPEHASH, t)));
    }

    function test_fullAuction() public {
        bytes32 auction = _open(_terms(), taker, 1 ether);
        assertEq(art.ownerOf(id), address(house));

        vm.prank(other);
        house.bid{value: 2 ether}(auction, 2 ether);
        assertEq(pool.balanceOf(taker), 1 ether);

        vm.expectRevert(ICopperlotAuctionHouse.AuctionNotEnded.selector);
        house.settle(auction);

        uint256 before = maker.balance;
        skip(1 days);
        house.settle(auction);

        assertEq(art.ownerOf(id), other);
        assertEq(treasury.balance, 0.02 ether);
        assertEq(artist.balance, 0.1 ether);
        assertEq(maker.balance - before, 1.88 ether);
        assertEq(address(house).balance, 0);

        vm.expectRevert(ICopperlotAuctionHouse.AuctionNotFound.selector);
        house.settle(auction);
    }

    function test_open_belowReserve() public {
        AuctionTerms memory t = _terms();
        bytes memory sig = _signTerms(t);
        vm.prank(taker);
        vm.expectRevert(abi.encodeWithSelector(ICopperlotAuctionHouse.BidTooLow.selector, 1 ether));
        house.openAuction{value: 0.9 ether}(t, sig, 0.9 ether);
    }

    function test_open_twice() public {
        multi.mint(maker, 5, 20);
        AuctionTerms memory t = _terms();
        t.tokenKind = TokenKind.ERC1155;
        t.collection = address(multi);
        t.tokenId = 5;
        t.amount = 10;
        _open(t, taker, 1 ether);
        bytes memory sig = _signTerms(t);
        vm.prank(other);
        vm.expectRevert(ICopperlotAuctionHouse.AuctionAlreadyOpen.selector);
        house.openAuction{value: 2 ether}(t, sig, 2 ether);
    }

    function test_open_termsCanBeTakenBack() public {
        AuctionTerms memory t = _terms();
        bytes memory sig = _signTerms(t);
        AuctionTerms[] memory list = new AuctionTerms[](1);
        list[0] = t;

        vm.expectRevert(ICopperlotAuctionHouse.NotSeller.selector);
        house.voidTerms(list);
        vm.prank(maker);
        house.voidTerms(list);
        vm.prank(taker);
        vm.expectRevert(ICopperlotAuctionHouse.TermsAreVoid.selector);
        house.openAuction{value: 1 ether}(t, sig, 1 ether);

        t.salt = 2;
        sig = _signTerms(t);
        vm.prank(maker);
        exchange.cancelAll();
        vm.prank(taker);
        vm.expectRevert(ICopperlotAuctionHouse.StaleCounter.selector);
        house.openAuction{value: 1 ether}(t, sig, 1 ether);
    }

    function test_open_window() public {
        AuctionTerms memory t = _terms();
        bytes memory sig = _signTerms(t);
        vm.warp(t.openBefore);
        vm.prank(taker);
        vm.expectRevert(ICopperlotAuctionHouse.BadTerms.selector);
        house.openAuction{value: 1 ether}(t, sig, 1 ether);
    }

    function test_open_maxFee() public {
        AuctionTerms memory t = _terms();
        t.maxFeeBps = 599;
        bytes memory sig = _signTerms(t);
        vm.prank(taker);
        vm.expectRevert(ICopperlotAuctionHouse.FeesAboveMax.selector);
        house.openAuction{value: 1 ether}(t, sig, 1 ether);
    }

    function test_bid_increment() public {
        bytes32 auction = _open(_terms(), taker, 1 ether);
        assertEq(house.minimumBid(auction), 1.05 ether);
        vm.startPrank(other);
        vm.expectRevert(abi.encodeWithSelector(ICopperlotAuctionHouse.BidTooLow.selector, 1.05 ether));
        house.bid{value: 1.04 ether}(auction, 1.04 ether);
        vm.expectRevert(ICopperlotAuctionHouse.ValueTooHigh.selector);
        house.bid{value: 1.06 ether}(auction, 1.05 ether);
        house.bid{value: 1.05 ether}(auction, 1.05 ether);
    }

    function test_bid_extendsLateBids() public {
        AuctionTerms memory t = _terms();
        bytes32 auction = _open(t, taker, 1 ether);
        uint256 end = _endTime(auction);

        vm.warp(end - 10 minutes);
        vm.prank(other);
        house.bid{value: 2 ether}(auction, 2 ether);
        assertEq(_endTime(auction), end);

        vm.warp(end - 1);
        vm.prank(taker);
        house.bid{value: 3 ether}(auction, 3 ether);
        assertEq(_endTime(auction), end - 1 + 10 minutes);

        vm.warp(end - 1 + 10 minutes);
        vm.prank(other);
        vm.expectRevert(ICopperlotAuctionHouse.AuctionEnded.selector);
        house.bid{value: 4 ether}(auction, 4 ether);
    }

    function test_bid_fromPool() public {
        vm.prank(other);
        pool.deposit{value: 3 ether}();
        bytes32 auction = _open(_terms(), taker, 1 ether);
        vm.prank(other);
        house.bid{value: 0.5 ether}(auction, 2 ether);
        assertEq(pool.balanceOf(other), 1.5 ether);
        assertEq(address(house).balance, 2 ether);
    }

    function test_bid_raiseOwnBid() public {
        bytes32 auction = _open(_terms(), taker, 1 ether);
        uint256 before = taker.balance;
        vm.prank(taker);
        house.bid{value: 0.5 ether}(auction, 1.5 ether);
        assertEq(before - taker.balance, 0.5 ether);
        assertEq(pool.balanceOf(taker), 0);
    }

    function test_settle_feeIsFixedAtOpen_royaltyIsCapped() public {
        AuctionTerms memory t = _terms();
        t.maxFeeBps = 700;
        bytes32 auction = _open(t, taker, 1 ether);
        vm.prank(admin);
        registry.setDefaultFee(300);
        art.setDefaultRoyalty(artist, 1000);
        uint256 before = maker.balance;
        skip(1 days);
        house.settle(auction);
        assertEq(treasury.balance, 0.01 ether);
        assertEq(artist.balance, 0.06 ether);
        assertEq(maker.balance - before, 0.93 ether);
    }

    function test_settle_winnerCantReceive() public {
        multi.mint(maker, 5, 10);
        AuctionTerms memory t = _terms();
        t.tokenKind = TokenKind.ERC1155;
        t.collection = address(multi);
        t.tokenId = 5;
        t.amount = 10;

        address winner = address(new NoReceiver());
        vm.deal(winner, 1 ether);
        bytes32 auction = _open(t, winner, 1 ether);
        uint256 before = maker.balance;
        skip(1 days);
        house.settle(auction);
        assertEq(maker.balance - before, 0.99 ether, "seller is paid anyway");
        assertEq(multi.balanceOf(address(house), 5), 10);

        vm.expectRevert(ICopperlotAuctionHouse.NotWinner.selector);
        house.claimLot(auction, other);
        vm.prank(winner);
        house.claimLot(auction, other);
        assertEq(multi.balanceOf(other, 5), 10);
    }

    function test_strayErc1155IsRejected() public {
        multi.mint(maker, 5, 10);
        vm.prank(maker);
        vm.expectRevert();
        multi.safeTransferFrom(maker, address(house), 5, 1, "");
    }

    function test_pause_onlyStopsNewAuctions() public {
        bytes32 auction = _open(_terms(), taker, 1 ether);
        vm.prank(admin);
        house.pause();
        vm.prank(other);
        house.bid{value: 2 ether}(auction, 2 ether);
        skip(1 days);
        house.settle(auction);
        assertEq(art.ownerOf(id), other);
    }
}

contract NoReceiver {}
