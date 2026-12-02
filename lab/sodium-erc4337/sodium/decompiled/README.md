# `_auth.verifyProof` 与 `validator.validateUserOp` 的真实实现代码

## TL;DR

- `_auth.verifyProof(bytes32,bytes)` 实现合约：`0x8987ECEa30337FD2ebC5A07Da0cc6EFFCc051BE6`（Arbitrum）
- `validator.validateUserOp(UserOperation)` 实现合约：`0xa5fB50a6e59cE0d139bd1BF1B85AC06bE30ae1DB`（Arbitrum，代理是 `0x56e049F8bf238233B1eB93943fbE629B8B99B089`）
- 两者都**没有在 Arbiscan/Blockscout/Sourcify 上公开验证源码**，所以拿不到官方 Solidity 源码。已下载链上真实字节码，用反编译器还原出下面这两段逻辑（不是官方源码，但函数选择器、变量偏移量都逐条核对过，置信度很高）。
- 一句话结论：**`verifyProof` 是一套加权门限多签校验（真的在做安全检查）；`validateUserOp` 只是一个"签名地址是否等于 2 个硬编码黑名单地址"的检查，跟接口文档说的"分析交易是否安全"没有关系，而且连签名有没有验证通过都不检查。**

## 当初为什么要反编译这两份实现

钱包开源源码里只有接口（`ISodiumAuth`、`IUserOperationValidator`），没有实现。报告要判断的不是"接口注释怎么写"，而是**链上实际跑的逻辑会不会拦住攻击者**，所以必须把字节码拆开。

- **`SodiumAuth/SodiumAuth.decompiled.sol`**：对应 `_auth.verifyProof`。报告的核心判断是——新增会话密钥时，验证阶段没有检查 `_authProof`，真正的 operator 门限校验被推迟到执行阶段的 `validateAddSessionProof`。要写清这件事，必须先确认 `verifyProof` 本身在做什么：伪造的 proof 是安静返回 `false`（那漏掉 `require` 就会直接放行），还是会在合约内部 `revert`（那攻击者不能随手编一份假 proof，还得重放历史上真实生效过的合法 proof）。反编译后确认是后者：加权门限多签，假签名会直接失败。

- **`UserOperationValidator/UserOperationValidator.decompiled.sol`**：对应 `validator.validateUserOp`。`Sodium.sol` 的 `_validateSignature` 在 `isSafe == false` 时会再问一次这个"链上安全中心"。需要排除一种误判：会不会还有一道外部风控，足以拦住 7 月 12 日的攻击，或者拦住走过账户找回、已经设过 `_safeSession` 的钱包。反编译后确认两件事——对从未走过账户找回的受害钱包，`_safeSession.owner == address(0)`，`isSafe` 一开始就是 `true`，这个函数**根本不会被调用**；就算被调用，它也不分析交易内容，只把签名者跟两个硬编码地址比对，攻击者换成自己的 ERC-1271 合约一定过。所以它既不是本次攻击的前提，也不是还能指望的补救。

---

## 1. `_auth.verifyProof(bytes32,bytes)` 的实现逻辑

对应 `SecurityManager.sol` 里的：

```solidity
ISodiumAuth _auth = _readSodiumNetworkAuth();
_auth.verifyProof(messageHash, _authProof);
```

`_readSodiumNetworkAuth()` 返回的合约地址是 `0x8987ECEa30337FD2ebC5A07Da0cc6EFFCc051BE6`。反编译还原出的完整逻辑：

```solidity
// storage 布局：
//   owner            @ slot 0
//   currentEpoch     @ slot 1
//   hashForEpoch[epoch]      -> operatorsHash   @ slot 2
//   epochForHash[operatorsHash] -> epoch        @ slot 3

// 0xd289d1cb，只有 owner 能调，用来"发布新一代 operator 名单"
function transferOperatorship(bytes calldata params) external onlyOwner {
    (address[] memory newOperators, uint256[] memory newWeights, uint256 newThreshold, bytes[] memory sigs)
        = abi.decode(params, (address[], uint256[], uint256, bytes[]));
    // 校验 newOperators 严格递增排序（防重复）、权重总和 >= newThreshold 等
    currentEpoch++;
    bytes32 h = keccak256(abi.encode(newOperators));
    hashForEpoch[currentEpoch] = h;
    epochForHash[h] = currentEpoch;
    emit OperatorshipTransferred(newOperators, newWeights, newThreshold);
}

// 0x48203b07 —— 这就是 verifyProof
function verifyProof(bytes32 messageHash, bytes calldata proof) external view returns (bool) {
    (address[] memory operators, uint256[] memory weights, uint256 threshold, bytes[] memory signatures)
        = abi.decode(proof, (address[], uint256[], uint256, bytes[]));

    bytes32 operatorsHash = keccak256(abi.encode(operators));

    require(epochForHash[operatorsHash] != 0, "InvalidOperators");                 // 这批 operator 名单必须是历史上登记过的某一代
    require(currentEpoch - epochForHash[operatorsHash] < 16, "InvalidOperators");   // 且不能太旧（16 个 epoch 的滚动窗口）

    uint256 weightSum;
    uint256 opIdx; // signatures 必须按 operators 数组的顺序递增匹配，防止重复计数同一个人
    for (uint256 i = 0; i < signatures.length; i++) {
        address signer = ecrecover(messageHash, /* v,r,s 从 signatures[i] 解出 */);
        require(operators[opIdx] == signer, "MalformedSigners");
        weightSum += weights[opIdx];
        opIdx++;
        if (weightSum >= threshold) {
            return currentEpoch == epochForHash[operatorsHash]; // 权重够了：返回"这批 operator 是不是最新一代"
        }
    }
    revert LowSignaturesWeight(); // 权重从没达标——直接 revert，不是 return false
}
```

**结论**：`verifyProof` 是"Sodium 网络若干 MPC 节点，对 `messageHash` 做加权门限签名校验"。攻击者伪造的假 proof 里签名者根本不在注册过的 `operators` 名单里，权重永远是 0，会在第一次比对 `require(operators[opIdx] == signer)` 时就直接 `revert`。**所以即使 `validateAddSessionProof()` 漏掉了 `require`，这次调用本身在遇到伪造 proof 时也大概率是"直接 revert 交易失败"，而不是"安静地返回 false 被继续执行"**——这跟之前假设的"返回 false 但没 require 导致继续往下走"不完全一样，是个需要在报告里说清楚的细节：真正能让"没 require"这个 bug 变成可利用漏洞的前提，是攻击者能拿到至少一份**历史上真实生效过的合法 proof**（比如重放一份旧的、还在 16-epoch 窗口内的合法 proof），而不是随手编一个假的。

原始反编译产物：

```162:359:sodium-erc4337-验证阶段授权绕过全景复盘/sodium/decompiled/SodiumAuth/SodiumAuth.decompiled.sol
def verifyProof(bytes32 messageHash, bytes proof) payable:  # selector 0x48203b07，即 ISodiumAuth.verifyProof
  require calldata.size - 4 >=′ 64
  ...
```

---

## 2. `validator.validateUserOp(UserOperation)` 的实现逻辑

对应 `Sodium.sol` 里的：

```solidity
bool isSafe = validator.validateUserOp(userOp) < 2;
```

`validator` 是 `0x56e049F8bf238233B1eB93943fbE629B8B99B089`（代理），当前真正生效的逻辑合约是 `0xa5fB50a6e59cE0d139bd1BF1B85AC06bE30ae1DB`。反编译还原出的完整逻辑：

```solidity
function validateUserOp(UserOperation calldata userOp) external view returns (uint8) {
    bytes32 userOpHash = keccak256(abi.encode(
        userOp.sender, userOp.nonce, keccak256(userOp.initCode), keccak256(userOp.callData),
        userOp.callGasLimit, userOp.verificationGasLimit, userOp.preVerificationGas,
        userOp.maxFeePerGas, userOp.maxPriorityFeePerGas, keccak256(userOp.paymasterAndData)
    ));
    bytes32 ethHash = keccak256(abi.encodePacked("\x19Ethereum Signed Message:\n32", userOpHash));

    // 反过来 staticcall 回 userOp.sender —— 也就是被验证的 Sodium 钱包自己
    (bool valid, address signer, address trustee) =
        ISodium(userOp.sender).checkValidSodiumSignature(ethHash, userOp.signature);

    // 注意：valid 只做了"确实是个 bool(0/1)"的健全性检查，从没真正判断它是不是 true！
    if (signer == 0x828A30Dd05Fe26A7f633B2BceA71DfE10CcFA0a9) return 2; // nosafe
    if (signer == 0x9DBfCcF9e524Bc122c8c56cA8b21787829D40c73) return 2; // nosafe
    return 0; // safe —— 除了这两个地址，其它一律安全
}
```

**逐条说明**：

1. 本地重新计算一遍 `userOpHash`，再拼成 `"\x19Ethereum Signed Message:\n32" + userOpHash` 得到 `ethHash`（跟 `Sodium.sol` 里自己算的是同一套）。
2. 用 `STATICCALL` 反过来调用 `userOp.sender`（钱包自己）的选择器 `0xb6d5a063`——用 openchain.xyz 的 4-byte 签名库反查，精确对应 **`checkValidSodiumSignature(bytes32,bytes)`**，就是 `Sodium.sol` 里 `_validateSignature` 用来做 ECDSA 恢复的那个函数，返回 `(bool valid, address signer, address trustee)`。
3. 从返回值里**只用了 `signer`**（`trustee` 读出来但没用上），而且**从没检查 `valid` 是不是 `true`**——哪怕签名根本无效，只要 `signer` 不是下面两个地址，照样判定"安全"。
4. `signer` 和两个硬编码地址比对：
   - `0x828A30Dd05Fe26A7f633B2BceA71DfE10CcFA0a9`
   - `0x9DBfCcF9e524Bc122c8c56cA8b21787829D40c73`
   （两者链上都是普通 EOA，从未有过交易，公开渠道查不到身份标签，跟本次 7/12 攻击的攻击者地址 `0x7bD736631Afbe1d3795a94F60574f7fA0aE89347` 不是同一个）
   - 命中任意一个 → `return 2`（nosafe）；否则 → `return 0`（safe）。
   - **函数里不存在任何返回 `1`（medium）的路径**——接口注释说的"0/1/2 三档风险"在这份实现里 `1` 是死代码。

**结论（对报告 S-2 的补强）**：这个"外部安全引擎"根本没有分析交易的 `target`/`value`/`callData`（接口注释宣称的"识别 swap/bridge 之类无实际资金损失的安全操作"完全没做），全部逻辑就是"签名者是不是那 2 个黑名单地址"。而且它甚至不检查签名是否验证通过——`isSafe` 对绝大多数情况（除了 2 个几乎不可能撞上的特定地址）恒为 `true`，跟钱包有没有配置过安全会话完全无关。这比原报告里"默认 fail-open"的描述更严重：不是"某种条件下退化成空转"，而是**这个校验本身就是恒定空转的**。

原始反编译产物：

```98:127:sodium-erc4337-验证阶段授权绕过全景复盘/sodium/decompiled/UserOperationValidator/UserOperationValidator.decompiled.sol
def validateUserOp(UserOperation userOp): # selector 0x8393db0b，即 IUserOperationValidator.validateUserOp
  ...
```

---

## 附录 A：怎么在链上找到这两个地址（可复现）

`SecurityManager.sol` 里这两个 getter 读的是**代理自己的存储槽**，源码里只有 key 常量，没有硬编码地址，必须读链上存储才能拿到：

```solidity
bytes32 private constant NETWORK_AUTH_KEY =
    bytes32(0xe5230392f47deb1a37e1df3b9ee1d04b8a457138ebb1a61edeb61872e6c42322);
bytes32 private constant USER_OP_VALIDATOR_KEY =
    bytes32(0x26af6f34783f6c05ad199b86190c89039b6a27ab2bac01a0ef363037be08c64e);
```

用任意一个真实受害钱包代理地址（`0x65DE72bD1897B017C91f41c86de2B15873320804`）对 Arbitrum 公共 RPC 发 `eth_getStorageAt`：

```bash
curl -X POST https://arb1.arbitrum.io/rpc -H "Content-Type: application/json" \
  -d '{"jsonrpc":"2.0","id":1,"method":"eth_getStorageAt",
       "params":["0x65DE72bD1897B017C91f41c86de2B15873320804",
                 "0xe5230392f47deb1a37e1df3b9ee1d04b8a457138ebb1a61edeb61872e6c42322","latest"]}'
# => 0x0000000000000000000000008987ecea30337fd2ebc5a07da0cc6effcc051be6
```

| 槽位 (SecurityManager.sol 内的 key) | 读到的地址 | 说明 |
|---|---|---|
| `NETWORK_AUTH_KEY` | `0x8987ECEa30337FD2ebC5A07Da0cc6EFFCc051BE6` | `ISodiumAuth` 实现合约（非代理，直接是逻辑合约） |
| `USER_OP_VALIDATOR_KEY` | `0x56e049F8bf238233B1eB93943fbE629B8B99B089` | 这个槽位存的是一个标准 OZ `ERC1967Proxy`，不是逻辑合约本身 |

`0x56e049F8...` 是代理，再读它的 EIP-1967 实现槽（`0x360894a1...382bbc`）拿到当前真正生效的逻辑合约：

```bash
curl -X POST https://arb1.arbitrum.io/rpc -H "Content-Type: application/json" \
  -d '{"jsonrpc":"2.0","id":1,"method":"eth_getStorageAt",
       "params":["0x56e049F8bF238233B1eB93943FBE629B8B99b089",
                 "0x360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382bbc","latest"]}'
# => 0x000000000000000000000000a5fb50a6e59ce0d139bd1bf1b85ac06be30ae1db
```

=> `0xa5fB50a6e59cE0d139bd1BF1B85AC06bE30ae1DB`（初始部署时指向的是另一个地址 `0x622E2Af33CBA4e04752384AB1bcAcf2598B6C00D`，说明这个 validator 上线后至少被官方升级过一次）。

## 附录 B：为什么是反编译而不是真源码

三方逐一核实，两份实现合约都**从未公开验证过源码**：

| 地址 | Codeslaw | Sourcify | Arbiscan |
|---|---|---|---|
| `0x8987ecea...051be6`（ISodiumAuth impl） | Unverified Contract | 404 Not Found | 被 Cloudflare 拦截，但另两方已交叉确认未验证 |
| `0xa5fb50a6...ae1db`（Validator impl） | Unverified Contract | 404 Not Found | 同上 |
| `0x56e049f8...99b089`（Validator 代理） | 已验证，标准 OZ `ERC1967Proxy`（solc 0.8.17） | — | — |

`0x56e049f8...99b089` 只是标准的、已在 Arbiscan 公开验证过的 OpenZeppelin `ERC1967Proxy`，本身不含业务逻辑（只是转发调用到上面的实现合约），因此不在本目录另存副本，需要比对可直接查 Arbiscan。

因此改为下载链上真实运行时字节码（`eth_getCode`，权威不可伪造），用 [Palkeoramix](https://github.com/palkeoramix/panoramix) 反编译成伪 Solidity，并用 `cast sig` + openchain.xyz 4-byte 签名库把每个选择器都跟接口定义逐一核对过（`0x48203b07`=`verifyProof(bytes32,bytes)`、`0x8393db0b`=`validateUserOp(UserOperation)`、`0xb6d5a063`=`checkValidSodiumSignature(bytes32,bytes)`，均精确命中）。

## 附录 C：本地文件清单

只保留反编译还原出的可读 Solidity 代码本身；`eth_getCode` 抓取的原始字节码、pyevmasm 反汇编、panoramix 运行日志属于中间产物，不影响阅读，未保留在本目录：

```
sodium-erc4337-验证阶段授权绕过全景复盘/sodium/decompiled/
├── SodiumAuth/
│   └── SodiumAuth.decompiled.sol                 # 含 verifyProof
└── UserOperationValidator/
    └── UserOperationValidator.decompiled.sol     # 含 validateUserOp
```
