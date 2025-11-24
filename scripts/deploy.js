const { ethers } = require("hardhat");

async function main() {
  console.log("Deploying DeScrow contract...");

  const [deployer] = await ethers.getSigners();
  console.log("Deploying with account:", deployer.address);
  console.log("Account balance:", ethers.formatEther(await ethers.provider.getBalance(deployer.address)));

  const DeScrow = await ethers.getContractFactory("DeScrow");
  const deScrow = await DeScrow.deploy();

  await deScrow.waitForDeployment();
  const address = await deScrow.getAddress();

  console.log("DeScrow deployed to:", address);
  console.log("Platform fee:", await deScrow.platformFeePercent(), "basis points");

  // Verify contract on Etherscan (if API key is provided)
  if (process.env.ETHERSCAN_API_KEY) {
    console.log("Waiting for block confirmations...");
    await deScrow.deploymentTransaction().wait(6);
    
    console.log("Verifying contract on Etherscan...");
    try {
      await hre.run("verify:verify", {
        address: address,
        constructorArguments: [],
      });
    } catch (error) {
      console.log("Verification failed:", error.message);
    }
  }

  return address;
}

if (require.main === module) {
  main()
    .then(() => process.exit(0))
    .catch((error) => {
      console.error(error);
      process.exit(1);
    });
}

module.exports = main;