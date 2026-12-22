# Runbook: Deploy Service

**ID:** RB-001  
**Last Updated:** 2026-12-22  
**Owner:** Platform operator  
**Last Tested:** 2026-12-22 (Caddy/cloudflared package upgrade and endpoint checks)

## Purpose

Deploy or update host services on the bare-metal Debian host. The portfolio is
deployed by pulling a versioned GitHub Release; core host packages such as
Caddy and cloudflared are updated manually. There is no CI peer on NetBird.

## When to Use

- Normal portfolio deployment after a version tag is published
- Manual portfolio deploy or rollback
- Updating a core host package or approved service unit
- First-time setup of a new service release

## Prerequisites

- NetBird SSH access to the host, or physical console access
- For portfolio: a published `vX.Y.Z` GitHub Release with tarball and `.sha256`
- For host packages: root access, repository availability, and a root-only
  backup of the affected configuration/state
- Network/firewall changes are out of scope here; use
  [RB-008](08-network-safe-apply.md)

## Procedure

### A. Portfolio release (normal path)

1. In the portfolio repository, merge and publish the desired `vX.Y.Z` tag.
2. Confirm GitHub Actions publishes `portfolio-vX.Y.Z.tar.gz` and its checksum
   to the GitHub Release.
3. On the host, watch the pull-based deploy:
   ```bash
   systemctl status portfolio-deploy.timer
   sudo journalctl -u portfolio-deploy.service -u portfolio -f
   ```
4. The timer runs every five minutes, verifies the checksum, swaps
   `/srv/portfolio/current`, restarts `portfolio.service`, and health-checks the
   loopback listener. A failed deploy restores the previous release.
5. Verify the public endpoint and service state (see Verification).

### B. Portfolio manual deploy or rollback

```bash
sudo portfolio-deploy                 # newest semver release
sudo portfolio-deploy --tag vX.Y.Z    # pinned release / rollback
sudo systemctl start portfolio-deploy.service
```

### C. Core host package or unit update (manual)

1. Inspect current versions and the apt simulation:
   ```bash
   apt-cache policy <package>
   sudo apt-get update
   sudo apt-get -s install --only-upgrade <package>
   ```
2. Back up affected config/state to a root-only directory, for example:
   - Caddy: `/etc/caddy/Caddyfile`, `/etc/systemd/system/caddy.service.d/`
   - cloudflared: `/etc/cloudflared/config.yml` and the root-only credentials
     JSON referenced by it
   - Service-specific persistent directories that cannot be regenerated
3. Upgrade packages while preserving existing conffiles:
   ```bash
   sudo DEBIAN_FRONTEND=noninteractive apt-get install -y --only-upgrade \
     -o Dpkg::Options::="--force-confold" \
     -o Dpkg::Options::="--force-confdef" <package>
   ```
4. Validate configuration before or after package restart:
   ```bash
   sudo caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile
   ```
5. Restart the service if the package post-install did not do so, then verify
   unit state, listeners, and logs:
   ```bash
   sudo systemctl restart <unit>
   systemctl status <unit> --no-pager
   sudo ss -ltnp
   sudo journalctl -u <unit> -n 50 --no-pager
   ```

## Verification

- [ ] Service is active and enabled where it should start on boot
- [ ] Listener is on the intended loopback or NetBird overlay address only
- [ ] `curl -sS -o /dev/null -w '%{http_code}\n' https://jonathansmoley.com/` returns `200`
- [ ] Internal Ollama check returns `200`:
  `curl -skS -o /dev/null -w '%{http_code}\n' --resolve ollama.internal:443:<overlay-address> https://ollama.internal/api/tags`
- [ ] Caddy access log is receiving JSON entries
- [ ] No failed systemd units or repeating errors in the journal

## Rollback

- **Portfolio:** run `sudo portfolio-deploy --tag <previous-version>`; the
  previous release and symlink are retained within the prune window.
- **Host package:** reinstall the previous package version if available, or
  restore the saved configuration and restart the service. Validate again.
- **Network/firewall change:** do not improvise; follow
  [RB-008](08-network-safe-apply.md) and the saved ruleset snapshot.

## Related

- [Deployment & CI/CD flow](../architecture/03-deployment.md)
- [Host baseline](../architecture/06-host-baseline.md)
- [RB-004 Recover Host Service](04-recover-host-service.md)
- [RB-006 Portfolio Cut-over / Rollback](06-portfolio-cutover-rollback.md)
- [RB-008 Network Changes](08-network-safe-apply.md)
