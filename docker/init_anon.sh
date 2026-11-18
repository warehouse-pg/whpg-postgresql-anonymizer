#!/bin/sh

set -e

# Perform all actions as $POSTGRES_USER
export PGUSER="$POSTGRES_USER"

# No restart needed: the postgres image applies this on its temporary init server,
# then starts the real one fresh (see docker_temp_server_start in its entrypoint).
echo "Preloading anon for all backends"
psql --dbname="postgres" -c "ALTER SYSTEM SET shared_preload_libraries = 'anon';"

# logical level replication is required for replica masking
echo "Enabling logical replication"
psql --dbname="postgres" -c "ALTER SYSTEM SET wal_level = 'logical';"

echo "Creating extension inside template1 and postgres databases"
SQL="CREATE EXTENSION IF NOT EXISTS anon CASCADE;"
psql --dbname="template1" -c "$SQL"
psql --dbname="postgres" -c "$SQL"
