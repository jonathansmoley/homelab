# Runbook: Restore Backup

**ID:** RB-003  
**Last Updated:** 2026-12-07
**Owner:** Platform operator
**Last Tested:** Not yet tested

## Purpose

Restore host service data or PostgreSQL logical backups from a known-good
backup.

## When to Use

- Accidental data deletion or corruption
- Failed migration or schema change
- Need to return a service to a previous known state
- Disaster recovery testing

## Prerequisites

- Access to the Debian host and protected backup storage
- Knowledge of the backup schedule and retention policy
- Sufficient disk space for the restore operation
- NetBird connectivity or local-console access

## Procedure

### A. Create a PostgreSQL logical backup

1. Choose the database and the configured protected backup destination.
2. From the Debian host, run `pg_dump` against the local PostgreSQL service for
   each database and write the dumps to the configured backup destination.
3. Confirm the dump was created and is included in the backup retention policy.

### B. Restore host core service data

1. Locate the protected backup of the service's configuration and persistent
   data, including systemd overrides, Caddy's internal CA state, and
   service-specific application configuration.
2. Stop the affected service with `systemctl` on the Debian host.
3. Restore its configuration/data to the documented host paths and check
   ownership and permissions.
4. Start the service with `systemctl` and verify its unit status and logs.
5. Verify the service and its dependent workloads.

### C. Restore PostgreSQL from logical backup (pg_dump)

1. Locate the desired dump file (protected backup storage).
2. Stop or quiesce the application that uses the database.
3. Restore into the host PostgreSQL service:
   ```bash
   # Example – adjust for actual tooling
   pg_restore --clean --if-exists -d <database> <backup-file>
   # or
   psql -d <database> < backup.sql
   ```
4. Restart the dependent application service on the host.
5. Verify data integrity and application functionality.

### D. Restore OpenBao data (if applicable)

1. Follow OpenBao’s documented recovery procedure for the storage backend in use.
2. Have unseal / recovery keys available offline.
3. Verify secrets are readable after unseal.

## Verification

- [ ] Target system or database is online
- [ ] Application can read/write expected data
- [ ] Critical recent records are present (spot-check)
- [ ] Logs and metrics resume normally
- [ ] No obvious permission or ownership issues on restored files

## Rollback

- If the restore itself fails or produces worse results, re-restore from an earlier backup.
- Keep the pre-restore snapshot or export if possible so the “bad” state can be examined later.
- Document the exact backup identifier used.

## Related

- Host service configuration/data backup procedure
- Protected Caddy internal CA backup (`/var/lib/caddy/`)
- PostgreSQL `pg_dump` scripts / cron jobs
- [RB-004 Recover Host Service](04-recover-host-service.md)
- `docs/design.md` §8 Backup and Recovery
