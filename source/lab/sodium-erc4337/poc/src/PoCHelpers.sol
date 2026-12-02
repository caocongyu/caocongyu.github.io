// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.12;

import {IERC1271} from "@openzeppelin/contracts/interfaces/IERC1271.sol";

/// 恶意 signer：对任意消息和任意签名都声称有效（对应攻击合约 B 的 EIP-1271 分支）。
contract AlwaysValid1271 is IERC1271 {
    bytes4 internal constant MAGICVALUE = 0x1626ba7e;

    function isValidSignature(
        bytes32,
        bytes calldata
    ) external pure override returns (bytes4) {
        return MAGICVALUE;
    }
}

/// 对照用：恒返回非 magic value，预期触发 AA24。
contract Rejecting1271 is IERC1271 {
    function isValidSignature(
        bytes32,
        bytes calldata
    ) external pure override returns (bytes4) {
        return 0xffffffff;
    }
}
