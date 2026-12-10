# 发布流程（package-per-ABI + 自建 APT 仓库）

目标：用户只手动装一次，之后每次内核升级自动装上对应 ABI 的补丁模块。

## 1. 发布侧：出包

```bash
cd ~/bft/rvocs-kernel

./kb abis                                             # 看矩阵：哪些 ABI 还没产物
./kb module build --series amdkfd-indirect-link --abi all
#   每个 ABI 独立 work 目录 work/<kver>/，产物 work/<kver>/out/amdgpu_p2p.ko.zst
#   + build-info.txt（srcver / md5 / vermagic / 构建时间）

./kb pack --version 0.1.1-1                           # -> dist/*.deb + dist/SHA256SUMS
./kb repo make                                        # -> apt/（Packages/Release/InRelease/repo.key）
```

产物清单：

| 文件 | 用途 |
|---|---|
| `rvocs-kfd-p2p-modules-7.0.0-31-generic_<ver>_riscv64.deb` | 单 ABI 模块，装到 `/lib/modules/<kver>/updates/drm/amd/amdgpu/` |
| …同上，每个支持 ABI 一个 | |
| `rvocs-kfd-p2p-follow_<ver>_all.deb` | **install-once**：apt hook，自动为已装内核补齐模块包 |
| `dist/SHA256SUMS` | 校验清单 |
| `apt/` | 可直接用静态 HTTP 服务的签名仓库 |

只补一个新 ABI（增量发布）也可，`kb pack --abi 44` 只出该 ABI 的包；
`kb repo make` 每次从 `dist/` 全量重建索引，同名包只保留一个版本。

## 2. 发布侧：上线

**唯一 apt 通道 = `gh-pages` 分支 + GitHub Pages**（目录结构原生匹配 apt，无需改造）：

```bash
./scripts/publish.sh --version 0.1.1-1            # pack -> repo -> 推 gh-pages -> 建 Release
./scripts/publish.sh --version 0.1.1-1 --build    # 顺带重建全部 ABI（默认只打包已有产物）
./scripts/publish.sh --version 0.1.1-1 --dry-run  # 只打印计划，不推送不上传
```

`publish.sh` 做三件事：

1. `kb pack` → `kb repo make`（签名仓库）
2. `apt/` 推到 `gh-pages`（`rsync --exclude .git` + commit + push；分支不存在则建 orphan 分支）
3. 建/更新 GitHub Release `v<version>`，上传 `dist/*.deb`、`SHA256SUMS` 与各 ABI 的
   `build-info-<kver>.txt` —— **Release 只做版本快照/可追溯归档，不作为 apt 源**

然后在 GitHub `Settings → Pages` 选 `gh-pages` 分支根目录，源地址即
`https://<owner>.github.io/<repo>`。

发布通道的网络现实（已在 101 实测）：

| 端点 | 结果 | 用途 |
|---|---|---|
| `api.github.com` | 可达（Token `repo` scope） | 建 Release、Git Data API |
| `uploads.github.com` | 可达 | Release 资产上传（raw `application/octet-stream`） |
| `https://github.com` | **不可达** | 所以 `git push` 走不通 |
| `gh-proxy.com` | 可达（只读） | clone / fetch |

因此当 `git push` 不可用时 `publish.sh` 自动切到 **Git Data API**（`PAGES_PUSH=auto|api|git`）：
blob → tree → commit → ref，等价于一次快照提交，不需要本地 git 远端写权限。

三条硬约束（踩过）：

1. **一个版本只发布一次**。已发布的同名资产不做删除重传：重复 DELETE + 同名上传会让
   GitHub 对该作者返回数分钟的 `400 Multipart form data required`。要改内容就改版本号。
2. 资产上传只认 raw body，`api.github.com/.../assets` 是 404，multipart 会报 `Bad Size`。
3. `SHA256SUMS`（由 `kb pack` 生成）只覆盖 `dist/*.deb`；完整的资产清单是发布时产生的
   `MANIFEST-<tag>.txt`（含 build-info），两者一起上传。

内网镜像（给不能直连 GitHub 的机器）：

```bash
wget -r -np -nH --cut-dirs=1 -P /srv/rvocs-repo https://<owner>.github.io/<repo>/
# 客户端源地址改成 http://10.10.128.101/rvocs-repo
```

或直接本机静态服务：`rsync -a --delete apt/ /srv/repo/rvocs-kernel/`（nginx root 指过去）。

不想在本地跑脚本时，可用 `.github/workflows/publish-repo.yml`（`workflow_dispatch`
手工触发，跑在**自托管 riscv64 runner**上，因为只有这种机器有内核头和签名私钥）。

GPG 私钥只在构建机（默认取 `gpg --list-secret-keys` 第一把；可用 `RVOCS_GPG_KEY=<fpr>` 指定）。
首次需自行生成：`gpg --batch --quick-gen-key "RVOCs <kernel@rvocs.org>" rsa4096 sign never`。
公钥随仓库发布为 `apt/repo.key`。

## 3. 用户侧：装一次

```bash
curl -fsSL <BASE_URL>/repo.key | sudo gpg --dearmor -o /usr/share/keyrings/rvocs-kernel.gpg
echo "deb [signed-by=/usr/share/keyrings/rvocs-kernel.gpg] <BASE_URL> stable main" \
  | sudo tee /etc/apt/sources.list.d/rvocs-kernel.list
sudo apt update
sudo apt install rvocs-kfd-p2p-follow
sudo reboot
```

`rvocs-kfd-p2p-follow` 装完后的**下一次** apt 事务就会自动补齐当前所有已装内核的模块包
（日志 `/var/log/rvocs-kernel-follow.log`）。注意 apt 在启动时读取 `apt.conf.d`，
所以装包的那次事务本身还不会触发 hook。

为什么 hook 要「分离进程」：`DPkg::Post-Invoke` 触发时外层 apt 仍持有
`/var/lib/dpkg/lock-frontend`，在同一进程里调 apt 会直接报
`Could not get lock /var/lib/dpkg/lock-frontend`。因此 hook 立即
`systemd-run --no-block`（无 systemd 时 `setsid nohup`）把自己重新拉一个游离进程，
由它带 `-o DPkg::Lock::Timeout=600` 等锁释放后再安装；并用 `RVOCS_FOLLOW_ACTIVE=1`
中断递归。查看执行痕迹：`journalctl -u 'rvocs-kfd-follow-*'` 或上面的日志文件。

之后：

- 内核升级（`apt upgrade` 拉入新 `linux-image-<abi>`）→ 事务结束 → hook 自动装
  `rvocs-kfd-p2p-modules-<new-abi>`（若仓库已发布；未发布则告警）
- 仓库里还没该 ABI 的包时，hook 会先 `apt-get update` 再试一次，仍无则明确提示

## 4. 离线/无外网机器

```bash
# 联网机
./kb pack --version 0.1.1-1 && scp dist/*.deb target:/tmp/
# 目标机
sudo dpkg -i /tmp/rvocs-kfd-p2p-modules-$(uname -r)_*.deb    # 只装当前内核那份
sudo reboot
```

离线机要跟随升级，则在本机建 file:// 源，或只装 follow 包 + 手动分发对应 ABI 包。

## 5. 回滚 / 卸载

```bash
sudo apt purge rvocs-kfd-p2p-follow                    # 停在自动跟随（模块包保留）
sudo apt purge 'rvocs-kfd-p2p-modules-*'               # 移除所有补丁模块
# 每条 purge 的 postrm 会 depmod + update-initramfs，重启即回到发行版自带 amdgpu
sudo reboot
```

不需要 `/root/amdgpu_stock_*` 备份：本方案不动 in-tree 模块，`updates/` 被遮蔽，
卸载后原生驱动自动回归（备份机制只在 `kb module install` 直装路径上使用）。

## 6. 安装后验收

```bash
modinfo -F vermagic /lib/modules/$(uname -r)/updates/drm/amd/amdgpu/amdgpu.ko.zst
# 应等于 uname -r
ls -l /lib/modules/*/updates/drm/amd/amdgpu/amdgpu.ko.zst      # 每个已装内核各一份
grep -c p2p /var/log/rvocs-kernel-follow.log
```

运行时功能验收仍按 `docs/VERIFY.md`（需 ≥2 张同 Switch 的 R9700）。

## 7. Secure Boot 说明

riscv64 验证机未启用强制签名。若目标机开启 Secure Boot，加载未签名模块会被拒：
需用 MOK 对 `amdgpu.ko` 签名（`scripts/sign-file` + `mokutil --import`），
或在 `kb pack` 产物基础上加签名步骤——目前**未纳入自动流程**，属已知待办。
