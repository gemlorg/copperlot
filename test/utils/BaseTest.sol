// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {CopperlotAuctionHouse} from "../../src/CopperlotAuctionHouse.sol";
import {CopperlotExchange} from "../../src/CopperlotExchange.sol";
import {CopperlotPool} from "../../src/CopperlotPool.sol";
import {FeeRegistry} from "../../src/FeeRegistry.sol";
import {ICopperlotExchange} from "../../src/interfaces/ICopperlotExchange.sol";
import {MatchKind, Order, Side, SignedOrder, SweepItem, TokenKind} from "../../src/lib/OrderTypes.sol";
import {MockERC1155} from "../mocks/MockERC1155.sol";
import {MockERC721} from "../mocks/MockERC721.sol";
import {MockRoyaltyNFT} from "../mocks/MockRoyaltyNFT.sol";
import {MockWETH} from "../mocks/MockWETH.sol";

abstract contract BaseTest is Test {
    CopperlotExchange exchange;
    CopperlotAuctionHouse house;
    CopperlotPool pool;
    FeeRegistry registry;
    MockWETH weth;

    MockERC721 nft;
    MockERC1155 multi;
    MockRoyaltyNFT art;

    address admin = makeAddr("admin");
    address treasury = makeAddr("treasury");
    address artist = makeAddr("artist");

    address maker;
    uint256 makerKey;
    address taker;
    uint256 takerKey;
    address other = makeAddr("other");

    uint256 private _salt;

    function setUp() public virtual {
        vm.warp(1_750_000_000);
        (maker, makerKey) = makeAddrAndKey("maker");
        (taker, takerKey) = makeAddrAndKey("taker");

        registry = new FeeRegistry(admin, treasury, 100); // 1%
        pool = new CopperlotPool(admin);
        exchange = new CopperlotExchange(admin, registry, pool);
        house = new CopperlotAuctionHouse(admin, registry, pool, exchange);

        weth = new MockWETH();
        nft = new MockERC721();
        multi = new MockERC1155();
        art = new MockRoyaltyNFT(artist, 500);

        address[] memory spenders = new address[](2);
        spenders[0] = address(exchange);
        spenders[1] = address(house);
        vm.startPrank(admin);
        pool.bootstrapSpenders(spenders);
        registry.setCurrency(address(weth), true);
        vm.stopPrank();

        _setUpAccount(maker);
        _setUpAccount(taker);
        _setUpAccount(other);
    }

    function _setUpAccount(
        address who
    ) internal {
        vm.deal(who, 1000 ether);
        vm.startPrank(who);
        weth.deposit{value: 100 ether}();
        weth.approve(address(exchange), type(uint256).max);
        nft.setApprovalForAll(address(exchange), true);
        multi.setApprovalForAll(address(exchange), true);
        art.setApprovalForAll(address(exchange), true);
        nft.setApprovalForAll(address(house), true);
        multi.setApprovalForAll(address(house), true);
        art.setApprovalForAll(address(house), true);
        vm.stopPrank();
    }

    function _ask721(
        address collection,
        uint256 id,
        uint256 price
    ) internal returns (Order memory o) {
        o.side = Side.Ask;
        o.tokenKind = TokenKind.ERC721;
        o.maker = maker;
        o.collection = collection;
        o.identifier = id;
        o.startPrice = price;
        o.endPrice = price;
        o.amount = 1;
        o.startTime = uint64(block.timestamp);
        o.endTime = uint64(block.timestamp + 7 days);
        o.maxFeeBps = 1300;
        o.counter = exchange.counterOf(maker);
        o.salt = ++_salt;
    }

    function _ask1155(
        uint256 id,
        uint128 amount,
        uint256 price
    ) internal returns (Order memory o) {
        o = _ask721(address(multi), id, price);
        o.tokenKind = TokenKind.ERC1155;
        o.amount = amount;
    }

    function _bid(
        address collection,
        MatchKind kind,
        uint256 identifier,
        uint256 price
    ) internal returns (Order memory o) {
        o = _ask721(collection, identifier, price);
        o.side = Side.Bid;
        o.matchKind = kind;
        o.currency = address(weth);
        o.maxFeeBps = 0;
    }

    function _digest(
        bytes32 structHash
    ) internal view returns (bytes32) {
        return keccak256(abi.encodePacked("\x19\x01", exchange.domainSeparator(), structHash));
    }

    function _sign(
        Order memory o
    ) internal view returns (SignedOrder memory s) {
        return _signAs(o, makerKey);
    }

    function _signAs(
        Order memory o,
        uint256 key
    ) internal view returns (SignedOrder memory s) {
        (uint8 v, bytes32 r, bytes32 ss) = vm.sign(key, _digest(exchange.hashOrder(o)));
        s.order = o;
        s.signature = abi.encodePacked(r, ss, v);
    }

    function _filled(
        Order memory o
    ) internal view returns (uint256 filled) {
        (filled,) = exchange.orderStatus(exchange.hashOrder(o));
    }
}
