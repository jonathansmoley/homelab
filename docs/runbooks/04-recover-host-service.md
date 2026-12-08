# Runbook: Recover Host Service

**ID:** RB-004  
**Last Updated:** 2026-12-07  
**Owner:** Platform operator
**Last Tested:** Not yet tested

## Purpose

Recover a failed, corrupted, or misconfigured systemd-managed service on the
bare-metal Debian host. Data restoration is covered in RB-003.

## When to Use

- A host service fails to start or becomes unhealthy
- Service configuration or persistent data is corrupted
- A service upgrade or configuration change must be rolled back
- Host-level storage issues affect a service

## Prerequisites

- NetBird SSH access to the Debian host or local-console access
- Knowledge of the affected systemd unit and dependencies
- Recent protected backups of service configuration and persistent data

## Procedure

### 1. Assess the failure

- Check the unit state and recent journal:
  `systemctl status <unit>` and `journalctl -u <unit>`.
- Determine whether the failure is configuration-, storage-, dependency-, or
  network-related.

### 2. Prefer non-destructive recovery first

- Check the last known-good configuration and recent changes.
- Validate the service configuration with its supported check command.
- Avoid restarting unrelated network or firewall services during diagnosis.

### 3. Restore from backup (if needed)

1. Identify the latest known-good service configuration and data backup.
2. Restore service files and data following RB-003, preserving a copy of the
   failed state when practical.
3. Check ownership and permissions, then validate the configuration.
4. Start only the affected service and verify its health.

### 4. Re-join services

- Confirm NetBird remains connected and the required route and split DNS work.
- Verify the service's local listener and Caddy route, if applicable.
- Verify dependent services, such as PostgreSQL or OpenBao, without exposing
  them on additional interfaces.

### 5. Clean up

- After recovery is validated, archive or remove failed artifacts according to
  the backup and retention policy.
- Update service configuration documentation and the change log.

## Verification

- [ ] Unit is active and starts on boot
- [ ] Service configuration is valid and file permissions are correct
- [ ] Intended listener address is active; unintended interfaces are not bound
- [ ] Caddy route and NetBird access work where applicable
- [ ] Backups and monitoring resume

## Rollback

- If recovery worsens the issue, restore the previous configuration/data and
  return to the last known-good service release.
- Preserve the failed state until recovery is fully validated.

## Related

- RB-003 Restore Backup
- Host service backup configuration
- [Technical design](../design.md) §3 System Architecture and §8 Backup and Recovery
- [RB-003 Restore Backup](03-restore-backup.md)
