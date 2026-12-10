# rvocs-kernel

RVOCs 的**宿主内核使能层**：把「不同 CPU 架构的内核补丁」「不同 GPU 的驱动补丁」
「模块构建」「整内核构建」收进一个仓库，用同一套契约管理，但**不合并它们的构建与发布风险**。

本仓库不交付用户态软件；ROCm/HIP/torch/vLLM 与镜像构建在
[`rvocs-hcs-amd`](https://github.com/RVOCs-org/rvocs-hcs-amd)，两者通过 `config/stack.lock`
（在 rvocs-hcs-amd 侧）按 commit 锁定组合。

## 目录

```
kb                     唯一入口（list / abis / plan / module / pack / repo / kernel）
config/abis.yaml       支持的 ABI 声明（唯一来源）
lib/                   实现（common.sh、module.sh、os/ 发行版抽象）
series/<line>/<id>/    一个补丁系列一个目录：patches/ + 工具链 + meta.yaml
pack/deb/              .deb 打包层（per-ABI 模块包 + install-once follow 包）
pack/rpm/              rpm 打包层（预留，见其 README）
scripts/mkrepo.sh      签名 APT 仓库生成
docs/                  ABI-MATRIX / BUILD-CLASSES / OS-PORTING / RELEASE / ROADMAP / VERIFY
evidence/<id>/         编译与真机验证记录（不放 .ko）
dist/  apt/            发布产物（git 忽略）：.deb 集合 / APT 仓库
```

## 快速开始

```bash
./kb list                                          # 已声明的补丁系列
./kb abis                                          # 支持的 ABI + 各自是否已构建
./kb plan --series amdkfd-indirect-link            # 打哪些补丁、编什么、产物在哪

# 单机：编 + 装
./kb module build --series amdkfd-indirect-link            # 当前内核
sudo ./kb module install --series amdkfd-indirect-link work/$(uname -r)/out/amdgpu_p2p.ko.zst
sudo reboot                                        # 本平台严禁 modprobe -r amdgpu
./kb module verify --series amdkfd-indirect-link   # 需 >=2 张同 Switch 的 R9700

# 分发：全 ABI 出包 + 签仓库
./kb module build --series amdkfd-indirect-link --abi all
./kb pack --version 0.1.1-1                        # -> dist/*.deb + SHA256SUMS
./kb repo make                                     # -> apt/ （Packages/Release/InRelease/repo.key）
```

EOL ABI（`apt-cache madison linux-source-7.0.0` 里已无当前 ABI，如 7.0.0-31）需显式指定
源码包版本：`./kb module build --series amdkfd-indirect-link --srcver 7.0.0-31.31`
（常态化做法是写进 `config/abis.yaml` 的 `srcver:` 字段，见 `docs/ABI-MATRIX.md`）。

in-tree 模块为未压缩 `amdgpu.ko` 的机器无需额外参数：`install` / `restore` 自动匹配布局，
备份名为 `/root/amdgpu_stock_<kver>.ko`（见 `docs/VERIFY.md` §4.1）。

## 两条流水线（决定补丁该重编模块还是整内核）

| delivery | 触发 | 产物 | 生效 | CI 允许 install |
|---|---|---|---|---|
| `module` | 补丁只触及某模块的编译对象（如 `amdgpu.ko`） | `amdgpu.ko[.zst]` / DKMS 源包 / per-ABI `.deb` | 覆盖 `/lib/modules/<kver>/updates/` 或 `kernel/` + initramfs | **否** |
| `kernel` | 触及 core / mm / pci / arch | `linux-image-*.deb`、`kernel-*.rpm` | 安装内核 + bootloader | **否** |

判定规则见 `docs/BUILD-CLASSES.md`；`meta.yaml` 的 `delivery: auto` 由该规则解析。

## 分发：package-per-ABI + 自建 APT 仓库

内核模块与 ABI 硬绑定（`vermagic` + `CONFIG_MODVERSIONS` 符号 CRC），所以**每个内核 ABI
一个 .deb**，没有跨 ABI 通用的包。当前支持 5 个 ABI（7.0.0-31/34/38/42/43-generic），
矩阵与新增步骤见 `docs/ABI-MATRIX.md`。

用户只手动装一次，之后内核升级自动跟随：

```bash
curl -fsSL <BASE_URL>/repo.key | sudo gpg --dearmor -o /usr/share/keyrings/rvocs-kernel.gpg
echo "deb [signed-by=/usr/share/keyrings/rvocs-kernel.gpg] <BASE_URL> stable main" \
  | sudo tee /etc/apt/sources.list.d/rvocs-kernel.list
sudo apt update && sudo apt install rvocs-kfd-p2p-follow
```

- `rvocs-kfd-p2p-modules-<kver>`：模块装进 `/lib/modules/<kver>/updates/drm/amd/amdgpu/`，
  `depmod` 优先级遮蔽 in-tree 模块，**不改动内核包**；purge 后下次启动即回原生驱动
- `rvocs-kfd-p2p-follow`：安装 `/etc/apt/apt.conf.d/99-rvocs-kernel-follow`（`DPkg::Post-Invoke`），
  每次 dpkg 事务结束后为**所有已装内核**补齐匹配的模块包；仓库未发布该 ABI 时明确告警。
  hook 会把自己分离成游离进程再装包（外层 apt 仍持锁，同进程调 apt 必然 `Could not get lock`）
- 完整发布与回滚流程：`docs/RELEASE.md`
- 分发通道：**apt 源只在 `gh-pages` 分支**（GitHub Pages 原生托管，`scripts/publish.sh`
  一条命令完成 pack → 签名仓库 → 推送）；**GitHub Release 只做版本快照归档**
  （debs + SHA256SUMS + 每 ABI 的 build-info），不作为 apt 源

## 多 OS

补丁与发行版无关，差异（源码获取 / 模块安装位置 / 依赖刷新）抽在 `lib/os/<id>.sh`。
已实现 `lib/os/debian.sh`（Ubuntu/riscv64 已真机验证）、`lib/os/rhel.sh`（框架完整未验证）；
打包层 deb 已实现、rpm 预留。接口与移植步骤见 `docs/OS-PORTING.md`。

## 状态

- `module` 流水线：**可用**。同一 work 目录内复现逐字节一致（md5 `246a3a81…`）；换目录
  产物 md5 差 2 字节（构建路径嵌入），跨目录验收用 vermagic + marker + 体积（见 `docs/VERIFY.md` §4）。
- 多 ABI 构建（`--abi all`）：**可用**，每 ABI 独立 `work/<kver>/`，产物带 `build-info.txt`。
- 分发（`.deb` + APT 仓库 + 自动跟随）：**可用**。5 个 ABI 出包、签名仓库、install-once
  hook（分离进程 + 锁超时，避免 `lock-frontend` 死锁）、purge 回归原生驱动均已实测，
  见 `evidence/amdkfd-indirect-link/20261210-deb-repo-follow.md`。
- `kernel` 流水线：**未实现**，等第一个真实核级补丁（`docs/ROADMAP.md`）。
- 运行时 P2P（L3）：**7.0.0-31-generic 已通过** —— 4 × R9700 全互连，`p2p_links_count=3`，
  证据 `evidence/amdkfd-indirect-link/20261208-7.0.0-31-generic.md`；`7.0.0-43-generic` 验证机
  容器栈（torch 2.13 / HIP 7.15）验收同样通过：12 个方向 46.7–50.7 GB/s，
  见 `evidence/amdkfd-indirect-link/20261208-container-p2p.md`。
- 预编译产物不跨 ABI 复用：vermagic 随 ABI 变化必然失效，每 ABI 单独构建/出包（`docs/VERIFY.md` §3.1）。

## 许可

MIT（见 `LICENSE`）。唯一例外见 `NOTICE`：`series/**/*.patch` 是 Linux 内核源码的
diff，其中包含 GPL-2.0 代码，作为内核的衍生作品仍受 GPL-2.0 约束；其余全部 MIT。
