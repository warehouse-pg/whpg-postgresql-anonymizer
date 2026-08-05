#!/usr/bin/env bash
#
# Build and test the anon extension against WHPG19 (PostgreSQL 19beta1).
#
# The WHPG19 install and its demo cluster live inside a container image, so this
# script starts that container (bind-mounting this repo read-only at /src),
# brings the cluster up, then builds, installs and runs the regression suite
# against it.
#
# Usage:
#   tools/whpg19-test.sh                 # build + install + full installcheck
#   tools/whpg19-test.sh build           # build only
#   tools/whpg19-test.sh install         # build + install
#   tools/whpg19-test.sh check           # build + install + installcheck
#   tools/whpg19-test.sh psql            # interactive psql on the cluster
#   tools/whpg19-test.sh shell           # interactive shell as gpadmin
#   tools/whpg19-test.sh stop            # remove the container
#
#   REGRESS=partial tools/whpg19-test.sh check    # run a single test
#
set -euo pipefail

IMAGE=${IMAGE:-whpg19-anon:latest}
CONTAINER=${CONTAINER:-whpg19-anon}

# gp_segment_configuration stores this hostname, so the container must use it or
# the cluster will not start.
CLUSTER_HOST=7fc07726bdcf

PG_CONFIG=${PG_CONFIG:-/usr/local/whpg/bin/pg_config}
CDD=${CDD:-/home/gpadmin/whpg-cluster/qddir/demoDataDir-1}
PGPORT=${PGPORT:-6000}
WORKDIR=/work/anon

REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
CMD=${1:-check}

MAKEFLAGS_PG="USE_PGXS=1 PG_CONFIG=$PG_CONFIG"

say() { printf '\n\033[1m==> %s\033[0m\n' "$*"; }

if ! docker image inspect "$IMAGE" >/dev/null 2>&1; then
  echo "ERROR: image '$IMAGE' not found." >&2
  echo "It is a snapshot of a container holding the WHPG19 install + demo cluster." >&2
  echo "Recreate it with:  docker commit <whpg19-container> $IMAGE" >&2
  exit 1
fi

if [ "$CMD" = stop ]; then
  docker rm -f "$CONTAINER" >/dev/null 2>&1 || true
  echo "removed container $CONTAINER"
  exit 0
fi

## 1. container
if ! docker ps --format '{{.Names}}' | grep -qx "$CONTAINER"; then
  say "starting container $CONTAINER from $IMAGE"
  docker rm -f "$CONTAINER" >/dev/null 2>&1 || true
  docker run -d --name "$CONTAINER" --hostname "$CLUSTER_HOST" \
    -v "$REPO_ROOT":/src:ro "$IMAGE" sleep infinity >/dev/null
fi

## 2. sshd -- gpstart shells out over ssh even for a single-host cluster
docker exec "$CONTAINER" bash -c 'pgrep -x sshd >/dev/null || /usr/sbin/sshd'

## 3. cluster
say "ensuring WHPG19 cluster is up on port $PGPORT"
docker exec -u gpadmin "$CONTAINER" bash -lc "
  source /usr/local/whpg/greenplum_path.sh
  export COORDINATOR_DATA_DIRECTORY='$CDD' MASTER_DATA_DIRECTORY='$CDD' PGPORT='$PGPORT'

  up() { psql -p '$PGPORT' -U gpadmin -d postgres -Atc 'select 1' >/dev/null 2>&1; }

  if up; then
    echo 'cluster already accepting connections'
  else
    # The image is a snapshot of a *running* cluster, so the first start has to
    # replay WAL. gpstart aborts if it connects while recovery is still going
    # ('the database system is not accepting connections'), so drive the
    # recovery to completion in utility mode first, then stop and gpstart.
    pg_ctl -D '$CDD' -m immediate -w -t 60 stop >/dev/null 2>&1 || true
    echo 'replaying WAL in utility mode...'
    pg_ctl -D '$CDD' -o ' -c gp_role=utility' -w -t 300 start >/dev/null 2>&1 || true
    pg_ctl -D '$CDD' -m fast -w -t 120 stop >/dev/null 2>&1 || true
    gpstart -a >/dev/null 2>&1 || true
    for _ in \$(seq 1 30); do up && break; sleep 2; done
  fi

  if ! up; then
    echo 'ERROR: WHPG19 cluster did not come up on port $PGPORT' >&2
    tail -20 '$CDD'/log/startup.log 2>/dev/null >&2 || true
    exit 1
  fi
  psql -p '$PGPORT' -U gpadmin -d postgres -Atc 'select version()' | cut -c1-80
"

if [ "$CMD" = psql ]; then
  exec docker exec -it -u gpadmin "$CONTAINER" bash -lc \
    "export PATH=/usr/local/whpg/bin:\$PATH; psql -p $PGPORT -U gpadmin -d postgres"
fi
if [ "$CMD" = shell ]; then
  exec docker exec -it -u gpadmin "$CONTAINER" bash -lc \
    "export PATH=/usr/local/whpg/bin:\$PATH; export PGPORT=$PGPORT; cd $WORKDIR 2>/dev/null || cd /; exec bash"
fi

## 4. sync the repo into a writable dir (/src is read-only)
say "syncing repo into $WORKDIR"
docker exec "$CONTAINER" bash -c "rm -rf $WORKDIR && mkdir -p $WORKDIR"
docker exec "$CONTAINER" bash -c "
  tar -C /src --exclude=./.git --exclude=./graphify-out --exclude=./_build \
      --exclude=./_venv -cf - . | tar -C $WORKDIR -xf -
  chown -R gpadmin:gpadmin $WORKDIR
"

## 5. build / install / check
say "make (build)"
docker exec -u gpadmin "$CONTAINER" bash -lc \
  "cd $WORKDIR && make $MAKEFLAGS_PG 2>&1 | grep -Ev '^(cp |# |mkdir)' | tail -5"

if [ "$CMD" = build ]; then say "build OK"; exit 0; fi

say "make install"
docker exec -u gpadmin "$CONTAINER" bash -lc \
  "cd $WORKDIR && make $MAKEFLAGS_PG install 2>&1 | tail -3"

if [ "$CMD" = install ]; then say "install OK"; exit 0; fi

say "make installcheck${REGRESS:+ (REGRESS=$REGRESS)}"
# Only forward REGRESS when it is non-empty: an empty-but-set REGRESS defeats the
# Makefile's `REGRESS?=$(REGRESS_TESTS)` default and pg_regress runs no tests.
docker_env=()
[ -n "${REGRESS:-}" ] && docker_env=(-e "REGRESS=$REGRESS")

set +e
docker exec -u gpadmin ${docker_env[@]+"${docker_env[@]}"} "$CONTAINER" bash -lc "
  cd $WORKDIR
  export PATH=/usr/local/whpg/bin:\$PATH PGPORT=$PGPORT
  make $MAKEFLAGS_PG installcheck 2>&1 | grep -E '^(ok|not ok|# )'
  exit \${PIPESTATUS[0]}
"
rc=$?
set -e

if [ "$rc" -ne 0 ]; then
  say "FAILED -- regression.diffs:"
  docker exec "$CONTAINER" bash -c "cat $WORKDIR/regression.diffs 2>/dev/null | head -60" || true
fi
exit "$rc"
