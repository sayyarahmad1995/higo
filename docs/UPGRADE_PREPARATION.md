# Development upgrade preparation (increment 1)

Automated deployment upgrades are not yet accepted or executable end to end.
This increment implements candidate preparation only. It uses Bash, Git and
Docker Compose, and does not stop services, run migrations, modify .env,
change the deployed-revisions file, or replace managed source checkouts.

Run only from the intended deployment checkout, with no exported deployment
configuration overrides. Supply the explicit existing Compose project name and
two reviewed full lowercase commit SHAs:

```bash
bash scripts/prepare-upgrade.sh PROJECT CORE_SHA ADMIN_SHA
```

The command rejects missing or inconsistent state, dirty managed checkouts,
unhealthy services, mismatched Compose configuration hashes, another checkout's
containers, an unexpected PostgreSQL volume or image, active migrators, no-op
targets and non-descendant revisions. It shares the installer/recovery lock.
It fetches exact commits into a unique ignored staging directory, builds four
candidate images with separate tags, and records their image IDs, previous
and target revisions and the tooling revision. A PREPARED marker is written
only on successful preparation. Failed attempts retain their staging directory
and any images for diagnosis. This is not authorization to start them.

Compose configuration hash checks are intentionally conservative; a version
change or configuration drift may require explicit investigation. No automatic
configuration repair, image cleanup, or database changes are attempted.
Staging consumes additional disk space. Git credentials use the existing
credential helper or SSH agent; no credentials belong in Git URLs.

Next increment: durable execution state, quiescence and verified backup,
forward-only centralized migration, candidate activation and health/security
checks, source/revision promotion and failure handling. External writers,
running-image provenance and configuration changes during staging must be
addressed before execution. Do not use the candidate override to manually
start the stack. The first end-to-end rehearsal must use the isolated recovered
deployment, not the primary. No changes to either independent Nginx component.
