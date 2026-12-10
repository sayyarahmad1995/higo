# Platform deployment

Local development orchestration for independent Core and Admin applications. Requires Docker Engine, Docker Compose, Git and Bash (4.3+). The installer fetches compatible source checkouts. Neither host Python nor a Python image is required. No private source or secrets are included.

## Fresh installation

Read [fresh installation](docs/FRESH_INSTALL.md) before creating a volume. Copy .env.example to .env, configure the repository clone URLs and reviewed branches, tags or full commit SHAs, and populate secrets. Git must already have read access (SSH agent or credential helper). The installer fetches both repositories into ignored managed checkouts. Use distinct runtime accounts. The explicit Core migrator provisions roles, schemas and extensions using the configured PostgreSQL administrator, applies immutable migration history and installs explicit permissions. Runtime services receive only their own credentials. No automatic migration on normal startup. Nominatim is not configured.

```sh
bash scripts/deploy.sh
# One-time interactive administrator setup:
docker compose run --rm -it admin bootstrap --email admin@example.com --name "Platform Administrator"
```

The installer creates DB_VOLUME only if it does not exist, and refuses an existing project or volume. It never removes resources. If it fails after creating storage, inspect and recover explicitly; do not blindly rerun or purge. Never create an empty replacement volume for an existing deployment. Existing legacy installations use the previous compatible release; this version is for a fresh database. Preserve backups and do not delete existing data to work around a provisioning failure.

Daily operation: docker compose up -d --wait, docker compose ps, docker compose stop. The Core gateway connects through a dedicated Unix socket, retaining loopback-only Core TCP. Admin communicates through the private gateway port. This is not production TLS/mTLS or secrets management.

Successful installation records the resolved Core and Admin commits in the ignored `.deployed-revisions` file. Branch/tag references are resolved when the installer runs; normal restarts do not fetch code. Use explicit `refs/heads/name` or `refs/tags/name` for ambiguous names.

Both application Nginx instances remain containerized: Core gateway filters public/private routes over a Unix socket, and Admin frontend serves React and proxies its API. An existing host Nginx can optionally terminate HTTPS and forward to the loopback published ports; it is not modified by the installer.

## Backups

See [backup and recovery](docs/BACKUP_RECOVERY.md) for the full protected database backup and isolated restore verifier. Stop application writers before backing up. Never restore over a live database.

## Development upgrades

See [automated development upgrades](docs/UPGRADES.md) for explicit immutable target SHAs, staged builds, verified pre-upgrade backups, forward-only migration and durable failure handling. Rehearse only on the isolated recovered stack before upgrading the primary deployment. Do not use normal Compose rebuild commands while an upgrade is in progress or unresolved.
