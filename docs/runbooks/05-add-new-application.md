# Runbook: Add New Application

**ID:** RB-005  
**Last Updated:** 2026-12-22  
**Owner:** Platform operator  
**Last Tested:** Not yet tested

## Purpose

Onboard a new application in a way that preserves the current minimal,
public-safe host baseline. Add a service only when there is an actual need;
prefer the smallest runnable path over adding a new platform layer.

## When to Use

- Introducing a new workload beyond the portfolio and Ollama
- Adding a service that needs internal or public HTTP access
- Migrating an existing external service onto the host

## Prerequisites

- NetBird connectivity and SSH access to the host, or console access
- Ability to update roles in the `provisioning` repo and apply reviewed changes
- An understanding of the app's runtime, ports, volumes, environment, and
  secret needs
- A plan for backup/restore if the app is stateful

## Procedure

1. **Decide placement**
   - Prefer a Debian package. Use a native systemd service when there is no
     suitable package; do not assume a container runtime exists (Podman was
     removed in the 2026-12-22 cleanup).
   - Record the service user, runtime, ports, bind addresses, persistent paths,
     and resource limits.
   - Create a dedicated system user/group and harden the unit where practical.

2. **Secrets**
   - There is no OpenBao/central secret store on the host today. Keep real
     values in root-only files or operator custody, never in Git.
   - Document the file path, ownership, and mode. If SOPS + age lands via
     homelab #4, migrate to that pattern.
   - Rotate using [RB-002](02-rotate-secrets.md).

3. **State and backups**
   - Keep the application stateless if possible.
   - The host has no PostgreSQL today. Adding a database or other stateful
     service is a platform change: settle backup/restore (RB-003 and homelab
     #7/#8) before depending on it.

4. **Install and configure**
   - Codify the service as a role in the `provisioning` repo rather than making
     hand edits the only record.
   - Keep configuration in documented paths and inject secrets at runtime.
   - Add a health endpoint or documented local check.

5. **Networking and exposure**
   - Bind the upstream to `127.0.0.1:<port>`.
   - For internal access, add a Caddy site bound to the NetBird overlay address
     with `tls internal`; do not publish it through Cloudflare Tunnel. The host
     has no `.internal` DNS service, so operators use a local hosts entry or
     explicit `--resolve` mapping.
   - For public access, add only the intended public hostname to tunnel ingress
     and Caddy's loopback public listener; never publish admin paths or SSH.
   - Host firewall permits only loopback, established/related, ICMP, and
     `wt0` TCP 22/443. Any new port or rule is a network change: follow
     [RB-008](08-network-safe-apply.md), scope it to required peers/ports, and
     avoid CI dispatch.

6. **CI/CD**
   - Prefer a pull-based, versioned release artifact on the host (as the
     portfolio uses); do not put GitHub credentials or a CI peer on the overlay.
   - Add explicit tests and a health gate before a release is considered good.

7. **Observability**
   - Use `journald`, `systemctl`, and Caddy's JSON access log. The host does
     not run Prometheus, Grafana, or Loki; add those only when a real need
     justifies the extra surface.
   - Ensure the service's logs do not contain secrets.

8. **Documentation**
   - Update [Host baseline](../architecture/06-host-baseline.md) in the same
     change.
   - Add or update the application's runbook and backup/restore coverage if it
     is stateful.

## Verification

- [ ] Service starts cleanly and survives a restart/reboot
- [ ] Unit is active/enabled as intended with no failed units
- [ ] Listener is on the intended loopback or overlay address only
- [ ] Public or internal URL responds with the expected status
- [ ] Secrets are root-only and absent from Git/logs
- [ ] Network/firewall rules are scoped and documented
- [ ] Backup/restore path exists if the app has state

## Rollback

- Stop and disable the application service.
- Remove its Caddy site/ingress entry and any scoped firewall rule.
- Remove provisioning role changes and secrets for the app.
- Remove persistent data only after confirming it is no longer needed; follow
  the runbook's data-retention note.

## Related

- [Host baseline](../architecture/06-host-baseline.md)
- [Networking & traffic flows](../architecture/02-networking.md)
- [RB-001 Deploy Service](01-deploy-service.md)
- [RB-002 Rotate Secrets](02-rotate-secrets.md)
- [RB-003 Restore Backup](03-restore-backup.md)
- [RB-008 Network Changes](08-network-safe-apply.md)
