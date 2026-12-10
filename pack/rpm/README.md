# pack/rpm — reserved, not implemented

The deb delivery lives in `pack/deb/`. The rpm side reuses everything upstream of
packaging (`lib/os/rhel.sh`, per-ABI `amdgpu.ko.zst` artifacts) and needs only:

| deb artifact | rpm equivalent |
|---|---|
| `rvocs-kfd-p2p-modules-<kver>` (.ko under `updates/`) | `kmod-rvocs-kfd-p2p-<kver>` (module under `/lib/modules/<kver>/extra/`) |
| `rvocs-kfd-p2p-follow` (apt `DPkg::Post-Invoke` hook) | `rvocs-kfd-p2p-follow` (`%posttrans` / `kernel-install` hook) |
| `scripts/mkrepo.sh` (apt-ftparchive) | `createrepo_c` + gpg |

Contract to honour when implementing: one package per kernel ABI, exact-version
`Requires:` on the kernel package, module installed into a path that `depmod`
prefers over the in-tree one, and a hook that runs outside the package
transaction lock.
