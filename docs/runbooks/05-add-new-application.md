# Runbook: Add New Application

**ID:** RB-005  
**Last Updated:** 2026-12-07
**Owner:** Platform operator
**Last Tested:** Not yet tested

## Purpose

Onboard a new application onto the platform in a consistent, secure, and observable way.

## When to Use

- Introducing any new workload beyond the portfolio website
- Creating a staging or secondary service
- Migrating an existing external service onto the platform

## Prerequisites

- NetBird connectivity and authorized SSH access to the Debian host
- Ability to create OpenBao secrets and policies
- Ability to update host Caddy configuration and AdGuard DNS
- GitHub repository (or decision to place the code somewhere)
- Understanding of the application’s runtime needs (ports, volumes, environment, database)

## Procedure

1. **Decide placement**
   - Choose a native systemd service or an approved host container runtime.
   - Record the service user, runtime, ports, bind addresses, persistent paths,
     and resource limits in the deployment notes.

2. **Prepare secrets**
   - Create the necessary secret paths in OpenBao.
   - Grant the application (or its deploy identity) the minimum required policy.
   - Document the paths in this runbook or the application’s README.

3. **Database (if required)**
   - Create a dedicated database and role in the host PostgreSQL service.
   - Store the credentials in OpenBao.
   - Apply any required schema / migrations.

4. **Install and configure**
   - Install and run the workload directly on the Debian host using its
     documented service manager/runtime.
   - Keep service configuration and persistent data in documented locations.
   - Define how configuration and secrets are injected.
   - Add health-check endpoint if missing.

5. **Networking & exposure**
   - Use the existing `*.internal` rewrite for internal name resolution; add a
     per-name DNS record only if the wildcard behavior is intentionally changed.
   - Update Caddy if the application should be publicly reachable.
   - Bind only to loopback unless a specific network listener is required.
   - Add a Caddy site only when HTTPS access is intended.
   - Keep local-LAN ingress denied; scope NetBird policy and host firewall
     rules to the required peer, listener, and port.

6. **CI/CD**
   - Add or extend a GitHub Actions workflow using NetBird for private
     connectivity and scoped SSH deployment to the host.
   - Test a full deploy.

7. **Observability**
   - Ensure logs are shipped to Loki.
   - Expose Prometheus metrics if practical.
   - Add a basic Grafana panel or note the queries.

8. **Documentation**
   - Add a short entry to `docs/design.md` or a new architecture note.
   - Create or update any application-specific runbook steps.
   - Update this runbook’s “Related” section with concrete paths.

## Verification

- [ ] Application deploys cleanly to the host via CI/CD
- [ ] Secrets are fetched from OpenBao (no plaintext in the image or repo)
- [ ] Database connectivity works (if applicable)
- [ ] Public or internal URL responds correctly
- [ ] Logs appear in Loki
- [ ] Metrics appear in Prometheus/Grafana (if instrumented)
- [ ] Restart after reboot works automatically

## Rollback

- Stop and disable the application service when it is no longer needed.
- Remove Caddy site blocks and DNS records.
- Drop the database user/database if it was created solely for this app.
- Delete or disable the OpenBao policy and secrets.
- Revert CI/CD workflow changes.

## Related

- RB-001 Deploy Service
- RB-002 Rotate Secrets
- `docs/design.md` §3 and §6
- Existing Caddy and OpenBao configuration locations (fill in once known)
