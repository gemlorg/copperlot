// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ICopperlotExchange} from "../interfaces/ICopperlotExchange.sol";
import {Order} from "../lib/OrderTypes.sol";

/// @notice Read-only helper for order books and the SDK. Not used by other contracts.
contract CopperlotLens {
    enum OrderState {
        Open,
        NotStarted,
        Expired,
        Cancelled,
        Filled,
        GroupFilled
    }

    struct OrderView {
        bytes32 orderHash;
        OrderState state;
        uint256 unitsLeft;
    }

    ICopperlotExchange public immutable exchange;

    constructor(
        ICopperlotExchange exchange_
    ) {
        exchange = exchange_;
    }

    /// @dev Doesn't check signatures, balances and approvals.
    /// TODO: balances + approvals, callers have to multicall those for now
    function viewOrders(
        Order[] calldata orders
    ) external view returns (OrderView[] memory views) {
        views = new OrderView[](orders.length);
        for (uint256 i; i < orders.length; ++i) {
            views[i] = viewOrder(orders[i]);
        }
    }

    function viewOrder(
        Order calldata order
    ) public view returns (OrderView memory v) {
        v.orderHash = exchange.hashOrder(order);
        (uint128 filled, bool cancelled) = exchange.orderStatus(v.orderHash);
        v.unitsLeft = order.amount - filled;

        bytes32 winner = exchange.groupWinner(order.maker, order.group);
        if (cancelled || order.counter != exchange.counterOf(order.maker)) v.state = OrderState.Cancelled;
        else if (v.unitsLeft == 0) v.state = OrderState.Filled;
        else if (winner != bytes32(0) && winner != v.orderHash) v.state = OrderState.GroupFilled;
        else if (block.timestamp >= order.endTime) v.state = OrderState.Expired;
        else if (block.timestamp < order.startTime) v.state = OrderState.NotStarted;
    }
}
