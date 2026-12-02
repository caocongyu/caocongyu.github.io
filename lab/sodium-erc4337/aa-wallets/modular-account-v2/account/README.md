# Alchemy Modular Account V2

- Arbitrum 地址：`0x00000000000002377B26b1EdA7b0BC371C60DD4f`
- 合约名：`ModularAccount`
- 版本：`alchemy.modular-account.2.0.0`
- Sourcify：`match`（matchId `15403179`，2026-01-28）
- `eth_getCode`：23273 字节

官方把新增 session key 做成一次 `installValidation`：由账户已有 owner 签署 UserOp，执行阶段把 `SingleSignerValidationModule` 装成独立 validation entity（`entityId >= 1`）。本目录只保留账户验证与安装路径直接用到的源码；匹配元数据见 [`SOURCIFY_META.json`](SOURCIFY_META.json)。
