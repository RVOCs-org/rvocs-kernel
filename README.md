# rvocs-kernel

RVOCs 的**宿主内核使能层**：把「不同 CPU 架构的内核补丁」「不同 GPU 的驱动补丁」
「模块构建」「整内核构建」收进一个仓库，用同一套契约管理，但**不合并它们的构建与发布风险**。

本仓库不交付用户态软件；ROCm/HIP/torch/vLLM 与镜像构建在
[`rvocs-hcs-amd`](https://github.com/RVOCs-org/rvocs-hcs-amd)，两者通过 `config/stack.lock`
（在 rvocs-hcs-amd 侧）按 commit 锁定组合。

## 目录

```
kb                     唯一入口（list / plan / module / kernel）
lib/                   实现（common.sh、module.sh）
series/<line>/<id>/    一个补丁系列一个目录：patches/ + 工具链 + meta.yaml
docs/                  BUILD-CLASSES / ROADMAP / VERIFY
evidence/<id>/         编译与真机验证记录（不放 .ko）
```

## 快速开始

```bash
./kb list                                        # 已声明的补丁系列
./kb plan --series amdkfd-indirect-link          # 打哪些补丁、编什么、产物在哪
./kb module build --series amdkfd-indirect-link  # 出 amdgpu.ko.zst（module 流水线）
sudo ./kb module install --series amdkfd-indirect-link work/out/amdgpu_p2p.ko.zst
sudo reboot                                      # 本平台严禁 modprobe -r amdgpu
./kb module verify --series amdkfd-indirect-link # 需 >=2 张同 Switch 的 R9700
```

EOL ABI（`apt-cache madison linux-source-7.0.0` 里已无当前 ABI，如 7.0.0-31）需显式指定
源码包版本：`./kb module build --series amdkfd-indirect-link --srcver 7.0.0-31.31`
（见 `docs/VERIFY.md` §3.1）。

in-tree 模块为未压缩 `amdgpu.ko` 的机器无需额外参数：`install` / `restore` 自动匹配布局，
备份名为 `/root/amdgpu_stock_<kver>.ko`（见 `docs/VERIFY.md` §4.1）。

## 两条流水线（决定补丁该重编模块还是整内核）

| delivery | 触发 | 产物 | 生效 | CI 允许 install |
|---|---|---|---|---|
| `module` | 补丁只触及某模块的编译对象（如 `amdgpu.ko`） | `amdgpu.ko[.zst]` / DKMS 源包 | 覆盖 `/lib/modules/<kver>/` + initramfs | **否** |
| `kernel` | 触及 core / mm / pci / arch | `linux-image-*.deb`、`kernel-*.rpm` | 安装内核 + bootloader | **否** |

判定规则见 `docs/BUILD-CLASSES.md`；`meta.yaml` 的 `delivery: auto` 由该规则解析。

## 状态

- `module` 流水线：**可用**。同一 work 目录内复现逐字节一致（md5 `246a3a81…`）；换目录
  产物 md5 差 2 字节（构建路径嵌入），跨目录验收用 vermagic + marker + 体积（见 `docs/VERIFY.md` §4）。
- `kernel` 流水线：**未实现**，等第一个真实核级补丁（`docs/ROADMAP.md`）。
- 运行时 P2P（L3）：**7.0.0-31-generic 已通过** —— 4 × R9700 全互连，`p2p_links_count=3`，
  证据 `evidence/amdkfd-indirect-link/20261208-7.0.0-31-generic.md`；`7.0.0-43-generic` 验证机
  容器栈（torch 2.13 / HIP 7.15）验收同样通过：12 个方向 46.7–50.7 GB/s，
  见 `evidence/amdkfd-indirect-link/20261208-container-p2p.md`；
  仍只有 1 张卡，该项 pending。
- 预编译产物不跨机分发：vermagic 随 ABI 变化必然失效，须按目标内核重建（`docs/VERIFY.md` §3.1）。

- `module` 流水线：**可用**（由 `series/7.0/amdkfd-indirect-link` 的已验证工具链提供，
  2026-12-07 复现产物 md5 `246a3a81f0bdd57fd29b91e44785d45c`，与迁移前逐字节一致）。
- `kernel` 流水线：**未实现**，等第一个真实核级补丁（`docs/ROADMAP.md`）。
- 运行时 P2P 证据：**待补**（验证机当前仅 1 张 R9700，`p2p_links_count` 恒为 0）。

## 许可

MIT（见 `LICENSE`）。唯一例外见 `NOTICE`：`series/**/*.patch` 是 Linux 内核源码的
diff，其中包含 GPL-2.0 代码，作为内核的衍生作品仍受 GPL-2.0 约束；其余全部 MIT。
