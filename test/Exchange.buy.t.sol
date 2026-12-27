// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {BaseTest} from "./utils/BaseTest.sol";
import {ICopperlotExchange} from "../src/interfaces/ICopperlotExchange.sol";
import {MatchKind, Order, SignedOrder, SweepItem} from "../src/lib/OrderTypes.sol";
import {MockWallet} from "./mocks/MockWallet.sol";

contract ExchangeBuyTest is BaseTest {
    function test_buy_erc721_eth() public {
        uint256 id = art.mint(maker);
        SignedOrder memory ask = _sign(_ask721(address(art), id, 1 ether));

        uint256 makerBefore = maker.balance;
        uint256 takerBefore = taker.balance;
        vm.prank(taker);
        exchange.buy{value: 1.2 ether}(ask, 1, address(0));

        assertEq(art.ownerOf(id), taker);
        assertEq(takerBefore - taker.balance, 1 ether, "excess not returned");
        assertEq(treasury.balance, 0.01 ether);
        assertEq(artist.balance, 0.05 ether);
        assertEq(maker.balance - makerBefore, 0.94 ether);
        assertEq(address(exchange).balance, 0);
    }

    function test_buy_erc20_toRecipient() public {
        uint256 id = nft.mint(maker);
        Order memory o = _ask721(address(nft), id, 1 ether);
        o.currency = address(weth);
        SignedOrder memory ask = _sign(o);
        vm.prank(taker);
        exchange.buy(ask, 1, other);

        assertEq(nft.ownerOf(id), other);
        assertEq(weth.balanceOf(taker), 99 ether);
        assertEq(weth.balanceOf(maker), 100.99 ether);
        assertEq(weth.balanceOf(treasury), 0.01 ether);
    }

    function test_buy_tokenRoyaltyBeatsDefault() public {
        uint256 id = art.mint(maker);
        address painter = makeAddr("painter");
        art.setTokenRoyalty(id, painter, 700);
        SignedOrder memory ask = _sign(_ask721(address(art), id, 1 ether));
        vm.prank(taker);
        exchange.buy{value: 1 ether}(ask, 1, address(0));
        assertEq(painter.balance, 0.07 ether);
        assertEq(artist.balance, 0);
    }

    function test_buy_partialFills() public {
        multi.mint(maker, 7, 100);
        Order memory o = _ask1155(7, 60, 0.1 ether);
        SignedOrder memory ask = _sign(o);

        vm.prank(taker);
        exchange.buy{value: 1 ether}(ask, 10, address(0));
        assertEq(_filled(o), 10);

        vm.prank(other);
        exchange.buy{value: 5 ether}(ask, 50, address(0));
        assertEq(_filled(o), 60);
        assertEq(multi.balanceOf(taker, 7), 10);
        assertEq(multi.balanceOf(other, 7), 50);
        assertEq(multi.balanceOf(maker, 7), 40);

        vm.prank(other);
        vm.expectRevert(ICopperlotExchange.NotEnoughUnits.selector);
        exchange.buy{value: 1 ether}(ask, 1, address(0));
    }

    function test_buy_decliningPrice() public {
        uint256 id = nft.mint(maker);
        Order memory o = _ask721(address(nft), id, 2 ether);
        o.endPrice = 1 ether;
        o.endTime = o.startTime + 1000;
        SignedOrder memory ask = _sign(o);
        skip(250);
        uint256 before = taker.balance;
        vm.prank(taker);
        exchange.buy{value: 2 ether}(ask, 1, address(0));
        assertEq(before - taker.balance, 1.75 ether);
    }

    function test_buy_revertsOutsideWindow() public {
        uint256 id = nft.mint(maker);
        Order memory o = _ask721(address(nft), id, 1 ether);
        o.startTime += 100;
        SignedOrder memory ask = _sign(o);
        vm.startPrank(taker);
        vm.expectRevert(ICopperlotExchange.OrderNotActive.selector);
        exchange.buy{value: 1 ether}(ask, 1, address(0));
        vm.warp(o.endTime);
        vm.expectRevert(ICopperlotExchange.OrderNotActive.selector);
        exchange.buy{value: 1 ether}(ask, 1, address(0));
        vm.warp(o.endTime - 1);
        exchange.buy{value: 1 ether}(ask, 1, address(0));
    }

    function test_buy_privateAsk() public {
        uint256 id = nft.mint(maker);
        Order memory o = _ask721(address(nft), id, 1 ether);
        o.taker = other;
        SignedOrder memory ask = _sign(o);
        vm.prank(taker);
        vm.expectRevert(ICopperlotExchange.NotTaker.selector);
        exchange.buy{value: 1 ether}(ask, 1, address(0));
        vm.prank(other);
        exchange.buy{value: 1 ether}(ask, 1, address(0));
    }

    function test_buy_revertsOnTampering() public {
        uint256 id = nft.mint(maker);
        SignedOrder memory ask = _sign(_ask721(address(nft), id, 1 ether));
        ask.order.startPrice = 1;
        ask.order.endPrice = 1;
        vm.prank(taker);
        vm.expectRevert(ICopperlotExchange.BadSignature.selector);
        exchange.buy{value: 1 ether}(ask, 1, address(0));
    }

    function test_buy_respectsMaxFee() public {
        uint256 id = art.mint(maker);
        Order memory o = _ask721(address(art), id, 1 ether);
        o.maxFeeBps = 600; // 1% + 5%
        SignedOrder memory ask = _sign(o);
        vm.prank(admin);
        registry.setDefaultFee(101);
        vm.prank(taker);
        vm.expectRevert(ICopperlotExchange.FeesAboveMax.selector);
        exchange.buy{value: 1 ether}(ask, 1, address(0));

        vm.prank(admin);
        registry.setDefaultFee(100);
        vm.prank(taker);
        exchange.buy{value: 1 ether}(ask, 1, address(0));
    }

    function test_buy_revertsWithTooLittleEth() public {
        uint256 id = nft.mint(maker);
        SignedOrder memory ask = _sign(_ask721(address(nft), id, 1 ether));
        vm.prank(taker);
        vm.expectRevert(ICopperlotExchange.ValueTooLow.selector);
        exchange.buy{value: 1 ether - 1}(ask, 1, address(0));
    }

    function test_buy_currencyMustBeAllowed() public {
        uint256 id = nft.mint(maker);
        Order memory o = _ask721(address(nft), id, 1 ether);
        o.currency = address(weth);
        SignedOrder memory ask = _sign(o);
        vm.prank(admin);
        registry.setCurrency(address(weth), false);
        vm.prank(taker);
        vm.expectRevert(ICopperlotExchange.CurrencyNotAllowed.selector);
        exchange.buy(ask, 1, address(0));
    }

    /// proceeds the seller can't receive must not block the sale
    function test_buy_fromWalletThatRefusesEth() public {
        MockWallet wallet = new MockWallet(maker);
        uint256 id = nft.mint(address(wallet));
        wallet.exec(address(nft), 0, abi.encodeCall(nft.setApprovalForAll, (address(exchange), true)));
        Order memory o = _ask721(address(nft), id, 1 ether);
        o.maker = address(wallet);

        SignedOrder memory ask = _sign(o);
        vm.prank(taker);
        exchange.buy{value: 1 ether}(ask, 1, address(0));
        assertEq(address(wallet).balance, 0);
        assertEq(pool.balanceOf(address(wallet)), 0.99 ether);

        wallet.exec(address(pool), 0, abi.encodeCall(pool.withdraw, (0.99 ether, other)));
        assertEq(pool.balanceOf(address(wallet)), 0);
    }

    function test_buy_paused() public {
        uint256 id = nft.mint(maker);
        Order memory o = _ask721(address(nft), id, 1 ether);
        SignedOrder memory ask = _sign(o);
        vm.prank(admin);
        exchange.pause();
        vm.prank(taker);
        vm.expectRevert(Pausable.EnforcedPause.selector);
        exchange.buy{value: 1 ether}(ask, 1, address(0));

        // makers can always get out
        Order[] memory list = new Order[](1);
        list[0] = o;
        vm.startPrank(maker);
        exchange.cancel(list);
        exchange.cancelAll();
    }

    // -- sweep ----------------------------------------------------------

    function _items(
        uint256 n
    ) internal returns (SweepItem[] memory items) {
        items = new SweepItem[](n);
        for (uint256 i; i < n; ++i) {
            items[i] = SweepItem({ask: _sign(_ask721(address(nft), nft.mint(maker), 1 ether)), units: 1});
        }
    }

    function test_sweep() public {
        SweepItem[] memory items = _items(4);
        uint256 before = taker.balance;
        vm.prank(taker);
        uint256 bought = exchange.sweep{value: 5 ether}(items, address(0), 4);
        assertEq(bought, 4);
        assertEq(before - taker.balance, 4 ether);
        assertEq(nft.balanceOf(taker), 4);
        assertEq(address(exchange).balance, 0);
    }

    function test_sweep_skipsWhatFails() public {
        SweepItem[] memory items = _items(3);
        // sold somewhere else in the meantime
        vm.prank(maker);
        nft.transferFrom(maker, other, items[1].ask.order.identifier);

        uint256 before = taker.balance;
        vm.prank(taker);
        uint256 bought = exchange.sweep{value: 3 ether}(items, address(0), 2);
        assertEq(bought, 2);
        assertEq(before - taker.balance, 2 ether);
        assertEq(_filled(items[1].ask.order), 0, "skipped item must stay open");

        vm.prank(taker);
        vm.expectRevert(abi.encodeWithSelector(ICopperlotExchange.SweepTooSmall.selector, 0, 1));
        exchange.sweep{value: 3 ether}(items, address(0), 1);
    }

    function test_sweep_clampsToWhatIsLeft() public {
        multi.mint(maker, 1, 10);
        Order memory o = _ask1155(1, 10, 0.1 ether);
        SweepItem[] memory items = new SweepItem[](2);
        items[0] = SweepItem({ask: _sign(o), units: 7});
        items[1] = items[0]; // same ask twice
        uint256 before = taker.balance;
        vm.prank(taker);
        assertEq(exchange.sweep{value: 2 ether}(items, address(0), 0), 10);
        assertEq(before - taker.balance, 1 ether);
        assertEq(multi.balanceOf(taker, 1), 10);
    }

    function test_sweepItem_onlySelf() public {
        SweepItem[] memory items = _items(1);
        vm.expectRevert(ICopperlotExchange.OnlySelf.selector);
        exchange.sweepItem(items[0], taker, taker, 1 ether);
    }

    function testFuzz_decliningPriceStaysInRange(
        uint96 start,
        uint96 end,
        uint32 duration,
        uint32 elapsed
    ) public {
        vm.assume(duration > 0);
        elapsed = uint32(bound(elapsed, 0, duration - 1));
        (start, end) = start > end ? (start, end) : (end, start);
        vm.deal(taker, start);

        uint256 id = nft.mint(maker);
        Order memory o = _ask721(address(nft), id, start);
        o.endPrice = end;
        o.endTime = o.startTime + duration;
        SignedOrder memory ask = _sign(o);
        skip(elapsed);
        vm.prank(taker);
        exchange.buy{value: start}(ask, 1, address(0));
        uint256 paid = start - taker.balance;
        assertLe(paid, start);
        assertGe(paid, end);
    }
}
