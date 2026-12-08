# 验证指南：在真机上验收 rvocs-kernel 的 module 流水线

本文由 2026-12-07 在 `10.10.128.103`（riscv64 / Ubuntu 26.04 / 内核 `7.0.0-43-generic`
/ R9700 gfx1201）上的实际验证过程整理，命令与输出均为实测，可直接照抄。

## 0. 前提与禁令

| 项 | 要求 |
| --- | --- |
| 内核线 | 源码可得（Ubuntu: `apt-get download linux-source-7.0.0=<abi>`），**headers 不够**（amdgpu 是 in-tree 模块，需要完整 Kbuild 树） |
| 权限 | 编译不需要 root；`install/verify/restore` 需要 sudo |
| 磁盘 | `work/` 约 4.1 GB（源码 3.9 GB + 产物） |
| **禁令** | **严禁 `modprobe -r amdgpu`**（本平台 PSP 训练会挂死，只能物理断电）；换模块一律重启 |
| 兜底 | 改动前确认 `/root/amdgpu_stock_<kver>.ko.zst` 存在（`kb module install` 会自动建，并写 `.md5` 边车） |

## 1. 取代码（约定目录）

```bash
cd /home/ubuntu/RVOCs-CICD
git clone git@github.com:RVOCs-org/rvocs-kernel.git Kernel-P2P
cd Kernel-P2P && git rev-parse HEAD && git ls-remote origin main   # 二者应一致（当前 a0c10ad 或更新）
./kb list
```

预期（实测）：

```
SERIES                       DELIVERY  UPSTREAM    PATCHES  PATH
amdkfd-indirect-link         module    pending     1        series/7.0/amdkfd-indirect-link
```

## 2. 声明层检查（L0：不编译，秒级）

```bash
./kb plan --series amdkfd-indirect-link
```

必须确认四件事，任何一项不符就停：

1. `applies_to.kernel` 覆盖当前内核（本次 `>=6.8 <8.0`，当前 `7.0.0-43-generic`）；
2. `patches` 列表与 `patches/series` 一致（`7002` 诊断补丁默认注释掉）；
3. `work` 指向预期目录（默认 `$PWD/work`，跨仓复现时用 `KB_WORK=`）；
4. `artifact` / `backup` 路径可写（`/root` 需 root）。

## 3. 编译（L1）

```bash
./kb module build --series amdkfd-indirect-link
```

首次实测耗时（**无缓存**，含取源码）：

| 阶段 | 实测 |
| --- | --- |
| `apt-get download linux-source-7.0.0=7.0.0-43.43` | 193 MB / 3 min 05 s（1,046 kB/s） |
| 打补丁（cocci 不可用 → quilt 回退） | `Hunk #1 succeeded at 1579 (offset 3 lines)` |
| `make -j80` 编译 + strip + zstd | ≈ 2 min 30 s |
| 合计 | ≈ 7 min 30 s（`22:05:06 → 22:12:35`） |

产物：`work/out/amdgpu_p2p.ko.zst`（8,791,855 B）。

`== cocci unavailable/ineffective, falling back to quilt patch` 是**预期**：验证机未装
coccinelle，语义补丁路径退化为静态 patch。要在 CI 里走 cocci 需 `apt install coccinelle`。

### 3.1 EOL ABI：源码包已从 apt 索引下架时

`build.sh` 用 `apt-cache madison linux-source-$BASE` 按 ABI 过滤（`^<base>-<ABI>\.`），
命中不到时回退 `Candidate`。内核 ABI 一旦 EOL（索引里只剩 48/44/43），回退会拿到
**错误 ABI 的源码**，产出的模块会在 L1 自检被直接拒绝：

```
vermagic 7.0.0-48-generic != 7.0.0-31-generic; rebuild first
```

此时用 `--srcver` 显式钉住源码包版本（2026-12 起支持）：

```bash
KVER=$(uname -r)                  # 例：7.0.0-31-generic
SV=7.0.0-31.31                    # <base>-<ABI>.<revision>
# 1) 该版本已不在索引里，apt-get download 会失败 -> 从 pool 直下
cd work && curl -fsSL -O \
  "http://mirrors.tuna.tsinghua.edu.cn/ubuntu-ports/pool/main/l/linux/linux-source-${SV%%-*}_${SV}_all.deb"
cd ..
# 2) build.sh 会复用 work/ 下这个 deb，不再走 apt
./kb module build --series amdkfd-indirect-link --srcver "$SV"
```

实测（10.192.128.128 / 7.0.0-31-generic）：源码 deb 184 MB，`Hunk #1 succeeded at 1579
(offset 3 lines)`，产物 `8,821,807 B` md5 `9b16549257ce4208d2affbc6fab57a48`，
vermagic `7.0.0-31-generic`、marker 1 次。


## 4. 模块身份核查（L2：这是"编译成功"与"补丁真的进去了"的分界）

```bash
KO=work/out/amdgpu_p2p.ko.zst
modinfo -F vermagic "$KO"          # 必须 == uname -r 的完整 vermagic
zstd -dc "$KO" | strings -a | grep -m1 'continue with direct p2p'
```

实测：

```
vermagic: 7.0.0-43-generic SMP preempt mod_unload modversions riscv
4amdgpu: kfd: indirect link creation failed (%d), continue with direct p2p
```

判据（三条全过才算 L2 通过）：

| 判据 | 含义 |
| --- | --- |
| vermagic 完全匹配 | 模块能加载（否则 `Invalid module format`） |
| 补丁字符串存在且仅 1 处 | `if (ret < 0) goto out;` 真的被改成告警 + 继续 |
| 体积 ~8.8 MB（.zst） | 没有误编成别的 GPU/架构目标 |

> **不要用 md5 作为跨目录的可复现判据。** 实测：同一补丁、同一源码、同一编译器，在
> `rvocs-kfd-p2p/work` 下产物 md5 为 `246a3a81…`（8,791,853 B），在
> `Kernel-P2P/work` 下为 `05c96ccf…`（8,791,855 B）——差 2 字节，来自嵌入的构建路径。
> md5 只能用于**同一目录内**的"改前/改后"对比。

### 4.1 不压缩 in-tree 布局（`amdgpu.ko` 而非 `.ko.zst`）

部分机器的 in-tree 模块是**未压缩**的 `amdgpu.ko`，且可能来自未 strip 的旧构建
（实测 1,128,185,080 B）。`kb module install|restore` 自 2026-12 起自动探测布局：

```bash
D=/lib/modules/$(uname -r)/kernel/drivers/gpu/drm/amd/amdgpu
ls -l $D/amdgpu.ko $D/amdgpu.ko.zst 2>/dev/null    # 二者只会有其一
sudo ./kb module install --series amdkfd-indirect-link work/out/amdgpu_p2p.ko.zst
#  in-tree = .ko      -> 解压产物后按 .ko 落地；备份 /root/amdgpu_stock_<kver>.ko
#  in-tree = .ko.zst  -> 直接落地；备份 /root/amdgpu_stock_<kver>.ko.zst
echo "备份: $(sudo ls -l /root/amdgpu_stock_* | awk '{print $5, $9}')"
```

备份保留原文件的压缩/未压缩属性，`restore.sh` 按同一规则还原，避免把 `.ko.zst`
写进只认 `.ko` 的 `depmod` 索引。未 strip 的旧模块备份同样占 1.13 GB —— 新模块稳定后
可手工删除，但那样就失去 `restore` 回滚能力，只能靠
`apt-get install --reinstall linux-modules-<kver>` 兜底。


## 5. 运行时验证（L3：需要 ≥2 张同 Switch 的 GPU）

先确认硬件前提，**不满足就不要重启**：

```bash
lspci -nn | grep -c 1002:7551        # 期望 >= 2
ls /sys/class/kfd/kfd/topology/nodes # CPU 节点若干 + GPU 节点若干
```

满足后：

```bash
sudo ./kb module install --series amdkfd-indirect-link work/out/amdgpu_p2p.ko.zst
sudo systemctl reboot            # 必须重启
./kb module verify --series amdkfd-indirect-link
```

验收判据：

| 判据 | 期望 |
| --- | --- |
| `md5sum /lib/modules/$(uname -r)/.../amdgpu.ko[.zst]` | 等于第 4 步产物的 md5（同一路径内比对；压缩与否随机器，见 §4.1） |
| `/sys/class/kfd/kfd/topology/nodes/*/properties` 的 `p2p_links_count` | 同 Switch 的 GPU 节点 ≥1（本平台 5 卡期望 3） |
| `dmesg` | 出现 `kfd: indirect link creation failed (-12)` 且建链继续 |
| 容器内 \`torch.cuda.can_device_access_peer\` + 跨卡拷贝带宽（推荐，见 §5.1） | 矩阵全 \`Y\`；带宽远高于宿主中转基线 |

**单卡机器到此为止**：无 peer 时 `p2p_links_count` 恒为 0，与补丁无关。

已通过的 L3 记录：`7.0.0-31-generic` / 4 × R9700（2026-12-08）—— `p2p_links_count=3` × 4 个 GPU 节点、
`dmesg` 4 次 `continue with direct p2p` + 4 次 `added device 1002:7551`、`amdgpu` error 0，
详见 `evidence/amdkfd-indirect-link/20261208-7.0.0-31-generic.md`。`7.0.0-43-generic` 验证机仍为单卡，pending。
1 × R9700，故 L3 未执行，仓库内证据标记为 `runtime: pending`。

### 5.1 容器内验收（推荐做法）

镜像缺宿主 C++ 头（`cmath`/`cstdlib`，且无 `g++`），`tests/p2p_bw_multi.hip` 在容器里
**编不出来**；直接用镜像自带的 torch/HIP 栈验收更贴近实际负载：

```bash
IMG=swr.cn-east-3.myhuaweicloud.com/cloud-mdgx/rvocs-vllm-therock10.0-r9700-riscv64:ci-12-07-00-00
docker run --rm --entrypoint python3 \
  --device=/dev/kfd --device=/dev/dri --ipc=host --security-opt seccomp=unconfined \
  -v $PWD/tests:/w -w /w "$IMG" -c '
import torch
n = torch.cuda.device_count(); print("devices", n)
print([[torch.cuda.can_device_access_peer(i,j) for j in range(n)] for i in range(n)])
'
```

注意两点：镜像 entrypoint 是 `vllm`，必须 `--entrypoint` 覆盖；计时必须同时
`torch.cuda.synchronize(i)` 与 `synchronize(j)`，只同步当前设备会得出 1000+ GB/s 的假值。

实测（10.192.128.128 / 4 × R9700 / 7.0.0-31-generic，镜像 digest `sha256:d113b475…`）：
16/16 全 `Y`，12 个方向 46.7–50.7 GB/s，宿主中转基线 1.1 GB/s（P2P ≈ 45×）。
完整数据见 `evidence/amdkfd-indirect-link/20261208-container-p2p.md`。


## 6. 回滚

```bash
sudo ./kb module restore --series amdkfd-indirect-link              # 用备份 + .md5 边车还原
sudo ./kb module restore --series amdkfd-indirect-link --reinstall  # 备份丢失时从发行版包恢复
sudo systemctl reboot
```

还原后核对 in-tree 模块 md5 回到原厂值（本次 `e24ead744f3ba0cd4428be93349648fa`），
且 `/boot/initrd.img-<kver>` 时间戳已更新。

## 7. 常见坑速查

| 现象 | 原因 / 处理 |
| --- | --- |
| `== cocci unavailable/ineffective` | 未装 coccinelle，自动回退 quilt，正常 |
| `Hunk #1 succeeded at 1579 (offset 3 lines)` | 发行版源码与补丁基线有 3 行偏移，正常；offset > 50 时需人工复核 |
| `E: Version '7.0.0-43.43' ... was not found` | 该版本只在 `linux-source-*` 有，`linux-modules-*` 无；不要用同一版本号去下 modules 包 |
| `apt-get download` 只有 1 MB/s | ports.ubuntu.com 直连速度；可换镜像源，不影响正确性 |
| `md5sum /root/...` 读不到 | `/root` 是 700，非 root 无法 stat；用 `sudo kb ... status` |
| 安装后 in-tree 模块"消失" | DKMS 会归档原模块并改由 `updates/dkms/` 提供；`restore` 会还原 |
| 忘记重建 initramfs | 早期 KMS 仍用旧模块；`kb module install` 已自动执行 `update-initramfs -u -k <kver>` |
| 重启后仍报 `Invalid module format` | vermagic 不匹配：内核已升级（ABI 变了），必须按新内核重编 |
| `ERROR: .../amdgpu.ko.zst not found (unexpected module layout)` | in-tree 是未压缩 `amdgpu.ko`；升级脚本，或显式 `DST=.../amdgpu.ko` |
| 自检报 `vermagic 7.0.0-48-generic != 7.0.0-31-generic` | 该 ABI 已 EOL，`apt-cache madison` 只剩新版本；用 `--srcver` 指定源码包版本 |
| EOL ABI 上 `apt-get download` 报版本不存在 | 版本已移出索引：从 pool 直下 deb 放进 `work/`，再配 `--srcver` |

## 8. 证据模板

每次验收在 `evidence/<series-id>/<YYYYMMDD>-<kver>.md` 落一份，字段固定：

```markdown
- 目标：<series> @ <repo sha>
- 内核：<uname -r> / 源码包：<apt 版本>
- 编译：<耗时>，补丁：<hunk 结果>，cocci：<可用|回退>
- 产物：<路径> <大小> md5 <md5>（注明：仅同目录可比）
- 身份：vermagic <匹配|不符>，marker <数量>
- 运行时：<p2p_links_count> / <dmesg 关键行> / <带宽>（或 pending + 原因）
- 回滚：<未执行|已执行 + 还原后 md5>
```
