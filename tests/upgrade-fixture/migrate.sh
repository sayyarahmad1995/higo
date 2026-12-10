#!/bin/sh
# Synthetic fixture only. The real Core migrator is not copied into this repo.
set -eu
export PGPASSWORD="$DB_PASSWORD"
sql() { psql -X -v ON_ERROR_STOP=1 -h "$DB_HOST" -U "$DB_USER" -d "$DB_NAME" "$@"; }
sql <<'SQL'
CREATE SCHEMA IF NOT EXISTS core;
CREATE SCHEMA IF NOT EXISTS administration;
CREATE SCHEMA IF NOT EXISTS migration;
REVOKE ALL ON SCHEMA core,administration,migration FROM PUBLIC;
DO $fixture$
BEGIN
 IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='upgrade_core') THEN
  CREATE ROLE upgrade_core LOGIN PASSWORD 'fixture-core';
 END IF;
 IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='upgrade_admin') THEN
  CREATE ROLE upgrade_admin LOGIN PASSWORD 'fixture-admin';
 END IF;
END
$fixture$;
CREATE TABLE IF NOT EXISTS core.example(id bigint PRIMARY KEY,value text);
CREATE TABLE IF NOT EXISTS administration.admin_accounts(id bigint PRIMARY KEY,name text);
CREATE TABLE IF NOT EXISTS migration.schema_migrations(version bigint PRIMARY KEY,name text NOT NULL,domain text NOT NULL,checksum text NOT NULL,applied_at timestamptz NOT NULL,execution_ms bigint,applied_by text,release_ref text,historical_version text NOT NULL,historical_checksum text,reconciled_at timestamptz NOT NULL DEFAULT clock_timestamp());
INSERT INTO core.example VALUES (1,'fixture-preserved') ON CONFLICT DO NOTHING;
INSERT INTO administration.admin_accounts VALUES (1,'fixture-admin') ON CONFLICT DO NOTHING;
GRANT USAGE ON SCHEMA core TO upgrade_core;
GRANT USAGE ON SCHEMA administration TO upgrade_admin;
GRANT SELECT ON core.example TO upgrade_core;
GRANT SELECT ON administration.admin_accounts TO upgrade_admin;
SQL
while IFS='|' read -r version name domain checksum legacy marker; do
 sql -v version="$version" -v name="$name" -v domain="$domain" -v checksum="$checksum" -v legacy="$legacy" -v release="${HIGO_RELEASE_REF:-}" <<'SQL'
INSERT INTO migration.schema_migrations(version,name,domain,checksum,applied_at,execution_ms,applied_by,release_ref,historical_version)
VALUES (:'version',:'name',:'domain',:'checksum',clock_timestamp(),1,session_user,NULLIF(:'release',''),:'legacy')
ON CONFLICT (version) DO NOTHING;
SQL
done < /fixture/plan
