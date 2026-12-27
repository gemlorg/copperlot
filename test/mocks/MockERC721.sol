// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";

contract MockERC721 is ERC721 {
    uint256 public nextId = 1;

    constructor() ERC721("Mock", "MOCK") {}

    function mint(
        address to
    ) public returns (uint256 id) {
        id = nextId++;
        _mint(to, id);
    }

    function mintId(
        address to,
        uint256 id
    ) public {
        _mint(to, id);
    }
}
