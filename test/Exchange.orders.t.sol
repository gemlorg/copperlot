// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {BaseTest} from "./utils/BaseTest.sol";
import {ICopperlotExchange} from "../src/interfaces/ICopperlotExchange.sol";
import {OrderHash} from "../src/lib/OrderHash.sol";
import {MatchKind, Order, Side, SignedOrder, TokenKind} from "../src/lib/OrderTypes.sol";
import {MockWallet} from "./mocks/MockWallet.sol";

/// Hashing, signatures, cancellation and groups
contract ExchangeOrdersTest is BaseTest {
    bytes32[] none;

    function testFuzz_hashMatchesAbiEncode(
        uint256 seed,
        address[4] memory a,
        uint256[4] memory n
    ) public view {
        Order memory o;
        o.side = Side(seed % 2);
        o.tokenKind = TokenKind((seed >> 1) % 2);
        o.matchKind = MatchKind((seed >> 2) % 3);
        (o.maker, o.taker, o.collection, o.currency) = (a[0], a[1], a[2], a[3]);
        (o.identifier, o.startPrice, o.endPrice, o.counter) = (n[0], n[1], n[2], n[3]);
        o.amount = uint128(seed >> 8);
        o.startTime = uint64(seed >> 16);
        o.endTime = uint64(seed >> 24);
        o.maxFeeBps = uint16(seed >> 32);
        o.group = keccak256(abi.encode(seed));
        o.salt = ~seed;
        assertEq(exchange.hashOrder(o), keccak256(abi.encode(OrderHash.ORDER_TYPEHASH, o)));
    }

    function test_cancel() public {
        uint256 id = nft.mint(maker);
        Order memory o = _ask721(address(nft), id, 1 ether);
        Order[] memory list = new Order[](1);
        list[0] = o;

        vm.prank(taker);
        vm.expectRevert(ICopperlotExchange.NotMaker.selector);
        exchange.cancel(list);

        vm.prank(maker);
        exchange.cancel(list);

        SignedOrder memory ask = _sign(o);
        vm.prank(taker);
        vm.expectRevert(ICopperlotExchange.OrderIsCancelled.selector);
        exchange.buy{value: 1 ether}(ask, 1, address(0));
    }

    function test_cancel_afterPartialFill() public {
        multi.mint(maker, 1, 10);
        Order memory o = _ask1155(1, 10, 0.1 ether);
        SignedOrder memory ask = _sign(o);
        vm.prank(taker);
        exchange.buy{value: 1 ether}(ask, 4, address(0));

        Order[] memory list = new Order[](1);
        list[0] = o;
        vm.prank(maker);
        exchange.cancel(list);

        vm.prank(taker);
        vm.expectRevert(ICopperlotExchange.OrderIsCancelled.selector);
        exchange.buy{value: 1 ether}(ask, 1, address(0));
    }

    function test_cancelAll() public {
        SignedOrder memory a = _sign(_ask721(address(nft), nft.mint(maker), 1 ether));
        SignedOrder memory b = _sign(_ask721(address(nft), nft.mint(maker), 1 ether));
        vm.prank(maker);
        assertEq(exchange.cancelAll(), 1);

        vm.startPrank(taker);
        vm.expectRevert(ICopperlotExchange.StaleCounter.selector);
        exchange.buy{value: 1 ether}(a, 1, address(0));
        vm.expectRevert(ICopperlotExchange.StaleCounter.selector);
        exchange.buy{value: 1 ether}(b, 1, address(0));
        vm.stopPrank();

        // orders signed afterwards are fine
        a = _sign(_ask721(address(nft), a.order.identifier, 1 ether));
        vm.prank(taker);
        exchange.buy{value: 1 ether}(a, 1, address(0));
    }

    function test_group_onlyOneOrderFills() public {
        uint256 x = nft.mint(taker);
        uint256 y = nft.mint(taker);
        Order memory a = _bid(address(nft), MatchKind.Exact, x, 1 ether);
        Order memory b = _bid(address(nft), MatchKind.Exact, y, 1 ether);
        a.group = b.group = keccak256("one of these");
        SignedOrder memory sa = _sign(a);
        SignedOrder memory sb = _sign(b);

        vm.startPrank(taker);
        exchange.acceptBid(sa, x, 1, none, 0);
        vm.expectRevert(ICopperlotExchange.GroupAlreadyFilled.selector);
        exchange.acceptBid(sb, y, 1, none, 0);
    }

    function test_group_winnerKeepsFilling() public {
        multi.mint(maker, 1, 10);
        Order memory o = _ask1155(1, 10, 0.1 ether);
        o.group = keccak256("g");
        SignedOrder memory ask = _sign(o);
        vm.startPrank(taker);
        exchange.buy{value: 1 ether}(ask, 4, address(0));
        exchange.buy{value: 1 ether}(ask, 6, address(0));
        assertEq(exchange.groupWinner(maker, o.group), exchange.hashOrder(o));
    }

    function test_batchSignature() public {
        Order memory a = _ask721(address(nft), nft.mint(maker), 1 ether);
        Order memory b = _ask721(address(nft), nft.mint(maker), 2 ether);
        bytes32 ha = exchange.hashOrder(a);
        bytes32 hb = exchange.hashOrder(b);
        bytes32 root = ha < hb ? keccak256(abi.encode(ha, hb)) : keccak256(abi.encode(hb, ha));
        (uint8 v, bytes32 r, bytes32 s) =
            vm.sign(makerKey, _digest(keccak256(abi.encode(OrderHash.BATCH_TYPEHASH, root))));

        SignedOrder memory sa = SignedOrder(a, abi.encodePacked(r, s, v), new bytes32[](1));
        sa.batchProof[0] = hb;
        SignedOrder memory sb = SignedOrder(b, sa.signature, new bytes32[](1));
        sb.batchProof[0] = ha;

        vm.startPrank(taker);
        exchange.buy{value: 1 ether}(sa, 1, address(0));
        exchange.buy{value: 2 ether}(sb, 1, address(0));

        SignedOrder memory c = SignedOrder(_ask721(address(nft), 1, 1), sa.signature, sa.batchProof);
        vm.expectRevert(ICopperlotExchange.BadSignature.selector);
        exchange.buy{value: 1 ether}(c, 1, address(0));
    }

    function test_erc1271Maker() public {
        MockWallet wallet = new MockWallet(maker);
        wallet.exec(address(weth), 0, abi.encodeCall(weth.approve, (address(exchange), type(uint256).max)));
        vm.prank(maker);
        weth.transfer(address(wallet), 5 ether);

        Order memory o = _bid(address(nft), MatchKind.Collection, 0, 1 ether);
        o.maker = address(wallet);
        uint256 id = nft.mint(taker);
        SignedOrder memory bad = _signAs(o, takerKey);
        SignedOrder memory good = _sign(o);

        vm.startPrank(taker);
        vm.expectRevert(ICopperlotExchange.BadSignature.selector);
        exchange.acceptBid(bad, id, 1, none, 0);
        exchange.acceptBid(good, id, 1, none, 0);
        assertEq(nft.ownerOf(id), address(wallet));
    }
}
