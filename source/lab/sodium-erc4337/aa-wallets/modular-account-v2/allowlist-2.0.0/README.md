# Alchemy AllowlistModule v2.0.0（历史易受影响部署）

- Arbitrum 地址：`0x0000000000002311EEE9A2B887af1F144dbb4F6e`
- `eth_getCode`：10262 字节
- Sourcify：`match`（matchId `32564486`）

该版本使用同一个 `_getSelectorAndCalldata` 同时解析验证阶段与执行阶段输入。CVE-2025-46834 指出，验证阶段通过 `executeUserOp → execute/executeBatch` 路由时，这种解析没有正确检查内部调用，已获授权的 session key 因而可能绕过 allowlist。

漏洞不等于“未经 owner 授权即可新增第一把 session key”；它发生在已有 session key 的权限执行阶段。

此合约仍永久存在于链上。当前官方默认地址已换成修复后的 `0x00000000003e826473a313e600b5b9b791f5a59a`，但旧模块不会自动从已有账户卸载。
