// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

interface IArbitrator {
    function resolveDispute(bytes32 escrowId, bool awardToSeller) external;
    function isAuthorizedArbitrator(address arbitrator) external view returns (bool);
}

