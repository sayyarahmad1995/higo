# Platform deployment

Local development orchestration for independent Core and Admin applications. Requires Docker Compose v2, Git, Bash and compatible application source checkouts. No private source or secrets are included.

## Fresh installation

Read [fresh installation](docs/FRESH_INSTALL.md) before creating a volume. Copy .env.example to .env, set source paths and populate secrets. Use distinct runtime accounts. The explicit Core migrator provisions roles, schemas and extensions using the configured PostgreSQL administrator, applies immutable migration history and installs explicit permissions. Runtime services receive only their own credentials. No automatic migration on normal startup. Nominatim is not configured.

```sh
docker volume create platform_data
docker compose up -d --wait postgres
docker compose --profile tools run --rm --build migrate
docker compose up -d --build --wait
docker compose run --rm -it admin bootstrap --email admin@example.com --name "Platform Administrator"
```

The volume name above must match DB_VOLUME. Never create an empty replacement volume for an existing deployment. Existing legacy installations use the previous compatible release; this version is for a fresh database. Preserve backups and do not delete existing data to work around a provisioning failure.

Daily operation: docker compose up -d --wait, docker compose ps, docker compose stop. The Core gateway connects through a dedicated Unix socket, retaining loopback-only Core TCP. Admin communicates through the private gateway port. This is not production TLS/mTLS or secrets management.
