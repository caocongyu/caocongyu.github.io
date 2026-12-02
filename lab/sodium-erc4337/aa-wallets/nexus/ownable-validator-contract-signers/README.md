# Rhinestone Legacy OwnableValidator（Contract Signers）

- Arbitrum 地址：`0x2483DA3A338895199E5e538530213157e931Bf06`
- Base Sepolia 地址：`0x2483DA3A338895199E5e538530213157e931Bf06`
- 合约名：`OwnableValidator`
- 版本：`1.0.0`

## 源码怎样与 Arbitrum 链上代码对应

Arbitrum 上该地址有 6633 字节 runtime，但 Sourcify 没有为 chainId 42161 保存验证源码。Base Sepolia（chainId 84532）的同地址部署在 Sourcify 为 `exact_match`（matchId `42296697`）。

分别通过 RPC 对两个网络执行 `eth_getCode` 后，两份 runtime 逐字节完全相同：

```text
Arbitrum:     6633 bytes, SHA-256 6ac14fea63ec16f3ea8730bd8e3a480369ae93247d3bb3fc6a29fbd092c51bef
Base Sepolia: 6633 bytes, SHA-256 6ac14fea63ec16f3ea8730bd8e3a480369ae93247d3bb3fc6a29fbd092c51bef
```

因此，本目录下载的是 Base Sepolia 的 Sourcify `exact_match` 源码，但它也逐字节对应 Arbitrum 地址当前运行的代码。完整机器可读记录见 [`SOURCIFY_META.json`](SOURCIFY_META.json)。

## 为什么能作为合约会话签名者

`OwnableValidator.validateSignatureWithData` 可作为 SmartSession 的 stateless `ISessionValidator`。它调用编译进该部署的 `CheckSignatures.recoverNSignatures`；后者在 `v == 0` 时按 Safe 合约签名格式读取 signer 合约地址，并调用：

```solidity
ISignatureValidator(signer).isValidSignature(hash, contractSignature)
```

只有返回 ERC-1271 magic value `0x1626ba7e`，该 signer 合约地址才会进入后续 owner/threshold 比对。因此这里不是把合约地址当作 EOA 恢复，而是实际执行 ERC-1271 合约签名验证。

为便于复核，只保留了主合约和这条判断直接依赖的源码：

- [`src/OwnableValidator/OwnableValidator.sol`](src/OwnableValidator/OwnableValidator.sol)
- [`node_modules/@rhinestone/checknsignatures/src/CheckNSignatures.sol`](node_modules/@rhinestone/checknsignatures/src/CheckNSignatures.sol)
- [`node_modules/solady/src/utils/SignatureCheckerLib.sol`](node_modules/solady/src/utils/SignatureCheckerLib.sol)
