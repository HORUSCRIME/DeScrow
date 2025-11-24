const { expect } = require("chai");
const { ethers } = require("hardhat");
const { time } = require("@nomicfoundation/hardhat-network-helpers");

describe("DeScrow", function () {
  let deScrow, owner, buyer, seller, arbitrator;
  const escrowAmount = ethers.parseEther("1.0");
  const expiryTime = Math.floor(Date.now() / 1000) + 86400; // 24 hours

  beforeEach(async function () {
    [owner, buyer, seller, arbitrator] = await ethers.getSigners();
    
    const DeScrow = await ethers.getContractFactory("DeScrow");
    deScrow = await DeScrow.deploy();
  });

  describe("Escrow Creation", function () {
    it("Should create escrow successfully", async function () {
      const tx = await deScrow.connect(buyer).createEscrow(
        seller.address,
        arbitrator.address,
        expiryTime,
        { value: escrowAmount }
      );

      const receipt = await tx.wait();
      const event = receipt.logs.find(log => log.fragment?.name === "EscrowCreated");
      expect(event).to.not.be.undefined;
    });

    it("Should reject invalid seller", async function () {
      await expect(
        deScrow.connect(buyer).createEscrow(
          buyer.address,
          arbitrator.address,
          expiryTime,
          { value: escrowAmount }
        )
      ).to.be.revertedWith("Invalid seller");
    });

    it("Should reject zero amount", async function () {
      await expect(
        deScrow.connect(buyer).createEscrow(
          seller.address,
          arbitrator.address,
          expiryTime,
          { value: 0 }
        )
      ).to.be.revertedWith("Amount must be greater than 0");
    });
  });

  describe("Happy Path Flow", function () {
    let escrowId;

    beforeEach(async function () {
      const tx = await deScrow.connect(buyer).createEscrow(
        seller.address,
        arbitrator.address,
        expiryTime,
        { value: escrowAmount }
      );
      const receipt = await tx.wait();
      escrowId = receipt.logs[0].args[0];
    });

    it("Should complete escrow when both parties confirm", async function () {
      await deScrow.connect(buyer).confirmDelivery(escrowId);
      await deScrow.connect(seller).requestPayment(escrowId);

      const escrow = await deScrow.getEscrow(escrowId);
      expect(escrow.status).to.equal(4); // COMPLETED
    });

    it("Should allow seller to request payment first", async function () {
      await deScrow.connect(seller).requestPayment(escrowId);
      await deScrow.connect(buyer).confirmDelivery(escrowId);

      const escrow = await deScrow.getEscrow(escrowId);
      expect(escrow.status).to.equal(4); // COMPLETED
    });
  });

  describe("Dispute Resolution", function () {
    let escrowId;

    beforeEach(async function () {
      const tx = await deScrow.connect(buyer).createEscrow(
        seller.address,
        arbitrator.address,
        expiryTime,
        { value: escrowAmount }
      );
      const receipt = await tx.wait();
      escrowId = receipt.logs[0].args[0];
    });

    it("Should allow buyer to raise dispute", async function () {
      await expect(
        deScrow.connect(buyer).raiseDispute(escrowId, "Product not delivered")
      ).to.emit(deScrow, "DisputeRaised");

      const escrow = await deScrow.getEscrow(escrowId);
      expect(escrow.status).to.equal(2); // IN_DISPUTE
    });

    it("Should allow arbitrator to resolve dispute in favor of seller", async function () {
      await deScrow.connect(buyer).raiseDispute(escrowId, "Product not delivered");
      
      const initialBalance = await ethers.provider.getBalance(seller.address);
      await deScrow.connect(arbitrator).resolveDispute(escrowId, true);
      const finalBalance = await ethers.provider.getBalance(seller.address);

      expect(finalBalance).to.be.gt(initialBalance);
    });

    it("Should allow arbitrator to resolve dispute in favor of buyer", async function () {
      await deScrow.connect(seller).raiseDispute(escrowId, "Buyer not responding");
      
      const initialBalance = await ethers.provider.getBalance(buyer.address);
      await deScrow.connect(arbitrator).resolveDispute(escrowId, false);
      const finalBalance = await ethers.provider.getBalance(buyer.address);

      expect(finalBalance).to.be.gt(initialBalance);
    });
  });

  describe("Time-based Features", function () {
    let escrowId;

    beforeEach(async function () {
      const tx = await deScrow.connect(buyer).createEscrow(
        seller.address,
        arbitrator.address,
        expiryTime,
        { value: escrowAmount }
      );
      const receipt = await tx.wait();
      escrowId = receipt.logs[0].args[0];
    });

    it("Should allow withdrawal after expiry", async function () {
      await time.increaseTo(expiryTime + 1);
      
      const initialBalance = await ethers.provider.getBalance(buyer.address);
      await deScrow.connect(buyer).withdrawExpired(escrowId);
      const finalBalance = await ethers.provider.getBalance(buyer.address);

      expect(finalBalance).to.be.gt(initialBalance);
    });

    it("Should reject early withdrawal", async function () {
      await expect(
        deScrow.connect(buyer).withdrawExpired(escrowId)
      ).to.be.revertedWith("Not expired yet");
    });
  });

  describe("Cancellation", function () {
    let escrowId;

    beforeEach(async function () {
      const tx = await deScrow.connect(buyer).createEscrow(
        seller.address,
        arbitrator.address,
        expiryTime,
        { value: escrowAmount }
      );
      const receipt = await tx.wait();
      escrowId = receipt.logs[0].args[0];
    });

    it("Should allow buyer to cancel escrow", async function () {
      const initialBalance = await ethers.provider.getBalance(buyer.address);
      await deScrow.connect(buyer).cancelEscrow(escrowId);
      const finalBalance = await ethers.provider.getBalance(buyer.address);

      expect(finalBalance).to.be.gt(initialBalance);
    });

    it("Should reject seller cancellation", async function () {
      await expect(
        deScrow.connect(seller).cancelEscrow(escrowId)
      ).to.be.revertedWith("Only buyer can cancel");
    });
  });

  describe("Platform Fees", function () {
    it("Should collect platform fees on completion", async function () {
      const tx = await deScrow.connect(buyer).createEscrow(
        seller.address,
        arbitrator.address,
        expiryTime,
        { value: escrowAmount }
      );
      const receipt = await tx.wait();
      const escrowId = receipt.logs[0].args[0];

      const initialOwnerBalance = await ethers.provider.getBalance(owner.address);
      
      await deScrow.connect(buyer).confirmDelivery(escrowId);
      await deScrow.connect(seller).requestPayment(escrowId);

      const finalOwnerBalance = await ethers.provider.getBalance(owner.address);
      expect(finalOwnerBalance).to.be.gt(initialOwnerBalance);
    });

    it("Should allow owner to update platform fee", async function () {
      await deScrow.connect(owner).setPlatformFee(500); // 5%
      expect(await deScrow.platformFeePercent()).to.equal(500);
    });

    it("Should reject excessive platform fee", async function () {
      await expect(
        deScrow.connect(owner).setPlatformFee(1500) // 15%
      ).to.be.revertedWith("Fee too high");
    });
  });

  describe("Access Control", function () {
    it("Should allow only owner to pause", async function () {
      await deScrow.connect(owner).pause();
      expect(await deScrow.paused()).to.be.true;
    });

    it("Should reject non-owner pause", async function () {
      await expect(
        deScrow.connect(buyer).pause()
      ).to.be.revertedWithCustomError(deScrow, "OwnableUnauthorizedAccount");
    });
  });
});