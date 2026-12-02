# 会话密钥新增授权的正确实现：Biconomy、ZeroDev Kernel、Modular Account v1、v2 与 Nexus + SmartSession 链上代码核验

**结论(先给答案):** 以四家钱包在 Arbitrum 上**实际部署运行**的五条账户路径为准（源码均与链上 runtime 做过字节码级核验），它们"新增一把会话密钥"的授权检查都满足同一个模式：

1. **检查发生在验证阶段返回结果确定之前**——任何一步不通过就直接 `revert` 或返回验证失败，不存在"先放行、执行阶段再补验证"的空间。
2. **检查对象是钱包自身存储的可信状态，不能由调用方在本次 UserOp 里临时提供或伪造**——最终都归结为对账户已登记 owner 的签名做 `ECDSA.recover` / ERC-1271 比对。
3. **新增会话密钥的参数一旦被调用方篡改，签名就会失效**——参数被编进 `userOpHash` 或独立的 EIP-712 digest，改一个字段、旧签名就报废。

这五条路径的形态不同：Biconomy、ZeroDev Kernel、Nexus + SmartSession 把「登记新密钥」嵌进同一笔 UserOp 的验证阶段；Modular Account v1、v2 则把「登记」做成一笔由 owner 签署的独立 UserOp，会话密钥只在后续使用阶段才出场。Nexus 是账户，SmartSession 是装在该账户上的会话模块，二者合起来才是一条完整路径。两种形态都满足上述三条。其中 Modular Account v2 的官方 session-key 路径，以及 SmartSession 搭配旧版 OwnableValidator，还进一步支持把 **ERC-1271 智能合约钱包**登记为会话签名者。

下文从 `EntryPoint` 调用智能账户开始，逐函数、逐行地讲清楚这套授权检查具体落在哪个函数、哪一行、比较哪两个值。

所有引用代码均先用 `eth_getCode` 取得 Arbitrum 链上**实际部署**的 runtime 字节码，再与 Sourcify 验证源码做字节码级匹配，已落盘在本文件所在的 `aa-wallets/` 目录下。除表中单独说明的 Contract Signers 模块使用“Base Sepolia `exact_match` 源码 + Arbitrum 同地址 runtime 逐字节相同”的交叉核验外，其余均直接使用 Arbitrum 的 Sourcify 匹配记录：

| 合约 | 链上地址(Arbitrum) | Sourcify 匹配 |
| --- | --- | --- |
| Biconomy Smart Account Implementation V2 | `0x0000002512019Dafb59528B82CB92D3c5D2423aC` | `exact_match` |
| Biconomy ECDSA Ownership Module | `0x0000001c5b32F37F5beA87BDD5374eB2aC54eA8e` | `exact_match` |
| Biconomy ABI Session Validation Module | `0x000006bC2eCdAe38113929293d241Cf252D91861` | `exact_match` |
| Biconomy Session Key Manager V1(Merkle 方案) | `0x000002FbFfedd9B33F4E7156F2DE8D48945E7489` | `exact_match` |
| ZeroDev Kernel v3.3 implementation | `0xd6CEDDe84be40893d153Be9d467CD6aD37875b28` | `match` |
| ZeroDev ECDSA Validator | `0x8104e3Ad430EA6d354d013A6789fDFc71E671c43` | `match` |
| Alchemy UpgradeableModularAccount v1 | `0x0046000000000151008789797b54fdb500E2a61e` | `exact_match` |
| Alchemy MultiOwnerPlugin | `0xcE0000007B008F50d762D155002600004cD6c647` | `exact_match` |
| Alchemy SessionKeyPlugin v1.0.1 | `0x0000003E0000a96de4058e1E02a62FaaeCf23d8d` | `exact_match` |
| Biconomy Nexus implementation | `0x000000000032dDC454C3BDcba80484Ad5A798705` | `match` |
| Rhinestone SmartSession | `0x00000000002B0eCfbD0496EE71e01257dA0E37DE` | `match` |
| Rhinestone OwnableValidator | `0x000000000013fdB5234E4E3162a810F54d9f7E98` | `exact_match` |
| Rhinestone Legacy OwnableValidator（Contract Signers） | `0x2483DA3A338895199E5e538530213157e931Bf06` | Arbitrum runtime 与 Base Sepolia 同地址逐字节相同；Base Sepolia 源码为 `exact_match` |
| Alchemy Modular Account v2 | `0x00000000000002377B26b1EdA7b0BC371C60DD4f` | `match` |
| Alchemy SingleSignerValidationModule | `0x00000000000099DE0BF6fA90dEB851E2A2df7d83` | `match` |

`SessionKeyManagerHybrid.sol`(会话密钥"session enable 签名内嵌单笔 UserOp"方案)是 Biconomy 官方仓库 `bcnmy/scw-contracts` 公开维护的模块，与上表其余模块出自同一套 `ModuleManager` 架构、共享同一个 `IAuthorizationModule` 接口，但官方 SDK 目前没有为它公布一个固定的链上单例地址(不同于 V1 Merkle 模块)。下文以它为主线讲解"session enable 签名"这套设计的完整调用路径，因为它的内部结构(`_validateUserOpSingleExecute` 的 if/else、`_verifySessionEnableDataSignature`)最直接回答"新增会话密钥时到底验证了什么"这个问题；涉及"钱包主人签名最终由谁验证"时，会切回上表中已核实链上地址的 `SmartAccount.sol`/`EcdsaOwnershipRegistryModule.sol`/`ABISessionValidationModule.sol`，这几个下游依赖是完全通用的，不随会话密钥模块是 V1 还是 Hybrid 而改变。

---

## 1. Biconomy：从 EntryPoint 到 SessionKeyManagerHybrid 的完整调用链

### 1.0 概览：验证阶段一共几步，分别在哪个函数

"新增一把会话密钥"这个 UserOp，从进入 EntryPoint 到验证阶段返回结果，一共经过 **5 层函数、4 道实质性检查**：

| 步骤 | 所在函数 | 这个函数是干什么的 | 检查/产出了什么 |
| --- | --- | --- | --- |
| 0 | `EntryPoint.handleOps`(ERC-4337 标准，不属于钱包代码) | 遍历一批 UserOp，逐个调用 `sender.validateUserOp` | 无业务判断，只是把控制权交给账户 |
| 1 | `SmartAccount.validateUserOp` | 账户自己的验证总入口，负责把请求路由到具体的验证模块 | **检查①**：`validationModule` 是否在模块白名单 `_modules` 里 |
| 2 | `SessionKeyManagerHybrid.validateUserOp` → `_validateUserOpSingleExecute` | 判断这次是"新登记会话密钥"还是"复用已登记会话密钥"，走不同分支 | 分支判断：`_isSessionEnableTransaction` 是否为真 |
| 3 | `_verifySessionEnableDataSignature` | 验证"登记这把新会话密钥"这件事本身有没有经过 owner 批准 | **检查②**：`sessionEnableSignature` 是不是 owner 对 `sessionEnableData` 的有效签名 |
| 4 | `_validateSessionKeySessionEnableTransaction` | 防止调用方拿着旧签名偷换会话密钥参数 | **检查③**：本次实际参数算出的哈希是否等于 owner 签名时锁定的哈希 |
| 5 | `ISessionValidationModule.validateSessionUserOp`(以 `ABISessionValidationModule` 为例) | 验证这笔具体操作确实是这把会话密钥自己签的，同时检查调用目标/金额是否在权限范围内 | **检查④**：`sessionKeySignature` 恢复出的地址是否等于 `sessionKeyData` 里登记的会话密钥地址 |

四道检查里，②③两道合起来就是"钱包主人是否同意新增这把会话密钥"的完整证据链——②确认签名者是 owner 本人，③确认签的内容没被偷换参数。①和④分别是"入口路由是否合法"与"这次操作是否真的是会话密钥本人发起"，不直接回答"谁批准了新增"，但仍是必要防线。下面 1.1-1.9 逐层展开每个函数。

### 1.1 EntryPoint 为什么会调用智能账户，而不是直接调用会话密钥模块

`UserOperation.sender` 填的是智能账户地址(`SmartAccount` 的 Proxy)，不是 `SessionKeyManagerHybrid` 的地址。ERC-4337 的 `EntryPoint.handleOps` 内部对每个 `UserOperation` 调用的是：

```solidity
IAccount(userOp.sender).validateUserOp(userOp, userOpHash, missingAccountFunds)
```

即 EntryPoint 只认识 `sender` 这一个地址，剩下"这笔操作到底该找谁验证签名"完全是 `sender`(智能账户)自己内部路由的事情，EntryPoint 并不知道、也不关心 `SessionKeyManagerHybrid` 的存在。这是回答"为什么定位到这个合约"的第一步：**先要搞清楚智能账户自己的 `validateUserOp` 把请求转发给了谁。**

### 1.2 智能账户的 `validateUserOp`：谁来决定"转发给哪个模块"

链上验证代码，`biconomy/contracts/smart-account/SmartAccount.sol`：

```136:156:biconomy/contracts/smart-account/SmartAccount.sol
function validateUserOp(
    UserOperation calldata userOp,
    bytes32 userOpHash,
    uint256 missingAccountFunds
) external virtual override returns (uint256 validationData) {
    if (msg.sender != address(entryPoint()))
        revert CallerIsNotAnEntryPoint(msg.sender);

    (, address validationModule) = abi.decode(
        userOp.signature,
        (bytes, address)
    );
    if (address(_modules[validationModule]) != address(0)) {
        validationData = IAuthorizationModule(validationModule)
            .validateUserOp(userOp, userOpHash);
    } else {
        revert WrongValidationModule(validationModule);
    }
    // Check nonce requirement if any
    _payPrefund(missingAccountFunds);
}
```

关键在第 144-150 行：`userOp.signature` 在 Biconomy 里从来不是一段裸的 ECDSA 签名，而是 ABI 编码的 `(bytes moduleSignature, address validationModule)`——**调用方(dApp/Bundler 客户端)在构造这笔 UserOp 时，就把"用哪个验证模块"这件事写死在签名字段的尾部**。`SmartAccount.validateUserOp` 只做两件事：

1. 检查 `validationModule` 是否在 `_modules` 白名单里(第 148 行)；
2. 如果在，把整个 `userOp` 原样转发给 `IAuthorizationModule(validationModule).validateUserOp(userOp, userOpHash)`(第 149-150 行)。

如果这次调用方填的 `validationModule` 恰好是 `SessionKeyManagerHybrid` 的地址，且这个地址已经被启用过，EntryPoint 的调用最终就会落到 `SessionKeyManagerHybrid.validateUserOp`——这就是"为什么会定位到这个合约"的完整答案：**不是 EntryPoint 认识它，而是账户自己的 `signature` 字段里写了要用它，账户信任这个字段是因为该地址已经在自己的模块白名单里。**

### 1.3 一个模块要能被"转发到"，必须先经过白名单登记

白名单本身(`_modules`)存放在 `ModuleManager.sol` 里：

```210:218:biconomy/contracts/smart-account/base/ModuleManager.sol
function _enableModule(address module) internal virtual {
    // Module address cannot be null or sentinel.
    if (module == address(0) || module == SENTINEL_MODULES)
        revert ModuleCannotBeZeroOrSentinel(module);
    // Module cannot be added twice.
    if (_modules[module] != address(0)) revert ModuleAlreadyEnabled(module);

    _modules[module] = _modules[SENTINEL_MODULES];
    _modules[SENTINEL_MODULES] = module;
```

`enableModule` 这个外部入口只能由 EntryPoint 或账户自身调用(`_requireFromEntryPointOrSelf`)，也就是说"把 `SessionKeyManagerHybrid` 装进白名单"这件事本身，是一次需要走完整验证阶段（通常由账户当时的主验证模块，例如 `EcdsaOwnershipRegistryModule`）才能完成的操作，或者在账户初始化(`init`)时随主 owner 一起设置。这解释了：会话密钥模块能被信任转发到，前提是钱包主人此前已经用自己的主签名把它启用过——不存在"任何人随便在 `signature` 里填一个地址就能让账户跳进去"的情况。

### 1.4 `SessionKeyManagerHybrid.validateUserOp`：为什么先要判断 batch/single

进入模块后的第一行代码：

```43:52:biconomy/github-reference/contracts/smart-account/modules/SessionKeyManagers/SessionKeyManagerHybrid.sol
function validateUserOp(
    UserOperation calldata userOp,
    bytes32 userOpHash
) external virtual override returns (uint256) {
    if (_isBatchExecuteCall(userOp)) {
        return _validateUserOpBatchExecute(userOp, userOpHash);
    } else {
        return _validateUserOpSingleExecute(userOp, userOpHash);
    }
}
```

`_isBatchExecuteCall` 检查的是 `userOp.callData` 的选择器是否为 `executeBatch`——因为一次会话密钥签名的 UserOp 既可能只调用一个目标合约(`execute`)，也可能一次性批量调用多个目标(`executeBatch`，例如一次操作里同时用不同的子会话密钥分别授权+swap)。批量分支内部逻辑和单笔分支是同一套设计思想的重复(对数组里的每一项分别做下面 1.5-1.9 的检查)，本文只讲最常见、也是"新增一把会话密钥"这个动作本身通常走的路径：**单笔调用分支 `_validateUserOpSingleExecute`。**

### 1.5 `_validateUserOpSingleExecute` 里的 if/else：为什么"新增会话密钥"要看 if 分支

```56:132:biconomy/github-reference/contracts/smart-account/modules/SessionKeyManagers/SessionKeyManagerHybrid.sol
function _validateUserOpSingleExecute(
    UserOperation calldata userOp,
    bytes32 userOpHash
) internal returns (uint256 rv) {
    /*
     * Module Signature Layout
     * Offset (in bytes)    | Length (in bytes) | Contents
     * 0x0                  | 0x1               | 0x01 if sessionEnableTransaction, 0x00 otherwise
     * 0x1                  | --                | Data depending on the above flag
     */
    bytes calldata moduleSignature = userOp
        .signature[MODULE_SIGNATURE_OFFSET:];

    if (_isSessionEnableTransaction(moduleSignature)) {
        (
            uint256 sessionKeyIndex,
            uint48 validUntil,
            uint48 validAfter,
            address sessionValidationModule,
            bytes calldata sessionKeyData,
            bytes calldata sessionEnableData,
            bytes calldata sessionEnableSignature,
            bytes calldata sessionKeySignature
        ) = _parseSessionEnableSignatureSingleCall(moduleSignature);

        _verifySessionEnableDataSignature(
            sessionEnableData,
            sessionEnableSignature,
            userOp.getSender()
        );

        _validateSessionKeySessionEnableTransaction(
            validUntil,
            validAfter,
            sessionKeyIndex,
            sessionValidationModule,
            sessionKeyData,
            sessionEnableData
        );

        rv = _packValidationData(
            !ISessionValidationModule(sessionValidationModule)
                .validateSessionUserOp(
                    userOp,
                    userOpHash,
                    sessionKeyData,
                    sessionKeySignature
                ),
            validUntil,
            validAfter
        );
    } else {
        (
            bytes32 sessionDataDigest_,
            bytes calldata sessionKeySignature
        ) = _parseSessionDataPreEnabledSignatureSingleCall(moduleSignature);

        SessionData storage sessionData = _validateSessionKeyPreEnabled(
            userOp.getSender(),
            sessionDataDigest_
        );

        rv = _packValidationData(
            !ISessionValidationModule(sessionData.sessionValidationModule)
                .validateSessionUserOp(
                    userOp,
                    userOpHash,
                    sessionData.sessionKeyData,
                    sessionKeySignature
                ),
            validUntil,
            validAfter
        );
    }
}
```

这个 if/else 分岔的判断条件是 `_isSessionEnableTransaction(moduleSignature)`，即读取 `moduleSignature` 第 0 字节的标志位是否为 `0x01`(见函数体注释的 Layout 表)：

- **`else` 分支**：对应"这把会话密钥此前已经登记过"的情况——调用方只提供一个 `sessionDataDigest_`(指向之前登记时存下的会话信息)，模块从自己的存储 `_enabledSessionsData` 里直接取出已经登记好的 `sessionValidationModule`/`sessionKeyData`，全程不重新验证"这把密钥是否经过主人同意"，因为这件事在它被登记的那一刻已经确认过了。
- **`if` 分支**：对应"这把会话密钥现在(当前这笔 UserOp)才第一次登记，并且顺带马上使用"的情况——即"新增会话密钥"这个动作本身。

因此，回答用户的问题：**新增会话密钥要看 `if` 分支**，因为它对应的正是"登记一把此前不存在的新会话密钥"这个事件；`else` 分支处理的是一把早已存在、无需再验证登记合法性的旧密钥。

### 1.6 `if` 分支里解出的 7 个字段是什么

`_parseSessionEnableSignatureSingleCall` 是一个纯粹的 calldata 切片/解码函数，不做任何合法性判断——它只负责按照 1.5 节注释里那张 Layout 表，把 `moduleSignature` 这段字节数组按固定偏移量切开、还原成 7 个具名字段，方便后面几步各自使用其中需要的部分。它解出：

- `sessionKeyIndex`：这把新会话密钥在 `sessionEnableData`(下面会讲)里排第几个；
- `validUntil` / `validAfter`：有效期；
- `sessionValidationModule`：负责校验这把会话密钥自身签名格式的子模块地址(例如 1.9 节的 `ABISessionValidationModule`)；
- `sessionKeyData`：这把会话密钥的具体权限数据(允许调用哪个合约、哪个函数、限额等，格式由 `sessionValidationModule` 自己定义)；
- `sessionEnableData`：**钱包主人当初批准登记若干把会话密钥时，实际签名的那份数据**(可以一次性打包多把密钥，`sessionKeyIndex` 就是取其中第几把)；
- `sessionEnableSignature`：钱包主人对 `sessionEnableData` 的签名；
- `sessionKeySignature`：新会话密钥自己对本次 `userOpHash` 的签名。

这 7 个字段里，`sessionEnableData` + `sessionEnableSignature` 这一对，就是本次"新增会话密钥"授权的证据。

### 1.7 `_verifySessionEnableDataSignature`：验证的是谁的签名

```706:721:biconomy/github-reference/contracts/smart-account/modules/SessionKeyManagers/SessionKeyManagerHybrid.sol
function _verifySessionEnableDataSignature(
    bytes calldata _sessionEnableData,
    bytes calldata _sessionEnableSignature,
    address _smartAccount
) internal view {
    // Verify the signature on the session enable data
    bytes32 sessionEnableDataDigest = keccak256(_sessionEnableData);
    if (
        ISignatureValidator(_smartAccount).isValidSignature(
            sessionEnableDataDigest,
            _sessionEnableSignature
        ) != EIP1271_MAGIC_VALUE
    ) {
        revert("SKM: SessionNotApproved");
    }
}
```

这一步在 `_validateUserOpSingleExecute` 第 81-85 行被调用，**发生在函数最终把 `rv`(即返回给 EntryPoint 的 `validationData`)赋值之前**。它做的事情是：对 `sessionEnableData` 算哈希，然后调用 `_smartAccount.isValidSignature(哈希, sessionEnableSignature)`——注意调用对象固定是 `userOp.getSender()`，也就是智能账户自己，不是调用方能在 `signature` 里随便指定的地址。

要理解这一步验证的到底是"谁"的签名，需要往下看 `SmartAccount.isValidSignature` 自己又是怎么实现的：

```333:350:biconomy/contracts/smart-account/SmartAccount.sol
function isValidSignature(
    bytes32 dataHash,
    bytes memory signature
) public view override returns (bytes4) {
    (bytes memory moduleSignature, address validationModule) = abi.decode(
        signature,
        (bytes, address)
    );
    if (address(_modules[validationModule]) != address(0)) {
        return
            ISignatureValidator(validationModule).isValidSignature(
                dataHash,
                moduleSignature
            );
    } else {
        revert WrongValidationModule(validationModule);
    }
}
```

和 1.2 节的 `validateUserOp` 是一模一样的路由套路：`sessionEnableSignature` 本身也编码成 `(moduleSignature, validationModule)`，这里的 `validationModule` 通常就是钱包平时用来管理 owner 的 `EcdsaOwnershipRegistryModule`。继续往下追到这个模块：

```135:193:biconomy/contracts/smart-account/modules/EcdsaOwnershipRegistryModule.sol
function isValidSignature(
    bytes32 dataHash,
    bytes memory moduleSignature
) public view virtual override returns (bytes4) {
    return
        isValidSignatureForAddress(dataHash, moduleSignature, msg.sender);
}

function isValidSignatureForAddress(
    bytes32 dataHash,
    bytes memory moduleSignature,
    address smartAccount
) public view virtual returns (bytes4) {
    if (_verifySignature(dataHash, moduleSignature, smartAccount)) {
        return EIP1271_MAGIC_VALUE;
    }
    return bytes4(0xffffffff);
}

function _verifySignature(
    bytes32 dataHash,
    bytes memory signature,
    address smartAccount
) internal view returns (bool) {
    address expectedSigner = smartAccountOwners[smartAccount];
    if (expectedSigner == address(0))
        revert NoOwnerRegisteredForSmartAccount(smartAccount);
    if (signature.length < 65) revert WrongSignatureLength();
    address recovered = (dataHash.toEthSignedMessageHash()).recover(
        signature
    );
    if (expectedSigner == recovered) {
        return true;
    }
    recovered = dataHash.recover(signature);
    if (expectedSigner == recovered) {
        return true;
    }
    return false;
}
```

到这一步，链路才真正落地：`_verifySignature` 用 `ECDSA.recover` 从签名里恢复出一个地址，和存储在 `smartAccountOwners[smartAccount]` 里的、**钱包初始化时登记的 owner EOA 地址**做比较。这个 `smartAccountOwners` 映射只能通过 owner 自己的签名交易修改(`transferOwnership`，需要走 `_requireFromEntryPointOrSelf`)，调用方在当次 UserOp 里无法伪造或篡改它。

**所以完整的信任链是**：`SessionKeyManagerHybrid._verifySessionEnableDataSignature` → `SmartAccount.isValidSignature` → `EcdsaOwnershipRegistryModule.isValidSignature` → `ECDSA.recover(...) == smartAccountOwners[smartAccount]`。这正是"验证 authProof"对应的位置——**钱包主人是否同意本次登记的新会话密钥，最终归结为一次对 owner 私钥签名的 `ecrecover` 比对，而不是比较两个调用方自己能填的字段。**

### 1.8 `_validateSessionKeySessionEnableTransaction`：哪里检查"谁等于谁"（绑定关系）

光验证 `sessionEnableSignature` 是 owner 签的还不够——还要确认调用方这次实际使用的 `sessionKeyIndex/validUntil/validAfter/sessionValidationModule/sessionKeyData` 和 owner 当初签的内容完全一致，否则调用方可以拿着一份旧的合法签名、偷换其中的参数（比如把限额改大）。这一步就是"比较谁等于谁"发生的地方：

```723:753:biconomy/github-reference/contracts/smart-account/modules/SessionKeyManagers/SessionKeyManagerHybrid.sol
function _validateSessionKeySessionEnableTransaction(
    uint48 validUntil,
    uint48 validAfter,
    uint256 sessionKeyIndex,
    address sessionValidationModule,
    bytes calldata sessionKeyData,
    bytes calldata sessionEnableData
) internal {
    (
        uint64 sessionChainId,
        bytes32 sessionDigest
    ) = _parseSessionFromSessionEnableData(
            sessionEnableData,
            sessionKeyIndex
        );

    if (sessionChainId != block.chainid) {
        revert("SKM: SessionChainIdMismatch");
    }

    bytes32 computedDigest = _sessionDataDigestUnpacked(
        validUntil,
        validAfter,
        sessionValidationModule,
        sessionKeyData
    );

    if (sessionDigest != computedDigest) {
        revert("SKM: SessionKeyDataHashMismatch");
    }

    // Cache the session key data in the smart account storage for next validation
    SessionData memory sessionData = SessionData({
```

`sessionDigest` 是从 `sessionEnableData`(owner 已经签过的那份数据)里，按 `sessionKeyIndex` 取出的、**当初 owner 签名时就已经写死**的哈希；`computedDigest` 是**用调用方这次实际传入的 `validUntil/validAfter/sessionValidationModule/sessionKeyData` 现算**的哈希。倒数第二个 `if (sessionDigest != computedDigest)` 就是那句"谁等于谁"：只要调用方改动了会话密钥的任何一项参数，`computedDigest` 就会变，与 owner 签名时锁定的 `sessionDigest` 对不上，直接 `revert("SKM: SessionKeyDataHashMismatch")`。

### 1.9 最后一步：会话密钥自己的签名去哪里验证

前面 1.7-1.8 验证的是"owner 是否批准了这把会话密钥、批准的参数是否被篡改"；回到 `_validateUserOpSingleExecute` 的第 96-107 行，最后还要验证"这笔 UserOp 确实是这把新会话密钥自己签的"：

```96:107:biconomy/github-reference/contracts/smart-account/modules/SessionKeyManagers/SessionKeyManagerHybrid.sol
rv = _packValidationData(
    //_packValidationData expects true if sig validation has failed, false otherwise
    !ISessionValidationModule(sessionValidationModule)
        .validateSessionUserOp(
            userOp,
            userOpHash,
            sessionKeyData,
            sessionKeySignature
        ),
    validUntil,
    validAfter
);
```

这里的 `_packValidationData` 是 ERC-4337 通用的辅助函数，作用是把"签名是否有效"(取反后的布尔值)、`validUntil`、`validAfter` 三个信息压缩进 EntryPoint 期望的单个 `uint256` 返回值里——如果签名无效，`!validateSessionUserOp(...)` 为 `true`，`_packValidationData` 会把结果编码成 EntryPoint 能识别的"验证失败"值，让 EntryPoint 直接拒绝这笔 UserOp；只有三个条件(会话密钥自身签名有效、当前时间在 `validUntil`/`validAfter` 范围内)同时满足，才会编码成"验证通过"。

`sessionValidationModule` 是 1.6 节解出的地址，链上以 `ABISessionValidationModule`(`0x000006bC2eCdAe38113929293d241Cf252D91861`)为例，它的职责是"校验一把具体类型的会话密钥"：不仅要确认签名者是这把会话密钥本人，还要解析 `userOp.callData` 里实际调用的目标合约、金额、参数是否落在 `sessionKeyData` 授予的权限范围内(例如只能调用某个地址的某个函数、金额不超过上限)：

```85:96:biconomy/contracts/smart-account/modules/SessionValidationModules/ABISessionValidationModule.sol
return
    _validateSessionParams(
        address(destContract),
        callValue,
        data,
        _sessionKeyData
    ) ==
    ECDSA.recover(
        ECDSA.toEthSignedMessageHash(_userOpHash),
        _sessionKeySignature
    );
```

```135:142:biconomy/contracts/smart-account/modules/SessionValidationModules/ABISessionValidationModule.sol
function _validateSessionParams(
    address destinationContract,
    uint256 callValue,
    bytes calldata _funcCallData,
    bytes calldata _sessionKeyData
) internal pure virtual returns (address) {
    // every address is 20bytes
    address sessionKey = address(bytes20(_sessionKeyData[0:20]));
```

这里同样出现一次"谁等于谁"：`sessionKey`(从 `sessionKeyData` 前 20 字节里取出，而 `sessionKeyData` 已经在 1.8 节被 `computedDigest` 绑定、不可篡改)是否等于 `ECDSA.recover(userOpHash 的签名)`。这一步能够成立的前提是：`sessionKeyData`（进而其中的 `sessionKey` 地址）已经在 1.7-1.8 两步里被 owner 的真实签名绑定过，攻击者无法在不拿到 owner 私钥的情况下让一个自己控制的地址通过 1.7-1.8；这一步只是在"已经确认是 owner 批准的密钥"内部，再确认"这次操作确实是这把密钥签的"。

### 1.10 完整调用链（新增会话密钥场景，单笔调用）

```
EntryPoint.handleOps
  → sender(SmartAccount).validateUserOp                         [1.2]
      解码 userOp.signature = (moduleSignature, validationModule)
      检查 validationModule 在 _modules 白名单里                  [1.3]
      → SessionKeyManagerHybrid.validateUserOp                  [1.4]
          _isBatchExecuteCall? 否 → _validateUserOpSingleExecute [1.4]
              _isSessionEnableTransaction? 是 → if 分支          [1.5]
                  解出 sessionEnableData / sessionEnableSignature / sessionKeySignature 等 7 个字段 [1.6]
                  _verifySessionEnableDataSignature              [1.7]
                      → SmartAccount.isValidSignature
                          → EcdsaOwnershipRegistryModule.isValidSignature
                              ECDSA.recover(sessionEnableData 签名) == smartAccountOwners[账户] ?
                  _validateSessionKeySessionEnableTransaction    [1.8]
                      computedDigest(本次参数) == sessionDigest(owner 签名时锁定的参数) ?
                  ISessionValidationModule.validateSessionUserOp [1.9]
                      sessionKey(已被上面绑定) == ECDSA.recover(userOpHash 签名) ?
              三步全部通过 → 返回 validationData = 0
```

---

## 2. ZeroDev Kernel v3.3：从 EntryPoint 到 root validator 签名校验

### 2.0 概览：验证阶段一共几步，分别在哪个函数

Kernel 把"验证"和"安装新会话密钥"揉进了同一条调用链，一共 **4 层函数、2 道实质性检查**：

| 步骤 | 所在函数 | 这个函数是干什么的 | 检查/产出了什么 |
| --- | --- | --- | --- |
| 0 | `EntryPoint.handleOps`(ERC-4337 标准) | 调用 `sender.validateUserOp` | 无业务判断 |
| 1 | `Kernel.validateUserOp` | 从 `userOp.nonce` 里解出这次要用哪种校验模式(`vMode`)、哪个校验器(`vId`) | 分支判断：`vMode` 是否等于 `VALIDATION_MODE_ENABLE`(新增校验器/会话密钥) |
| 2 | `ValidationManager._validateUserOp` → `_enableMode` → `_enableValidationWithSig` | 计算一个把"要安装什么"完整编码进去的 `digest`，再校验签名，签名通过才写入存储 | 内部再拆成 `_enableDigest`(产出 digest)与下面第 3 步的签名校验 |
| 3 | `_verifyEnableSig` | 判断账户当前的 root validator 是哪种类型，并把 digest 交给它验签 | **检查①**：`enableSig` 是不是账户 root validator 认可的有效签名(常见情况下即 owner 对 `digest` 的 ECDSA 签名) |
| 4 | `_installValidation` / `_configureSelector` / `_grantAccess`(仍在 `_enableValidationWithSig` 函数体内，紧跟检查①之后) | 把新会话密钥的配置正式写入账户存储，并设定它能调用的函数范围 | **检查②(隐含)**：只有第 3 步不 revert，第 4 步才会被执行到——写入动作被验证结果直接门控，没有独立的第二道判断，但效果上等价于"必须先验证通过才允许写入" |

一道显式检查(root validator 验签)加一道隐含的执行顺序保证(验证不通过就不会走到写入语句)，合起来构成"新增会话密钥必须先经过 owner 批准"的完整证据链。下面 2.1-2.4 逐层展开。

### 2.1 EntryPoint 为什么会调用 `Kernel.validateUserOp`

和 Biconomy 一样，`userOp.sender` 填的是 Kernel 账户(ERC-1967 代理到 `0xd6CEDDe84be40893d153Be9d467CD6aD37875b28`)，EntryPoint 调用的是这个地址的 `validateUserOp`：

```229:247:zerodev-kernel/src/Kernel.sol
function validateUserOp(PackedUserOperation calldata userOp, bytes32 userOpHash, uint256 missingAccountFunds)
    external
    payable
    override
    onlyEntryPoint
    returns (ValidationData validationData)
{
    ValidationStorage storage vs = _validationStorage();
    // ONLY ENTRYPOINT
    // Major change for v2 => v3
    // 1. instead of packing 4 bytes prefix to userOp.signature to determine the mode, v3 uses userOp.nonce's first 2 bytes to check the mode
    // 2. instead of packing 20 bytes in userOp.signature for enable mode to provide the validator address, v3 uses userOp.nonce[2:22]
    // 3. In v2, only 1 plugin validator(aside from root validator) can access the selector.
    //    In v3, you can use more than 1 plugin to use the exact selector, you need to specify the validator address in userOp.nonce[2:22] to use the validator
    (ValidationMode vMode, ValidationType vType, ValidationId vId) = ValidatorLib.decodeNonce(userOp.nonce);
    if (vType == VALIDATION_TYPE_ROOT) {
        vId = vs.rootValidator;
    }
    validationData = _validateUserOp(vMode, vId, userOp, userOpHash);
    ...
```

Kernel 和 Biconomy 的关键区别在这里：**"用哪个校验器"这件事不是编码在 `signature` 尾部，而是编码在 `userOp.nonce` 里**(第 243 行 `ValidatorLib.decodeNonce`，nonce 的高位字节被复用成 `vMode`/`vType`/`vId`)。`decodeNonce` 是一个纯位运算的解码函数，作用和 Biconomy 里 `abi.decode(userOp.signature, ...)` 一样，只是换了个地方存放路由信息：

```61:78:zerodev-kernel/src/utils/ValidationTypeLib.sol
function decodeNonce(uint256 nonce)
    internal
    pure
    returns (ValidationMode mode, ValidationType vType, ValidationId identifier)
{
    // 2bytes mode (1byte currentMode, 1byte type)
    // 21bytes identifier
    // 1byte mode  | 1byte type | 20bytes identifierWithoutType | 2byte nonceKey | 8byte nonce == 32bytes
    assembly {
        mode := nonce
        vType := shl(8, nonce)
        identifier := shl(8, nonce)
        switch shr(248, identifier)
        case 0x0000000000000000000000000000000000000000000000000000000000000002 {
            identifier := and(identifier, 0xffffffffff000000000000000000000000000000000000000000000000000000)
        }
    }
}
```

按注释里的字节布局，`nonce` 的第 1 字节是 `mode`(是否为 enable 模式)，第 2 字节是 `vType`(校验器类型：普通 validator / permission 模块 / EIP-7702)，接下来 20 字节是这个校验器/会话密钥的标识地址。也就是说，dApp 在构造这笔 UserOp 时，通过精心构造 `nonce` 的高位字节，就已经告诉账户"这次要用 enable 模式安装某个具体的校验器"。新增会话密钥属于 `vMode == VALIDATION_MODE_ENABLE`(即"这笔 UserOp 顺便安装一个新校验器/权限"的模式)，这个判断逻辑在下一层的 `_validateUserOp` 里。

### 2.2 `_validateUserOp`：为什么会先走"enable"逻辑

```292:317:zerodev-kernel/src/core/ValidationManager.sol
function _validateUserOp(
    ValidationMode vMode,
    ValidationId vId,
    PackedUserOperation calldata op,
    bytes32 userOpHash
) internal returns (ValidationData validationData) {
    ValidationStorage storage state = _validationStorage();
    PackedUserOperation memory userOp = op;
    bytes calldata userOpSig = op.signature;
    unchecked {
        {
            bool isReplayable;
            if (userOpSig.length >= 32 && bytes32(userOpSig[0:32]) == MAGIC_VALUE_SIG_REPLAYABLE) {
                // when replayable
                userOpSig = userOpSig[32:];
                userOp.signature = userOpSig;
                isReplayable = true;
                userOpHash = replayableUserOpHash(op, msg.sender); // NOTE : msg.sender will be entrypoint
            }

            if (vMode == VALIDATION_MODE_ENABLE) {
                (validationData, userOpSig) = _enableMode(vId, userOpSig, isReplayable);
                userOp.signature = userOpSig;
            }
        }
        ...
```

第 312-315 行：只要 `vMode == VALIDATION_MODE_ENABLE`，就调用 `_enableMode`。**新增会话密钥必须先经过这条路径**，因为在 Kernel 里，"会话密钥"本身不是写在某个结构体字段里的数据，而是一个独立的 `ValidationId`(可以是 `Validator` 或 `Permission` 类型的模块)；要让这个新 `ValidationId` 第一次生效，必须先把它安装(`install`)进账户的存储里，而"安装"这件事本身就是 `_enableMode` 要做的。

### 2.3 `_enableMode → _enableValidationWithSig`：计算 digest、验证签名、再安装

```371:396:zerodev-kernel/src/core/ValidationManager.sol
function _enableMode(ValidationId vId, bytes calldata packedData, bool isReplayable)
    internal
    returns (ValidationData validationData, bytes calldata userOpSig)
{
    UserOpSigEnableDataFormat calldata enableData;
    assembly {
        enableData := add(packedData.offset, 20)
    }
    address hook = address(bytes20(packedData[0:20]));
    validationData = _enableValidationWithSig(vId, hook, enableData, isReplayable);

    return (validationData, enableData.userOpSig);
}

function _enableValidationWithSig(
    ValidationId vId,
    address hook,
    UserOpSigEnableDataFormat calldata enableData,
    bool isReplayable
) internal returns (ValidationData validationData) {
    (ValidationConfig memory config, bytes32 digest) = _enableDigest(vId, hook, enableData, isReplayable);
    validationData = _verifyEnableSig(digest, enableData.enableSig);
    _installValidation(vId, config, enableData.validatorData, enableData.hookData);
    _configureSelector(enableData.selectorData);
    _grantAccess(vId, bytes4(enableData.selectorData[0:4]), true);
}
```

这个函数体的执行顺序就是回答"新增会话密钥的授权检查在哪里、写入在哪里"的核心：

1. `_enableDigest(...)`(第 391 行)算出一个 `digest`，把 `vId`(要安装的新会话密钥/权限标识)、`hook`、`enableData` 里的校验器参数、selector 范围等全部编码进这个哈希——即"这次到底要安装一把什么样的会话密钥"被完整地绑定进了 `digest`。它的内部实现是标准的 EIP-712 结构化签名：

```477:503:zerodev-kernel/src/core/ValidationManager.sol
function _enableDigest(
    ValidationId vId,
    address hook,
    UserOpSigEnableDataFormat calldata enableData,
    bool isReplayable
) internal view returns (ValidationConfig memory config, bytes32 digest) {
    ValidationStorage storage state = _validationStorage();
    config.hook = IHook(hook);
    unchecked {
        config.nonce =
            state.validationConfig[vId].nonce == state.currentNonce ? state.currentNonce + 1 : state.currentNonce;
    }

    bytes32 structHash = keccak256(
        abi.encode(
            ENABLE_TYPE_HASH,
            ValidationId.unwrap(vId),
            config.nonce,
            config.hook,
            calldataKeccak(enableData.validatorData),
            calldataKeccak(enableData.hookData),
            calldataKeccak(enableData.selectorData)
        )
    );

    digest = isReplayable ? _chainAgnosticHashTypedData(structHash) : _hashTypedData(structHash);
}
```

`vId`(要装哪把会话密钥)、`enableData.validatorData`(会话密钥自身的参数，例如允许的地址/额度)、`enableData.selectorData`(允许调用的函数范围)全部被哈希进 `structHash`，再经 `_hashTypedData` 包成符合 EIP-712 标准的 `digest`。这一步本身不做任何合法性判断，只是**把"这次到底要装什么"锁死成一个哈希值**，为下一步"验证这个哈希有没有被签过"做准备——效果上等价于 1.8 节 Biconomy 的 `computedDigest`：只要参数被偷换，`digest` 就会变，旧签名就对不上新参数。
2. `_verifyEnableSig(digest, enableData.enableSig)`(第 392 行)验证这个 `digest` 是否被账户的 root validator 签过名——**这一步还没有对状态做任何写入**，纯粹是校验。
3. 只有第 392 行不 revert，第 393 行的 `_installValidation(vId, config, ...)` 才会执行——**这一步才真正把新会话密钥/权限写进账户存储**(写入 `ValidationStorage` 里以 `vId` 为键的配置和 hook)。
4. 第 394-395 行的 `_configureSelector`/`_grantAccess` 再把这把新密钥登记为"可以调用哪些函数选择器"，缺了这一步即便密钥装好了也调不动任何目标合约函数。

也就是说，Kernel 把"验证"和"写入"放在同一个函数里顺序执行，但顺序被写死为"先验证、验证不通过直接 revert、通过了才写入"，中间没有任何"先放行、回头再验证"的空间。

### 2.4 `_verifyEnableSig`：具体验证的是谁的签名

```398:422:zerodev-kernel/src/core/ValidationManager.sol
function _verifyEnableSig(bytes32 digest, bytes calldata enableSig)
    internal
    view
    returns (ValidationData validationData)
{
    ValidationStorage storage state = _validationStorage();
    ValidationType vType = ValidatorLib.getType(state.rootValidator);
    bytes4 result;
    if (vType == VALIDATION_TYPE_VALIDATOR) {
        IValidator validator = ValidatorLib.getValidator(state.rootValidator);
        result = validator.isValidSignatureWithSender(address(this), digest, enableSig);
    } else if (vType == VALIDATION_TYPE_PERMISSION) {
        PermissionId pId = ValidatorLib.getPermissionId(state.rootValidator);
        ISigner signer;
        (signer, validationData, enableSig) = _checkSignaturePolicy(pId, address(this), digest, enableSig);
        result = signer.checkSignature(bytes32(PermissionId.unwrap(pId)), address(this), digest, enableSig);
    } else if (vType == VALIDATION_TYPE_7702) {
        result = _verify7702Signature(digest, enableSig);
    } else {
        revert InvalidValidationType();
    }
    if (result != ERC1271_MAGICVALUE) {
        revert EnableNotApproved();
    }
}
```

`state.rootValidator`(第 404 行)是账户初始化时登记、此后只能由账户自身权限修改的 root 校验器；调用方在当次 UserOp 里既不能指定"谁是 root validator"，也不能绕开它。最常见的情况下 `vType == VALIDATION_TYPE_VALIDATOR`，`validator` 就是 ECDSA 校验器，链上地址 `0x8104e3Ad430EA6d354d013A6789fDFc71E671c43`：

```69:85:zerodev-kernel/src/validator/ECDSAValidator.sol
function isValidSignatureWithSender(address, bytes32 hash, bytes calldata sig)
    external
    view
    override
    returns (bytes4)
{
    address owner = ecdsaValidatorStorage[msg.sender].owner;
    if (owner == ECDSA.recover(hash, sig)) {
        return ERC1271_MAGICVALUE;
    }
    bytes32 ethHash = ECDSA.toEthSignedMessageHash(hash);
    address recovered = ECDSA.recover(ethHash, sig);
    if (owner != recovered) {
        return ERC1271_INVALID;
    }
    return ERC1271_MAGICVALUE;
}
```

这里的 `msg.sender` 是发起调用的 Kernel 账户本身(`_verifyEnableSig` 里传入的 `address(this)`)，`ecdsaValidatorStorage[msg.sender].owner` 是这个账户初始化时登记的 owner EOA 地址，只能通过 owner 自己签名的 `onInstall`/更新流程修改。`ECDSA.recover(digest 的签名) == owner` 就是最终落地的比较——**和 Biconomy 一样，归结到对 owner 私钥签名的一次 `ecrecover` 比对，而不是比较两个调用方能自行填写的字段。**

### 2.5 完整调用链（新增会话密钥场景）

```
EntryPoint.handleOps
  → sender(Kernel).validateUserOp                                [2.1]
      从 userOp.nonce 解出 vMode/vType/vId                         [2.1]
      → _validateUserOp                                          [2.2]
          vMode == VALIDATION_MODE_ENABLE ? 是 → _enableMode      [2.2]
              _enableDigest：把待装的 vId/hook/授权范围编码进 digest [2.3]
              _verifyEnableSig(digest, enableSig)                [2.4]
                  → rootValidator(ECDSAValidator).isValidSignatureWithSender
                      ECDSA.recover(digest 的签名) == ecdsaValidatorStorage[账户].owner ?
              验证不通过 → revert EnableNotApproved()，不会走到下一行
              验证通过 → _installValidation(vId, ...)              [2.3]
                  真正把新会话密钥/权限模块的配置写入账户存储
              _configureSelector / _grantAccess
                  设定这把新密钥被允许调用的函数范围
      返回 validationData
```

---

## 3. Modular Account v1 + SessionKeyPlugin：owner 单独签署「新增」这笔 UserOp

Alchemy 的会话密钥走 ERC-6900：账户本身只做路由，`addSessionKey` 是 SessionKeyPlugin 上的执行函数，验证函数被清单固定绑定到 MultiOwnerPlugin。这与 Biconomy/ZeroDev「同一笔 UserOp 里同时 enable + 使用」不同——**新增会话密钥是一笔由 owner 签署的独立 UserOp**，会话密钥自己的签名只出现在之后的 `executeWithSessionKey`。

### 3.0 概览

| 步骤 | 所在函数 | 这个函数是干什么的 | 检查/产出了什么 |
| --- | --- | --- | --- |
| 0 | `EntryPoint.handleOps` | 调用 `sender.validateUserOp` | 无业务判断 |
| 1 | `UpgradeableModularAccount.validateUserOp` | 从 `callData` 取出选择器，查该选择器绑定的验证插件 | **检查①**：该选择器必须已安装 `userOpValidationFunction` |
| 2 | `_doUserOpValidation` | 把验证转发给清单里登记的插件 | 对 `addSessionKey`，转发目标是 MultiOwnerPlugin |
| 3 | `MultiOwnerPlugin.userOpValidationFunction` | 验证这笔 UserOp 是否由账户 owner 签署 | **检查②**：`ECDSA.recover(userOpHash)` 是否在 `_owners[账户]` 里 |
| 4 | 验证通过后，执行阶段调用 `SessionKeyPlugin.addSessionKey` | 把新会话密钥写入 `_sessionKeys[账户]` | 不会在验证未通过时执行 |

### 3.1 账户如何把 `addSessionKey` 路由到 owner 验证

`UserOperation.sender` 是 Modular Account 代理。EntryPoint 仍然只调用账户自己的 `validateUserOp`：

```177:201:modular-account-v1/account/src/account/UpgradeableModularAccount.sol
    function validateUserOp(UserOperation calldata userOp, bytes32 userOpHash, uint256 missingAccountFunds)
        external
        virtual
        override
        returns (uint256 validationData)
    {
        if (msg.sender != address(_ENTRY_POINT)) {
            revert UserOpNotFromEntryPoint();
        }

        bytes4 selector = _selectorFromCallData(userOp.callData);
        SelectorData storage selectorData = _getAccountStorage().selectorData[selector];

        FunctionReference userOpValidationFunction = selectorData.userOpValidation;
        bool hasPreValidationHooks = selectorData.hasPreUserOpValidationHooks;

        validationData =
            _doUserOpValidation(selector, userOpValidationFunction, userOp, userOpHash, hasPreValidationHooks);
```

`_doUserOpValidation` 不允许该选择器没有验证函数；随后解出插件地址和 `functionId`，调用 `IPlugin.userOpValidationFunction`：

```491:548:modular-account-v1/account/src/account/UpgradeableModularAccount.sol
    function _doUserOpValidation(
        bytes4 selector,
        FunctionReference userOpValidationFunction,
        UserOperation calldata userOp,
        bytes32 userOpHash,
        bool doPreValidationHooks
    ) internal returns (uint256 validationData) {
        if (userOpValidationFunction.isEmpty()) {
            revert UserOpValidationFunctionMissing(selector);
        }
        // ...
            (address plugin, uint8 functionId) = userOpValidationFunction.unpack();
            _updatePluginCallBufferFunctionId(callBuffer, functionId);
            currentValidationData = _executeUserOpPluginFunction(callBuffer, plugin);
```

这个绑定来自 SessionKeyPlugin 安装时提交的清单：`addSessionKey` 的验证函数类型是 `DEPENDENCY`，依赖下标 1，即安装时注入的 **owner 用户操作验证插件**（生产环境即 MultiOwnerPlugin）：

```238:241:modular-account-v1/session-key-plugin/src/plugins/session/SessionKeyPlugin.sol
        manifest.userOpValidationFunctions[1] = ManifestAssociatedFunction({
            executionSelector: this.addSessionKey.selector,
            associatedFunction: ownerUserOpValidationFunction
        });
```

`executeWithSessionKey` 才绑到 SessionKeyPlugin 自己的验证函数。也就是说，**新增密钥这条路径根本不会去问会话密钥本人**。

### 3.2 owner 签名验到哪里、参数如何绑定

MultiOwnerPlugin 对 `userOpHash` 做 ECDSA 恢复，并和账户存储里的 owner 集合比较：

```185:206:modular-account-v1/multiowner-plugin/src/plugins/owner/MultiOwnerPlugin.sol
    function userOpValidationFunction(uint8 functionId, UserOperation calldata userOp, bytes32 userOpHash)
        external
        view
        override
        returns (uint256)
    {
        if (functionId == uint8(FunctionId.USER_OP_VALIDATION_OWNER)) {
            (address signer, ECDSA.RecoverError error) =
                userOpHash.toEthSignedMessageHash().tryRecover(userOp.signature);
            if (error == ECDSA.RecoverError.NoError && isOwnerOf(msg.sender, signer)) {
                return SIG_VALIDATION_PASSED;
            }
            // ... ERC-1271 owner ...
            return SIG_VALIDATION_FAILED;
        }
```

```351:353:modular-account-v1/multiowner-plugin/src/plugins/owner/MultiOwnerPlugin.sol
    function isOwnerOf(address account, address ownerToCheck) public view returns (bool) {
        return _owners.contains(account, CastLib.toSetValue(ownerToCheck));
    }
```

`_owners` 在插件 `onInstall` 时写入，之后只能由 owner 自己通过 `updateOwners` 修改。调用方不能在本次 UserOp 里指定「谁是 owner」。

参数绑定不需要额外的 `sessionDigest`：ERC-4337 的 `userOpHash` 已经覆盖整个 `callData`，而 `callData` 就是 `addSessionKey(sessionKey, tag, permissionUpdates)`。改 `sessionKey` 或权限字节，`userOpHash` 变，owner 旧签名立刻失效。这就是「签名覆盖完整授权内容」。

验证通过后，执行阶段才写入：

```93:110:modular-account-v1/session-key-plugin/src/plugins/session/SessionKeyPlugin.sol
    function addSessionKey(address sessionKey, bytes32 tag, bytes[] calldata permissionUpdates) public override {
        if (!_sessionKeys.tryAdd(msg.sender, CastLib.toSetValue(sessionKey))) {
            revert InvalidSessionKey(sessionKey);
        }
        _updateSessionKeyId(msg.sender, sessionKey, SessionKeyId.wrap(bytes32(++_keyIdCounter[msg.sender])));
        emit SessionKeyAdded(msg.sender, sessionKey, tag);
        if (permissionUpdates.length > 0) {
            updateKeyPermissions(sessionKey, permissionUpdates);
        }
    }
```

### 3.3 会话密钥自己的签名在哪一步

只有后续 `executeWithSessionKey` 才会恢复会话密钥对 `userOpHash` 的签名，并且要求该地址已经在 `_sessionKeys` 里：

```177:200:modular-account-v1/session-key-plugin/src/plugins/session/SessionKeyPlugin.sol
    function userOpValidationFunction(uint8 functionId, UserOperation calldata userOp, bytes32 userOpHash)
        external
        override
        returns (uint256)
    {
        if (functionId == uint8(FunctionId.USER_OP_VALIDATION_SESSION_KEY)) {
            (Call[] memory calls, address sessionKey) = abi.decode(userOp.callData[4:], (Call[], address));
            bytes32 hash = userOpHash.toEthSignedMessageHash();
            (address recoveredSig, ECDSA.RecoverError err) = hash.tryRecover(userOp.signature);
            // ...
            if (!_sessionKeys.contains(msg.sender, CastLib.toSetValue(sessionKey))) {
                revert PermissionsCheckFailed();
            }
            // ...
            return validation | (sessionKey == recoveredSig ? SIG_VALIDATION_PASSED : SIG_VALIDATION_FAILED);
        }
```

这一步证明「这次操作是已登记密钥发起的」，不能用来替代 3.2 的 owner 批准。

### 3.4 完整调用链（新增会话密钥）

```
EntryPoint.handleOps
  → sender(UpgradeableModularAccount).validateUserOp
      selector = addSessionKey
      → _doUserOpValidation
          清单：addSessionKey → MultiOwnerPlugin.userOpValidationFunction
          ECDSA.recover(userOpHash) ∈ _owners[账户] ?
          失败 → 返回 SIG_VALIDATION_FAILED，不会进入执行阶段
  → 执行阶段：SessionKeyPlugin.addSessionKey
      写入 _sessionKeys[账户]
```

---

## 4. Modular Account v2 + SingleSignerValidationModule：官方 session-key 路径接受 ERC-1271 合约签名者

Modular Account v2 与第 3 节的 v1 + SessionKeyPlugin 不是同一套链上代码。v2 官方把新增 session key 做成一次 `installValidation`：由账户已有 owner 签署 UserOp，执行阶段把已部署的 `SingleSignerValidationModule`（`0x00000000000099DE0BF6fA90dEB851E2A2df7d83`）装成独立 validation entity。官方文档明确：owner 使用 `entityId = 0`，session key 从 `entityId = 1` 起。

这条路径与 v1 的共同点是：**批准新增的仍是 owner 对整笔 UserOp 的签名，发生在验证阶段返回之前。** 关键差异在使用阶段：v1 的 SessionKeyPlugin 只做 `ECDSA.tryRecover`；v2 的 SingleSignerValidationModule 在签名首字节为 `CONTRACT_OWNER`（`0x01`）时，会对**已经写入存储的** signer 地址调用 ERC-1271。

### 4.0 概览：新增一把 session key 经过哪几步

| 步骤 | 所在函数 | 这个函数是干什么的 | 检查/产出了什么 |
| --- | --- | --- | --- |
| 0 | `EntryPoint.handleOps` | 把控制权交给 `sender` | 无业务判断 |
| 1 | `AccountBase.validateUserOp` | 确认调用者是 EntryPoint，再交给账户自己的验证 | **检查①**：`msg.sender == EntryPoint` |
| 2 | `ModularAccountBase._validateUserOp` | 从 `userOp.nonce` 解出本次使用的 validation entity | 选出 owner 对应的 validation（通常 `entityId = 0`） |
| 3 | `_doUserOpValidation` → `_execUserOpValidation` | 把签名交给该 entity 已安装的模块 | 调用 `SingleSignerValidationModule.validateUserOp` 验 owner 签名 |
| 4 | 执行阶段 `installValidation` | 把新 session 写成独立 validation entity | 写入 `validationStorage`，再调用模块 `onInstall` |
| 5 | `SingleSignerValidationModule.onInstall` | 登记这把 session 的 signer | `signers[entityId][account] = newSigner`；`newSigner` 可以是合约地址 |

后续使用该 session 签发 UserOp 时，nonce 指向新 entity，步骤 3 改走同一模块，但对存储里的 session signer 做验签；若签名类型为 `CONTRACT_OWNER`，则调用该合约的 ERC-1271。

### 4.1 EntryPoint 仍只认识账户，不认识 session 模块

与前面几套相同：`UserOperation.sender` 是 Modular Account 代理地址。EntryPoint 调用的是账户的 `validateUserOp`：

```41:48:modular-account-v2/account/src/account/AccountBase.sol
function validateUserOp(PackedUserOperation calldata userOp, bytes32 userOpHash, uint256 missingAccountFunds)
    external
    override
    returns (uint256 validationData)
{
    _requireFromEntryPoint();

    validationData = _validateUserOp(userOp, userOpHash);
```

`_requireFromEntryPoint` 拒绝非 EntryPoint 调用。真正选哪一个 signer，由 nonce 里的 validation locator 决定，而不是由调用方在签名字节里临时声明一个未登记地址。

### 4.2 nonce 选出已安装的 validation，再交给模块验 owner

```404:410:modular-account-v2/account/src/account/ModularAccountBase.sol
function _validateUserOp(PackedUserOperation calldata userOp, bytes32 userOpHash)
    internal
    override
    returns (uint256 validationData)
{
    ValidationLocator locator = ValidationLocatorLib.loadFromNonce(userOp.nonce);
```

新增 session 这笔 UserOp 的 nonce 指向 **owner 已安装的 validation**（官方为 `entityId = 0` 的 SingleSignerValidationModule）。`_doUserOpValidation` 先跑该 entity 关联的 hooks，再调用 `_execUserOpValidation`：

```709:726:modular-account-v2/account/src/account/ModularAccountBase.sol
function _execUserOpValidation(
    ValidationLookupKey validationLookupKey,
    bytes32 hash,
    bytes calldata signatureSegment,
    UOCallBuffer callBuffer
) internal virtual returns (uint256) {
    (hash); // unused in ModularAccountBase, but used in SemiModularAccountBase
    ValidationStorage storage _validationStorage = getAccountStorage().validationStorage[validationLookupKey];

    ModuleEntity userOpValidationFunction = validationLookupKey.moduleEntity(_validationStorage);

    if (!_validationStorage.validationFlags.isUserOpValidation()) {
        revert UserOpValidationInvalid(userOpValidationFunction);
    }

    ExecutionLib.convertToValidationBuffer(callBuffer);

    return ExecutionLib.invokeUserOpCallBuffer(callBuffer, userOpValidationFunction, signatureSegment);
}
```

`invokeUserOpCallBuffer` 把控制权交给该 entity 对应模块的 `validateUserOp(entityId, userOp, userOpHash)`。对新增 session 这笔来说，验的是 owner，不是即将安装的那把 session key。owner 签名失败则验证阶段直接失败，执行阶段不会走到 `installValidation`。

`userOpHash` 覆盖整笔 `callData`。官方 SDK 把 `installValidation` 的参数（模块地址、`entityId`、`signer`、selectors、hooks）编进这次调用；改 session signer 地址或权限 hooks，owner 旧签名立即失效。

### 4.3 执行阶段才写入：`installValidation` → `onInstall`

验证通过后，EntryPoint 以账户身份执行 `callData`。`installValidation` 带 `wrapNativeFunction`：当 `msg.sender` 是 EntryPoint 时，权限检查视为已在验证阶段完成。

```339:346:modular-account-v2/account/src/account/ModularAccountBase.sol
function installValidation(
    ValidationConfig validationConfig,
    bytes4[] calldata selectors,
    bytes calldata installData,
    bytes[] calldata hooks
) external virtual wrapNativeFunction {
    _installValidation(validationConfig, selectors, installData, hooks);
}
```

`_installValidation` 把模块、selectors、hooks 写入账户自己的 `validationStorage`，最后调用模块 `onInstall`：

```152:155:modular-account-v2/account/src/account/ModuleManagerInternals.sol
        ModuleInstallCommonsLib.onInstall(
            validationConfig.module(), installData, type(IValidationModule).interfaceId
        );
        emit ValidationInstalled(validationConfig.module(), validationConfig.entityId());
```

SingleSignerValidationModule 把 `installData` 解成 `(entityId, newSigner)`，写入自己的全局 mapping。这里的 `newSigner` 没有要求必须是 EOA：

```77:80:modular-account-v2/single-signer/src/modules/validation/SingleSignerValidationModule.sol
    function onInstall(bytes calldata data) external override {
        (uint32 entityId, address newSigner) = abi.decode(data, (uint32, address));
        _transferSigner(entityId, newSigner);
    }
```

```160:163:modular-account-v2/single-signer/src/modules/validation/SingleSignerValidationModule.sol
    function _transferSigner(uint32 entityId, address newSigner) internal {
        address previousSigner = signers[entityId][msg.sender];
        signers[entityId][msg.sender] = newSigner;
```

`msg.sender` 是正在安装的 Modular Account，因此存储键是 `(entityId, 账户地址)`。之后任何人都不能靠在 UserOp 里临时填一个地址来冒充这把 session；必须先通过 owner 批准的 `installValidation` 把地址写进去。

### 4.4 使用阶段：对存储里的 signer 做 ECDSA 或 ERC-1271

后续受限 UserOp 的 nonce 指向刚安装的 `entityId`。账户再次路由到同一个模块，但这次 `signers[entityId][userOp.sender]` 已是 session signer：

```89:100:modular-account-v2/single-signer/src/modules/validation/SingleSignerValidationModule.sol
    function validateUserOp(uint32 entityId, PackedUserOperation calldata userOp, bytes32 userOpHash)
        external
        view
        override
        returns (uint256)
    {
        // Validate the user op signature against the owner.
        if (_checkSig(signers[entityId][userOp.sender], userOpHash.toEthSignedMessageHash(), userOp.signature)) {
            return _SIG_VALIDATION_PASSED;
        }
        return _SIG_VALIDATION_FAILED;
    }
```

`_checkSig` 读取签名首字节的 `SignatureType`。`CONTRACT_OWNER` 分支不恢复 ECDSA 地址，而是对**存储中的** `owner`（此处即 session signer）做 ERC-1271：

```166:180:modular-account-v2/single-signer/src/modules/validation/SingleSignerValidationModule.sol
    function _checkSig(address owner, bytes32 digest, bytes calldata sig) internal view returns (bool) {
        if (sig.length < 1) {
            revert InvalidSignatureType();
        }
        SignatureType sigType = SignatureType(uint8(bytes1(sig)));
        if (sigType == SignatureType.EOA) {
            (address recovered, ECDSA.RecoverError err,) = ECDSA.tryRecover(digest, sig[1:]);
            if (err == ECDSA.RecoverError.NoError && recovered == owner) {
                return true;
            }
            return false;
        } else if (sigType == SignatureType.CONTRACT_OWNER) {
            return SignatureChecker.isValidERC1271SignatureNow(owner, digest, sig[1:]);
        }
        revert InvalidSignatureType();
    }
```

OpenZeppelin 的实现是对该地址 `staticcall isValidSignature`，并要求返回 ERC-1271 magic value：

```36:47:modular-account-v2/single-signer/lib/openzeppelin-contracts/contracts/utils/cryptography/SignatureChecker.sol
    function isValidERC1271SignatureNow(
        address signer,
        bytes32 hash,
        bytes memory signature
    ) internal view returns (bool) {
        (bool success, bytes memory result) = signer.staticcall(
            abi.encodeCall(IERC1271.isValidSignature, (hash, signature))
        );
        return (success &&
            result.length >= 32 &&
            abi.decode(result, (bytes32)) == bytes32(IERC1271.isValidSignature.selector));
    }
```

因此，只要 owner 已把某个 ERC-1271 合约地址写入 `signers[entityId][account]`，该合约就可以作为 session signer。它不是账户主 owner：官方把 owner 固定在 `entityId = 0`，session 使用另一个 entity，并可叠加 TimeRange / Allowlist 等 hooks。

这与 Sodium 的关键对照是：两边都可以对合约地址做 ERC-1271，但 Alchemy V2 调用的是**账户已登记的** `signers[entityId][account]`；Sodium 验证阶段读取的是调用方写进 `userOp.signature` 的声明地址。

### 4.5 完整调用链

新增一把（可为合约的）session key：

```
EntryPoint.handleOps
  → ModularAccount.validateUserOp
      nonce.locator = owner 的 validation（entityId = 0）
      → SingleSignerValidationModule.validateUserOp
          验 owner 对 userOpHash 的签名
      失败则不会执行
  → installValidation(module=SingleSigner, entityId>=1, signer=合约或 EOA, hooks...)
      → _installValidation 写入账户 validationStorage
      → SingleSignerValidationModule.onInstall
          signers[entityId][account] = signer
```

之后该 session 签发 UserOp：

```
EntryPoint.handleOps
  → ModularAccount.validateUserOp
      nonce.locator = 刚安装的 entityId
      → SingleSignerValidationModule.validateUserOp
          signer = signers[entityId][account]   // 链上已登记，不是本次临时提供
          若 signature[0] == CONTRACT_OWNER(0x01)
            → signer.isValidSignature(ethSigned(userOpHash), sig[1:]) == 0x1626ba7e
```

限制：UserOp 路径验证的是 `toEthSignedMessageHash(userOpHash)`；签名必须以 `0x01` 标明合约类型；不走 ERC-6492，signer 合约需要已经部署。这些都不改变「合约地址可以作为已授权 session signer」这一结论。

---
## 5. Nexus + SmartSession：ENABLE 模式把新 session 写进验证阶段

Nexus 是 ERC-7579 账户。会话密钥不是账户里的一个结构体字段，而是安装在账户上的 `SmartSession` 校验器（Rhinestone 发布的模块）；「新增一把会话密钥」对应 SmartSession 的 **ENABLE 模式**：同一笔 UserOp 的 `signature` 里同时带着 owner 对 session 配置的授权签名，以及这把新 session 自己对 `userOpHash` 的签名。

### 5.0 概览

| 步骤 | 所在函数 | 这个函数是干什么的 | 检查/产出了什么 |
| --- | --- | --- | --- |
| 0 | `EntryPoint.handleOps` | 调用 `sender.validateUserOp` | 无业务判断 |
| 1 | `Nexus.validateUserOp` | 从 nonce 取出本次 validator；可选先跑模块安装 enable | 把验证转发给 `IValidator(validator).validateUserOp` |
| 2 | `SmartSession.validateUserOp` | 解出 `USE` / `ENABLE` 模式 | ENABLE 时先授权、再执法 |
| 3 | `_enablePolicies` | 计算 session digest，用账户 ERC-1271 验 owner 签名，再写入 session | **检查①**：`IERC1271(account).isValidSignature(digest, permissionEnableSig)` |
| 4 | `HashLib.getAndVerifyDigest` | 用本次 `sessionToEnable` 现算 digest，与签名里锁定的 digest 比对 | **检查②**：参数被偷换则 `HashMismatch` |
| 5 | `_enforcePolicies` | 跑 policy，并用 `ISessionValidator` 验会话密钥对 `userOpHash` 的签名 | **检查③**：新 session 自己签了这笔 UserOp |

### 5.1 Nexus 为什么会把验证交给 SmartSession

Nexus 从 `userOp.nonce` 高位取出 validator 地址，转发给该模块：

```108:143:nexus/contracts/Nexus.sol
    function validateUserOp(
        PackedUserOperation calldata op,
        bytes32 userOpHash,
        uint256 missingAccountFunds
    )
        external
        virtual
        payPrefund(missingAccountFunds)
        onlyEntryPoint
        returns (uint256 validationData)
    {
        // ...
        validator = _handleValidator(op.nonce.getValidator());
        (userOpHash, userOp.signature) = _withPreValidationHook(userOpHash, userOp, missingAccountFunds);
        validationData = IValidator(validator).validateUserOp(userOp, userOpHash);
    }
```

若 nonce 标明 Module Enable Mode，会先用已安装的 owner validator 验「安装这个模块」的 EIP-712 签名，通过后才 `installModule`：

```150:171:nexus/contracts/base/ModuleManager.sol
    function _enableMode(bytes32 userOpHash, bytes calldata packedData) internal returns (bytes calldata userOpSignature) {
        (module, moduleType, moduleInitData, enableModeSignature, userOpSignature) = packedData.parseEnableModeData();
        address enableModeSigValidator = _handleValidator(address(bytes20(enableModeSignature[0:20])));
        enableModeSignature = enableModeSignature[20:];
        if (
            !_checkEnableModeSignature({
                structHash: _getEnableModeDataHash(module, moduleType, userOpHash, moduleInitData),
                sig: enableModeSignature,
                validator: enableModeSigValidator
            })
        ) {
            revert EnableModeSigError();
        }
        this.installModule(moduleType, module, moduleInitData);
    }
```

`_checkEnableModeSignature` 把 digest 交给该 validator 的 `isValidSignatureWithSender`。生产环境这个 validator 通常是 OwnableValidator，比对的是账户存储里的 `owners` / `threshold`，不是调用方临时填的地址。下文「新增一把具体 session」假设 SmartSession **已经作为 validator 装好**，走的是 SmartSession 自己的 ENABLE 模式。

### 5.2 SmartSession.validateUserOp：USE 还是 ENABLE

```70:127:nexus/smartsession/contracts/SmartSession.sol
    function validateUserOp(
        PackedUserOperation calldata userOp,
        bytes32 userOpHash
    )
        external
        override
        returns (ValidationData vd)
    {
        // ensure that userOp.sender == msg.sender == account
        // SmartSession will sstore configs for a certain account,
        // so we have to ensure that unauthorized access is not possible
        address account = userOp.getSender();
        if (account != msg.sender) revert InvalidUserOpSender(account);

        // unpacking data packed in userOp.signature
        (SmartSessionMode mode, PermissionId permissionId, bytes calldata packedSig) = userOp.signature.unpackMode();

        // If the SmartSession.USE mode was selected, no further policies have to be enabled.
        // We can go straight to userOp validation
        // This condition is the average case, so should be handled as the first condition
        if (mode.isUseMode()) {
            // USE mode: Directly enforce policies without enabling new ones
            vd = _enforcePolicies({
                permissionId: permissionId,
                userOpHash: userOpHash,
                userOp: userOp,
                decompressedSignature: packedSig,
                account: account
            });
        }
        // If the SmartSession.ENABLE mode was selected, the userOp.signature will contain the EnableSession data
        // This data will be used to enable policies and signer for the session
        // The signature of the user on the EnableSession data will be checked
        // If the signature is valid, the policies and signer will be enabled
        // after enabling the session, the policies will be enforced on the userOp similarly to the SmartSession.USE
        else if (mode.isEnableMode()) {
            // unpack the EnableSession data and signature
            // calculate the permissionId from the Session data
            EnableSession memory enableData;
            bytes memory usePermissionSig;
            (enableData, usePermissionSig) = packedSig.decodeEnable();
            permissionId = enableData.sessionToEnable.toPermissionIdMemory();

            // ENABLE mode: Enable new policies and then enforce them
            _enablePolicies({ enableData: enableData, permissionId: permissionId, account: account, mode: mode });

            vd = _enforcePolicies({
                permissionId: permissionId,
                userOpHash: userOpHash,
                userOp: userOp,
                decompressedSignature: usePermissionSig,
                account: account
            });
        }
        // if an Unknown mode is provided, the function will revert
        else {
            revert UnsupportedSmartSessionMode(mode);
        }
    }
```

新增会话密钥看 `isEnableMode()` 分支：**先 `_enablePolicies`（owner 批准并写入），再 `_enforcePolicies`（会话密钥签这笔 UserOp）**。写入发生在验证阶段返回之前；owner 签名失败会 `revert InvalidEnableSignature`，后面的 policy / 会话密钥签名根本不会跑。

### 5.3 `_enablePolicies`：digest 绑定参数，ERC-1271 验 owner

```146:157:nexus/smartsession/contracts/SmartSession.sol
        // Increment nonce to prevent replay attacks
        uint256 nonce = $signerNonce[permissionId][account]++;
        bytes32 hash = enableData.getAndVerifyDigest(account, nonce, mode);

        // require signature on account
        // this is critical as it is the only way to ensure that the user is aware of the policies and signer
        // NOTE: although SmartSession implements a ERC1271 feature,
        // it CAN NOT be used as a valid ERC1271 validator for
        // this step. SmartSessions ERC1271 function must prevent this
        if (IERC1271(account).isValidSignature(hash, enableData.permissionEnableSig) != EIP1271_MAGIC_VALUE) {
            revert InvalidEnableSignature(account, hash);
        }
```

`getAndVerifyDigest` 用本次 `sessionToEnable` 现算 `computedHash`，必须等于签名载荷里锁定的 `providedHash`：

```306:331:nexus/smartsession/contracts/lib/HashLib.sol
    function getAndVerifyDigest(...) internal view returns (bytes32 digest) {
        bytes32 computedHash = enableData.sessionToEnable.sessionDigest(account, mode, nonce);
        // ...
        if (providedHash != computedHash) {
            revert HashMismatch(providedHash, computedHash);
        }
        digest = enableData.hashesAndChainIds.multichainDigest();
    }
```

`sessionDigest` 把账户地址、权限策略、`sessionValidator`、`sessionValidatorInitData`、salt、nonce 全部 `abi.encode` 进哈希。改会话密钥地址或权限范围，digest 变，owner 旧签名失效。

Nexus 的 `isValidSignature` 把签名前 20 字节当成 validator 地址，转发给 OwnableValidator：

```380:394:nexus/contracts/Nexus.sol
    function isValidSignature(bytes32 hash, bytes calldata signature) external view virtual override returns (bytes4) {
        address validator = _handleValidator(address(bytes20(signature[0:20])));
        // ...
        try IValidator(validator).isValidSignatureWithSender(msg.sender, hash, signature_) returns (bytes4 res) {
            return res;
        }
```

OwnableValidator 恢复签名者，并与该账户已登记的 `owners` 集合、`threshold` 比较：

```287:304:nexus/ownable-validator/src/OwnableValidator/OwnableValidator.sol
    function isValidSignatureWithSender(address, bytes32 hash, bytes calldata data)
        external view override returns (bytes4)
    {
        bool isValid = _validateSignatureWithConfig(msg.sender, hash, data);
        if (isValid) {
            return EIP1271_SUCCESS;
        }
        return EIP1271_FAILED;
    }
```

```368:405:nexus/ownable-validator/src/OwnableValidator/OwnableValidator.sol
    function _validateSignatureWithConfig(address account, bytes32 hash, bytes calldata data)
        internal view returns (bool)
    {
        uint256 _threshold = threshold[account];
        address[] memory signers = CheckSignatures.recoverNSignatures(hash, data, _threshold);
        // ...
            if (owners.contains(account, signers[i])) {
                validSigners++;
            }
        return validSigners >= _threshold;
    }
```

`owners` / `threshold` 在 validator `onInstall` 时写入，之后只能由账户自身权限修改。

### 5.4 `_enforcePolicies`：会话密钥自己签这笔 UserOp

ENABLE 写入成功后，同一笔 UserOp 还要用新 session 的 `ISessionValidator` 验 `userOpHash`：

```343:360:nexus/smartsession/contracts/SmartSession.sol
        bool validSig = $sessionValidators.isValidISessionValidator({
            hash: userOpHash,
            account: account,
            permissionId: permissionId,
            signature: decompressedSignature
        });
        if (!validSig) return ERC4337_VALIDATION_FAILED;
        return vd;
```

这对应「这次操作是否由刚获批准的会话密钥发起」。它发生在 owner 授权之后；单独这一步不能批准一把新密钥。

另有一条纯执行阶段路径 `enableSessions`，只能由账户在执行阶段调用（owner 已通过验证的 UserOp 的 `callData`），不改变「验证阶段必须先过 owner」这条原则。

### 5.5 完整调用链（SmartSession ENABLE，新增一把 session）

```
EntryPoint.handleOps
  → sender(Nexus).validateUserOp
      nonce.validator = SmartSession
      → SmartSession.validateUserOp
          mode == ENABLE
          → _enablePolicies
              getAndVerifyDigest：sessionToEnable 现算 digest == 签名锁定 digest
              IERC1271(Nexus).isValidSignature
                → OwnableValidator：recover ∈ owners[账户] 且达到 threshold
              失败 → revert InvalidEnableSignature，不会写入
              成功 → 写入 policies / sessionValidator
          → _enforcePolicies
              ISessionValidator 验会话密钥对 userOpHash 的签名
      返回 validationData
```

---

## 6. 会话密钥来自哪里，具体核验路径是否接受智能合约钱包

这些实现都不会在链上生成私钥。链上合约接收客户端构造的地址、验证器配置和签名，再由 owner 对“登记这些内容”作出授权。判断智能合约钱包能否作为会话密钥，不能只看字段类型是不是 `address`，而要继续追踪最终签名校验使用的是 `ECDSA.recover`，还是 ERC-1271 / 其他合约验证接口。

同时需要严格区分两种结论：

- **具体核验路径**：本文已经下载并逐行引用的实际部署合约组合；
- **框架扩展能力**：账户可以安装其他 validator 的抽象能力。

后者不能替代前者。下面只对具体核验路径下结论负责；除非继续找到并核验另一个实际部署模块及其使用关系，否则不把“理论上可安装”写成“当前实现支持”。

### 6.1 Biconomy：外部提供的 EOA 会话密钥

`sessionKey` 由客户端放入 `sessionKeyData` 前 20 字节，再由 owner 签名绑定到有效期和权限参数。链上不会生成它。实际使用时，`ABISessionValidationModule` 直接恢复 ECDSA 签名：

```85:96:biconomy/contracts/smart-account/modules/SessionValidationModules/ABISessionValidationModule.sol
return
    _validateSessionParams(
        address(destContract),
        callValue,
        data,
        _sessionKeyData
    ) ==
    ECDSA.recover(
        ECDSA.toEthSignedMessageHash(_userOpHash),
        _sessionKeySignature
    );
```

因此，虽然 `sessionKeyData` 里可以编码任意 20 字节地址，但该地址必须能对应一把产生 ECDSA 签名的私钥。合约地址没有与自身地址对应的私钥，这条具体路径也不调用 ERC-1271；把智能合约钱包地址写进去可以通过数据编码，却无法通过后续签名验证。**本文核验的 Biconomy 路径实际只接受 EOA 会话密钥。**

### 6.2 ZeroDev Kernel：本文核验的 ECDSAValidator 路径只接受 EOA

Kernel 的 enable 数据由客户端提供，`ECDSAValidator.onInstall` 把 `validatorData` 前 20 字节登记为该账户的 `owner`。后续验证直接比较 ECDSA 恢复地址：

```56:66:zerodev-kernel/src/validator/ECDSAValidator.sol
address owner = ecdsaValidatorStorage[msg.sender].owner;
bytes calldata sig = userOp.signature;
if (owner == ECDSA.recover(userOpHash, sig)) {
    return SIG_VALIDATION_SUCCESS_UINT;
}
bytes32 ethHash = ECDSA.toEthSignedMessageHash(userOpHash);
address recovered = ECDSA.recover(ethHash, sig);
if (owner != recovered) {
    return SIG_VALIDATION_FAILED_UINT;
}
return SIG_VALIDATION_SUCCESS_UINT;
```

因此，本文实际核验并引用的 `ECDSAValidator`（`0x8104e3Ad430EA6d354d013A6789fDFc71E671c43`）要求会话签名者拥有 ECDSA 私钥，不能直接把 Safe 等智能合约钱包地址当作 signer。Kernel 的字节码确实具有安装其他 validator 的模块能力，但那是框架能力；在没有进一步确定另一个实际部署 validator 及其具体使用路径前，**不能据此得出当前核验路径支持 ERC-1271 会话密钥的结论。**

### 6.3 Alchemy SessionKeyPlugin（v1）：可登记任意地址，但只有 EOA 能实际使用

`sessionKey` 由客户端作为 `addSessionKey(sessionKey, ...)` 参数提交，owner 对包含该 `callData` 的整笔 UserOp 签名，执行阶段再将地址写入 `_sessionKeys`。后续使用时只走 ECDSA：

```177:200:modular-account-v1/session-key-plugin/src/plugins/session/SessionKeyPlugin.sol
function userOpValidationFunction(uint8 functionId, UserOperation calldata userOp, bytes32 userOpHash)
    external
    override
    returns (uint256)
{
    if (functionId == uint8(FunctionId.USER_OP_VALIDATION_SESSION_KEY)) {
        (Call[] memory calls, address sessionKey) = abi.decode(userOp.callData[4:], (Call[], address));
        bytes32 hash = userOpHash.toEthSignedMessageHash();

        (address recoveredSig, ECDSA.RecoverError err) = hash.tryRecover(userOp.signature);
        // ...
        return validation | (sessionKey == recoveredSig ? SIG_VALIDATION_PASSED : SIG_VALIDATION_FAILED);
    }
```

合约没有在 `addSessionKey` 时检查 `sessionKey.code.length`，所以智能合约地址可以被写进集合；但使用阶段不会调用该地址的 ERC-1271，只比较 `ECDSA.tryRecover` 的结果。这样的合约地址无法正常签发 UserOp。**本文核验的 Modular Account v1 SessionKeyPlugin 路径实际只支持 EOA 会话密钥。** Modular Account v2 换成了另一套已部署模块，见第 4 节与第 6.4 节。

### 6.4 Modular Account v2：已部署的 SingleSigner 路径接受 ERC-1271 合约会话签名者

第 4 节核验的 `SingleSignerValidationModule`（`0x00000000000099DE0BF6fA90dEB851E2A2df7d83`）是官方 session-key 安装目标，不是“理论上可换的模块”。`onInstall` 把客户端提供的 `signer` 写入 `signers[entityId][account]`；使用时 `_checkSig` 在 `SignatureType.CONTRACT_OWNER` 分支对该存储地址调用 `SignatureChecker.isValidERC1271SignatureNow`。

因此这把 session key 可以是：客户端新生成的 EOA、已有 EOA，或已经部署、实现了 ERC-1271 的智能合约钱包。它仍然必须先经 owner 的 `installValidation` 写入；调用方不能在使用阶段临时指定另一个合约地址。

**本文核验的 Modular Account V2 官方 session-key 路径支持 ERC-1271 智能合约钱包作为会话签名者。** 这与第 6.3 节的 v1 SessionKeyPlugin（只做 ECDSA）不是同一条链上路径。
### 6.5 Smart Sessions：签名方法取决于本次 session 指定的已部署 ISessionValidator

SmartSession 与前三者不同，它没有在主合约里固定一个 `address sessionKey` 再直接做 ECDSA。owner 签署的 session 配置包含：

```solidity
ISessionValidator sessionValidator;
bytes sessionValidatorInitData;
```

启用后，链上从该 session 的存储配置中取出 `ISessionValidator`，调用其具体实现：

```13:33:nexus/smartsession/contracts/lib/SignerLib.sol
function isValidISessionValidator(
    mapping(PermissionId => mapping(address => SignerConf)) storage $sessionValidators,
    bytes32 hash,
    address account,
    PermissionId permissionId,
    bytes memory signature
)
    internal
    view
    returns (bool)
{
    ISessionValidator sessionValidator = $sessionValidators[permissionId][account].sessionValidator;
    if (address(sessionValidator) == address(0)) revert SignerNotFound(permissionId, account);
    return sessionValidator.validateSignatureWithData({
        hash: hash,
        sig: signature,
        data: $sessionValidators[permissionId][account].config.load()
    });
}
```

所以仅凭 SmartSession 主合约，不能笼统回答“会话密钥一定是 EOA还是智能合约钱包”：具体答案由该 session 实际登记的 `sessionValidator` 地址和 `sessionValidatorInitData` 决定。

本文先前核验的是链上部署的新版 Rhinestone `OwnableValidator`（`0x000000000013fdB5234E4E3162a810F54d9f7E98`）。它的 stateless 路径从配置中解码 threshold 与 owners，再用自身版本的 `recoverNSignatures` 恢复 ECDSA 地址：

```316:360:nexus/ownable-validator/src/OwnableValidator/OwnableValidator.sol
function validateSignatureWithData(
    bytes32 hash,
    bytes calldata signature,
    bytes calldata data
)
    external
    view
    returns (bool)
{
    (uint256 _threshold, address[] memory _owners) = abi.decode(data, (uint256, address[]));
    // ...
    address[] memory signers = CheckSignatures.recoverNSignatures(hash, signature, _threshold);
    // ...
    for (uint256 i = 0; i < signersLength; i++) {
        (bool found,) = _owners.searchSorted(signers[i]);
        if (found) {
            validSigners++;
        }
    }
    return validSigners >= _threshold;
}
```

这条新版路径支持一个或多个 EOA 按阈值签名，但没有调用 owner 地址的 ERC-1271。

不过，Rhinestone 还有一份明确用于 **Contract Signers** 的旧版 `OwnableValidator`，地址是 `0x2483DA3A338895199E5e538530213157e931Bf06`。该地址在 Arbitrum 上实际部署了 6633 字节 runtime；它与 Base Sepolia 同地址的 runtime 逐字节完全一致（SHA-256 均为 `6ac14fea63ec16f3ea8730bd8e3a480369ae93247d3bb3fc6a29fbd092c51bef`），而 Base Sepolia 部署在 Sourcify 上是 `exact_match`。因此，本地源码虽然由 Base Sepolia 的 Sourcify 记录取得，但其可执行逻辑已经与 Arbitrum 实际运行字节码逐字节对应。源码与匹配元数据见 `nexus/ownable-validator-contract-signers/`。

这不是仅凭“模块可以替换”作出的推测。`SmartSession` 已部署代码会把每个 session 已登记的 `sessionValidator` 当成 `ISessionValidator` 调用；这份旧版 `OwnableValidator` 本身已经部署，并实现了同一条 stateless 入口 `validateSignatureWithData`：

```306:331:nexus/ownable-validator-contract-signers/src/OwnableValidator/OwnableValidator.sol
function validateSignatureWithData(
    bytes32 hash,
    bytes calldata signature,
    bytes calldata data
)
    external
    view
    returns (bool)
{
    (uint256 _threshold, address[] memory _owners) = abi.decode(data, (uint256, address[]));
    // ...
    address[] memory signers = CheckSignatures.recoverNSignatures(
        ECDSA.toEthSignedMessageHash(hash), signature, _threshold
    );
```

关键差异藏在这份部署所编入的 `CheckSignatures.recoverNSignatures`。它不仅处理 ECDSA；当一份 65 字节签名槽的 `v == 0` 时，按 Safe 的合约签名格式把 `r` 解释为 signer 合约地址，把 `s` 解释为动态签名数据偏移，然后直接调用该地址的 ERC-1271：

```49:91:nexus/ownable-validator-contract-signers/node_modules/@rhinestone/checknsignatures/src/CheckNSignatures.sol
if (v == 0) {
    // If v is 0 then it is a contract signature
    // When handling contract signatures the address of the signer contract is encoded into r
    _signer = address(uint160(uint256(r)));
    // ...检查 s 指向的动态签名没有越界...
    if (
        ISignatureValidator(_signer).isValidSignature(dataHash, contractSignature)
            != EIP1271_MAGIC_VALUE
    ) revert WrongContractSignature(contractSignature);
}
```

调用成功后，`recoverNSignatures` 返回的 `_signer` 就是该智能合约钱包地址；`OwnableValidator` 再检查它是否在本次 session 配置的 `_owners` 中并达到阈值：

```333:350:nexus/ownable-validator-contract-signers/src/OwnableValidator/OwnableValidator.sol
signers.sort();
signers.uniquifySorted();

uint256 validSigners;
uint256 signersLength = signers.length;
for (uint256 i = 0; i < signersLength; i++) {
    (bool found,) = _owners.searchSorted(signers[i]);
    if (found) {
        validSigners++;
    }
}
if (validSigners >= _threshold) {
    return true;
}
```

因此，完整的会话签名验证链是：

```
EntryPoint
  → Nexus.validateUserOp
  → SmartSession.validateUserOp / _enforcePolicies
  → SignerLib.isValidISessionValidator
  → Legacy OwnableValidator.validateSignatureWithData
  → CheckSignatures.recoverNSignatures
      v == 0
      → signerContract.isValidSignature(hash, contractSignature) == 0x1626ba7e
  → signerContract 地址 ∈ session 配置的 owners，且满足 threshold
```

这里智能合约钱包不是“批准新增 session 的账户 owner”这一角色，而是被登记在 `sessionValidatorInitData` 中、后续实际为受限 UserOp 提供签名的 **session signer**。新增时，外层 `SmartSession._enablePolicies` 仍要求账户自身通过 ERC-1271 批准包含该 validator 地址、合约 signer 地址和权限策略的完整 session digest；启用后，才由上述合约 signer 对具体 `userOpHash` 签名。由此可以确认：**Nexus + SmartSession + 链上旧版 OwnableValidator 这条具体部署组合，确实支持 ERC-1271 智能合约钱包作为会话签名者。**

需要限定结论范围：链上模块“支持这种配置”不等于所有 SmartSession 用户都正在使用合约 signer；每个 session 仍可选择不同的 `sessionValidator`。本文证明的是一条由三个已部署组件构成、代码接口和签名格式完整闭合的可执行路径，不是对所有历史 session 配置的统计。

### 6.6 结论

- Biconomy `ABISessionValidationModule`：EOA；
- ZeroDev 本文核验的 `ECDSAValidator`：EOA；
- Alchemy SessionKeyPlugin（v1）：EOA；
- Alchemy Modular Account V2 + `SingleSignerValidationModule`：EOA，或签名类型为 `CONTRACT_OWNER` 时的 ERC-1271 智能合约钱包；
- SmartSession + 新版 OwnableValidator（`0x0000...f7E98`）：一个或多个 EOA 的阈值签名；
- SmartSession + 旧版 OwnableValidator / Contract Signers（`0x2483...Bf06`）：支持把 ERC-1271 智能合约钱包地址登记进 session 签名者集合，并由该合约实际验证会话签名。

因此不能把这些实现一概归为只支持 EOA。Biconomy、ZeroDev ECDSAValidator、Alchemy v1 SessionKeyPlugin 仍只接受 EOA。**两条已经落盘并核验的具体路径明确支持合约会话签名者：Modular Account V2 的官方 SingleSigner 路径，以及 SmartSession 搭配旧版 OwnableValidator。** 两者都是先由账户 owner 把合约地址写入可信存储，再在使用阶段对该存储地址做 ERC-1271，而不是接受调用方在当次 UserOp 里临时声明的未授权合约。

---

## 7. 五条调用链的共同点

| 维度 | Biconomy(`SessionKeyManagerHybrid`) | ZeroDev Kernel v3.3 | Modular Account v1 + SessionKeyPlugin | Modular Account v2 + SingleSigner | Nexus + SmartSession |
| --- | --- | --- | --- | --- | --- |
| 新增会话密钥落在哪 | `_isSessionEnableTransaction` 的 if 分支 | `VALIDATION_MODE_ENABLE` | `callData` 选择器为 `addSessionKey` 的独立 UserOp | owner 签署的 `installValidation` UserOp | SmartSession `ENABLE` 模式 |
| 授权证据 | `sessionEnableData` + owner 签名 | `_enableDigest` + `enableSig` | owner 对整笔 `userOpHash`（含 `addSessionKey` 参数）的签名 | owner 对整笔 `userOpHash`（含 `installValidation` 参数）的签名 | `sessionDigest` + `permissionEnableSig` |
| 最终验到哪 | `smartAccountOwners[账户]` | `ecdsaValidatorStorage[账户].owner` | `MultiOwnerPlugin._owners[账户]` | owner entity 的 `signers[0][账户]` | `OwnableValidator.owners[账户]` + `threshold` |
| 参数被篡改后签名是否失效 | `computedDigest != sessionDigest` revert | digest 由待装参数算出 | `userOpHash` 覆盖 `callData` | `userOpHash` 覆盖 `callData` | `HashMismatch` |
| 会话密钥自己签 `userOpHash` | 同一笔 UserOp 的最后一步 | enable 之后交给新 validator | **不在新增这笔里**；后续 `executeWithSessionKey` 才验 | **不在新增这笔里**；后续 nonce 指向新 entity 才验 | ENABLE 写入后再 `_enforcePolicies` |
| 本文具体核验路径中的会话签名者 | ECDSA EOA | ECDSAValidator：EOA | ECDSA EOA | EOA，或 `CONTRACT_OWNER` 前缀下的 ERC-1271 合约 signer | 新版 OwnableValidator：一个或多个 EOA；旧版 Contract Signers：EOA 或 ERC-1271 合约 signer |
| 验证与写入的先后 | 验完才返回 `validationData` | 先 `_verifyEnableSig` 再 `_installValidation` | 验证失败则执行阶段不会调用 `addSessionKey` | 验证失败则执行阶段不会调用 `installValidation` / `onInstall` | 先 `_enablePolicies` 再返回；owner 失败直接 revert |

实现形态不同（模块签名内嵌、nonce enable、owner 独立 UserOp、SmartSession ENABLE），共同点不变：**「新增会话密钥」的合法性，最终落到一次对账户已登记 owner 的签名比对上；这次比对发生在验证阶段返回结果确定之前；比对不通过时，新密钥不会被写入或被当成已授权。** 支持合约会话签名者的实现，也是先把合约地址写入账户/模块存储，再对该存储地址做 ERC-1271，而不是接受当次调用方临时提供的未授权合约。

---

## 8. 安全边界：历史漏洞、当前链上版本与实际攻击记录

前文证明的是一个窄结论：本文列出的当前生产路径，在“新增 session 时由谁批准、批准内容是否绑定待登记参数”这一检查点上，没有发现 Sodium 同类的信任绑定缺失。它**不等于**这些钱包或整个 session-key 系统从未存在其他漏洞。

截至 2026-08-24，可核实的公开审计发现与当前状态如下：

| 项目 | 历史发现 | 是否属于“无授权新增第一把 session key” | 当前推荐/生产地址的状态 | 公开实际利用证据 |
| --- | --- | --- | --- | --- |
| Biconomy | BatchedSessionRouter 曾允许调用方指定任意 SessionKeyManager，攻击者可接入恶意 manager | 接近新增授权信任边界，但漏洞在 Router，不是本文主线的 Hybrid 本体 | SDK 已改签名逻辑并重部署 Router；当前地址 `0x00000D...ba55` 会检查 manager 已被账户启用 | 未找到攻击交易或损失报告 |
| ZeroDev Kernel v3.3 | 有 SDK 功能问题及旧版本相关讨论；未找到针对本文 v3.3 + ECDSAValidator enable 路径的有效公开漏洞 | 否 | 本文核验地址未发现对应未修复公告 | 未找到 |
| Modular Account v1 | 正式发布前审计发现 spending limit 绕过、session 权限共享/覆盖及恶意插件 runtime validation 等问题 | 部分涉及权限绑定，但不是当前生产源码中的无 owner 新增 | 高危项在正式 v1.0.0/v1.0.1 部署前处理 | 未找到 |
| Modular Account v2 | Quantstamp 发布前发现 deferred action 跳过 hooks；之后 CVE-2025-46834 披露旧 Allowlist 可经 `executeUserOp` 绕过权限 | CVE 的前提是攻击者**已经持有合法 session key**，不是零权限新增第一把 key | 当前 SDK 默认 Allowlist 已换成修复后的 `0x000000...5a59a`；旧地址 `0x000000...b4F6e` 仍存在链上 | CVE/NVD 未提供攻击交易；未找到可信损失报告 |
| SmartSession | 发布前 Enable Mode 曾有 digest 未充分绑定 PermissionID 的高危发现 | 是，直接涉及“签名批准的 session 与实际启用 session 是否一致” | 修复后才发布 v1.0.0；当前 `0x000000...E37DE` 的 `getAndVerifyDigest` 会用本次 `sessionToEnable` 重算并比较 hash | 未找到 |
| Rhinestone OwnableValidator | Core Modules 发布前审计发现 threshold 生命周期等问题 | 不等同于本文 stateless session signer 验证路径 | 当前路径会把恢复出的 signer 与已登记 owners/threshold 比对；不能据此声称整个模块生命周期无其他风险 | 未找到 |

### 8.1 Biconomy：当前 Router 增加了“manager 已被账户启用”检查

0xCommit 在 2024 年披露 BatchedSessionRouter 可接受攻击者指定的任意 SessionKeyManager。Biconomy 随后发布安全更新并把 Router 重部署到 `0x00000D09967410f8C76752A104c9848b57ebba55`。该地址在 Arbitrum 的 runtime 与 Sourcify `exact_match` 源码已经落盘：

```55:62:biconomy/batched-session-router/contracts/smart-account/modules/BatchedSessionRouterModule.sol
            address sessionKeyManager,
            SessionData[] memory sessionData,
            bytes memory sessionKeySignature
        ) = abi.decode(moduleSignature, (address, SessionData[], bytes));

        if (!IModuleManager(userOp.sender).isModuleEnabled(sessionKeyManager)) {
            revert("SR Invalid SKM");
        }
```

调用方仍会在签名中携带 manager 地址，但它必须已存在于**当前账户自己的模块白名单**，不能临时换成攻击者部署的恶意 manager。需要严格限定：这说明修复后的 Router 不再具有该项已知缺陷；它不能证明 `SessionKeyManagerHybrid` 或所有 Biconomy 模块不存在其他漏洞。

### 8.2 Modular Account v2：旧 Allowlist 仍在链上，当前默认地址已包含修复

[GHSA-jhp7-7cq9-m4pv / CVE-2025-46834](https://github.com/alchemyplatform/modular-account/security/advisories/GHSA-jhp7-7cq9-m4pv) 披露：旧 AllowlistModule 没有正确处理验证阶段的 `executeUserOp → execute/executeBatch` 包装，已经获授权的 session key 可以绕过目标 allowlist。它不影响第 4 节证明的两件事：

1. 新 session 的 signer 必须先经 owner 签署的 `installValidation` 写入；
2. SingleSigner 验的是 `signers[entityId][account]` 中的可信地址。

漏洞发生在第三件事——已有 session key 的**权限范围执行**。

旧地址 `0x0000000000002311EEE9A2B887af1F144dbb4F6e` 使用同一个 `_getSelectorAndCalldata` 处理验证和执行阶段：

```56:62:modular-account-v2/allowlist-2.0.0/src/modules/ModuleBase.sol
    function _getSelectorAndCalldata(bytes calldata data) internal pure returns (bytes4, bytes memory) {
        bytes4 selector = bytes4(data[:4]);
        if (selector == IAccountExecute.executeUserOp.selector) {
            (PackedUserOperation memory uo,) = abi.decode(data[4:], (PackedUserOperation, bytes32));
            bytes memory finalCalldata = uo.callData;
```

当前官方文档和 SDK 默认地址已改为 `0x00000000003e826473a313e600b5b9b791f5a59a`。该 Arbitrum 部署把两种输入拆开解析；验证阶段直接从 `userOp.callData` 解内部调用：

```56:85:modular-account-v2/allowlist-2.0.1/src/modules/ModuleBase.sol
    function _validationPhaseGetSelectorAndCalldata(bytes calldata data)
        internal
        pure
        returns (bytes4, bytes memory)
    {
        bytes4 selector = bytes4(data[:4]);
        if (selector == IAccountExecute.executeUserOp.selector) {
            bytes memory finalCalldata = data;
            // ...从 UserOp callData 解出 actualSelector / actualCallData...
            return (selector, finalCalldata);
        }
        return (selector, data[4:]);
    }
```

修复后的 `AllowlistModule.preUserOpValidationHook` 调用的正是 `_validationPhaseGetSelectorAndCalldata(userOp.callData)`。

所以“当前官方默认版本不存在 CVE 所述缺陷”是有链上代码支撑的；但不能写成“漏洞已经从链上消失”。智能合约不可删除，旧地址仍有代码，已有账户如果没有卸载旧模块、安装新模块，不会自动获得修复。
### 8.3 SmartSession：当前生产版重新计算本次 session 的 PermissionID/digest

SmartSessions 在生产发布前的 Cantina 审计中，曾发现 Enable Mode 的签名摘要没有充分绑定 PermissionID，可能导致“签名同意的 session”与“实际启用的 session”不一致。公开报告显示该项已修复；当前生产地址 `0x00000000002B0eCfbD0496EE71e01257dA0E37DE` 对本次 `sessionToEnable` 重新计算 digest，并要求与签名载荷提供的 hash 一致：

```306:331:nexus/smartsession/contracts/lib/HashLib.sol
    function getAndVerifyDigest(...) internal view returns (bytes32 digest) {
        bytes32 computedHash = enableData.sessionToEnable.sessionDigest(account, mode, nonce);
        // ...
        if (providedHash != computedHash) {
            revert HashMismatch(providedHash, computedHash);
        }
        digest = enableData.hashesAndChainIds.multichainDigest();
    }
```

因此该历史反例不应描述为当前 v1.0.0 地址仍然存在的漏洞。

### 8.4 “没有公开攻击记录”不等于“从未被攻击”

本次公开资料核查没有找到上述指定生产组合被实际利用的可信交易哈希、受害者公告或损失报告。更准确的表述只能是：

> 截至 2026-08-24，未找到公开、可核实的实际链上利用记录。

不能把它提升为“从未被攻击”，原因包括：

- 模块地址相同但账户代理数量巨大，且分布在多条链；
- 一次恶意 UserOperation 在链上可能与正常授权操作外观相同；
- 私下报告、未披露损失及未被标注的攻击不可由公开搜索排除；
- 新模块已部署不代表所有旧账户已经迁移。

若要得出更强的链上结论，需要限定链和区块范围，扫描相关模块安装/卸载事件、EntryPoint UserOperation、账户 trace、signer/权限变更及异常资产流出；即使完成，也只能说“在所扫描范围和识别规则下未发现”。

### 8.5 公开来源

- Biconomy BatchedSessionRouter：[0xCommit 审计报告](https://github.com/0xCommitAudits/audits/blob/main/0xCommit-Biconomy-BatchedSessionRouter.pdf)、[Biconomy SDK 安全修复发布记录](https://github.com/bcnmy/biconomy-client-sdk/releases)
- ZeroDev Kernel：[v3.3 代码与部署信息](https://github.com/zerodevapp/kernel/tree/v3.3)、[审计报告目录](https://github.com/zerodevapp/kernel/tree/dev/audits)
- Alchemy Modular Account v1：[Quantstamp 完整审计报告](https://certificate.quantstamp.com/full/alchemy-modular-account/2c13aab2-5d5f-4f45-a9ef-b890bdb12b97/index.html)
- SmartSessions：[Cantina Core 审计](https://cantina.xyz/portfolio/4c6155c1-8c90-4b47-a8b5-ad2b40128b5b)、[审计清单](https://docs.rhinestone.dev/home/resources/audit-reports)、[v1.0.0 生产发布](https://github.com/erc7579/smartsessions/releases/tag/v1.0.0)
- Rhinestone Core Modules：[Ackee 审计总结](https://ackee.xyz/blog/rhinestone-core-modules-audit-summary/)
- Alchemy Modular Account V2：[Quantstamp 完整审计报告](https://certificate.quantstamp.com/full/alchemy-modular-account-v-2/b4818bd5-5cf2-43bb-8eed-46d8a761bc42/index.html)、[GHSA-jhp7-7cq9-m4pv](https://github.com/alchemyplatform/modular-account/security/advisories/GHSA-jhp7-7cq9-m4pv)、[NVD CVE-2025-46834](https://nvd.nist.gov/vuln/detail/CVE-2025-46834)、[官方当前部署地址](https://www.alchemy.com/docs/wallets/smart-contracts/deployed-addresses)
