// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {SafeTransferLib} from "solady/utils/SafeTransferLib.sol";
import {ICopperlotPool} from "./interfaces/ICopperlotPool.sol";

/// @title CopperlotPool
/// @notice Holds ETH that backs bids, and ETH that could not be pushed to its receiver.
/// @dev One balance can back any number of open bids, they are only funded in the moment they are filled.
///      Spenders are trusted: they can move any balance, so adding one takes `SPENDER_DELAY`.
contract CopperlotPool is ICopperlotPool, Ownable2Step {
    error InsufficientBalance(address account, uint256 balance, uint256 needed);
    error NotSpender();
    error AlreadyBootstrapped();
    error SpenderNotReady();
    error ZeroAddress();

    event Deposit(address indexed account, address indexed from, uint256 amount);
    event Withdrawal(address indexed account, address indexed to, uint256 amount);
    event Pulled(address indexed account, address indexed spender, uint256 amount);
    event SpenderProposed(address indexed spender, uint256 readyAt);
    event SpenderUpdated(address indexed spender, bool allowed);

    uint256 public constant SPENDER_DELAY = 2 days;

    mapping(address => uint256) public balanceOf;
    mapping(address => bool) public isSpender;
    /// @notice When a proposed spender can be activated, 0 if there is no proposal
    mapping(address => uint256) public spenderReadyAt;
    bool public bootstrapped;

    constructor(
        address owner_
    ) Ownable(owner_) {}

    receive() external payable {
        _credit(msg.sender, msg.value);
    }

    function deposit() external payable {
        _credit(msg.sender, msg.value);
    }

    /// @notice Add to somebody else's balance. Used for refunds and failed payouts, open to anyone.
    function depositFor(
        address account
    ) external payable {
        if (account == address(0)) revert ZeroAddress();
        _credit(account, msg.value);
    }

    function withdraw(
        uint256 amount,
        address to
    ) external {
        if (to == address(0)) revert ZeroAddress();
        _debit(msg.sender, amount);
        emit Withdrawal(msg.sender, to, amount);
        SafeTransferLib.safeTransferETH(to, amount);
    }

    /// @notice Take ETH out of `from`'s balance and send it to the calling spender.
    function pull(
        address from,
        uint256 amount
    ) external {
        if (!isSpender[msg.sender]) revert NotSpender();
        _debit(from, amount);
        emit Pulled(from, msg.sender, amount);
        SafeTransferLib.safeTransferETH(msg.sender, amount);
    }

    /*//////////////////////////////////////////////////////////////
                                 ADMIN
    //////////////////////////////////////////////////////////////*/

    /// @notice Set the first spenders right after deployment. Works once.
    function bootstrapSpenders(
        address[] calldata spenders
    ) external onlyOwner {
        if (bootstrapped) revert AlreadyBootstrapped();
        bootstrapped = true;
        for (uint256 i; i < spenders.length; ++i) {
            isSpender[spenders[i]] = true;
            emit SpenderUpdated(spenders[i], true);
        }
    }

    function proposeSpender(
        address spender
    ) external onlyOwner {
        uint256 readyAt = block.timestamp + SPENDER_DELAY;
        spenderReadyAt[spender] = readyAt;
        emit SpenderProposed(spender, readyAt);
    }

    function activateSpender(
        address spender
    ) external onlyOwner {
        uint256 readyAt = spenderReadyAt[spender];
        if (readyAt == 0 || block.timestamp < readyAt) revert SpenderNotReady();
        delete spenderReadyAt[spender];
        isSpender[spender] = true;
        emit SpenderUpdated(spender, true);
    }

    /// @notice Drops a spender, or a proposal, without delay.
    function revokeSpender(
        address spender
    ) external onlyOwner {
        delete spenderReadyAt[spender];
        isSpender[spender] = false;
        emit SpenderUpdated(spender, false);
    }

    /*//////////////////////////////////////////////////////////////
                                INTERNAL
    //////////////////////////////////////////////////////////////*/

    function _credit(
        address account,
        uint256 amount
    ) internal {
        // can't overflow, there is not enough ETH
        unchecked {
            balanceOf[account] += amount;
        }
        emit Deposit(account, msg.sender, amount);
    }

    function _debit(
        address account,
        uint256 amount
    ) internal {
        uint256 balance = balanceOf[account];
        if (balance < amount) revert InsufficientBalance(account, balance, amount);
        unchecked {
            balanceOf[account] = balance - amount;
        }
    }
}
