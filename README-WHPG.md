# PostgreSQL Anonymizer 3.3.2 for WarehousePG 19

This branch ports upstream tag `3.3.2` (commit
`83b387455811ee3643179894f9af35fcc1be536a`) onto the WHPG-19 history.
It replaces the 1.3.2 C/PGXS implementation with Rust edition 2024 and pgrx
0.19.3, taken from the [warehouse-pg/whpg-pgrx](https://github.com/warehouse-pg/whpg-pgrx)
fork (pgrx plus a small patch for the WHPG module ABI, background-worker,
interrupt API, and network-byte-order data-header differences). WHPG 6/7 remain on the 1.3.2 C branches; this branch requires WHPG 19.

## Build and install

Use the **WHPG** `pg_config`, not one from a stock PostgreSQL installation.
Bindgen must see the same WHPG headers as the target server. Install development
headers and, on el9, `gcc`, `gcc-c++`, `make`, `clang`, `clang-devel`,
`llvm-devel`, `openssl-devel`, and `curl` (or `curl-minimal`).

```bash
source /usr/local/greenplum-db/greenplum_path.sh
rustup toolchain install 1.97.1 --profile minimal
cargo install --locked cargo-pgrx --version 0.19.3
cargo pgrx init --no-run --pg19 "$GPHOME/bin/pg_config"
make extension PGVER=pg19 PG_CONFIG="$GPHOME/bin/pg_config"
make install PGVER=pg19 PG_CONFIG="$GPHOME/bin/pg_config"
# For a staged package instead of a live install:
# make install PGVER=pg19 PG_CONFIG="$GPHOME/bin/pg_config" DESTDIR=/tmp/anon-stage
```

pgrx comes from the **internal** `warehouse-pg/whpg-pgrx` repository through
`[patch.crates-io]` in `Cargo.toml` (all six pgrx workspace crates, pinned to one
revision or tag; `pgrx-tests` and `cargo-pgrx` stay on crates.io). Cargo needs
read access to it: use `CARGO_NET_GIT_FETCH_WITH_CLI=true` and git credentials,
for example `git config --global url."https://x-access-token:$TOKEN@github.com/".insteadOf https://github.com/`.
`tools/whpg19-test.sh` takes `GITHUB_TOKEN` or `GH_TOKEN` for this and passes it
to the build through the environment only. The packaging workflow vendors the
dependencies on the runner, so the build container needs no token.

The repository pins Rust 1.97.1 in `rust-toolchain.toml`. Cargo dependencies
remain locked; the imported lockfile's own `anon` version is corrected from
3.3.1 to 3.3.2. The Makefile forwards `--locked` through pgrx's `--cargo` option.
`cargo-pgrx` must match the 0.19.3 pgrx crates, despite older upstream install
instructions mentioning 0.14.3.

Install the package on **every coordinator and segment host**, then restart
all backends. Preserve any other required preload libraries:

```bash
gpconfig -c shared_preload_libraries -v 'anon'
gpstop -rai
```

In each target database, as an administrator:

```sql
CREATE EXTENSION anon;
SELECT anon.init();
ALTER DATABASE my_database SET anon.transparent_dynamic_masking = true;
```

Reconnect after changing database settings. Mark masked roles with
`SECURITY LABEL FOR anon ON ROLE analyst IS 'MASKED'`, grant their normal
SELECT privileges, and attach column masks, for example:

```sql
SECURITY LABEL FOR anon ON COLUMN public.employees.name
  IS 'MASKED WITH VALUE $$CONFIDENTIAL$$';
```

Static masking uses `anon.anonymize_table()` or `anon.anonymize_database()`.
Run these as a dedicated **non-superuser table owner**: 3.3.2 enables the
`anon.nosuperuser` security barrier by default.

## Migrating from 1.3.2

Read [upstream's upgrade notes](docs/UPGRADE.md) and rehearse against a restored
copy before changing a cluster. There is **no `ALTER EXTENSION anon UPDATE`
path** and no generated 1.3.2--3.3.2 migration script.

1. Back up data, roles, grants, security labels, custom masks, salt/configuration,
   and objects depending on `anon`. Record label definitions from `pg_seclabel`
   and `pg_shseclabel`, and the existing masking views and role search paths.
2. While the **old library is still installed**, stop 1.3.2 legacy dynamic
   masking with `SELECT anon.stop_dynamic_masking();`. Inspect and restore the
   intended grants/search paths; the old stop function does not restore grants.
3. Drop the old extension in each database. Resolve dependencies explicitly;
   do not use `CASCADE` without reviewing everything it would remove.
4. During a maintenance window, replace the binaries/data files on every host,
   restart the cluster, and recreate/initialize `anon`. Recreate dependent
   functions/views and restore/revalidate masking labels and role privileges.
5. Enable transparent dynamic masking and reconnect masked users. Verify both
   planners before reopening access. Rotate the pseudonymization salt and
   assess how this changes stable pseudonyms and downstream joins.

Legacy **dynamic** masking (`start_dynamic_masking`, mask schema/search-path
redirection) is removed. Static masking remains supported. Replace queries
against `anon.pg_masking_rules` with the appropriate `anon.user_rules`,
`anon.sys_rules`, or `anon.all_rules` view and adapt their columns. The old
`pg_dump_anon.sh` executable is not installed; use ordinary `pg_dump` with a
masked non-superuser and transparent dynamic masking enabled.

3.3 security changes reject subqueries in masking expressions, disable function
inlining during transparent masking, and restrict SQL-standard-body functions
for masked users. Review custom masks, trusted schemas, and application queries.
Do not globally disable `anon.nosuperuser` to make old scripts pass.

## Local regression checks

Use a disposable multi-segment WHPG 19 cluster: the runner drops/recreates
`contrib_regression`, creates roles, and some upstream tests create other
databases. Install `pg_stat_statements` from the matching WHPG source, preload
`anon`, register the test masking policies **cluster-wide**, and allow local
test-role connections via `local all all trust` in the test cluster's
`pg_hba.conf` before restarting it:

```bash
gpconfig -c shared_preload_libraries -v anon
gpconfig -c anon.masking_policies -v "'devtests,analytics,impexp'" --skipvalidation
gpstop -ar
```

Masking providers are registered when the preloaded library initializes in the
postmaster, so a per-database `ALTER DATABASE ... SET anon.masking_policies`
is too late (`security label provider "impexp" is not loaded`). The runner
checks this, and creates the `postgres` superuser role the upstream tests expect
(WHPG demo clusters bootstrap as `gpadmin`). A build without ORCA can only run
`OPTIMIZERS=off tools/whpg19-installcheck.sh`; the acceptance run needs both.

```bash
export PG_CONFIG="$GPHOME/bin/pg_config" PGPORT=6000
# Full suite, serially, once with each planner:
tools/whpg19-installcheck.sh
# Focused MPP and privilege-escalation checks, also with both planners:
REGRESS='whpg_datums whpg_mpp elevation_via_mask nosuperuser transparent_dynamic_masking' \
  tools/whpg19-installcheck.sh
```

Results and diffs are retained separately under
`tests/pg_regress/output-off/` and `output-on/`. `init-whpg` configures database
preload, masking policies, and message levels before upstream tests run.
`whpg_mpp` checks initialization/version, rows on multiple segments, transparent
masking, unchanged original data, and static masking by a non-superuser owner.
The elevation test uses `session_user`, independent of the bootstrap role name.

`tools/whpg19-test.sh check` builds, installs, restarts, and tests inside the local
`whpg19-anon:latest` snapshot image. The image must contain the OS prerequisites
above and a matching WHPG demo cluster; `IMAGE`, `CONTAINER`, `CLUSTER_HOST`,
`CDD`, `PGPORT`, and `PG_CONFIG` can be overridden. It is a local convenience,
not the packaging CI image definition.

### WHPG changes to the upstream tests and SQL

Both planners (`optimizer=off`, `on`) run the same 69 tests. Differences from
upstream 3.3.2, all for MPP or WHPG server reasons:

* **`init_file`** hides the `(file.rs:NN)` suffix WHPG appends to `ERROR` lines,
  the `(segN slice ...)` text of segment errors and the autovacuum warning.
  `init-whpg` sets the database defaults the upstream Makefile passes to
  `cargo pgrx regress`.
* **Recorded WHPG behaviour** (expected files carry the WHPG error, and the
  rest of each test keeps running):
  `foreign_keys`, `restricted`, `search_path`, `ternary`: a masking function
  that reads a table (`anon.fake_*`, `anon.pseudo_*`, custom functions) cannot
  run on a segment ("function cannot execute on a QE slice because it accesses
  relation"). `ternary` repeats its checks with `anon.dummy_first_name()`.
  `elevation_via_custom_operator`, `elevation_via_type`: the attack function
  issues DML, which WHPG refuses on a segment before anon is reached. Each case
  reports the error as a warning, and a coordinator-side check at the end
  calls the attack function as the attacker, so a successful elevation would
  still be noticed.
* **Adapted tests**: `copy` (replicated table, so `COPY TO` row order is
  stable), `pg_dump` (serial sequences are pre-allocated in blocks),
  `generalization_extremes` (`optimizer=off`: ORCA folds untaken `CASE`
  branches and fails on `infinity`), `privacy_by_default` (distribution key
  that allows its `UNIQUE`), `nosuperuser` and `whpg_mpp` (roles are created
  outside the test transaction: with the Postgres planner a segment cannot see
  a role created earlier in the same open transaction).
* **Excluded by `tools/whpg19-installcheck.sh`** (files stay in place):
  `masking_foreign_tables`, `fdw` (`file_fdw` crashes WHPG 19 core);
  `seeded` (`anon.seeded_*` scan `anon.<fake table>` locally, which has no rows
  on the coordinator); `test_replica_masking` (logical replication cannot
  connect: "System was started in single node mode"); `random_functions`
  (a SQL function that subscripts or unnests an `ANYARRAY` argument fails in
  the WHPG 19 server, so `anon.random_in()` fails; reproducible without anon);
  `test_static_masking`, `parallel_static_masking` (their `employee` fixture
  needs `PRIMARY KEY (id)` plus `UNIQUE` columns referenced by a foreign key,
  which an MPP table cannot have; static masking itself is covered by
  `whpg_mpp`, `nosuperuser`, `anonymize_schema_parallel`, `privacy_by_default`).

Source changes for WHPG (besides the pgrx patch in the fork): `anon.init()` is a
plpgsql function (the SQL version returned NULL and loaded nothing on a
cluster); `gp_toolkit` is excluded from the catalog views and from the
masked-table discovery; `anon.k_anonymity()` compares OIDs instead of casting
every relation name to `regclass`; the walker skips raw statements nested in
`PREPARE`/`COPY`/`EXPLAIN`/`DECLARE` (WHPG's `query_tree_walker` descends into
them); `anon.dispatch()` orders ties deterministically (the leader calls it once
per worker and the groups must agree); the `group_id` column is quoted.

Known limitations on WHPG 19: masking with table-reading functions
(`anon.fake_*`, `anon.pseudo_*`, `anon.seeded_*`) is not supported on
distributed tables, use the `anon.dummy_*` generators;
logical-replica masking, `random_in()` and file foreign tables are not
supported (see above). Do not assume other upstream features work on WHPG
without regression results.

## Packaging CI

CI lives in `EnterpriseDB/whpg-extensions-packaging`; the unused upstream
`.gitlab-ci.yml` is removed here. The WHPG 19 RPM builds with Rust 1.97.1 and
cargo-pgrx 0.19.3, fetching the toolchain/crates during `%build` (like CJK).
`%install` only copies staged files. Smoke tests run the installed RPM through
WHPG `pg_regress`, without installing Rust in the smoke container.

Before release, dispatch `Release/anonymizer` from the packaging PR branch with
this extension's pushed `feature/whpg19-anonymizer-3.3.2` branch (or `WHPG-19`
after merge), `whpg-version: 19.latest`, `distro: el`, `distro-version: 9`,
`architecture: amd64`, `maturity: snapshot`. First use `cloudsmith-upload: false`;
after build and both planner runs pass, repeat with `cloudsmith-upload: true`
and verify the dev package can be downloaded and installed on a fresh cluster.
A future `whpg19-3.3.2` tag passes the input gate. Run a 7.latest/whpg-1.3.2 job
too to confirm the retained C packaging lane.
