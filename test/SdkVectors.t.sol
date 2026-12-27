// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {CopperlotAuctionHouse} from "../src/CopperlotAuctionHouse.sol";
import {CopperlotExchange} from "../src/CopperlotExchange.sol";
import {CopperlotPool} from "../src/CopperlotPool.sol";
import {FeeRegistry} from "../src/FeeRegistry.sol";
import {MockERC1155} from "./mocks/MockERC1155.sol";
import {MockERC721} from "./mocks/MockERC721.sol";

/// Replays calldata built and signed by the SDK, see sdk/test/vectors.test.ts
contract SdkVectorsTest is Test {
    CopperlotExchange constant exchange = CopperlotExchange(payable(address(0xE0001)));
    CopperlotAuctionHouse constant house = CopperlotAuctionHouse(payable(address(0xE0002)));
    MockERC721 constant nft = MockERC721(address(0xE0003));
    MockERC1155 constant multi = MockERC1155(address(0xE0004));

    CopperlotPool pool;
    address taker = makeAddr("taker");
    address maker;
    string json;

    function setUp() public {
        json = vm.readFile("test/fixtures/sdk-vectors.json");
        maker = vm.parseJsonAddress(json, ".maker");
        vm.warp(vm.parseJsonUint(json, ".timestamp"));

        FeeRegistry registry = new FeeRegistry(address(this), makeAddr("treasury"), 100);
        pool = new CopperlotPool(address(this));
        deployCodeTo("CopperlotExchange.sol", abi.encode(address(this), registry, pool), address(exchange));
        deployCodeTo(
            "CopperlotAuctionHouse.sol", abi.encode(address(this), registry, pool, exchange), address(house)
        );
        deployCodeTo("MockERC721.sol", address(nft));
        deployCodeTo("MockERC1155.sol", address(multi));

        address[] memory spenders = new address[](1);
        spenders[0] = address(exchange);
        pool.bootstrapSpenders(spenders);

        for (uint256 id = 1; id <= 4; ++id) {
            nft.mintId(maker, id);
        }
        nft.mintId(taker, 15);
        multi.mint(maker, 7, 25);

        vm.startPrank(maker);
        nft.setApprovalForAll(address(exchange), true);
        multi.setApprovalForAll(address(house), true);
        vm.stopPrank();
        vm.prank(taker);
        nft.setApprovalForAll(address(exchange), true);
        vm.deal(taker, 10 ether);
        pool.depositFor{value: 1 ether}(maker);
    }

    function _replay(
        address target,
        string memory key,
        uint256 value
    ) internal {
        bytes memory data = vm.parseJsonBytes(json, key);
        vm.prank(taker);
        (bool ok, bytes memory ret) = target.call{value: value}(data);
        if (!ok) {
            assembly {
                revert(add(ret, 0x20), mload(ret))
            }
        }
    }

    function test_buy() public {
        _replay(address(exchange), ".buy", 1 ether);
        assertEq(nft.ownerOf(1), taker);
        (uint128 filled,) = exchange.orderStatus(vm.parseJsonBytes32(json, ".askHash"));
        assertEq(filled, 1);
    }

    function test_sweepOfBatch() public {
        _replay(address(exchange), ".sweep", 0.9 ether);
        assertEq(nft.balanceOf(taker), 4);
    }

    function test_acceptCriteriaBid() public {
        _replay(address(exchange), ".acceptBid", 0);
        assertEq(nft.ownerOf(15), maker);
        assertEq(pool.balanceOf(maker), 0.5 ether);
    }

    function test_openAuction() public {
        _replay(address(house), ".openAuction", 1 ether);
        assertEq(house.minimumBid(vm.parseJsonBytes32(json, ".termsHash")), 1.05 ether);
        assertEq(multi.balanceOf(address(house), 7), 25);
    }
}
