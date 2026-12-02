# 溯源清单：链上部署代码 vs. GitHub 源码

本目录下所有对照材料均以**链上实际运行的字节码**为第一来源，GitHub 仓库克隆仅作为背景参考，两者若有出入以链上为准。核实方法：

1. 用 Arbitrum 公共 RPC（`https://arb1.arbitrum.io/rpc`）对目标地址执行 `eth_getCode`，取得该地址**当前实际在跑**的 runtime 字节码。
2. 用 Sourcify（`sourcify.dev/server/v2/contract/{chainId}/{address}`）查询该字节码是否有登记在案的验证源码，返回 `runtimeMatch` 字段确认字节码级别匹配（`exact_match` = 字节码逐字节相同；`match` = 字节码匹配但编译元数据/注释等辅助信息有差异，不影响可执行逻辑）。
3. 只使用 Sourcify 返回的、与链上字节码匹配的源码作为分析依据，不直接采信 GitHub 默认分支/develop 分支的最新代码。

## 目录结构

本目录按报告里的 **五条账户实现**分五个文件夹。每条实现的账户代码、配套模块和历史对照都放在对应目录里。Modular Account v1 与 v2 不是同一套链上代码，因此分成两个顶层目录。Alchemy 是发布这两套账户的公司，不是钱包产品名，所以目录只用产品名。

| 钱包目录 | 对应报告章节 | 里面是什么 |
| --- | --- | --- |
| `biconomy/` | 第 1 节 | Biconomy Smart Account：链上账户与会话模块在目录根下；`github-reference/` 是 `SessionKeyManagerHybrid` 的 GitHub 对照（没有固定单例地址）；`batched-session-router/` 是安全修复后的 Router |
| `zerodev-kernel/` | 第 2 节 | ZeroDev Kernel v3.3 及其 ECDSA Validator |
| `modular-account-v1/` | 第 3 节 | 第一代账户、`multiowner-plugin/`、`session-key-plugin/` |
| `modular-account-v2/` | 第 4 节 | 第二代账户、`single-signer/`，以及 Allowlist 新旧两版 |
| `nexus/` | 第 5 节 | Nexus 账户。`smartsession/`、`ownable-validator/`、`ownable-validator-contract-signers/` 是这条路径实际使用的会话模块 |

## 核实结果

| 项目 | 链上地址(Arbitrum, chainId 42161) | eth_getCode 字节码长度 | Sourcify 匹配 | 验证时间 | 本地路径 |
| --- | --- | --- | --- | --- | --- |
| Biconomy Session Key Manager V1(`DEFAULT_SESSION_KEY_MANAGER_MODULE`) | `0x000002FbFfedd9B33F4E7156F2DE8D48945E7489` | 2445 字节 | `exact_match`(matchId 53130) | 2024-08-08T10:39:08Z | `biconomy/` |
| ZeroDev Kernel v3.3 implementation | `0xd6CEDDe84be40893d153Be9d467CD6aD37875b28` | 24469 字节 | `match`(matchId 32704342，字节码匹配，元数据存在差异) | 2026-06-19T19:21:17Z | `zerodev-kernel/` |
| Alchemy UpgradeableModularAccount v1 | `0x0046000000000151008789797b54fdb500E2a61e` | 24309 字节 | `exact_match`(matchId 15403104) | 2026-01-28T02:35:23Z | `modular-account-v1/account/` |
| Alchemy MultiOwnerPlugin | `0xcE0000007B008F50d762D155002600004cD6c647` | 8378 字节 | `exact_match`(matchId 658293) | 2024-08-08T11:45:11Z | `modular-account-v1/multiowner-plugin/` |
| Alchemy SessionKeyPlugin v1.0.1 | `0x0000003E0000a96de4058e1E02a62FaaeCf23d8d` | 14675 字节 | `exact_match`(matchId 53288) | 2024-08-08T10:39:10Z | `modular-account-v1/session-key-plugin/` |
| Biconomy Nexus implementation | `0x000000000032dDC454C3BDcba80484Ad5A798705` | 23413 字节 | `match`(matchId 32529925) | 2026-06-18T21:35:24Z | `nexus/` |
| Rhinestone SmartSession | `0x00000000002B0eCfbD0496EE71e01257dA0E37DE` | 23940 字节 | `match`(matchId 32419660) | 2026-06-18T06:55:34Z | `nexus/smartsession/` |
| Rhinestone OwnableValidator | `0x000000000013fdB5234E4E3162a810F54d9f7E98` | 12702 字节 | `exact_match`(matchId 32542930) | 2026-06-18T22:58:39Z | `nexus/ownable-validator/` |
| Rhinestone Legacy OwnableValidator（Contract Signers） | `0x2483DA3A338895199E5e538530213157e931Bf06` | 6633 字节 | Arbitrum 与 Base Sepolia runtime 逐字节相同；Base Sepolia `exact_match`(matchId 42296697) | 2026-07-15T05:42:35Z | `nexus/ownable-validator-contract-signers/` |
| Alchemy Modular Account v2 | `0x00000000000002377B26b1EdA7b0BC371C60DD4f` | 23273 字节 | `match`(matchId 15403179) | 2026-01-28T02:36:32Z | `modular-account-v2/account/` |
| Alchemy SingleSignerValidationModule | `0x00000000000099DE0BF6fA90dEB851E2A2df7d83` | 3976 字节 | `match`(matchId 15403323) | 2026-01-28T02:38:21Z | `modular-account-v2/single-signer/` |
| Biconomy BatchedSessionRouter（安全修复后地址） | `0x00000D09967410f8C76752A104c9848b57ebba55` | 4048 字节 | `exact_match`(matchId 53214) | 2024-08-08T10:39:09Z | `biconomy/batched-session-router/` |
| Alchemy AllowlistModule v2.0.0（历史易受影响地址） | `0x0000000000002311EEE9A2B887af1F144dbb4F6e` | 10262 字节 | `match`(matchId 32564486) | 2026-06-19T01:11:54Z | `modular-account-v2/allowlist-2.0.0/` |
| Alchemy AllowlistModule v2.0.1（当前官方默认地址） | `0x00000000003e826473a313e600b5b9b791f5a59a` | 10336 字节 | `match`(matchId 15403330) | 2026-01-28T02:38:34Z | `modular-account-v2/allowlist-2.0.1/` |

Sodium 不在本目录：钱包开源源码与链上未验证实现的反编译，统一放在 [`sodium-erc4337-验证阶段授权绕过全景复盘/sodium/`](../sodium/README.md)（`decompiled/SodiumAuth/`、`decompiled/UserOperationValidator/`）。

Legacy OwnableValidator 这一项采用跨链同字节码核验：Arbitrum 地址没有 Sourcify 源码记录，但 Base Sepolia 同地址有 `exact_match`，两个网络 `eth_getCode` 返回的 6633 字节 runtime 完全相同（SHA-256 均为 `6ac14fea63ec16f3ea8730bd8e3a480369ae93247d3bb3fc6a29fbd092c51bef`）。因此该 Sourcify 源码也精确对应 Arbitrum 实际运行逻辑；详细记录见该目录 README 和 `SOURCIFY_META.json`。

## 关键发现：GitHub 默认分支 ≠ 链上实际运行代码

- **Biconomy**：GitHub `bcnmy/scw-contracts` 的 `develop` 分支（commit `3362262`）里能找到的是较新的 `SessionKeyManagerHybrid.sol`（支持"session enable 签名内嵌在每笔 UserOp 里"的模式）。但 Biconomy SDK 默认导出、且实际部署在 `0x000002FbFfedd9B33F4E7156F2DE8D48945E7489` 这个地址上、被钱包实际使用的，是更早的 `SessionKeyManagerModule.sol`（合约名 `SessionKeyManager`），机制是 Merkle 树根 + 链下 Merkle proof，完全不含 `SessionKeyManagerHybrid` 里的 `_verifySessionEnableDataSignature` 那套代码。**两者是并存的、地址不同的两个模块，不是版本迭代关系**，若只看 GitHub 最新分支会误把 Hybrid 模块当成"Biconomy 的正确实现"来引用，但用户实际使用的默认模块另有其事。
- **ZeroDev Kernel**：链上验证的 v3.3（`0xd6CEDDe8...`）与 GitHub 默认分支/`develop` 分支（commit `f2a84a3`，2026-07-07）相比，`ValidationManager.sol`/`Kernel.sol` 内部函数命名、模块拆分方式均不同（例如链上版本没有独立的 `ModuleManager.sol`，`installModule`/`_install` 在 GitHub 新代码里的角色，在链上版本里叫 `installValidations`/`_installValidations`/`_enableValidationWithSig`）。这说明 GitHub 默认分支已经是比链上部署版本更新（或结构不同）的代码，直接引用会引入版本错位的风险。

因此 `sodium-erc4337-验证阶段授权绕过全景复盘/aa-wallets/aa_wallets_session_key_correct_implementations.md`（《会话密钥新增授权的正确实现》）只引用本目录下经 Sourcify 字节码级核验的源码作为证据。
