// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {BaseTest} from "./utils/BaseTest.sol";
import {CopperlotLens} from "../src/periphery/CopperlotLens.sol";
import {Order, SignedOrder} from "../src/lib/OrderTypes.sol";

contract CopperlotLensTest is BaseTest {
    CopperlotLens lens;

    function setUp() public override {
        super.setUp();
        lens = new CopperlotLens(exchange);
    }

    function _state(
        Order memory o
    ) internal view returns (CopperlotLens.OrderState) {
        return lens.viewOrder(o).state;
    }

    function test_states() public {
        multi.mint(maker, 1, 10);
        Order memory o = _ask1155(1, 10, 0.1 ether);
        assertTrue(_state(o) == CopperlotLens.OrderState.Open);

        SignedOrder memory ask = _sign(o);
        vm.prank(taker);
        exchange.buy{value: 1 ether}(ask, 4, address(0));
        assertEq(lens.viewOrder(o).unitsLeft, 6);
        assertTrue(_state(o) == CopperlotLens.OrderState.Open);

        vm.prank(taker);
        exchange.buy{value: 1 ether}(ask, 6, address(0));
        assertTrue(_state(o) == CopperlotLens.OrderState.Filled);

        Order memory late = _ask1155(1, 1, 1);
        late.startTime += 10;
        assertTrue(_state(late) == CopperlotLens.OrderState.NotStarted);
        vm.warp(late.endTime);
        assertTrue(_state(late) == CopperlotLens.OrderState.Expired);
        vm.prank(maker);
        exchange.cancelAll();
        assertTrue(_state(late) == CopperlotLens.OrderState.Cancelled);
    }
}
