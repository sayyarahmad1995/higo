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
