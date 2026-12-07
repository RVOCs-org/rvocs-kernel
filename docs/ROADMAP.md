# ROADMAP

| 步 | 内容 | 状态 |
|---|---|---|
| 1 | 建仓 + subtree 导入 `rvocs-kfd-p2p` 历史到 `series/7.0/amdkfd-indirect-link/` | 完成（历史保留，16 文件） |
| 2 | `kb list/plan/module` 挂接已验证工具链，复现旧产物 | 完成（md5 `246a3a81…` 逐字节一致） |
| 3 | 通用化：`catalog/` + `targets/`（arch×platform×gpu）+ `kb matrix --changed`；把 `series/*/scripts` 提升为 `lib/module/` + `dkms/` | 未开始 |
| 4 | `kernel` 流水线：`kb fetch/apply/build/package`（常内核补丁出现时实现） | 未开始 |
| 5 | 上游化：`7001` 提交 amd-gfx；合入后 `upstream.status: merged` 并退役该系列 | 未开始 |

## 已知缺口

- `--rebase` 仍未实现（`build.sh` 只打印提示）；跨内核线靠手工 rebase。
- coccinelle 未安装，语义补丁（`functional.cocci`）路径在验证机上从未被执行。
- 旧仓库的 `.github/workflows/compile-matrix.yml` 随 subtree 落到 series 目录内，
  GitHub 不识别；第 3 步迁到根 `.github/` 并改成 `kb matrix` 驱动。
