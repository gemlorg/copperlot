// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

interface ICopperlotPool {
    function balanceOf(
        address account
    ) external view returns (uint256);

    function deposit() external payable;

    function depositFor(
        address account
    ) external payable;

    function withdraw(
        uint256 amount,
        address to
    ) external;

    function pull(
        address from,
        uint256 amount
    ) external;
}
