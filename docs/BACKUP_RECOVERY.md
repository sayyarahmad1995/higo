# Dedicated development database backup and recovery

The fresh deployment is a dedicated PostgreSQL cluster. The full backup includes cluster-wide roles (including password verifiers), the application database archive including ownership/ACLs/database creation, a security and migration inventory, the database image identity, deployed source revisions, and the deployment configuration containing application keys. Keep the bundle private, encrypted at rest and off the Docker host. Checksums detect accidental corruption, not malicious tampering. Never run SQL from an untrusted bundle.

Stop all writers, including external database clients. From the deployment checkout:

    docker compose stop frontend admin gateway core
    bash scripts/backup.sh
    bash scripts/verify-backup.sh /absolute/path/to/cluster-backup
    docker compose up -d --no-build --wait

A successful archive is not a verified restore. The verifier uses a new container with no network or host port, restores globals and the database archive without dropping ownership or privileges, and compares a logical inventory. The verifier deletes only its own disposable container and anonymous volumes. The original database remains untouched.

Do not overwrite a running database or restore globals into a shared PostgreSQL cluster. This workflow assumes a single application database with a nonreserved name and a compatible image on the same architecture. A missing original image must be retrievable by an immutable reference and match its recorded image ID. Legacy tag-only backups require preserving the original image separately. The isolated restore is a verification procedure, not yet a production cutover or automated recovery-to-service command. External clients must be quiesced manually. The inventory does not prove every possible object or row is identical; full archive restore and further application tests remain necessary. Do not discard a previous backup until the new one has passed verification.

The older backup-existing.sh remains a historical logical-data-only helper; it does not verify role recovery.

The security inventory compares effective ACL entries (including grantors and grant options), treating PostgreSQL's implicit default ACL and the identical explicit default as equivalent. ACL ordering is ignored; actual privilege differences still fail verification.

## Replacement-host recovery (development)

Use a fresh deployment checkout containing the recovery command, on a replacement Docker host with Git access to the private repositories. Do not create .env or a database volume first. Run `bash scripts/restore.sh /absolute/path/to/trusted-backup`. The script uses the archived configuration and exact Core/Admin SHAs, requires the recorded database image ID to match the current pinned Compose image, restores into a newly created volume with SCRAM host authentication, compares the inventory, then starts the services without migrating or bootstrapping accounts. No existing configuration, containers or volume may be overwritten. A failure can leave configuration and a partially recovered volume; inspect and preserve them, do not blindly rerun or delete storage. The recorded deployment repository revision is informational; use a compatible reviewed recovery checkout. The source repositories must still retain the archived commits. Application images are rebuilt from source, not archived. This is not production recovery, and authenticated operations must be tested before cutover. Keep the original host offline during cutover to avoid divergent writes. Never use an untrusted backup. Do not export deployment configuration variables in the recovery shell.

Recovered development clusters explicitly replace the generated pg_hba.conf with SCRAM-SHA-256 for all IPv4 and IPv6 TCP connections, including loopback. Local Unix-socket trust is retained for container-local maintenance; Docker host access is privileged. The recovery CI checks original credentials and rejects incorrect passwords after restarting the restored volume. Production authentication and TLS policy remain separate.

## Parallel recovery rehearsal

On the same development host, use a separate fresh checkout and run:

    bash scripts/restore.sh --isolated platform-recovery platform_recovery_data 18080 18090 15433 /absolute/path/to/trusted-backup

The five arguments after --isolated are project name, database volume, Core HTTP port, Admin HTTP port and database host port. They must differ from the original archived resources; ports must be distinct and unused. Only the copied configuration is modified. Credentials, keys and recorded application revisions remain unchanged. Use the alternate loopback endpoints only, never send live traffic to the rehearsal. Docker will reject a conflicting host port; do not delete another deployment to resolve a conflict. This mode copies sensitive data; protect the second checkout and volume. Remove the rehearsal only after explicit operator review.
