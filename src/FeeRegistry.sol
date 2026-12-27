// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {IERC2981} from "@openzeppelin/contracts/interfaces/IERC2981.sol";
import {IFeeRegistry} from "./interfaces/IFeeRegistry.sol";

/**
 * @title FeeRegistry
 * @notice Protocol fees, creator royalties and the list of ERC-20s orders may be priced in.
 */
contract FeeRegistry is IFeeRegistry, Ownable2Step {
    uint256 public constant BPS = 10_000;

    /// @notice The protocol can never charge more than 3%
    uint256 public constant MAX_PROTOCOL_FEE_BPS = 300;

    /// @notice Royalties above 10% are cut down to 10%
    uint256 public constant MAX_ROYALTY_BPS = 1000;

    /// @dev Gas given to a collection's `royaltyInfo`. Collections that need more are treated as royalty free.
    uint256 internal constant ROYALTY_GAS = 100_000;

    struct FeeOverride {
        bool set;
        uint16 bps;
    }

    struct RoyaltyOverride {
        address receiver;
        uint16 bps;
        bool set;
    }

    uint16 public defaultFeeBps;
    address public override protocolRecipient;

    mapping(address => FeeOverride) public feeOverrides;
    mapping(address => RoyaltyOverride) public royaltyOverrides;
    mapping(address => bool) public override isCurrencyAllowed;

    event DefaultFeeUpdated(uint256 bps);
    event FeeOverrideUpdated(address indexed collection, bool set, uint256 bps);
    event ProtocolRecipientUpdated(address recipient);
    event RoyaltyOverrideUpdated(address indexed collection, address receiver, uint256 bps);
    event RoyaltyOverrideCleared(address indexed collection);
    event CurrencyUpdated(address indexed currency, bool allowed);

    constructor(
        address owner_,
        address recipient,
        uint16 feeBps
    ) Ownable(owner_) {
        require(recipient != address(0), "FeeRegistry: zero recipient");
        require(feeBps <= MAX_PROTOCOL_FEE_BPS, "FeeRegistry: fee too high");
        protocolRecipient = recipient;
        defaultFeeBps = feeBps;
    }

    // ------------------------------------------------------------------
    // views
    // ------------------------------------------------------------------

    /**
     * @notice Fees owed on a sale of `tokenId` for `gross` in total.
     */
    function quote(
        address collection,
        uint256 tokenId,
        uint256 gross
    ) external view override returns (FeeQuote memory q) {
        q.protocolFee = gross * protocolFeeBps(collection) / BPS;
        q.protocolRecipient = protocolRecipient;
        (q.royaltyReceiver, q.royalty) = royaltyFor(collection, tokenId, gross);
    }

    function protocolFeeBps(
        address collection
    ) public view override returns (uint256) {
        FeeOverride memory o = feeOverrides[collection];
        return o.set ? o.bps : defaultFeeBps;
    }

    /**
     * @notice Royalty for a sale. An override set here wins over what the collection reports by ERC-2981.
     * Never reverts because of the collection: anything that is not a clean answer means no royalty.
     */
    function royaltyFor(
        address collection,
        uint256 tokenId,
        uint256 gross
    ) public view override returns (address receiver, uint256 amount) {
        uint256 cap = gross * MAX_ROYALTY_BPS / BPS;

        RoyaltyOverride memory o = royaltyOverrides[collection];
        if (o.set) {
            receiver = o.receiver;
            amount = gross * o.bps / BPS;
        } else {
            bytes memory data = abi.encodeCall(IERC2981.royaltyInfo, (tokenId, gross));
            // Assembly so that a hostile collection can't make us copy an arbitrarily long return value.
            assembly ("memory-safe") {
                mstore(0x00, 0)
                mstore(0x20, 0)
                let ok := staticcall(ROYALTY_GAS, collection, add(data, 0x20), mload(data), 0x00, 0x40)
                if and(ok, gt(returndatasize(), 0x3f)) {
                    let r := mload(0x00)
                    if iszero(shr(160, r)) {
                        receiver := r
                        amount := mload(0x20)
                    }
                }
            }
            if (amount > cap) amount = cap;
        }

        if (receiver == address(0) || amount == 0) return (address(0), 0);
    }

    // ------------------------------------------------------------------
    // admin
    // ------------------------------------------------------------------

    function setDefaultFee(
        uint16 bps
    ) external onlyOwner {
        require(bps <= MAX_PROTOCOL_FEE_BPS, "FeeRegistry: fee too high");
        defaultFeeBps = bps;
        emit DefaultFeeUpdated(bps);
    }

    /// @param set false goes back to the default fee, `bps` is ignored then
    function setFeeOverride(
        address collection,
        bool set,
        uint16 bps
    ) external onlyOwner {
        require(bps <= MAX_PROTOCOL_FEE_BPS, "FeeRegistry: fee too high");
        feeOverrides[collection] = FeeOverride({set: set, bps: set ? bps : 0});
        emit FeeOverrideUpdated(collection, set, bps);
    }

    function setProtocolRecipient(
        address recipient
    ) external onlyOwner {
        require(recipient != address(0), "FeeRegistry: zero recipient");
        protocolRecipient = recipient;
        emit ProtocolRecipientUpdated(recipient);
    }

    function setCurrency(
        address currency,
        bool allowed
    ) external onlyOwner {
        require(currency.code.length > 0, "FeeRegistry: not a contract");
        isCurrencyAllowed[currency] = allowed;
        emit CurrencyUpdated(currency, allowed);
    }

    /**
     * @notice Set a collection wide royalty. For collections without ERC-2981, or with a broken one.
     * Callable by the registry owner or by the collection's `owner()`.
     */
    function setRoyaltyOverride(
        address collection,
        address receiver,
        uint16 bps
    ) external {
        _requireCollectionAdmin(collection);
        require(bps <= MAX_ROYALTY_BPS, "FeeRegistry: royalty too high");
        royaltyOverrides[collection] = RoyaltyOverride({receiver: receiver, bps: bps, set: true});
        emit RoyaltyOverrideUpdated(collection, receiver, bps);
    }

    function clearRoyaltyOverride(
        address collection
    ) external {
        _requireCollectionAdmin(collection);
        delete royaltyOverrides[collection];
        emit RoyaltyOverrideCleared(collection);
    }

    function _requireCollectionAdmin(
        address collection
    ) internal view {
        if (msg.sender == owner()) return;
        require(Ownable(collection).owner() == msg.sender, "FeeRegistry: not authorized");
    }
}
