// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Order, SignedOrder, SweepItem} from "../lib/OrderTypes.sol";

interface ICopperlotExchange {
    event OrderFilled(
        bytes32 indexed orderHash,
        address indexed maker,
        address indexed taker,
        uint256 tokenId,
        uint256 units,
        uint256 gross
    );
    event OrderCancelled(bytes32 indexed orderHash, address indexed maker);
    event CounterIncremented(address indexed maker, uint256 counter);
    event SweepItemSkipped(uint256 index, bytes reason);

    error WrongSide();
    error OrderNotActive();
    error OrderIsCancelled();
    error NotTaker();
    error NotMaker();
    error BadUnits();
    error NotEnoughUnits();
    error StaleCounter();
    error GroupAlreadyFilled();
    error BadSignature();
    error TokenNotAccepted();
    error BadPriceRange();
    error CurrencyNotAllowed();
    error FeesAboveMax();
    error ProceedsTooLow(uint256 proceeds, uint256 minimum);
    error ValueTooLow();
    error SweepTooSmall(uint256 bought, uint256 minimum);
    error OnlySelf();
    error OnlyPool();

    function buy(
        SignedOrder calldata ask,
        uint256 units,
        address recipient
    ) external payable;

    function sweep(
        SweepItem[] calldata items,
        address recipient,
        uint256 minUnits
    ) external payable returns (uint256 bought);

    function acceptBid(
        SignedOrder calldata bid,
        uint256 tokenId,
        uint256 units,
        bytes32[] calldata criteriaProof,
        uint256 minProceeds
    ) external;

    function cancel(
        Order[] calldata orders
    ) external;

    function cancelAll() external returns (uint256 counter);

    function counterOf(
        address maker
    ) external view returns (uint256);

    function orderStatus(
        bytes32 orderHash
    ) external view returns (uint128 filled, bool cancelled);

    function groupWinner(
        address maker,
        bytes32 group
    ) external view returns (bytes32 orderHash);

    function hashOrder(
        Order calldata order
    ) external pure returns (bytes32);
}
