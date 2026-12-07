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
cd Kernel-P2P && git log -1 --oneline      # 期望 main @ d41e4a9 或更新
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
| `md5sum /lib/modules/$(uname -r)/.../amdgpu.ko.zst` | 等于第 4 步产物 md5（同一路径内比对） |
| `/sys/class/kfd/kfd/topology/nodes/*/properties` 的 `p2p_links_count` | 同 Switch 的 GPU 节点 ≥1（本平台 5 卡期望 3） |
| `dmesg` | 出现 `kfd: indirect link creation failed (-12)` 且建链继续 |
| HIP `tests/p2p_bw_multi.hip` | peer 带宽显著高于宿主内存往返基线 |

**单卡机器到此为止**：`p2p_links_count` 在无 peer 时恒为 0，与补丁无关。本次验证机仅
1 × R9700，故 L3 未执行，仓库内证据标记为 `runtime: pending`。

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
