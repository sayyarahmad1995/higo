# Platform deployment

One development Compose project orchestrates independently maintained Core and Admin applications and a shared PostgreSQL/PostGIS database. Application source and secrets are not included. The operator-facing settings are brand-neutral; compatibility mappings preserve the existing application contracts and database identifiers. Branding customization is out of scope.

## Requirements

Docker Engine with Compose v2, existing compatible Core and Admin source checkouts, and an already provisioned/migrated external database volume. Choose reviewed application revisions privately. This repository does not clone or publish private source or contain private repository credentials.

Copy `.env.example` to `.env` and populate existing configuration. Read [transition instructions](docs/TRANSITION.md) before running anything against an existing deployment.

```sh
cp -n .env.example .env
chmod 600 .env
docker compose config -q
# Only after completing the transition preflight:
docker compose up -d --build --wait
docker compose ps
```

Daily start: `docker compose up -d --wait`. Stop: `docker compose stop`. No migration or bootstrap on startup. Explicit migrations use the tools profile and separate migration role. Never run two PostgreSQL containers on the same volume. Do not delete volumes. This is not a production deployment: development OTPs, HTTP, and non-Secure cookies are intentionally limited to a trusted local environment. Production requires a separate reviewed TLS/mTLS, ingress and secrets design.

## Local gateway lifecycle

The Core listener remains loopback-only; an optional development Unix socket on the dedicated core_socket volume connects the independent gateway. No other service receives that mount. The host Core port belongs to the gateway. Admin reaches the private gateway port on the private network. This requires Core source with Unix socket support and Admin source with graceful shutdown support. Update all three checkouts before rebuilding. The local socket volume is disposable transport state, not database storage. Never mount it in unrelated containers. Only one Core process may own the socket. A gateway started before Core can return 502 until the socket becomes available; it does not depend on Core's container network namespace to start.

For the namespace-to-socket upgrade, stop gateway before recreating Core, rebuild Core and Admin, and recreate gateway and frontend. Keep the database running and do not apply migrations. See docs/TRANSITION.md.
