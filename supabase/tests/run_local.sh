#!/bin/sh
# Rebuild a throwaway database, apply all migrations, run the scenarios.
set -e
P="psql -h ${PGHOST:-/tmp/pg} -p ${PGPORT:-54329} -U postgres -q"
$P -c "drop database if exists qy" -c "create database qy"
$P -d qy -v ON_ERROR_STOP=1 -f "$(dirname "$0")/00_supabase_stub.sql"
for f in "$(dirname "$0")"/../migrations/*.sql; do $P -d qy -v ON_ERROR_STOP=1 -f "$f"; done
$P -d qy -f "$(dirname "$0")/10_scenarios.sql" 2>&1 | sed 's/^psql:[^ ]* //' | grep -E "PASS|FAIL|ERROR|ALL"
