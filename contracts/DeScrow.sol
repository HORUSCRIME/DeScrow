// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/Pausable.sol";
import "./libraries/EscrowUtils.sol";
import "./interfaces/IArbitrator.sol";

contract DeScrow is ReentrancyGuard, Ownable, Pausable {
    using EscrowUtils for EscrowUtils.Escrow;

    mapping(bytes32 => EscrowUtils.Escrow) public escrows;
    mapping(address => uint256) public nonces;
    
    uint256 public platformFeePercent = 250; // 2.5%
    uint256 public constant FEE_DENOMINATOR = 10000;
    
    event EscrowCreated(bytes32 indexed escrowId, address indexed buyer, address indexed seller, uint256 amount);
    event FundsDeposited(bytes32 indexed escrowId, uint256 amount);
    event DeliveryConfirmed(bytes32 indexed escrowId, address indexed confirmedBy);
    event DisputeRaised(bytes32 indexed escrowId, address indexed raisedBy, string reason);
    event ArbitratorDecided(bytes32 indexed escrowId, address indexed arbitrator, bool awardToSeller);
    event FundsReleased(bytes32 indexed escrowId, address indexed recipient, uint256 amount);
    event EscrowExpired(bytes32 indexed escrowId);

    modifier onlyParties(bytes32 escrowId) {
        EscrowUtils.Escrow storage escrow = escrows[escrowId];
        require(
            msg.sender == escrow.buyer || 
            msg.sender == escrow.seller || 
            msg.sender == escrow.arbitrator,
            "Not authorized"
        );
        _;
    }

    modifier validEscrow(bytes32 escrowId) {
        require(escrows[escrowId].buyer != address(0), "Escrow not found");
        _;
    }

    constructor() Ownable(msg.sender) {}

    function createEscrow(
        address seller,
        address arbitrator,
        uint256 expiryTime
    ) external payable whenNotPaused returns (bytes32) {
        require(seller != address(0) && seller != msg.sender, "Invalid seller");
        require(expiryTime > block.timestamp, "Invalid expiry time");
        require(msg.value > 0, "Amount must be greater than 0");

        bytes32 escrowId = EscrowUtils.generateEscrowId(msg.sender, seller, nonces[msg.sender]++);
        
        escrows[escrowId] = EscrowUtils.Escrow({
            buyer: msg.sender,
            seller: seller,
            arbitrator: arbitrator,
            amount: msg.value,
            createdAt: block.timestamp,
            expiryTime: expiryTime,
            status: EscrowUtils.EscrowStatus.FUNDED,
            disputeRaised: false,
            buyerConfirmed: false,
            sellerConfirmed: false
        });

        emit EscrowCreated(escrowId, msg.sender, seller, msg.value);
        emit FundsDeposited(escrowId, msg.value);
        
        return escrowId;
    }

    function confirmDelivery(bytes32 escrowId) 
        external 
        validEscrow(escrowId) 
        whenNotPaused 
    {
        EscrowUtils.Escrow storage escrow = escrows[escrowId];
        require(msg.sender == escrow.buyer, "Only buyer can confirm");
        require(escrow.status == EscrowUtils.EscrowStatus.FUNDED, "Invalid status");
        require(!escrow.disputeRaised, "Dispute in progress");

        escrow.buyerConfirmed = true;
        emit DeliveryConfirmed(escrowId, msg.sender);

        if (escrow.sellerConfirmed) {
            _releaseFunds(escrowId);
        }
    }

    function requestPayment(bytes32 escrowId) 
        external 
        validEscrow(escrowId) 
        whenNotPaused 
    {
        EscrowUtils.Escrow storage escrow = escrows[escrowId];
        require(msg.sender == escrow.seller, "Only seller can request");
        require(escrow.status == EscrowUtils.EscrowStatus.FUNDED, "Invalid status");
        require(!escrow.disputeRaised, "Dispute in progress");

        escrow.sellerConfirmed = true;
        emit DeliveryConfirmed(escrowId, msg.sender);

        if (escrow.buyerConfirmed) {
            _releaseFunds(escrowId);
        }
    }

    function raiseDispute(bytes32 escrowId, string memory reason) 
        external 
        validEscrow(escrowId) 
        onlyParties(escrowId) 
        whenNotPaused 
    {
        EscrowUtils.Escrow storage escrow = escrows[escrowId];
        require(escrow.status == EscrowUtils.EscrowStatus.FUNDED, "Invalid status");
        require(!escrow.disputeRaised, "Dispute already raised");
        require(escrow.arbitrator != address(0), "No arbitrator assigned");

        escrow.disputeRaised = true;
        escrow.status = EscrowUtils.EscrowStatus.IN_DISPUTE;
        
        emit DisputeRaised(escrowId, msg.sender, reason);
    }

    function resolveDispute(bytes32 escrowId, bool awardToSeller) 
        external 
        validEscrow(escrowId) 
        whenNotPaused 
    {
        EscrowUtils.Escrow storage escrow = escrows[escrowId];
        require(msg.sender == escrow.arbitrator, "Only arbitrator can resolve");
        require(escrow.status == EscrowUtils.EscrowStatus.IN_DISPUTE, "No dispute to resolve");

        emit ArbitratorDecided(escrowId, msg.sender, awardToSeller);

        if (awardToSeller) {
            _transferFunds(escrowId, escrow.seller);
        } else {
            _transferFunds(escrowId, escrow.buyer);
        }
    }

    function withdrawExpired(bytes32 escrowId) 
        external 
        validEscrow(escrowId) 
        nonReentrant 
        whenNotPaused 
    {
        EscrowUtils.Escrow storage escrow = escrows[escrowId];
        require(block.timestamp > escrow.expiryTime, "Not expired yet");
        require(escrow.status == EscrowUtils.EscrowStatus.FUNDED, "Invalid status");
        require(!escrow.disputeRaised, "Dispute in progress");

        escrow.status = EscrowUtils.EscrowStatus.EXPIRED;
        emit EscrowExpired(escrowId);
        
        _transferFunds(escrowId, escrow.buyer);
    }

    function cancelEscrow(bytes32 escrowId) 
        external 
        validEscrow(escrowId) 
        nonReentrant 
        whenNotPaused 
    {
        EscrowUtils.Escrow storage escrow = escrows[escrowId];
        require(msg.sender == escrow.buyer, "Only buyer can cancel");
        require(escrow.status == EscrowUtils.EscrowStatus.FUNDED, "Invalid status");
        require(!escrow.disputeRaised, "Cannot cancel during dispute");

        escrow.status = EscrowUtils.EscrowStatus.CANCELLED;
        _transferFunds(escrowId, escrow.buyer);
    }

    function _releaseFunds(bytes32 escrowId) internal {
        EscrowUtils.Escrow storage escrow = escrows[escrowId];
        require(escrow.canReleaseFunds(), "Cannot release funds");
        
        escrow.status = EscrowUtils.EscrowStatus.COMPLETED;
        _transferFunds(escrowId, escrow.seller);
    }

    function _transferFunds(bytes32 escrowId, address recipient) internal nonReentrant {
        EscrowUtils.Escrow storage escrow = escrows[escrowId];
        uint256 amount = escrow.amount;
        uint256 platformFee = (amount * platformFeePercent) / FEE_DENOMINATOR;
        uint256 netAmount = amount - platformFee;

        escrow.amount = 0;

        (bool success, ) = payable(recipient).call{value: netAmount}("");
        require(success, "Transfer failed");

        if (platformFee > 0) {
            (bool feeSuccess, ) = payable(owner()).call{value: platformFee}("");
            require(feeSuccess, "Fee transfer failed");
        }

        emit FundsReleased(escrowId, recipient, netAmount);
    }

    function setPlatformFee(uint256 newFeePercent) external onlyOwner {
        require(newFeePercent <= 1000, "Fee too high"); // Max 10%
        platformFeePercent = newFeePercent;
    }

    function pause() external onlyOwner {
        _pause();
    }

    function unpause() external onlyOwner {
        _unpause();
    }

    function getEscrow(bytes32 escrowId) external view returns (EscrowUtils.Escrow memory) {
        return escrows[escrowId];
    }
}


