// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

interface IFeeRegistry {
    struct FeeQuote {
        uint256 protocolFee;
        address protocolRecipient;
        uint256 royalty;
        address royaltyReceiver;
    }

    function quote(
        address collection,
        uint256 tokenId,
        uint256 gross
    ) external view returns (FeeQuote memory);

    function protocolFeeBps(
        address collection
    ) external view returns (uint256);

    function protocolRecipient() external view returns (address);

    function royaltyFor(
        address collection,
        uint256 tokenId,
        uint256 gross
    ) external view returns (address receiver, uint256 amount);

    function isCurrencyAllowed(
        address currency
    ) external view returns (bool);
}
