# ABI 支持矩阵

内核模块与内核 ABI 是**硬绑定**（`vermagic` 全串比对 + `CONFIG_MODVERSIONS` 符号 CRC），
因此每新增一个 ABI 就要多一个交付包，没有“一个包跑多个内核”的可能。

唯一声明源是 [`config/abis.yaml`](../config/abis.yaml)；`kb abis` 按它输出矩阵与构建状态。

## 当前支持（Ubuntu resolute / riscv64 / generic）

| ABI | kver | linux-source | 说明 |
|---|---|---|---|
| 31 | `7.0.0-31-generic` | `7.0.0-31.31` | 起点版本 |
| 34 | `7.0.0-34-generic` | `7.0.0-34.34` | |
| 38 | `7.0.0-38-generic` | `7.0.0-38.38` | 验证机已安装 |
| 42 | `7.0.0-42-generic` | `7.0.0-42.42` | |
| 43 | `7.0.0-43-generic` | `7.0.0-43.43` | 验证机当前运行 |

`7.0.0-43.43.1` 里的 `.1` 是 ABI 内修订，不改变 `uname -r`，**不需要重新出包**。

## 新增一个 ABI

```yaml
# config/abis.yaml
  - abi: 44
    srcver: "7.0.0-44.44"      # 留空 "" 则构建时从 apt madison 解析
```

然后：

```bash
./kb abis                                     # 确认新行
sudo apt-get install -y linux-headers-7.0.0-44-generic
./kb module build --series amdkfd-indirect-link --abi 44
./kb pack --version 0.1.1-1                   # 全量重出（矩阵很小，全量最省心）
./kb repo make
```

若新 ABI 的 `amdgpu` 源码让 patch 打不上（`7001 does not apply`），先 `--rebase`
重建该补丁再构建，见 `docs/VERIFY.md` §3。

## 收缩策略（建议）

不要无脑追全集。只对**实际部署的** ABI 出包：矩阵由 `dpkg -l 'linux-image-*'` 摸底结果驱动，
而不是 apt 源里存在多少就出多少。`resolute` 支持期内每 2–3 周会 bump 一个 ABI，
到 EOL 大约累计 15–25 个；按使用面收缩后通常只有 2–5 个。

## 不使用包分发的场景

- 单机自用：`kb module build` + `kb module install`（覆盖 in-tree + `/root` 备份）即可，不需要 .deb
- 无法到达 APT 源的离线机：拷 `dist/*.deb` 后 `dpkg -i`，按目标 ABI 挑包
