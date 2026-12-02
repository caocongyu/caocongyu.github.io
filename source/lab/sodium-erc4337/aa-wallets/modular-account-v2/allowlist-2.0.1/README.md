# Alchemy AllowlistModule v2.0.1（修复后默认部署）

- Arbitrum 地址：`0x00000000003e826473a313e600b5b9b791f5a59a`
- `eth_getCode`：10336 字节
- Sourcify：`match`（matchId `15403330`）

该地址是 Alchemy 当前官方文档和 SDK `DefaultModuleAddress.ALLOWLIST` 指向的 AllowlistModule。

与旧地址 `0x0000000000002311EEE9A2B887af1F144dbb4F6e` 相比，本版本把 selector/calldata 解析拆成：

- `_validationPhaseGetSelectorAndCalldata`
- `_executionPhaseGetSelectorAndCalldata`

验证阶段遇到 `executeUserOp` 时，会直接从 UserOp 的 `callData` 中解出内部 `execute` / `executeBatch`，再执行 allowlist 检查。这对应 CVE-2025-46834 所述绕过的修复。

注意：新地址已部署不等于旧地址自动失效；已经安装旧 AllowlistModule 的账户必须显式迁移。
