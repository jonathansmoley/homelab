# Runbook: Portfolio Cut-over / Rollback

**ID:** RB-006\
**Last Updated:** 2026-12-17\
**Owner:** Platform operator\
**Last Tested:** 2026-12-17 (apex cutover executed; Worker retired by operator decision)

## Purpose

Move public traffic for `jonathansmoley.com` from the Cloudflare Worker to the
self-hosted Astro/Node site running on the homelab host, and reverse the change
if necessary.

The cutover was a **binding swap**, not a DNS-only change. The apex was a
Worker Custom Domain attached by `wrangler deploy --domain`, which owned the
DNS record. The tunnel CNAME replaced that binding. (Executed 2026-12-17.)

## When to Use

- Initial cutover once the self-hosted site is verified on the apex through the tunnel (post-deploy) (completed)
- Emergency rollback if the self-hosted site misbehaves after cutover
- Planned maintenance that temporarily returns traffic to the Worker (requires redeploying a Worker from repo history; script retired post-cutover)

## Prerequisites

- The self-hosted site is deployed, healthy, and served through host Caddy and
  the Cloudflare Tunnel
- The tunnel is installed, connected, and apex ingress is configured (DNS not yet cut over); see RB-007
- The apex hostname has passed the external verification checklist in
  `docs/architecture/05-public-serving.md`
- Cloudflare zone access to manage the Worker Custom Domain and DNS records
- The live Worker version and its Custom Domain settings are recorded
- Worker deploys are frozen; `main` is not deploying to the Worker
- One external HTTPS uptime check is active, with a delivered test alert
- The rollback below has been rehearsed (Worker re-attach confirmed)

Database migrations, PostgreSQL backups, Grafana, and Loki are **not**
prerequisites. The portfolio has no runtime state; content lives in Git. The
runtime allows a database later, at which point this runbook gains real
preconditions.

## Procedure

### A. Cutover (Worker → self-hosted)

1. **Pre-flight**
   - [ ] `https://jonathansmoley.com` (through tunnel / origin check) serves the self-hosted site correctly
   - [ ] Headers, TLS, hashed-asset caching, and rate limiting verified from
         outside the network
   - [ ] No port, port forward, A/AAAA record, or origin address exposes the host
   - [ ] (N/A for single-layer cutover) no `www`/staging hostname required
   - [ ] Worker version and Custom Domain settings recorded
   - [ ] Worker deploy workflow disabled or gated
   - [ ] Uptime check green

2. **Freeze the Worker**
   - Disable the deploy workflow or gate it to a release branch.
   - Record the commit and Worker version that remain the rollback target.

3. **Detach the Worker Custom Domain**
   - In the Cloudflare dashboard, remove the Worker Custom Domain for the apex.
   - Record the domain, zone, and any route settings before removing them.

4. **Attach the tunnel**
   - Create the proxied apex CNAME to `<tunnel-id>.cfargotunnel.com`.
   - Confirm the tunnel ingress has the apex pointing at
     `http://127.0.0.1:8080`.

5. **Verify the apex**
   - [ ] `https://jonathansmoley.com` returns the self-hosted content
   - [ ] Certificate valid and Cloudflare-issued
   - [ ] Header set present
   - [ ] Hashed assets cached, HTML fresh
   - [ ] No 5xx spike in Caddy access logs

6. **Stabilize**
   - Watch for 24 hours (operator may accept earlier).
   - Record the cutover time, the live release SHA, and the Worker version kept
     as rollback.
   - Retire the Worker after the stable window (completed by operator decision).

### B. Rollback (self-hosted → Worker)

1. **Decide to roll back** (error budget, content regression, tunnel outage).
2. **Remove the tunnel binding**
   - Delete the proxied apex CNAME to the tunnel.
3. **Reattach the Worker**
   - Redeploy a known-good Worker from repo history if needed, then re-add the
     Worker Custom Domain in the dashboard (or `wrangler deploy --domain`).
4. **Confirm**
   - [ ] The apex serves the Worker again
   - [ ] The self-hosted site is no longer receiving public traffic
5. **Post-incident**
   - Capture Caddy and Node logs from the failed window.
   - Fix the underlying issue before retrying.

## Verification (after cutover)

- [ ] `https://jonathansmoley.com` resolves and serves the self-hosted site
- [ ] Certificate valid and trusted
- [ ] Header set matches `docs/architecture/05-public-serving.md`
- [ ] (N/A) no `www` hostname in this cutover
- [ ] No port open on the WAN address; `*.internal` does not resolve publicly
- [ ] Uptime check green; no 5xx spike in Caddy access logs

## Verification (after rollback)

- [ ] The apex again serves the frozen Cloudflare Worker
- [ ] The self-hosted site is not receiving public traffic, or is intentionally
      reachable only for debugging on loopback/tunnel
- [ ] The tunnel and Caddy stay up for the next attempt

## Related

- [Spec: Public Serving & Security Posture](../architecture/05-public-serving.md)
- [ADR 0002: Portfolio-first public serving](../decisions/0002-portfolio-first-public-serving.md)
- [RB-007 Cloudflare Tunnel](07-cloudflare-tunnel.md)
- RB-001 Deploy Service
- RB-004 Recover Host Service
- Cloudflare dashboard: DNS, Workers, Tunnel, SSL/TLS
- Caddy configuration for the public site
