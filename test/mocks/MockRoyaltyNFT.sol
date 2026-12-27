// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import {ERC2981} from "@openzeppelin/contracts/token/common/ERC2981.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";

contract MockRoyaltyNFT is ERC721, ERC2981, Ownable {
    uint256 public nextId = 1;

    constructor(
        address receiver,
        uint96 bps
    ) ERC721("Royalty", "ROY") Ownable(msg.sender) {
        _setDefaultRoyalty(receiver, bps);
    }

    function mint(
        address to
    ) external returns (uint256 id) {
        id = nextId++;
        _mint(to, id);
    }

    function setDefaultRoyalty(
        address receiver,
        uint96 bps
    ) external {
        _setDefaultRoyalty(receiver, bps);
    }

    function setTokenRoyalty(
        uint256 id,
        address receiver,
        uint96 bps
    ) external {
        _setTokenRoyalty(id, receiver, bps);
    }

    function supportsInterface(
        bytes4 id
    ) public view override(ERC721, ERC2981) returns (bool) {
        return super.supportsInterface(id);
    }
}
