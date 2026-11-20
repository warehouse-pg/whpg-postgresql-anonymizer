#!/usr/bin/env bash
# Test the installed extension on a disposable WHPG 19 cluster (no Rust needed).
set -euo pipefail
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
PG_CONFIG=${PG_CONFIG:-pg_config}
pg_bindir=$("$PG_CONFIG" --bindir)
export PATH="$pg_bindir:$PATH"
PG_REGRESS=${PG_REGRESS:-$("$PG_CONFIG" --pkglibdir)/pgxs/src/test/regress/pg_regress}
case "$("$PG_CONFIG" --version)" in
  *' 19'*) ;;
  *) echo 'This runner requires WHPG 19 pg_config.' >&2; exit 1 ;;
esac
# Prerequisites that live in the cluster, not in the database: pg_regress
# recreates contrib_regression, so per-database settings are not enough.
# anon must be preloaded with the test masking policies registered
# (providers are registered when the library loads in the postmaster), and the
# upstream tests expect a role named postgres, which WHPG demo clusters
# (bootstrap superuser gpadmin) do not have.
psql_admin() { PGOPTIONS= psql -X -q -At -d postgres "$@"; }
policies=$(psql_admin -c 'SHOW anon.masking_policies' 2>/dev/null || true)
case ",$policies," in
  *,devtests,*) ;;
  *) echo "anon is not preloaded with the test policies (anon.masking_policies='$policies')." >&2
     echo "Run on the cluster, then restart it:" >&2
     echo "  gpconfig -c shared_preload_libraries -v anon" >&2
     echo '  gpconfig -c anon.masking_policies -v "'"'"'devtests,analytics,impexp'"'"'" --skipvalidation' >&2
     echo "  gpstop -ar" >&2
     exit 1 ;;
esac
psql_admin >/dev/null <<'SQL'
SELECT 'CREATE ROLE postgres SUPERUSER'
WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'postgres')\gexec
SQL

cd "$root/tests/pg_regress"
mkdir -p tmp
# setup must precede all upstream tests. Run serially because tests reuse roles.
tests=(init-whpg setup)
if [[ -n ${REGRESS:-} ]]; then
  read -r -a selected <<< "$REGRESS"
  tests+=("${selected[@]}")
else
  for file in sql/*.sql; do
    name=${file##*/}; name=${name%.sql}
    case "$name" in
      init-whpg|setup) continue ;;
      # file_fdw crashes WHPG 19 core; preserve the WHPGN-1013 exclusion.
      masking_foreign_tables|fdw) continue ;;
      # seeded_*() load anon.<fake table> with a local heap scan, which sees no
      # rows on the coordinator (distributed table): "locale not found".
      seeded) continue ;;
      # Logical replication: subscriptions cannot connect to a WHPG cluster
      # ("System was started in single node mode").
      test_replica_masking) continue ;;
      # A SQL function subscripting/unnesting an ANYARRAY argument fails in the
      # WHPG 19 server (anon.random_in; reproducible with a plain SQL function).
      random_functions) continue ;;
      # Their employee fixture has PRIMARY KEY (id) plus UNIQUE phone/iban, with
      # a foreign key on phone. An MPP table cannot have unique keys that do not
      # all contain the distribution key, and DISTRIBUTED REPLICATED cannot take
      # a volatile masking UPDATE. Static masking is covered by whpg_mpp,
      # nosuperuser, anonymize_schema_parallel, privacy_by_default and others.
      test_static_masking|parallel_static_masking) continue ;;
    esac
    tests+=("$name")
  done
fi
status=0
# OPTIMIZERS lets a build without ORCA run the planner it has (OPTIMIZERS=off).
for optimizer in ${OPTIMIZERS:-off on}; do
  output="$PWD/output-$optimizer"
  mkdir -p "$output"
  # pg_regress recreates contrib_regression. Use a dedicated test cluster.
  PGOPTIONS="${PGOPTIONS:-} -c optimizer=$optimizer" \
    "$PG_REGRESS" --bindir="$("$PG_CONFIG" --bindir)" \
      --inputdir="$PWD" --outputdir="$output" --dbname=contrib_regression \
      --init-file="$PWD/init_file" --max-concurrent-tests=1 "${tests[@]}" || status=1
  if [[ -s "$output/regression.diffs" ]]; then cat "$output/regression.diffs"; fi
done
exit "$status"
