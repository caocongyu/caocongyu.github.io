# Sodium 代码（报告附件）

本目录把 Sodium 相关代码收在一处，供 `sodium-erc4337-验证阶段授权绕过全景复盘/` 下的文章就近查阅。

```
sodium/
├── contracts/                 # 钱包开源 Solidity（含接口）
├── @openzeppelin/             # 钱包编译依赖
└── decompiled/                # 链上未开源实现的反编译（不是官方源码）
    ├── SodiumAuth/            # ISodiumAuth.verifyProof 实现
    └── UserOperationValidator/  # IUserOperationValidator.validateUserOp 实现
```

## 开源部分

- `contracts/Sodium.sol`：钱包实现，含 `validateUserOp`、`_validateSignature`、`executeWithSodiumAuthSession`
- `contracts/base/SessionManager.sol`：会话密钥存储与 `isSessionOwner`
- `contracts/base/SecurityManager.sol`：`validateAddSessionProof`、`_auth.verifyProof` 调用
- `contracts/chain/ISodiumAuth.sol`：operator 门限授权接口（只有接口，没有实现）
- `contracts/securityengine/IUserOperationValidator.sol`：外部安全引擎接口（只有接口，没有实现）

## 链上未开源部分

钱包源码里 `_auth.verifyProof` 和 `validator.validateUserOp` 只声明了接口。对应实现合约从未在 Arbiscan / Sourcify 上公开验证源码，因此用链上字节码反编译还原，见 [`decompiled/`](decompiled/README.md)。当初拆这两份实现，是为了确认报告里两处关键判断站不站得住：

- [`decompiled/SodiumAuth/SodiumAuth.decompiled.sol`](decompiled/SodiumAuth/SodiumAuth.decompiled.sol)（`0x8987ECEa...`）：`verifyProof` 是不是真的在做 operator 门限校验；伪造 proof 是返回 `false` 还是直接 `revert`。
- [`decompiled/UserOperationValidator/UserOperationValidator.decompiled.sol`](decompiled/UserOperationValidator/UserOperationValidator.decompiled.sol)（`0xa5fB50a6...`）：这个"链上安全中心"会不会拦住本次攻击，或者拦住已经设过 `_safeSession` 的钱包。

这两份是反编译伪 Solidity，不是官方源码。详细动机与结论见 [`decompiled/README.md`](decompiled/README.md) 的「当初为什么要反编译这两份实现」。
