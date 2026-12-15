# Automated development upgrades

Use only a reviewed deployment checkout and a dedicated development cluster.
This command is not a production deployment or database-engine upgrade.
Do not run it on the primary deployment until an isolated rehearsal is accepted.

```bash
bash scripts/upgrade.sh --external-writers-stopped PROJECT CORE_SHA ADMIN_SHA
```

The explicit flag certifies that all external database clients, scheduled jobs,
other operators and direct Docker/Compose commands are excluded until the
upgrade finishes. Stop those clients before invoking the command. The script
checks for client sessions before and after backup and migration; it cannot
prevent an outside privileged operator or a new external connection between
checks. The per-checkout lock serializes cooperating deployment tools, not
arbitrary Docker commands. Do not run concurrent maintenance or change files,
tags or configuration during the operation.

Both target SHAs must be reviewed full lowercase commits. Targets must descend
from the recorded deployments. Preparation builds separate candidate images
before downtime; it never replaces the active worktrees or tags. The target
Core migrator is built/run even when no new migration exists, because it
validates runtime credentials, existing history and grants. The database image,
volume, PostgreSQL container, .env, credentials and independent Nginx designs
remain unchanged. Old application image IDs are retained under
platform-upgrade/previous-SERVICE:CANDIDATE tags; old worktrees remain under
the private staging directory after promotion. No automated cleanup.

The compatibility gate reconstructs the centralized migration plan from exact
Git SQL bytes (Core 1–5, six historic Admin migrations 6–11, contiguous
domain-prefixed 12+). It rejects an unknown, missing, reordered or changed
ledger, imported history, modified worktree SQL, noncontiguous target history
and changes to any already applied SQL. It verifies the complete recorded
old plan against the live ledger before downtime, again with writers stopped,
and after backup. The Core migrator independently verifies history and role
permissions. After migration the target ledger must match exactly and all
prior ledger records and administrator count must remain unchanged. A
compatible ledger is not proof that arbitrary application changes or SQL are
semantically safe; candidate revisions still require review and CI.

The command gracefully stops frontend, gateway, Admin and Core; PostgreSQL
stays up. It creates a dedicated pre-upgrade backup directory under
BACKUP_DIR (default: ~/.local/share/platform/backups), outside the checkout,
then uses the accepted backup and isolated restore verifier. It checks
backup configuration, previous source revisions and database image before
allowing migration. Bundles are sensitive and are never deleted by upgrades.
Existing .env repository refs are installation requests, not deployment
provenance; they are deliberately not edited. Only .deployed-revisions
records successfully activated source commits; restore uses those exact SHAs.

## Durable state and interruption

The ignored .upgrade-state directory is created before downtime and records
the project, volume, stage path, previous and target revisions, image IDs,
backup root/path and a journal of entered phases. Phase updates use atomic
rename and filesystem sync. Migration-started is durable before the migrator
is invoked. A failed run retains this directory and the last phase; successful
runs archive it under the candidate stage. A failed candidate preparation
before downtime has no execution state and can be retried after diagnosis.

The command never automatically restarts old services or runs a down
migration, even after a pre-migration failure. On ordinary errors or handled
INT/TERM/HUP it attempts to stop the four application services, preserves
PostgreSQL and state, and releases its lock. SIGKILL, host loss and Docker
daemon failure cannot be trapped. A migrator or candidate container may
still be running after abrupt interruption. Do not assume a signal rolled
back provisioning, schema changes or grants. A stale lock or unresolved
state blocks a new upgrade. Standalone backup refuses unresolved state to
avoid misrecording deployed source provenance.

Inspect only the intended checkout/project:

```bash
cat .upgrade-state/project .upgrade-state/phase .upgrade-state/stage
cat .upgrade-state/journal
docker compose ps -a
```

If present, read .upgrade-state/backup-path and failure locally. Do not
display .env or bundle contents. Verify the actual project and running
migrator/container state. Do not remove the lock or state, rerun migration,
restart old binaries, overwrite storage or delete the pre-upgrade bundle
without a reviewed recovery decision. Before migration, an explicit reviewed
restart of the verified old images may be possible; after migration-started,
assume database changes may have committed and prefer forward correction or
restore the verified bundle into a new isolated deployment. Never restore
over this volume. Preserve both copies until acceptance.

## Successful upgrade

Candidate image IDs are promoted to the existing project-specific Compose
tags only after migration and ledger verification. Managed source worktrees
are promoted locally, and application services are started without rebuilding,
pulling or recreating PostgreSQL. Verify all five health states, running image
IDs, public/private gateway health and public 404, Admin health/frontend 200
and unauthenticated 401. Record target revisions only after these checks.
An operator must still verify the restored administrator login and real
application behavior in a separate browser profile, and verify the primary
deployment is unchanged. Do not bootstrap or reset credentials.

The older deployment does not embed build provenance labels, so preflight
checks consistency of its running image IDs, local tags, clean checkout
heads and recorded revisions, not cryptographic proof of the source used in
historic images. Compose configuration hash checks are conservative and may
reject drift or incompatible Compose versions. Image pinning and lockfiles
are not a guarantee of byte-identical builds. A host/daemon failure may
require explicit recovery. The upgrade path is not formally accepted until
the isolated authenticated rehearsal is completed.

## CI scope

The public deployment workflow uses synthetic Git repositories and disposable
Docker Compose resources. It tests exact migration history validation, phase
failure injection (including TERM and SIGKILL), build rejection, successful
backup/restore/migration/activation, runtime database credentials and an actual
partially committed fixture migration failure. No private Core/Admin source or
production data is needed. These are deployment contract tests, not actual
application authentication acceptance.

### Explicit container replacement

Application activation explicitly force-recreates Core, Admin and frontend with
no build, no pull and no dependencies. A stopped container may otherwise be
reused by Compose after its image tag is moved. The gateway configuration and
image remain unchanged; PostgreSQL is never recreated. Candidate verification
requires both the exact image ID and a new application container ID. A failed
activation retains the execution journal and requires a separately reviewed
forward recovery; do not rerun the upgrade or clear its state.

## Targeted Admin updates (no schema changes)

For a reviewed Admin revision already compatible with the deployed Core and current database schema:

```bash
bash scripts/update-app.sh admin FULL_ADMIN_COMMIT_SHA
```

The script resolves the existing project and Core SHA, validates clean managed checkouts, stages and builds only Admin and its frontend, retains previous images/worktree, and checks that Core, gateway and PostgreSQL identities remain unchanged. Deployment revisions are written only after successful activation and HTTP/health probes. No database backup or migration is performed by this command: use the full upgrade for a Core change, schema change, or uncertain compatibility. This is not a database rollback mechanism or automatic compatibility proof. On activation failure, only Admin and frontend are stopped and the existing durable .upgrade-state journal is retained; inspect its mode (admin-only), phase and staged artifacts. Do not clear state or rerun blindly. No production rollout is authorized.
