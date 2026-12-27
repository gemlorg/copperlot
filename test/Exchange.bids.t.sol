// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {BaseTest} from "./utils/BaseTest.sol";
import {CopperlotPool} from "../src/CopperlotPool.sol";
import {ICopperlotExchange} from "../src/interfaces/ICopperlotExchange.sol";
import {MatchKind, Order, SignedOrder, TokenKind} from "../src/lib/OrderTypes.sol";

contract ExchangeBidsTest is BaseTest {
    bytes32[] none;

    function test_acceptBid_exact() public {
        uint256 id = art.mint(taker);
        SignedOrder memory bid = _sign(_bid(address(art), MatchKind.Exact, id, 2 ether));
        vm.prank(taker);
        exchange.acceptBid(bid, id, 1, none, 1.88 ether);
        assertEq(art.ownerOf(id), maker);
        assertEq(weth.balanceOf(taker), 101.88 ether);
        assertEq(weth.balanceOf(artist), 0.1 ether);
        assertEq(weth.balanceOf(treasury), 0.02 ether);
        assertEq(weth.balanceOf(maker), 98 ether);
    }

    function test_acceptBid_wrongToken() public {
        nft.mint(maker);
        uint256 id = nft.mint(taker);
        SignedOrder memory bid = _sign(_bid(address(nft), MatchKind.Exact, 1, 2 ether));
        vm.prank(taker);
        vm.expectRevert(ICopperlotExchange.TokenNotAccepted.selector);
        exchange.acceptBid(bid, id, 1, none, 0);
    }

    function test_acceptBid_collection_severalUnits() public {
        Order memory o = _bid(address(art), MatchKind.Collection, 0, 1 ether);
        o.amount = 2;
        SignedOrder memory bid = _sign(o);
        uint256 a = art.mint(taker);
        uint256 b = art.mint(other);
        uint256 c = art.mint(other);

        vm.prank(taker);
        exchange.acceptBid(bid, a, 1, none, 0);
        vm.prank(other);
        exchange.acceptBid(bid, b, 1, none, 0);
        assertEq(art.balanceOf(maker), 2);
        assertEq(weth.balanceOf(artist), 0.1 ether);

        vm.prank(other);
        vm.expectRevert(ICopperlotExchange.NotEnoughUnits.selector);
        exchange.acceptBid(bid, c, 1, none, 0);
    }

    function test_acceptBid_oneTokenIsOneUnit() public {
        Order memory o = _bid(address(nft), MatchKind.Collection, 0, 1 ether);
        o.amount = 3;
        SignedOrder memory bid = _sign(o);
        uint256 id = nft.mint(taker);
        vm.prank(taker);
        vm.expectRevert(ICopperlotExchange.BadUnits.selector);
        exchange.acceptBid(bid, id, 3, none, 0);
    }

    function test_acceptBid_criteria() public {
        uint256 a = nft.mint(taker);
        uint256 b = nft.mint(taker);
        uint256 c = nft.mint(taker);
        bytes32 la = keccak256(abi.encode(a));
        bytes32 lb = keccak256(abi.encode(b));
        bytes32 root = la < lb ? keccak256(abi.encode(la, lb)) : keccak256(abi.encode(lb, la));

        Order memory o = _bid(address(nft), MatchKind.Criteria, uint256(root), 1 ether);
        o.amount = 2;
        SignedOrder memory bid = _sign(o);
        bytes32[] memory proof = new bytes32[](1);
        vm.startPrank(taker);
        proof[0] = lb;
        vm.expectRevert(ICopperlotExchange.TokenNotAccepted.selector);
        exchange.acceptBid(bid, c, 1, proof, 0);
        exchange.acceptBid(bid, a, 1, proof, 0);
        proof[0] = la;
        exchange.acceptBid(bid, b, 1, proof, 0);
        assertEq(nft.balanceOf(maker), 2);
    }

    function test_acceptBid_poolFunded() public {
        vm.prank(maker);
        pool.deposit{value: 1.5 ether}();
        multi.mint(taker, 3, 10);
        Order memory o = _bid(address(multi), MatchKind.Exact, 3, 0.2 ether);
        o.tokenKind = TokenKind.ERC1155;
        o.currency = address(0);
        o.amount = 10;
        SignedOrder memory bid = _sign(o);

        uint256 before = taker.balance;
        vm.startPrank(taker);
        exchange.acceptBid(bid, 3, 5, none, 0.99 ether);
        assertEq(taker.balance - before, 0.99 ether);
        assertEq(pool.balanceOf(maker), 0.5 ether);

        vm.expectRevert(
            abi.encodeWithSelector(CopperlotPool.InsufficientBalance.selector, maker, 0.5 ether, 1 ether)
        );
        exchange.acceptBid(bid, 3, 5, none, 0);
    }

    function test_acceptBid_risingPrice() public {
        uint256 id = nft.mint(taker);
        Order memory o = _bid(address(nft), MatchKind.Collection, 0, 1 ether);
        o.endPrice = 2 ether;
        o.endTime = o.startTime + 1000;
        SignedOrder memory bid = _sign(o);
        skip(500);
        vm.prank(taker);
        exchange.acceptBid(bid, id, 1, none, 0);
        assertEq(weth.balanceOf(maker), 98.5 ether);
    }

    function test_acceptBid_minProceeds() public {
        uint256 id = nft.mint(taker);
        SignedOrder memory bid = _sign(_bid(address(nft), MatchKind.Collection, 0, 1 ether));
        vm.prank(admin);
        registry.setDefaultFee(300);
        vm.prank(taker);
        vm.expectRevert(
            abi.encodeWithSelector(ICopperlotExchange.ProceedsTooLow.selector, 0.97 ether, 0.99 ether)
        );
        exchange.acceptBid(bid, id, 1, none, 0.99 ether);
    }

    function test_asksAndBidsDontMix() public {
        uint256 id = nft.mint(maker);
        SignedOrder memory ask = _sign(_ask721(address(nft), id, 1 ether));
        SignedOrder memory bid = _sign(_bid(address(nft), MatchKind.Collection, 0, 1 ether));
        vm.startPrank(taker);
        vm.expectRevert(ICopperlotExchange.WrongSide.selector);
        exchange.acceptBid(ask, id, 1, none, 0);
        vm.expectRevert(ICopperlotExchange.TokenNotAccepted.selector);
        exchange.buy{value: 1 ether}(bid, 1, address(0));
        bid = _sign(_bid(address(nft), MatchKind.Exact, id, 1 ether));
        vm.expectRevert(ICopperlotExchange.WrongSide.selector);
        exchange.buy{value: 1 ether}(bid, 1, address(0));
    }
}
