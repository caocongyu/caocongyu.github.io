# Alchemy SingleSignerValidationModule（Modular Account V2）

- Arbitrum 地址：`0x00000000000099DE0BF6fA90dEB851E2A2df7d83`
- 合约名：`SingleSignerValidationModule`
- 模块 ID：`alchemy.single-signer-validation-module.1.0.0`
- Sourcify：`match`（matchId `15403323`，2026-01-28）
- `eth_getCode`：3976 字节

官方 Modular Account V2 的 session-key 安装路径使用本模块。`onInstall` 把 `(entityId, signer)` 写入 `signers[entityId][account]`；后续 `validateUserOp` 用该存储地址验签。签名首字节为 `SignatureType`：`0x00` 走 ECDSA，`0x01`（`CONTRACT_OWNER`）走 `SignatureChecker.isValidERC1271SignatureNow`，因此已登记的智能合约钱包可以作为会话签名者。

匹配元数据见 [`SOURCIFY_META.json`](SOURCIFY_META.json)。
