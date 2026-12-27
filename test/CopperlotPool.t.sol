// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {CopperlotPool} from "../src/CopperlotPool.sol";

contract CopperlotPoolTest is Test {
    CopperlotPool pool;

    address owner = makeAddr("owner");
    address alice = makeAddr("alice");
    address spender = makeAddr("spender");

    function setUp() public {
        pool = new CopperlotPool(owner);
        address[] memory spenders = new address[](1);
        spenders[0] = spender;
        vm.prank(owner);
        pool.bootstrapSpenders(spenders);
        vm.deal(alice, 10 ether);
    }

    function test_deposit_withdraw() public {
        vm.startPrank(alice);
        pool.deposit{value: 3 ether}();
        (bool ok,) = address(pool).call{value: 1 ether}("");
        assertTrue(ok);
        assertEq(pool.balanceOf(alice), 4 ether);

        pool.withdraw(1.5 ether, address(0xCAFE));
        assertEq(address(0xCAFE).balance, 1.5 ether);
        assertEq(pool.balanceOf(alice), 2.5 ether);
    }

    function test_withdraw_revertsAboveBalance() public {
        vm.startPrank(alice);
        pool.deposit{value: 1 ether}();
        vm.expectRevert(
            abi.encodeWithSelector(CopperlotPool.InsufficientBalance.selector, alice, 1 ether, 1 ether + 1)
        );
        pool.withdraw(1 ether + 1, alice);
    }

    function test_pull() public {
        vm.prank(alice);
        pool.deposit{value: 1 ether}();

        vm.expectRevert(CopperlotPool.NotSpender.selector);
        pool.pull(alice, 1);

        vm.prank(spender);
        pool.pull(alice, 0.4 ether);
        assertEq(spender.balance, 0.4 ether);
        assertEq(pool.balanceOf(alice), 0.6 ether);
    }

    function test_newSpenderNeedsDelay() public {
        address next = makeAddr("next");
        vm.startPrank(owner);
        vm.expectRevert(CopperlotPool.AlreadyBootstrapped.selector);
        pool.bootstrapSpenders(new address[](0));

        vm.expectRevert(CopperlotPool.SpenderNotReady.selector);
        pool.activateSpender(next);

        pool.proposeSpender(next);
        skip(2 days - 1);
        vm.expectRevert(CopperlotPool.SpenderNotReady.selector);
        pool.activateSpender(next);

        skip(1);
        pool.activateSpender(next);
        assertTrue(pool.isSpender(next));

        pool.revokeSpender(next);
        assertFalse(pool.isSpender(next));
    }
}
