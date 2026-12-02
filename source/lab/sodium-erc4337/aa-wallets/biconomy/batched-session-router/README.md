# Biconomy BatchedSessionRouter（安全修复后部署）

- Arbitrum 地址：`0x00000D09967410f8C76752A104c9848b57ebba55`
- `eth_getCode`：4048 字节
- Sourcify：`exact_match`（matchId `53214`）

Biconomy SDK 发布记录将该地址标为 Batched Session Router 安全修复后的重部署地址。

修复后的 `validateUserOp` 从模块签名中解出 `sessionKeyManager` 后，先要求：

```solidity
IModuleManager(userOp.sender).isModuleEnabled(sessionKeyManager)
```

只有该 manager 已经由当前智能账户启用，Router 才会继续调用其 `validateSessionKey`。这阻止调用方临时指定自己部署的恶意 SessionKeyManager。

该 Router 与报告正文主线使用的 `SessionKeyManagerHybrid` 不是同一个合约。历史 Router 漏洞只能证明 Biconomy 会话生态曾有过安全问题，不能直接归因于 Hybrid 的新增授权分支。
