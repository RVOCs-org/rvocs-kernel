# delivery 判定规则（module vs kernel）

一条补丁系列是否需要整内核重编，只由它触及的路径决定，不由人拍脑袋：

1. 取 `meta.yaml.paths`（或 `git apply --numstat` 的全部路径）。
2. 若每个路径都落在**同一模块**的 Makefile 对象集内（例：`drivers/gpu/drm/amd/amdgpu/Makefile`
   的 `amdgpu-y` 展开，含 `amdkfd/`），→ `delivery: module`。
3. 否则（触及 `arch/`、`mm/`、`kernel/`、`drivers/pci/`、`include/linux/` 等共享头）→ `delivery: kernel`。
4. `include/` 下的私有模块头（如 `amdgpu/*.h`）仍算该模块；共享头一律算 kernel。

`delivery: auto` 由 `kb` 按上述规则解析；显式写 `module|kernel` 时 `kb` 只校验并警告不一致，
不覆盖作者判断（便于临时例外），但 CI 会把不一致记为 warning。
