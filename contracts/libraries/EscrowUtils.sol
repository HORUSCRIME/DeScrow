// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

library EscrowUtils {
    enum EscrowStatus {
        PENDING,
        FUNDED,
        IN_DISPUTE,
        COMPLETED,
        CANCELLED,
        EXPIRED
    }

    struct Escrow {
        address buyer;
        address seller;
        address arbitrator;
        uint256 amount;
        uint256 createdAt;
        uint256 expiryTime;
        EscrowStatus status;
        bool disputeRaised;
        bool buyerConfirmed;
        bool sellerConfirmed;
    }

    function generateEscrowId(
        address buyer,
        address seller,
        uint256 nonce
    ) internal pure returns (bytes32) {
        return keccak256(abi.encodePacked(buyer, seller, nonce));
    }

    function isExpired(Escrow memory escrow) internal view returns (bool) {
        return block.timestamp > escrow.expiryTime;
    }

    function canReleaseFunds(Escrow memory escrow) internal view returns (bool) {
        return escrow.status == EscrowStatus.FUNDED && 
               escrow.buyerConfirmed && 
               escrow.sellerConfirmed && 
               !escrow.disputeRaised;
    }
}