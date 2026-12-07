# 2026-12-07 安装 + 重启实测（L2 通过，L3 受硬件限制）

- 目标：`amdkfd-indirect-link` @ `rvocs-kernel` main `e3bc670`
- 产物：`work/out/amdgpu_p2p.ko.zst`  8,791,855 B  md5 `05c96ccfc18f64aa0d548e8db02abf88`
- 安装：`./kb module install --series amdkfd-indirect-link work/out/amdgpu_p2p.ko.zst`
  - in-tree 覆盖后 md5 与产物一致
  - 原厂备份 `/root/amdgpu_stock_7.0.0-43-generic.ko.zst` = `e24ead744f3ba0cd4428be93349648fa`（+ .md5 边车）
  - `update-initramfs -u -k 7.0.0-43-generic` 已执行（22:35:51）
- 重启：boot_id `4e444898-e4d2-4c08-a9cc-77fe600b84b9`，SSH 约 80 s 恢复
- 加载：`lsmod amdgpu size=88154112`，`modinfo -F filename` 指向 in-tree 路径（非 DKMS）
- vermagic：`7.0.0-43-generic SMP preempt mod_unload modversions riscv`（匹配）
- taint：12288 = out-of-tree + unsigned（无签名密钥；Secure Boot 未强制，属预期）

## 运行时证据（关键：补丁在真实内核里生效）

```
[27.070893] kfd kfd: Total number of KFD nodes to be created: 1
[27.072154] amdgpu: kfd: indirect link creation failed (-12), continue with direct p2p
[27.072183] amdgpu: Topology: Add GPU node [0x1002:0x7551]
[27.072191] kfd kfd: added device 1002:7551
```

- `indirect link creation failed (-12)` → 原厂代码在此 `goto out`；补丁改为告警并继续
- 随后拓扑建链完成、GPU 节点注册成功、`added device` 正常
- 无 amdgpu error/fail（除 unsigned 签名提示）

## 未完成（L3）

- 本机仅 1 × R9700（`000f:03:00.0`），`p2p_links_count` 恒为 0，无法验证 peer 建链与带宽
- 需要 ≥2 张同 PEX890xx Switch 的 R9700，执行 `kb module verify` + HIP `tests/p2p_bw_multi.hip`
