// Keep KFD topology setup alive when indirect (CPU<->CPU) links are missing.
//
// Why: on non-x86, kfd_crat.c emits no CPU<->CPU IO-Link CRAT entry, so
// kfd_create_indirect_link_prop() always returns -ENOMEM. Indirect links are
// optional metadata; the original `goto out` also skipped the direct PCIe P2P
// link creation that follows. This semantic patch is the version-portable
// counterpart of 7001 (matches shape, not line numbers).
@@
expression dev, n;
@@
  ret = kfd_create_indirect_link_prop(dev, n);
- if (ret < 0)
- 	goto out;
+ if (ret < 0) {
+ 	pr_warn("kfd: indirect link creation failed (%d), continue with direct p2p\n", ret);
+ 	ret = 0;
+ }
