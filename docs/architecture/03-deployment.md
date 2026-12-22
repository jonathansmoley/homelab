# Deployment & CI/CD Flow

**Status:** Current deployment model — updated 2026-12-22.

## Host convergence (`provisioning`)

- The `provisioning` repo holds public-safe Ansible roles for the host
  (`portfolio`, `caddy`, `cloudflared`, `network_guard`). Real inventory,
  addresses, and operator values live in gitignored files or CI
  secrets/variables.
- Pull requests run `ansible-lint` and a playbook syntax check on GitHub-hosted
  runners. No pull-request job touches the host.
- Live apply is explicit: either manual `ansible-playbook` from a trusted
  NetBird peer, or a gated `workflow_dispatch` (`check|diff|apply`, with an
  `APPLY` confirmation latch) on the self-hosted runner on the host.
- The GitHub Actions runner is repo-scoped to `provisioning`. Network and
  firewall changes are never dispatched from CI; use
  [RB-008](../runbooks/08-network-safe-apply.md).

## Portfolio deployment sequence

```mermaid
sequenceDiagram
    participant Dev as Developer
    participant GH as GitHub / portfolio CI
    participant Host as Host portfolio-deploy timer
    participant App as portfolio.service
    participant Caddy as Host Caddy

    Dev->>GH: merge / tag a vX.Y.Z release
    GH->>GH: lint, test, build tarball + .sha256
    GH->>GH: publish public GitHub Release
    Host->>GH: poll releases/latest every 5 minutes
    Host->>Host: verify sha256, unpack, swap current symlink
    Host->>App: restart and loopback health check
    Host-->>Host: restore previous release on failure
    Caddy->>App: proxy 127.0.0.1:4321
```

- The host pulls a public, versioned release artifact. There is no CI peer on
  NetBird and no GitHub credential on the host.
- `portfolio-deploy.timer` runs `portfolio-deploy` every five minutes with
  `Persistent=true`; it resolves the newest semver tag, downloads
  `portfolio-vX.Y.Z.tar.gz` and its checksum, validates `dist/server/entry.mjs`,
  swaps `/srv/portfolio/current`, restarts `portfolio.service`, and rolls back
  on a failed health check.
- Manual deploy and pinned rollback use the same script:
  `sudo portfolio-deploy` or `sudo portfolio-deploy --tag vX.Y.Z`.
- Public traffic enters through Cloudflare Tunnel to Caddy's loopback listener
  and then to the loopback Node SSR service. The host has no public listener
  and no port forward.

## Current scope

The portfolio is stateless: content lives in Git and there is no runtime
database. PostgreSQL, Prometheus, Grafana, Loki, OpenBao, and backup automation
are not installed. See [Host baseline](06-host-baseline.md) and
[RB-001](../runbooks/01-deploy-service.md).
