RVOCs kernel repository (suite: stable, component: main, arch: riscv64)
Generated: 2026-12-10T06:30:44Z

Client setup (once):

  curl -fsSL <BASE_URL>/repo.key | sudo gpg --dearmor -o /usr/share/keyrings/rvocs-kernel.gpg
  echo "deb [signed-by=/usr/share/keyrings/rvocs-kernel.gpg] <BASE_URL> stable main" \
    | sudo tee /etc/apt/sources.list.d/rvocs-kernel.list
  sudo apt update
  sudo apt install rvocs-kfd-p2p-follow      # install once; kernel upgrades follow

<BASE_URL> examples:
  https://<org>.github.io/rvocs-kernel       (gh-pages)
  http://10.10.128.101/rvocs-kernel          (internal nginx mirror)
