# 2026-12-10 分发层验证：package-per-ABI + 自建 APT 仓库 + install-once 自动跟随

主机：`10.10.128.101`（Ubuntu 26.04 LTS / resolute / riscv64 / 80C，`SecureBoot disabled`）
当前内核：`7.0.0-43-generic`；仓库：`~/bft/rvocs-kernel`（工作树改动，未提交）

范围：验证 `kb module build --abi all` → `kb pack` → `kb repo make` → 客户端 `apt install`
全链路，以及内核 ABI 变化后的自动跟随语义。运行时 P2P 功能验收不在此文档范围（见
`20261208-7.0.0-31-generic.md`、`20261208-container-p2p.md`）。

## 1. 多 ABI 构建（5 个）

`./kb module build --series amdkfd-indirect-link --abi all`，每 ABI 独立 `work/<kver>/`：

| ABI | kver | linux-source | ko.zst 大小 | md5 | vermagic | marker |
|---|---|---|---|---|---|---|
| 31 | 7.0.0-31-generic | 7.0.0-31.31 | 8,821,787 | `3df6ea3e…` | ✅ 相等 | ✅ 1 |
| 34 | 7.0.0-34-generic | 7.0.0-34.34 | 8,821,835 | `9dc37365…` | ✅ | ✅ |
| 38 | 7.0.0-38-generic | 7.0.0-38.38 | 8,972,139 | `a79b88ad…` | ✅ | ✅ |
| 42 | 7.0.0-42-generic | 7.0.0-42.42 | 8,586,513 | `e87adbc0…` | ✅ | ✅ |
| 43 | 7.0.0-43-generic | 7.0.0-43.43 | 8,791,855 | `86665d12…` | ✅ | ✅ |

- 补丁在 31/34/38/42/43 五个 ABI 上均以 `offset 3 lines` 命中，无需 rebase。
- `spatch` 未安装 → 自动走 quilt 回退路径（与既有验证一致）。
- 同 ABI 重建可复现：43 重建前后 md5 均为 `86665d12138300a4a086356f7a4cf16e`。
- 每个 `work/<kver>/out/` 附带 `build-info.txt`（srcver / md5 / vermagic / 时间）。

## 2. 打包与仓库

```
./kb pack --version 0.1.0-2     -> dist/6 个 deb + SHA256SUMS
./kb repo make                  -> apt/dists/stable（InRelease/Release.gpg/repo.key）
```

产物（6）：

```
rvocs-kfd-p2p-modules-7.0.0-{31,34,38,42,43}-generic_0.1.0-2_riscv64.deb
rvocs-kfd-p2p-follow_0.1.0-2_all.deb
```

- 模块包包内路径：`/lib/modules/<kver>/updates/drm/amd/amdgpu/amdgpu.ko.zst`，
  `Depends: linux-image-<kver>`（与 ABI 精确绑定），不含 in-tree 冲突文件。
- 签名密钥：`RVOCs Kernel Repository <kernel@rvocs.org>`，FPR `3BFF5139 9865D0D2 0F53791F 51365D9D EBC41B6F`。
- `apt-get update` 对 `file:///srv/rvocs-repo` 通过 `signed-by` 校验后可见 6 个包
  （`Packages` 索引 6 pkgs，`apt-cache policy` Candidate `0.1.0-2`）。

## 3. install-once 与自动跟随（关键结论）

`sudo apt install rvocs-kfd-p2p-follow` 后：

1. 装包的那次事务**不会**触发 hook —— apt 在启动时读取 `apt.conf.d`，配置当时还不存在。
   下一次 apt 事务才生效（已实测：首次安装后无任何动作，第二次事务开始工作）。
2. **朴素实现（hook 内直接调 apt）实测死锁**：
   `E: Could not get lock /var/lib/dpkg/lock-frontend. It is held by process 158760 (apt-get)`。
   原因：`DPkg::Post-Invoke` 执行时外层 apt 仍持有 frontend 锁。
3. 修正后的实现：hook 立即 `systemd-run --no-block --collect` 分离出游离单元
   `rvocs-kfd-follow-<pid>.service`，由它带 `-o DPkg::Lock::Timeout=600` 等锁释放后安装；
   `RVOCS_FOLLOW_ACTIVE=1` 阻断递归。
   实测：单元 active → 自动安装 38/43 两个模块包 → 全部 `ii`，`dpkg --audit` 干净。
4. 失败可观测：无论成败都写 `/var/log/rvocs-kernel-follow.log`（含 `installing:` / `installed:` / `FAILED:`）。

## 4. 生效与回退

```
modinfo -n -k 7.0.0-43-generic amdgpu
  -> /lib/modules/7.0.0-43-generic/updates/drm/amd/amdgpu/amdgpu.ko.zst   (遮蔽 in-tree)
modinfo -n -k 7.0.0-38-generic amdgpu  同理
vermagic 两份均精确等于各自 kver
```

purge 单个模块包后（模拟回退）：

```
apt purge rvocs-kfd-p2p-modules-7.0.0-38-generic
modinfo -n -k 7.0.0-38-generic amdgpu
  -> /lib/modules/7.0.0-38-generic/kernel/drivers/gpu/drm/amd/amdgpu/amdgpu.ko.zst   (原生驱动回归)
```

再执行 `/usr/share/rvocs-kernel/abi-follow.sh`（分离进程路径）后 45s 内自动补回，
`modinfo -n` 指回 `updates/`。即：**purge 不需重启即恢复 stock，hook 可自愈缺失包**。

## 5. 发布通道（GitHub Pages / Release）实测

101 可达性：`api.github.com` 200、`uploads.github.com` 302、**`github.com` 不通**（`git push` 不可用）、
`gh-proxy.com` 可读（clone/fetch/`ls-remote` 正常）。

- **apt 源 = `gh-pages` 分支**，用 Git Data API 发布（`scripts/pages_api.py pages`：
  blob → tree → commit → ref），不依赖 git 协议。首次发布 13 个文件，commit `0288341287`。
- GitHub Pages 源分支已是 `gh-pages`，站点 `status: built`；
  `https://rvocs-org.github.io/rvocs-kernel/dists/stable/InRelease` → **HTTP 200**。
- 客户端把源从 `file:///srv/rvocs-repo` 切到
  `deb [signed-by=…] https://rvocs-org.github.io/rvocs-kernel stable main` 后：
  `apt-get update` 拉取 InRelease+Packages 通过签名校验，6 包可见，Candidate `0.1.0-2`。
- `pool/.../…-43-generic_0.1.0-2_riscv64.deb` 从 Pages 下载：**8,622,942 B，md5 与本地一致**
  （`2d50d1c13a7f98a7d61b42ff53703d0e`）。
- **Release `v0.1.0-2` 只作版本快照**：13 个资产（6 deb + SHA256SUMS + 5 build-info +
  `MANIFEST-v0.1.0-2.txt`），合计 43.4 MB，`https://github.com/RVOCs-org/rvocs-kernel/releases/tag/v0.1.0-2`。

发布侧的坑（均实测复现）：

1. 资产上传只接受 raw `application/octet-stream`；`api.github.com/.../assets` 404，
   multipart 报 `Bad Size`。
2. 同名资产"删除后重传"会让该作者在数分钟内持续收到 `400 Multipart form data required`；
   突发连续上传也会触发同样的 400（属二级限流）。对策：**一个版本只发布一次** +
   上传间隔 2 s + 退避重试（30/60/90…）+ 已存在资产直接跳过。
3. `auto` 模式判定：只要提供 `GITHUB_TOKEN` 就走 API（git 协议在受限网络下不可用）。

## 6. 未覆盖 / 待办

- 未重启验证：`7.0.0-43-generic` 本次被替换为已打补丁模块，需重启才生效（未重启）。
- 未实测"内核 ABI bump 触发 hook"的完整场景（`linux-image-<new-abi>` 安装）；用
  「purge 模块包 → 触发 hook」等价模拟了"缺失即补"这条路径。
- Secure Boot 未启用（`mokutil --sb-state` → disabled / Setup Mode），签名环节未验证；
  若目标机启用 Secure Boot，需对 `amdgpu.ko` 做 MOK 签名。
- rpm 打包层未实现（`pack/rpm/README.md` 已写明对应关系）。
