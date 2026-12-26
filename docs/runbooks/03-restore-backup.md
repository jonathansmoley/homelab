# Runbook: Restore Backup

**ID:** RB-003  
**Last Updated:** 2026-12-26  
**Owner:** Platform operator  
**Last Tested:** 2026-12-26 (B1 config + Caddy internal CA restore drill)

## Purpose

Restore host configuration or service state from a known-good backup.

**Current status:** B1 local-always backup (`scripts/backup-b1.sh`) and
non-destructive restore drill (`scripts/restore-drill.sh`) are implemented and
verified against current host configuration and the Caddy internal CA.
B2 off-host encrypted restic to `bosco` is deferred until the boxes share a LAN
(homelab #7 decision 2026-12-26); B1 local is the only active tier and is not
durability, so no irreplaceable data is stored until B2 is live and rehearsed.
OpenBao PebbleDB consistent snapshots use the
`--with-openbao` variant before real secrets are stored. See
[Secrets custody and backups](../architecture/07-secrets-custody-and-backups.md)
for the tiered design, include/exclude lists, and full restore order.

## When to Use

- A host configuration file is lost or corrupted
- A package/configuration change needs to be reverted
- A service's persistent state is damaged
- Restore testing once a backup repository exists

## Prerequisites

- NetBird SSH or physical console access
- A known-good backup or prior source (Git, provider export, root-only copy)
- Sufficient disk space and the ability to stop the affected service
- Knowledge of the correct ownership and modes

## Procedure

### A. Stateless portfolio recovery

1. There is no application database or runtime content to restore.
2. Rebuild the host service from the `provisioning` repo if needed.
3. Deploy or roll back to a known-good release:
   ```bash
   sudo portfolio-deploy --tag vX.Y.Z
   ```
4. Verify the public endpoint and `portfolio.service` health.

### B. Restore host configuration files

1. Locate the known-good backup and record its identifier/time.
2. Stop the affected service: `sudo systemctl stop <unit>`.
3. Preserve the failed state before overwriting it.
4. Restore files with the expected ownership and mode:
   - `/etc/caddy/Caddyfile`: `root:root 0644`
   - `/etc/systemd/system/caddy.service.d/override.conf`: `root:root 0644`
   - `/etc/cloudflared/config.yml`: `root:root 0600`
   - `/etc/cloudflared/<tunnel-id>.json`: `root:root 0600`
   - Caddy state under `/var/lib/caddy/`: `caddy:caddy`, directories `0700`
5. Validate configuration where possible, start the service, and inspect the
   journal.

### C. Restore Caddy internal CA state (if backed up)

1. Stop `caddy.service`.
2. Restore `/var/lib/caddy/.local/share/caddy/pki/authorities/local/` and
   `/var/lib/caddy/.local/share/caddy/certificates/` with `caddy:caddy` and
   `0700` directory permissions.
3. Start `caddy.service`; operator devices must trust the restored root CA.
4. Verify the public and internal endpoints.

### D. B1 archive restore drill (non-destructive)

Verify a B1 archive without touching live paths:

```bash
sudo bash /home/jsmoley/repos/homelab/scripts/backup-b1.sh
sudo bash /home/jsmoley/repos/homelab/scripts/restore-drill.sh /var/backups/homelab/b1-<timestamp>.tar.zst
```

The drill checks the `.sha256` checksum, extracts to a root-only scratch
directory, diffs public config/certificates, compares sensitive credentials by
SHA-256 only (never printing secret contents), checks ownership/modes, and
removes the scratch directory. To actually restore from an archive, stop the
affected service first and follow the restore order in
[architecture/07](../architecture/07-secrets-custody-and-backups.md).

For a consistent OpenBao PebbleDB archive, run
`sudo bash scripts/backup-b1.sh --with-openbao` (briefly stops the
`podman_svc` quadlet; requires 3-share unseal afterwards per RB-010). For B2
off-host snapshots, use the restic password from root-only/1Password custody —
never from inside the backup.

### E. Future stateful services

If PostgreSQL or another stateful service is added later, add its backup and
restore procedure here before relying on it. Follow the tiered backup design
from homelab #7/#8: local always, off-host best-effort, with a 14-day freshness
check.

## Verification

- [ ] Service is active and starts after a restart
- [ ] Ownership/modes on restored paths match the expected values
- [ ] Public site returns `200`; internal Ollama path returns `200` if affected
- [ ] Logs show no configuration or permission errors
- [ ] Restore identifier and time are recorded

## Rollback

- If the restore fails or produces a worse state, re-restore from an older
  known-good backup.
- Keep the pre-restore copy of the failed files/state for comparison.
- Record the exact backup identifier used.

## Related

- [Host baseline](../architecture/06-host-baseline.md)
- [Secrets custody and backups](../architecture/07-secrets-custody-and-backups.md)
- [RB-001 Deploy Service](01-deploy-service.md)
- [RB-004 Recover Host Service](04-recover-host-service.md)
- [RB-008 Network Changes](08-network-safe-apply.md)
- [RB-010 OpenBao Operations](10-openbao-operations.md)
