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
