# 多 OS 扩展框架（lib/os/）

补丁本身与发行版无关，差异只在三处：**内核源码怎么拿**、**模块装到哪**、
**装完怎么刷新依赖**。这三处被抽到 `lib/os/<id>.sh`，其余代码（`kb`、`lib/module.sh`、
`series/*/patches/`、`pack/`）完全不感知发行版。

## 接口

`lib/os/load.sh` 按 `/etc/os-release` 的 `ID` / `ID_LIKE` 选择实现文件，
每个实现必须提供下列函数（签名固定，见文件头注释）：

| 函数 | 作用 |
|---|---|
| `os_name` | 人类可读名称（写进构建清单与 deb Description） |
| `os_pkg_format` | `deb` / `rpm`，决定 `kb pack` 走哪个打包器 |
| `os_kernel_pkg <kver>` | 拥有该内核镜像的包名（用于 deb 的 `Depends`） |
| `os_ensure_headers <kver>` | 让 `/lib/modules/<kver>/build` 存在（装 headers/devel 包） |
| `os_fetch_ksrc <work> <kver> <srcver>` | 抽出内核源码中的 `drivers/gpu/drm/amd/*`，echo 其路径，并设置 `OS_SRCVER` |
| `os_moddir <kver>` | 分发自带的 `amdgpu.ko[.zst]` 所在目录 |
| `os_updates_dir <kver>` | 替换模块安装目录（`depmod` 优先级高于 in-tree） |
| `os_refresh_module_deps <kver>...` | `depmod` + initramfs（或 dracut）刷新 |

## 已有实现

| 文件 | 状态 |
|---|---|
| `lib/os/debian.sh` | 已用（Ubuntu/riscv64 真机验证：31/34/38/42/43） |
| `lib/os/rhel.sh` | 框架完整、**未验证**（RHEL 无真机） |

## 新增一个发行版

1. 新建 `lib/os/<id>.sh`，实现上表 8 个函数；`ID_LIKE` 已能覆盖的话（如 `linuxmint` →
   `ubuntu` → `debian`）无需新文件
2. `./kb module build --series amdkfd-indirect-link` 跑通编译
3. 打包：deb 系直接可用；rpm 系在 `pack/rpm/` 按 `pack/rpm/README.md` 的对应关系实现，
   `kb pack` 会按 `os_pkg_format` 分派
4. 真机安装验证后更新本表状态

## 打包层的对应关系

| 语义 | deb（已实现） | rpm（预留） |
|---|---|---|
| 每 ABI 一个模块包 | `rvocs-kfd-p2p-modules-<kver>` | `kmod-rvocs-kfd-p2p-<kver>` |
| 装一次自动跟随 | apt `DPkg::Post-Invoke` hook | `kernel-install` / `%posttrans` hook |
| 仓库生成 | `apt-ftparchive` + gpg（`scripts/mkrepo.sh`） | `createrepo_c` + gpg |

两条铁律（任何 OS 都适用）：**包必须与内核包精确绑定**；
**自动跟随的 hook 必须在包事务锁之外运行**（apt 用 `DPkg::Post-Invoke`，
不能在 maintainer script 里调包管理器，否则死锁）。
