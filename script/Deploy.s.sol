// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script, console} from "forge-std/Script.sol";
import {CopperlotAuctionHouse} from "../src/CopperlotAuctionHouse.sol";
import {CopperlotExchange} from "../src/CopperlotExchange.sol";
import {CopperlotPool} from "../src/CopperlotPool.sol";
import {FeeRegistry} from "../src/FeeRegistry.sol";
import {CopperlotLens} from "../src/periphery/CopperlotLens.sol";

/// Deploys everything and hands it to OWNER, who has to accept each contract (Ownable2Step).
/// See .env.example for the variables.
contract Deploy is Script {
    struct Deployment {
        FeeRegistry registry;
        CopperlotPool pool;
        CopperlotExchange exchange;
        CopperlotAuctionHouse auctionHouse;
        CopperlotLens lens;
    }

    function run() external returns (Deployment memory d) {
        address owner = vm.envAddress("OWNER");
        address feeRecipient = vm.envAddress("FEE_RECIPIENT");
        uint16 feeBps = uint16(vm.envOr("FEE_BPS", uint256(100)));
        address weth = vm.envAddress("WETH");

        vm.startBroadcast();
        d = deploy(msg.sender, owner, feeRecipient, feeBps, weth);
        vm.stopBroadcast();

        console.log("FeeRegistry          ", address(d.registry));
        console.log("CopperlotPool        ", address(d.pool));
        console.log("CopperlotExchange    ", address(d.exchange));
        console.log("CopperlotAuctionHouse", address(d.auctionHouse));
        console.log("CopperlotLens        ", address(d.lens));
    }

    /// @param deployer Whoever the calls below come from, owns the contracts until `owner` accepts
    function deploy(
        address deployer,
        address owner,
        address feeRecipient,
        uint16 feeBps,
        address weth
    ) public returns (Deployment memory d) {
        d.registry = new FeeRegistry(deployer, feeRecipient, feeBps);
        d.pool = new CopperlotPool(deployer);
        d.exchange = new CopperlotExchange(deployer, d.registry, d.pool);
        d.auctionHouse = new CopperlotAuctionHouse(deployer, d.registry, d.pool, d.exchange);
        d.lens = new CopperlotLens(d.exchange);

        d.registry.setCurrency(weth, true);
        address[] memory spenders = new address[](2);
        spenders[0] = address(d.exchange);
        spenders[1] = address(d.auctionHouse);
        d.pool.bootstrapSpenders(spenders);

        if (owner != deployer) {
            d.registry.transferOwnership(owner);
            d.pool.transferOwnership(owner);
            d.exchange.transferOwnership(owner);
            d.auctionHouse.transferOwnership(owner);
        }
    }
}
