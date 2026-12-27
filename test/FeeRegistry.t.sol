// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {FeeRegistry} from "../src/FeeRegistry.sol";
import {IFeeRegistry} from "../src/interfaces/IFeeRegistry.sol";
import {MockERC721} from "./mocks/MockERC721.sol";
import {MockRoyaltyNFT} from "./mocks/MockRoyaltyNFT.sol";

contract LongReturnData {
    fallback() external {
        assembly {
            mstore(0x00, 0xbeef)
            mstore(0x20, 1000)
            return(0x00, 100000)
        }
    }
}

contract FeeRegistryTest is Test {
    FeeRegistry registry;
    MockERC721 plain;
    MockRoyaltyNFT art;

    address owner = address(0x0123);
    address treasury = address(0x7EA);
    address artist = address(0xA27);

    function setUp() public {
        registry = new FeeRegistry(owner, treasury, 100);
        plain = new MockERC721();
        art = new MockRoyaltyNFT(artist, 500);
    }

    function testQuoteWithErc2981() public view {
        IFeeRegistry.FeeQuote memory q = registry.quote(address(art), 1, 2 ether);
        assertEq(q.protocolFee, 0.02 ether);
        assertEq(q.protocolRecipient, treasury);
        assertEq(q.royalty, 0.1 ether);
        assertEq(q.royaltyReceiver, artist);
    }

    function testNoRoyaltyWithoutErc2981() public view {
        (address receiver, uint256 amount) = registry.royaltyFor(address(plain), 1, 1 ether);
        assertEq(receiver, address(0));
        assertEq(amount, 0);
    }

    function testRoyaltyIsCapped() public {
        art.setDefaultRoyalty(artist, 5000);
        (, uint256 amount) = registry.royaltyFor(address(art), 1, 1 ether);
        assertEq(amount, 0.1 ether);
    }

    function testEoaCollectionHasNoRoyalty() public view {
        (address receiver, uint256 amount) = registry.royaltyFor(address(0x1234), 1, 1 ether);
        assertEq(receiver, address(0));
        assertEq(amount, 0);
    }

    function testLongReturnDataIsHarmless() public {
        address bad = address(new LongReturnData());
        (address receiver, uint256 amount) = registry.royaltyFor(bad, 1, 1 ether);
        assertEq(receiver, address(0xbeef));
        assertEq(amount, 1000);
    }

    function testCollectionOwnerCanOverrideRoyalty() public {
        registry.setRoyaltyOverride(address(art), address(0x99), 250);
        (address receiver, uint256 amount) = registry.royaltyFor(address(art), 1, 1 ether);
        assertEq(receiver, address(0x99));
        assertEq(amount, 0.025 ether);

        registry.clearRoyaltyOverride(address(art));
        (receiver,) = registry.royaltyFor(address(art), 1, 1 ether);
        assertEq(receiver, artist);
    }

    function testStrangerCannotOverrideRoyalty() public {
        vm.prank(address(0xBAD));
        vm.expectRevert("FeeRegistry: not authorized");
        registry.setRoyaltyOverride(address(art), address(0x99), 250);
    }

    function testZeroFeeOverride() public {
        vm.startPrank(owner);
        registry.setFeeOverride(address(art), true, 0);
        assertEq(registry.protocolFeeBps(address(art)), 0);
        registry.setFeeOverride(address(art), false, 0);
        assertEq(registry.protocolFeeBps(address(art)), 100);
    }

    function testFeeCap() public {
        vm.prank(owner);
        vm.expectRevert("FeeRegistry: fee too high");
        registry.setDefaultFee(301);
    }

    function testOnlyOwnerSetsFees() public {
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, address(this)));
        registry.setDefaultFee(1);
    }
}
