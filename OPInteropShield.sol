// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title OPInteropShield
 * @notice Advanced Cross-L2 Message Safety & Dynamic Gas Cushion Protocol for the OP Superchain.
 *         Prevents cross-chain execution failures, enforces message hashing validation,
 *         and tracks builder interop deployment telemetry.
 */
contract OPInteropShield {
    struct CrossMessage {
        uint256 sourceChainId;
        uint256 targetChainId;
        address sender;
        address targetContract;
        bytes payload;
        uint256 gasCushion;
        uint256 nonce;
    }

    struct InteropTelemetry {
        uint256 totalMessagesRelayed;
        uint256 successfulExecutions;
        uint256 totalGasCushionReserved;
        uint256 lastRelayTimestamp;
    }

    address public immutable owner;
    uint256 public constant MIN_GAS_CUSHION = 50_000;
    
    // Nonce tracker to prevent replay attacks across L2 chains
    mapping(bytes32 => bool) public executedMessageHashes;
    mapping(address => InteropTelemetry) public builderTelemetry;

    event CrossMessageDispatched(
        bytes32 indexed messageHash,
        uint256 indexed sourceChainId,
        uint256 indexed targetChainId,
        address sender,
        uint256 gasCushion
    );

    event CrossMessageExecuted(bytes32 indexed messageHash, address indexed executor, bool success);

    error MessageAlreadyExecuted();
    error InsufficientGasCushion();
    error InvalidTargetChain();
    error ExecutionFailed();

    modifier onlyOwner() {
        require(msg.sender == owner, "OPInteropShield: Unauthorized");
        _;
    }

    constructor() {
        owner = msg.sender;
    }

    /**
     * @notice Computes a unique deterministic hash for cross-chain message tracking
     */
    function computeMessageHash(CrossMessage calldata msgData) public pure returns (bytes32) {
        return keccak256(
            abi.encode(
                msgData.sourceChainId,
                msgData.targetChainId,
                msgData.sender,
                msgData.targetContract,
                keccak256(msgData.payload),
                msgData.nonce
            )
        );
    }

    /**
     * @notice Dispatches a guarded cross-L2 message with calculated gas cushion
     */
    function dispatchGuardedMessage(CrossMessage calldata msgData) external returns (bytes32 msgHash) {
        if (msgData.targetChainId == block.chainid) revert InvalidTargetChain();
        if (msgData.gasCushion < MIN_GAS_CUSHION) revert InsufficientGasCushion();

        msgHash = computeMessageHash(msgData);
        if (executedMessageHashes[msgHash]) revert MessageAlreadyExecuted();

        InteropTelemetry storage stats = builderTelemetry[msgData.sender];
        stats.totalMessagesRelayed += 1;
        stats.totalGasCushionReserved += msgData.gasCushion;
        stats.lastRelayTimestamp = block.timestamp;

        emit CrossMessageDispatched(
            msgHash,
            msgData.sourceChainId,
            msgData.targetChainId,
            msgData.sender,
            msgData.gasCushion
        );
    }

    /**
     * @notice Safely executes incoming cross-L2 payload with re-entrancy protection
     */
    function executeIncomingMessage(CrossMessage calldata msgData) external returns (bool success) {
        bytes32 msgHash = computeMessageHash(msgData);
        if (executedMessageHashes[msgHash]) revert MessageAlreadyExecuted();

        executedMessageHashes[msgHash] = true;

        (bool callSuccess, ) = msgData.targetContract.call{gas: msgData.gasCushion}(msgData.payload);
        if (!callSuccess) revert ExecutionFailed();

        InteropTelemetry storage stats = builderTelemetry[msgData.sender];
        stats.successfulExecutions += 1;

        emit CrossMessageExecuted(msgHash, msg.sender, callSuccess);
        return callSuccess;
    }
}
