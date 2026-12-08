# Runbook: Deploy Service

**ID:** RB-001  
**Last Updated:** 2026-12-07
**Owner:** Platform operator
**Last Tested:** Not yet tested

## Purpose

Deploy or update a host application on bare-metal Debian, primarily the
portfolio service, via CI/CD or manually when necessary. Core platform
services are installed directly on the host and managed by systemd.

## When to Use

- Normal continuous deployment after a merge to the main branch
- Manual redeploy after a failed automated run
- Rolling back to a previous known-good application version
- First-time deployment of a new service version

## Prerequisites

- NetBird connectivity and scoped SSH access to the Debian host
- An approved release artifact or container image, if the selected runtime
  requires one
- For a host core service, the approved package or vendor release and its
  documented systemd unit
- OpenBao (or GitHub Secrets) containing any required runtime secrets
- Caddy configuration already present on the host for the target hostname
  (for public services)

## Procedure

### Internal HTTPS access through Caddy

For a private service UI such as OpenBao or AdGuard Home:

1. Confirm the application UI/API is enabled and listens only on loopback.
   Record the actual port; do not assume a setup port is still used.
   For OpenBao, enable its UI and set its advertised API address to the
   internal HTTPS hostname so redirects use the proxy URL.
2. Confirm the AdGuard `*.internal` rewrite resolves the service name to the
   host's NetBird address. No per-service DNS record is needed while the
   wildcard rewrite remains in place.
3. Add a Caddy site for the service name, bound only to the approved NetBird
   and private bridge addresses, with `tls internal` and a reverse proxy to
   the verified loopback listener.
4. Validate the Caddyfile, then reload Caddy using its supported procedure.
   Do not add the private management name to Cloudflare Tunnel ingress.
5. Confirm the operator device trusts Caddy's internal root CA and its
   NetBird policy permits DNS plus HTTPS to the host.
6. Test the HTTPS URL from an authorized NetBird peer and confirm it fails
   from the local LAN.

### Automated path (preferred)

1. Push or merge the desired commit to the main branch of the application repository.
2. Confirm the GitHub Actions workflow starts.
3. Monitor the workflow:
   - Lint and tests pass
   - Build and tests succeed
   - Deploy step connects through NetBird and updates the host application
4. Wait for the health-check step to succeed.

### Manual path (break-glass)

1. Select the target:
   - Connect over NetBird to the Debian host.
2. Connect with SSH:
   ```bash
   ssh <deploy-user>@<host-netbird-address>
   ```
3. Update the service using its deployment method:
   - **Core host service:** update its package or approved release, then use
     `systemctl` to restart the corresponding unit.
   - **Application workload:** install the approved artifact using its
     documented deployment method.
4. Confirm the service is healthy.

## Verification

- [ ] Target service is running the expected package/release or image version
- [ ] Application health endpoint returns success (or site loads)
- [ ] Caddy is routing correctly (HTTPS certificate valid)
- [ ] Recent logs appear in Loki
- [ ] Metrics are being scraped (if instrumented)

## Rollback

1. Identify the previous known-good package/release or image version from
   deployment notes.
2. Restore the previous release using its package/vendor rollback procedure or
   redeploy the previous artifact using the automated workflow or manual path.
3. Re-run verification steps.
4. If database migrations were involved, consult the database rollback notes before proceeding.

## Related

- `docs/design.md` §6 Deployment Strategy
- [Deployment & CI/CD flow](../architecture/03-deployment.md)
- OpenBao paths used by the service (document concrete paths here once created)
- Grafana application dashboard
- RB-006 (Portfolio Cut-over / Rollback) for DNS/traffic changes
