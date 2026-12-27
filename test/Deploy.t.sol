// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {Deploy} from "../script/Deploy.s.sol";
import {MockWETH} from "./mocks/MockWETH.sol";

contract DeployTest is Test {
    function test_deploy() public {
        Deploy script = new Deploy();
        address owner = makeAddr("owner");
        address weth = address(new MockWETH());
        Deploy.Deployment memory d = script.deploy(address(script), owner, makeAddr("fees"), 100, weth);

        assertTrue(d.pool.isSpender(address(d.exchange)));
        assertTrue(d.pool.isSpender(address(d.auctionHouse)));
        assertTrue(d.registry.isCurrencyAllowed(weth));
        assertEq(address(d.auctionHouse.exchange()), address(d.exchange));
        vm.startPrank(owner);
        d.registry.acceptOwnership();
        d.pool.acceptOwnership();
        d.exchange.acceptOwnership();
        d.auctionHouse.acceptOwnership();
    }
}
