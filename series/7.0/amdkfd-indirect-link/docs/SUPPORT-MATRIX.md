# 支持矩阵

状态定义
- **verified**：在真实 R9700 硬件上完成 `scripts/verify.sh`（kfd p2p_links>0 + HIP CanAccessPeer + 带宽）。
- **compile-tested**：CI 中完成"源码获取 + 补丁命中 + 模块链接 + vermagic 自检"，未上硬件。
- **experimental**：仅语义补丁命中，未做上述任一验证。

| 内核 | 发行版 | 状态 | 备注 |
|---|---|---|---|
| 7.0.0-43-generic | Ubuntu 26.04 riscv64 | verified | 5×R9700 + PEX890xx，12/12 直连，52.69 GB/s |
| 7.0.0-44-generic | Ubuntu 26.04 riscv64 | compile-tested | ports 仓当前源码线 |
| 6.8 系列 | Ubuntu 24.04 amd64 | compile-tested | CI 矩阵 |
| 6.6/6.12 系列 | Debian 13 / Rocky 9/10 | compile-tested | CI 矩阵 |
| 其它 | — | experimental | 语义补丁可试，需自测 |

注意：**不存在跨内核的预编译 .ko**（vermagic + modversions）。本仓库只发源码与补丁。
