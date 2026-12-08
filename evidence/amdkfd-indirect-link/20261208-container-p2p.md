# 2026-12-08 · 容器内 P2P 验收 · 4 × R9700 · 7.0.0-31-generic

- 主机：`10.192.128.128`（同机本地地址 `192.168.0.126`），Ubuntu 26.04 / riscv64，4 × R9700
- 内核模块：本仓构建（vermagic `7.0.0-31-generic`，srcversion `8D75C072…`，见
  `20261208-7.0.0-31-generic.md`
- 镜像：`swr.cn-east-3.myhuaweicloud.com/cloud-mdgx/rvocs-vllm-therock10.0-r9700-riscv64:ci-12-07-00-00`
  - digest：`sha256:d113b47596e404f518363154e60da24b33c774b25f40182f56cc22bea9ffe6f5`
  - 容器内：torch `2.13.0a0+gitcf30153`、HIP `7.15.26333`（AMD clang 23.0.0git）
- 运行参数：`--device=/dev/kfd --device=/dev/dri --ipc=host --security-opt seccomp=unconfined`
  （镜像 entrypoint 是 `vllm`，需 `--entrypoint python3` 覆盖）
- 拓扑/门禁：
  - 容器内可见 4 个 render node，`torch.cuda.device_count()=4`
  - `torch.cuda.can_device_access_peer` 4×4 全 `Y`
  - 宿主 `p2p_links_count=3` × 4 个 GPU 节点
- 带宽（64 MiB，10 次，两设备均 synchronize，1-way）：

| | →dev0 | →dev1 | →dev2 | →dev3 |
|---|---|---|---|---|
| dev0→ | — | 50.6 | 49.9 | 46.7 |
| dev1→ | 49.6 | — | 50.5 | 49.9 |
| dev2→ | 48.9 | 50.6 | — | 50.7 |
| dev3→ | 50.6 | 49.8 | 49.8 | — |

  - 12 个方向 46.7–50.7 GB/s，数据校验 `copy_ok=True`
  - 宿主机内存中转基线（D2H+H2D 同尺寸）：**1.1 GB/s** → P2P 约为其 **45×**
- `tests/p2p_bw_multi.hip`：本镜像内**无法编译**（缺宿主 C++ 头：`cmath`/`cstdlib`；
  `/opt/rocm/lib/llvm/include/c++/v1` 只有 device 侧 `__config_site`），故用镜像自带的
  torch/HIP 运行时完成同等验收；如需跑该 hip 测试，需在镜像内补 `libstdc++-dev` 或改用
  带宿主头文件的镜像。
- 结论：**P2P 在本容器栈下可用**，跨 4 卡全互连，带宽与宿主裸机历史值（52.69 GB/s）同量级。
