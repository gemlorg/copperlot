// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ERC1155Holder} from "@openzeppelin/contracts/token/ERC1155/utils/ERC1155Holder.sol";
import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";

/// Smart wallet with one signer. Refuses ETH unless told otherwise.
contract MockWallet is ERC1155Holder {
    address public signer;
    bool public acceptEth;

    constructor(
        address signer_
    ) {
        signer = signer_;
    }

    receive() external payable {
        require(acceptEth, "no eth");
    }

    function setAcceptEth(
        bool v
    ) external {
        acceptEth = v;
    }

    function exec(
        address to,
        uint256 value,
        bytes calldata data
    ) external returns (bytes memory) {
        (bool ok, bytes memory ret) = to.call{value: value}(data);
        require(ok, "exec failed");
        return ret;
    }

    function isValidSignature(
        bytes32 hash,
        bytes calldata sig
    ) external view returns (bytes4) {
        return ECDSA.recover(hash, sig) == signer ? this.isValidSignature.selector : bytes4(0xffffffff);
    }
}
