# Historical transition instructions

These instructions describe the previous URL-based deployment contract. Use the matching older revision, not the current fresh-install template. See FRESH_INSTALL.md for the new installation.

# Existing deployment transition

This initial milestone targets an already provisioned shared database, not a fresh installation. No schema/role/database rename is attempted. Reuse the exact existing volume, database name, login roles and encryption keys. Review the existing application revisions and ensure their migrations have already been applied. Configure source paths to local checkouts. Do not put private code or secrets into this repository.

1. Record old project names and container/image IDs privately. Confirm the original stack is healthy. Make a protected PostgreSQL custom-format backup and verify restoration into a separate disposable database before switching. Record migration ledger and country/admin counts privately.
2. Copy the template and populate it with existing values; use postgres:5432 in each restricted runtime URI, preserving database name and user/password. Preserve OTP, document encryption key, geography tokens and provider settings. Set DB_VOLUME to the exact existing named volume (inspect the old PostgreSQL container's mounts). Verify the volume exists using docker volume inspect. A missing volume must fail, not initialize an empty database.
3. Validate configuration with docker compose config -q. Build application images with docker compose build core admin frontend while old services remain running.
4. Stop old Admin/frontend, Core/gateway, then old database using the old projects' configuration. Confirm no running container mounts the selected volume (docker ps --filter volume=VOLUME_NAME). Never start the new database while the old one is running. Do not remove the old containers or volumes.
5. Run docker compose up -d --wait. Confirm health endpoints, administrator login, migration ledger, existing countries and an authenticated geography read. Check private route isolation (host /internal/v1/geography/countries returns 404). Stop Admin/frontend and verify Core readiness, then restore Admin. Verify stop/start and a Docker/host restart.
6. If the switch fails, stop the new stack completely, verify no running container mounts the volume, then restart the old database, Core and Admin in that order. Do not restore a backup over the existing database merely to roll back a Compose change. If migrations were applied separately, rollback requires a reviewed schema-compatible plan.

No destructive restore command is provided. Backup, verified restore, fresh provisioning, image version pinning and production deployment will be separate tested steps. Use the existing Core migration authority only. Explicit migrations must be reviewed, backed up and run separately; never put a migrator password in a runtime URL.

## Local helper commands

Run from the deployment repository. For the existing three-project development layout, `bash scripts/recover-config.sh` fills an unchanged template (or creates .env from it). This assumes the original container names and default ports; custom layouts require manual configuration. Keep credentials in protected storage. WSL Windows-mounted files may not honor Unix permissions; prefer a Linux-home checkout or secure Windows ACLs.

The recovery wrapper and preflight use a disposable Python container, not a host Python installation. The wrapper passes inspect JSON via stdin, never mounts the Docker socket, and disables container networking. The first invocation may pull python:3.13-alpine. Do not run the wrapper with shell tracing enabled.

Run `bash scripts/preflight.sh` to validate the existing volume and build the applications without stopping old services. Run `bash scripts/backup-existing.sh` while the existing DB is running and application writes are quiesced. It creates a custom-format dump in Linux home and restores into a disposable network-isolated container using the same database image; compares migration ledger rows and records a checksum. This verifies logical restore, not full role/ownership recovery. Never remove the original volume. Do not proceed to cutover until verification succeeds.

## Gateway lifecycle upgrade (existing unified deployment)

After reviewing compatible Core and Admin revisions and pulling them locally, pull this deployment revision. From the unified project: docker compose stop gateway; docker compose up -d --build --wait core admin; docker compose up -d --no-build --force-recreate --wait gateway frontend. Check all five services, host private route 404, authenticated geography reads, Admin stop exit code 0, and host reboot without a Compose recovery command. The database volume and environment remain unchanged. If upgrading fails, retain the database volume and restore all three compatible previous source revisions/configuration, then rebuild affected services. Do not start the old separate database container while the unified one runs.
