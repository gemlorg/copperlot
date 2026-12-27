// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {CommonBase} from "forge-std/Base.sol";
import {StdCheats} from "forge-std/StdCheats.sol";
import {StdUtils} from "forge-std/StdUtils.sol";
import {BaseTest} from "../utils/BaseTest.sol";
import {CopperlotAuctionHouse} from "../../src/CopperlotAuctionHouse.sol";
import {CopperlotPool} from "../../src/CopperlotPool.sol";
import {AuctionTerms} from "../../src/lib/AuctionTypes.sol";
import {TokenKind} from "../../src/lib/OrderTypes.sol";
import {MockERC721} from "../mocks/MockERC721.sol";

contract AuctionHandler is CommonBase, StdCheats, StdUtils {
    CopperlotAuctionHouse house;
    CopperlotPool pool;
    MockERC721 nft;
    address seller;
    uint256 sellerKey;

    address[] public actors;
    bytes32[] public opened;
    uint256 public settled;

    constructor(
        CopperlotAuctionHouse house_,
        CopperlotPool pool_,
        MockERC721 nft_,
        address seller_,
        uint256 key
    ) {
        (house, pool, nft, seller, sellerKey) = (house_, pool_, nft_, seller_, key);
        for (uint256 i; i < 4; ++i) {
            actors.push(address(uint160(0xAC7000 + i)));
            vm.deal(actors[i], 1000 ether);
        }
    }

    function _actor(
        uint256 seed
    ) internal view returns (address) {
        return actors[seed % actors.length];
    }

    function deposit(
        uint256 who,
        uint256 amount
    ) external {
        address a = _actor(who);
        vm.prank(a);
        pool.deposit{value: bound(amount, 0, a.balance)}();
    }

    function withdraw(
        uint256 who,
        uint256 amount
    ) external {
        address a = _actor(who);
        amount = bound(amount, 0, pool.balanceOf(a));
        vm.prank(a);
        pool.withdraw(amount, a);
    }

    function open(
        uint256 who,
        uint256 amount,
        uint32 duration
    ) external {
        address a = _actor(who);
        amount = bound(amount, 0.1 ether, 5 ether);
        if (a.balance < amount) return;
        AuctionTerms memory t;
        t.seller = seller;
        t.collection = address(nft);
        t.tokenId = nft.mint(seller);
        t.amount = 1;
        t.reservePrice = 0.1 ether;
        t.duration = uint32(bound(duration, 1 hours, 2 days));
        t.extension = 5 minutes;
        t.minIncrementBps = 100;
        t.maxFeeBps = 100;
        t.openBefore = type(uint64).max;
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(
            sellerKey, keccak256(abi.encodePacked("\x19\x01", house.domainSeparator(), house.hashTerms(t)))
        );
        vm.prank(a);
        opened.push(house.openAuction{value: amount}(t, abi.encodePacked(r, s, v), uint128(amount)));
    }

    function bid(
        uint256 who,
        uint256 which,
        uint256 value,
        uint256 extra
    ) external {
        if (opened.length == 0) return;
        address a = _actor(who);
        bytes32 auction = opened[which % opened.length];
        uint256 amount = house.minimumBid(auction) + bound(extra, 0, 1 ether);
        value = bound(value, 0, amount);
        if (a.balance < value) return;
        vm.prank(a);
        house.bid{value: value}(auction, uint128(amount));
    }

    function settle(
        uint256 which
    ) external {
        if (opened.length == 0) return;
        which %= opened.length;
        house.settle(opened[which]);
        opened[which] = opened[opened.length - 1];
        opened.pop();
        ++settled;
    }

    function wait_(
        uint32 secs
    ) external {
        skip(bound(secs, 1 minutes, 12 hours));
    }

    function sumOfBids() external view returns (uint256 sum) {
        for (uint256 i; i < opened.length; ++i) {
            (,,,,,,,,,,, uint128 highest) = house.auctions(opened[i]);
            sum += highest;
        }
    }
}

contract SolvencyInvariants is BaseTest {
    AuctionHandler handler;

    function setUp() public override {
        super.setUp();
        handler = new AuctionHandler(house, pool, nft, maker, makerKey);
        targetContract(address(handler));
    }

    function invariant_houseHoldsExactlyTheLeadingBids() public view {
        assertEq(address(house).balance, handler.sumOfBids());
    }

    function invariant_poolBacksAllBalances() public view {
        uint256 sum = pool.balanceOf(maker) + pool.balanceOf(treasury);
        for (uint256 i; i < 4; ++i) {
            sum += pool.balanceOf(handler.actors(i));
        }
        assertEq(address(pool).balance, sum);
    }
}
