# 上游化

功能改动（7001）是真实缺陷，与硬件无关：

- 非 x86 上 `kfd_crat.c` 不生成 CPU↔CPU 的 IO-Link 条目；
- `kfd_create_indirect_link_prop()` 因此必然返回 `-ENOMEM`；
- `kfd_topology_add_device()` 原本 `goto out`，连后面的**直接 P2P 建链**一起跳过。

截至 2026-12，`torvalds/linux` master 仍是 `if (ret < 0) goto out;`，即未修复。

提交目标：`amd-gfx@lists.freedesktop.org`（抄送 Felix Kuehling）。
建议措辞要点：
1. 标题：`drm/amdkfd: don't abort topology setup when indirect links are unavailable`
2. `Fixes:` 指向引入该 `goto out` 的提交；
3. 明确"indirect link 是可选元数据，直接 P2P 不依赖它"；
4. 复现条件：non-x86 + CONFIG_HSA_AMD_P2P=y + 同 Switch 多 GPU；
5. 与 7002（P2PCHK）分开提交，诊断不放主补丁。

合入后：`patches/lines/` 中对应内核线整目录删除，本仓库仅保留老内核 backport。
