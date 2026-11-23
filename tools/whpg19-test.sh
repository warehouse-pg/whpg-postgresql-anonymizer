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
CLUSTER_HOST=${CLUSTER_HOST:-7fc07726bdcf}

PG_CONFIG=${PG_CONFIG:-/usr/local/whpg/bin/pg_config}
GPHOME_DIR=${GPHOME_DIR:-$(dirname "$(dirname "$PG_CONFIG")")}
CDD=${CDD:-/home/gpadmin/whpg-cluster/qddir/demoDataDir-1}
PGPORT=${PGPORT:-6000}
WORKDIR=/work/anon

REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
CMD=${1:-check}

MAKEFLAGS_PG="PGVER=pg19 PG_CONFIG=$PG_CONFIG"

case "$CMD" in build|install|check|psql|shell|stop) ;;
  *) echo "Unknown command: $CMD" >&2; exit 2 ;;
esac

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
  source $GPHOME_DIR/greenplum_path.sh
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
    "export PATH=$GPHOME_DIR/bin:\$PATH; psql -p $PGPORT -U gpadmin -d postgres"
fi
if [ "$CMD" = shell ]; then
  exec docker exec -it -u gpadmin "$CONTAINER" bash -lc \
    "export PATH=$GPHOME_DIR/bin:\$PATH; export PGPORT=$PGPORT; cd $WORKDIR 2>/dev/null || cd /; exec bash"
fi

## 4. sync the repo into a writable dir (/src is read-only)
say "syncing repo into $WORKDIR"
docker exec "$CONTAINER" bash -c "rm -rf $WORKDIR && mkdir -p $WORKDIR"
docker exec "$CONTAINER" bash -c "
  tar -C /src --exclude=./.git --exclude=./graphify-out --exclude=./_build \
      --exclude=./_venv --exclude=./target -cf - . | tar -C $WORKDIR -xf -
  chown -R gpadmin:gpadmin $WORKDIR
"

## 5. Build using the same pinned toolchain as the RPM lane.
# Install OS prerequisites (clang, clang-devel, llvm-devel, curl, openssl-devel)
# in IMAGE first. Toolchain/crate caches survive source synchronization.
say "building anon 3.3.2 (Rust/pgrx)"
docker exec "$CONTAINER" bash -c 'mkdir -p /work/cargo /work/rustup /work/pgrx /work/target; chown -R gpadmin:gpadmin /work'
# pgrx comes from the internal warehouse-pg/whpg-pgrx repository: give cargo a
# GitHub token (GITHUB_TOKEN or GH_TOKEN, read access to that repository) through
# the environment only; nothing is written into the container. The token is in
# an exported variable and only its NAME is on the docker command line
# ("-e NAME" makes docker read the value from its own environment), so it does
# not show up in ps or /proc/<pid>/cmdline on a shared host.
TOKEN=${GITHUB_TOKEN:-${GH_TOKEN:-}}
git_auth=()
if [ -n "$TOKEN" ]; then
  export GIT_CONFIG_KEY_0="url.https://x-access-token:${TOKEN}@github.com/.insteadOf"
  git_auth=(-e GIT_CONFIG_COUNT=1 -e GIT_CONFIG_KEY_0
            -e GIT_CONFIG_VALUE_0=https://github.com/)
fi
docker exec -u gpadmin ${git_auth[@]+"${git_auth[@]}"} \
  -e CARGO_NET_GIT_FETCH_WITH_CLI=true \
  -e RUSTUP_HOME=/work/rustup -e CARGO_HOME=/work/cargo \
  -e PGRX_HOME=/work/pgrx -e CARGO_TARGET_DIR=/work/target \
  -e PG_CONFIG="$PG_CONFIG" -e WORKDIR="$WORKDIR" "$CONTAINER" bash -lc '
    set -euo pipefail
    export PATH=/work/cargo/bin:$PATH
    if ! command -v rustup >/dev/null; then
      curl -fsSL https://sh.rustup.rs -o /work/rustup-init.sh
      sh /work/rustup-init.sh -y --profile minimal --default-toolchain 1.97.1 --no-modify-path
    fi
    cd "$WORKDIR"
    rustup toolchain install 1.97.1 --profile minimal
    if [[ $(cargo pgrx --version 2>/dev/null || true) != "cargo-pgrx 0.19.3" ]]; then
      cargo install --locked cargo-pgrx --version 0.19.3
    fi
    cargo pgrx init --no-run --pg19 "$PG_CONFIG"
    make extension PGVER=pg19 PG_CONFIG="$PG_CONFIG" TARGET_DIR=/work/target/release/anon-pg19/
  '
unset GIT_CONFIG_KEY_0
if [ "$CMD" = build ]; then say "build OK"; exit 0; fi

say "stopping the cluster before replacing the shared library"
docker exec -u gpadmin -e PGPORT="$PGPORT" -e COORDINATOR_DATA_DIRECTORY="$CDD" \
  -e MASTER_DATA_DIRECTORY="$CDD" -e GPHOME_DIR="$GPHOME_DIR" -e POLICIES="'devtests,analytics,impexp'" "$CONTAINER" bash -lc '
    set -euo pipefail
    source "$GPHOME_DIR/greenplum_path.sh"
    gpconfig -c shared_preload_libraries -v anon
    # Masking providers are registered when the preloaded library initializes
    # in the postmaster, so the policies must be cluster-wide settings.
    gpconfig -c anon.masking_policies -v "$POLICIES" --skipvalidation
    gpstop -a -M fast
  '
say "installing extension"
docker exec -u gpadmin "$CONTAINER" bash -lc \
  "set -euo pipefail; cd $WORKDIR; make $MAKEFLAGS_PG install TARGET_DIR=/work/target/release/anon-pg19/"

# All coordinator and segment backends must load the newly installed library.
docker exec -u gpadmin -e PGPORT="$PGPORT" -e COORDINATOR_DATA_DIRECTORY="$CDD" \
  -e MASTER_DATA_DIRECTORY="$CDD" -e GPHOME_DIR="$GPHOME_DIR" "$CONTAINER" bash -lc '
    set -euo pipefail
    source "$GPHOME_DIR/greenplum_path.sh"
    gpstart -a
  '
if [ "$CMD" = install ]; then say "install OK"; exit 0; fi

say "running regressions with optimizer=off and optimizer=on"
# Requires pg_stat_statements installed and local trust authentication.
docker exec -u gpadmin -e PG_CONFIG="$PG_CONFIG" -e PGPORT="$PGPORT" \
  -e REGRESS="${REGRESS:-}" "$CONTAINER" bash -lc \
  "set -euo pipefail; cd $WORKDIR; tools/whpg19-installcheck.sh"
