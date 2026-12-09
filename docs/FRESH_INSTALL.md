# Fresh development installation

This contract is for a fresh isolated PostgreSQL cluster. Use reviewed Core and Admin revisions supporting DB_* runtime configuration and administrator-driven provisioning. Do not point this revision at the legacy database or reuse its role names. Historical SQL and checksums remain intact, including internal historical NOLOGIN grant/owner group names.

1. Copy .env.example to .env and protect the file. Use three distinct usernames and independent strong passwords; quote Compose literals appropriately. Configure local source paths. Generate persistent 32-byte Base64 OTP and optional document/geography keys using trusted randomness. No OSM configuration.
2. Explicitly create an empty named volume matching DB_VOLUME (docker volume create platform_data for the default). Inspect existing volumes first. The external volume contract prevents accidental automatic replacement.
3. docker compose up -d --wait postgres
4. docker compose --profile tools run --rm --build migrate
5. Repeat the migration command to check idempotence. A failed command is a blocker; do not start the runtime or delete the database to conceal failures.
6. docker compose up -d --build --wait
7. docker compose run --rm -it admin bootstrap --email admin@example.com --name "Platform Administrator"
8. Verify health, authenticated Admin login, geography, restricted role grants, private route isolation, Core independence and restart behavior.

The administrator password is passed only to Postgres and the explicit migrator. Core and Admin each receive only their own login credentials. The migrator does not rotate passwords on repeat execution. Existing or conflicting role layouts must fail closed. The fresh provisioning path is development-only. Historical transition/recovery helpers refer to the old deployment and must not be used to populate the new template.

Full role/ownership disaster recovery, production deployment and dependency lockfile hardening remain separate acceptance gates.

## Automated installation

The preferred fresh installation entry point is `bash scripts/deploy.sh`. Configure CORE_REPO_URL, CORE_REPO_REF, ADMIN_REPO_URL and ADMIN_REPO_REF in .env. Use reviewed branches, tags or exact full commit SHAs. Branches and tags may move; exact SHAs are preferred for reproducibility. Ambiguous names require refs/heads/name or refs/tags/name. The successful installation records both resolved commits in .deployed-revisions. Source code is fetched automatically using host Git credentials, into ignored .sources/core and .sources/admin directories. No manual application clones or pulls are required. Do not embed tokens in Git URLs. The script rejects an existing project or database volume and never purges data; a failed partial install requires explicit inspection. It builds all images before creating the volume, applies migrations explicitly, and waits for all services. Initial super-admin creation remains interactive to avoid storing application administrator passwords in deployment configuration. Daily restarts do not fetch or migrate. This is a development installer, not an unattended upgrade mechanism.

The installer and preflight read only whitelisted configuration settings using Bash and Compose; neither requires a Python image or host Python. The logical backup script already uses PostgreSQL tools inside the database image. The historical Python recovery helper is not part of fresh deployment. Host Nginx is optional and separate from the two application-specific Nginx services.
