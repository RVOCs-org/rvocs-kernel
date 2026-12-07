# rvocs-kfd-p2p

在 **非 x86** 主机上为 AMD RDNA4（gfx1201 / R9700）恢复 **PCIe 直连 P2P** 的内核侧使能工具。

> 本仓库只处理**宿主内核**（`amdgpu.ko` / KFD）。镜像与用户态栈在
> [rvocs-hcs-amd](https://github.com/RVOCs-org/rvocs-hcs-amd)，两者独立发布：
> 镜像跟随 ROCm 版本，本仓库跟随**内核 ABI**。

## 问题

非 x86 平台 `kfd_crat.c` 不会生成 CPU↔CPU 的 IO-Link CRAT 条目
（`pr_info("IO link not available for non x86 platforms")`），于是
`kfd_create_indirect_link_prop()` 必然返回 `-ENOMEM`；而
`kfd_topology_add_device()` 原本 `if (ret < 0) goto out;` **把后面整段「创建直接 P2P 链路」也跳过了**。

结果：同一条 PCIe Switch 下的多张 R9700，`p2p_links_count=0`，HIP `CanAccessPeer` 全部为 NO，
跨卡拷贝退化为经主机内存中转。

## 修复

| 文件 | 作用 |
|---|---|
| `patches/7001-*.patch` | 4 行功能修复：间接链路失败降级为警告并继续（**可上游**，见 `docs/UPSTREAM.md`） |
| `patches/functional.cocci` | 同一改动的**语义补丁**，跨内核版本的主力（匹配结构，不匹配行号） |
| `patches/7002-*.patch` | 纯诊断：打印 `p2p_access/is_large_bar/addr` 四个门禁，`--with-debug` 时才打 |

实测（Ubuntu 26.04 / riscv64 / `7.0.0-43-generic`，5×R9700 + PEX890xx）：
同 Switch 12 个方向全部 `CanAccessPeer=YES`，peer 拷贝 **52.69–52.70 GB/s**；
跨 PCI 域仍为 NO（硬件拓扑限制，补丁不改变）。

## 快速开始

```bash
git clone git@github.com:RVOCs-org/rvocs-kfd-p2p.git && cd rvocs-kfd-p2p

# 1) 为当前运行内核重建补丁模块（自动按发行版取内核源码）
bash scripts/build.sh                 # 产物: work/out/amdgpu_p2p.ko.zst
bash scripts/build.sh --with-debug    # 加 P2PCHK 诊断

# 2) 安装（DKMS 优先，回退 in-tree 覆盖 + 备份）
sudo bash scripts/install.sh work/out/amdgpu_p2p.ko.zst
#    DKMS 形态：sudo bash scripts/install.sh --dkms

# 3) 必须重启（本平台严禁 modprobe -r amdgpu：PSP 训练会卡死）
sudo systemctl reboot

# 4) 验证
bash scripts/verify.sh

# 回滚
sudo bash scripts/restore.sh          # 或 --reinstall
```

## 跨内核版本策略

1. **Tier 0（默认）**：`functional.cocci` 语义匹配，兼容 5.15 → 7.x；匹配失败立即中止并打印诊断，绝不"编译成功但没打上"。
2. **Tier 1**：个别内核线结构变化时，`patches/lines/<line>/series` 放 rebase 后的 quilt 补丁（`build.sh --rebase <line>` 生成）。
3. **Tier 2**：上游合入后删除对应目录（见 `docs/UPSTREAM.md`）。

支持矩阵见 `docs/SUPPORT-MATRIX.md`。**不发布跨内核预编译模块**——vermagic 与 modversions CRC 决定其必然失效。

## 运行时要求

- `amdgpu` 必须是**模块**（`modinfo -n amdgpu` 不能是 `(builtin)`）；
- 内核需 `CONFIG_HSA_AMD_P2P=y`、`CONFIG_PCI_P2PDMA=y`；
- `real_vram_size == visible_vram_size`（large BAR / Above-4G）且 BAR 落在 peer 的 `dma_mask` 内；
- 同一 PCIe Switch（或同一 host bridge 白名单）——跨 PCI 域的 P2P 属硬件限制；
- Secure Boot 开启时模块需签名 + MOK 登记，否则 `modprobe` 拒绝加载。

## 关键纪律

1. **严禁 `modprobe -r amdgpu`**：该平台 rmmod 会卡在 PSP 训练，只能物理断电。换模块一律重启。
2. 安装后必须更新 initramfs（`update-initramfs -u -k $KVER` / `dracut -f`），否则早期 KMS 仍用旧副本。
3. 覆盖 in-tree 模块前先备份（`install.sh` 自动做，`restore.sh` 可还原）。
4. 内核升级后 `.ko` 失效属正常：用 DKMS（`AUTOINSTALL=yes`）或重跑 `build.sh`。

## 仓库结构

```
patches/            功能补丁 + 语义补丁 + series（quilt 风格）
patches/lines/      按内核线的 rebase 补丁（按需）
scripts/            build / install / verify / restore
dkms/               dkms.conf.in（AUTOINSTALL，装到 updates/dkms）
tests/              HIP 带宽与 CanAccessPeer 测试源码
docs/               支持矩阵、上游化说明
.github/workflows/  纯编译 CI 矩阵（无 GPU）
```

## 许可证

GPL-2.0（补丁是内核代码的派生；脚本同样按 GPL-2.0 发布以消除许可边界歧义）。
