# pgrx 0.19.3 WHPG compatibility

`pgrx/` is the crates.io pgrx 0.19.3 source (MIT), selected with
`[patch.crates-io]` in the root Cargo.toml. Cargo-pgrx and the other pgrx crates
remain the published 0.19.3 versions. The `pg19` feature enables `pgrx/whpg`.
Registry download metadata was omitted; LICENSE is from upstream tag v0.19.3.

Only these upstream files are patched:

* Cargo.toml: add the `whpg` feature, implying `pg19`.
* src/lib.rs: construct the module ABI using WHPG's `GP_VERSION_NUM` and
  `PgMagicProductGreenplum`, matching `PG_MODULE_ABI_DATA` in WHPG `fmgr.h`.
* src/varlena.rs: WHPG network-byte-order length headers and high-bit
  short/compression flags. pgrx-pg-sys already derives the external TOAST
  header size from the WHPG layout, including its two padding bytes.
* src/bgworkers.rs: initialize WHPG's `bgw_start_rule` to None (no extra start
  restriction) and pass source filename/line to WHPG's `ProcessInterrupts`.

All changes are gated by the `whpg` feature. Bindgen still reads the real WHPG
headers, including catalog OIDs and struct layouts. Do not substitute stock
PostgreSQL bindings or strip the WHPG ABI fields to make the build pass.
The upstream `pgrx::check_for_interrupts!` macro is not adapted by this patch;
this extension does not call it. Future new interrupt call sites must use the
WHPG signature or extend the compatibility patch.

When bumping pgrx, review these patches against the target WHPG headers, rebuild
from a clean Cargo target directory, and repeat both-planner MPP tests.
