# Runbook: Recover Host Service

**ID:** RB-004  
**Last Updated:** 2026-12-22  
**Owner:** Platform operator  
**Last Tested:** Not yet tested

## Purpose

Recover a failed, corrupted, or misconfigured systemd-managed service on the
bare-metal Debian host. Data restoration is covered in RB-003.

## When to Use

- A host service fails to start or becomes unhealthy
- Service configuration or persistent state is corrupted
- A service upgrade or configuration change must be rolled back
- Host-level storage or dependency issues affect a service

## Prerequisites

- NetBird SSH access to the host or physical console access
- Knowledge of the affected systemd unit and dependencies
- Any available backup or known-good configuration (see RB-003)

## Procedure

### 1. Assess the failure

- Check unit state and recent journal:
  `systemctl status <unit>` and `sudo journalctl -u <unit> -n 100 --no-pager`.
- Determine whether the fault is configuration, storage, dependency, or
  network-related.
- Check the host baseline for the expected listener and dependencies:
  [Host baseline](../architecture/06-host-baseline.md).

### 2. Prefer non-destructive recovery first

- Compare the current configuration with the expected role template in the
  `provisioning` repo and the last known-good version.
- Validate configuration with the service's supported check command (for
  example `sudo caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile`).
- Avoid restarting unrelated network or firewall services during diagnosis.

### 3. Restore from backup or previous release (if needed)

1. Identify the latest known-good configuration/data or release.
2. Preserve the failed state before replacing it.
3. Restore service files/data per RB-003, preserving ownership and permissions.
4. Validate the configuration, then start only the affected unit and check its
   health.

### 4. Re-join dependencies

- Confirm NetBird is connected and `wt0` still has the expected overlay
  address: `netbird status`, `ip -br address show wt0`.
- Verify the service's local listener is on loopback (or the intended overlay
  address for Caddy) and is not bound to unintended interfaces.
- Verify the public path through Cloudflare Tunnel/Caddy when relevant:
  `curl -sS -o /dev/null -w '%{http_code}\n' https://jonathansmoley.com/`.
- Verify internal Ollama through Caddy with the overlay mapping if relevant:
  `curl -skS -o /dev/null -w '%{http_code}\n' --resolve ollama.internal:443:<overlay-address> https://ollama.internal/api/tags`.

### 5. Clean up

- Archive or remove failed artifacts according to the backup/retention policy.
- Update the host baseline or runbook if the recovery revealed a documentation
  gap.

## Verification

- [ ] Unit is active and enabled to start on boot where appropriate
- [ ] Configuration is valid and file ownership/modes are correct
- [ ] Intended listener address is active; unintended interfaces are not bound
- [ ] Caddy route and NetBird access work where applicable
- [ ] Public/internal endpoint checks return `200`
- [ ] No failed units or repeating journal errors

## Rollback

- If recovery worsens the issue, restore the previous configuration/data or
  return to the last known-good package/release.
- For network/firewall recovery, use the console break-glass path in
  [RB-008](08-network-safe-apply.md); do not flush the ruleset blindly.
- Preserve the failed state until recovery is validated.

## Related

- [Host baseline](../architecture/06-host-baseline.md)
- [RB-001 Deploy Service](01-deploy-service.md)
- [RB-003 Restore Backup](03-restore-backup.md)
- [RB-008 Network Changes](08-network-safe-apply.md)
