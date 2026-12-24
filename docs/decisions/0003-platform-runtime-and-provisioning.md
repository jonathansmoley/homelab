# ADR 0003: Platform runtime, secrets, fallback, and provisioning split

- **Status:** Accepted
- **Date:** 2026-12-23
- **Deciders:** jsmoley
- **Tracking:** [homelab #30](https://github.com/jonathansmoley/homelab/issues/30),
  [homelab #31](https://github.com/jonathansmoley/homelab/issues/31),
  [homelab #32](https://github.com/jonathansmoley/homelab/issues/32),
  [homelab #4](https://github.com/jonathansmoley/homelab/issues/4),
  [homelab #7](https://github.com/jonathansmoley/homelab/issues/7),
  [homelab #8](https://github.com/jonathansmoley/homelab/issues/8),
  [provisioning #13](https://github.com/jonathansmoley/provisioning/issues/13),
  [provisioning #14](https://github.com/jonathansmoley/provisioning/issues/14),
  [portfolio #40](https://github.com/jonathansmoley/portfolio/issues/40),
  [Projects board #3](https://github.com/users/jonathansmoley/projects/3)
- **Supersedes:** ADR 0001's container/secret/backup expectations and ADR 0002's
  "private provisioning repo" assumption, plus the rejected design in
  [portfolio PR #39](https://github.com/jonathansmoley/portfolio/pull/39).

## Context

The apex portfolio cutover is complete (`Cloudflare edge -> tunnel -> Caddy on
127.0.0.1:8080 -> Node SSR on 127.0.0.1:4321`) and the 2026-12-22 bare-metal
cleanup removed AdGuard, bridge networking, the host DNS server, and OpenBao.
`docs/architecture/06-host-baseline.md` is the current truth; there is no
Postgres, no container runtime, and no `*.internal` split DNS on the host.

The next goal is a microservice-oriented platform: a shared PostgreSQL instance
with per-service roles, an API, secrets issued just in time, and resource
isolation that coexists with Ollama model execution on the same 30 GiB / 22-core
machine. The host uses nftables with a default-drop input policy, and network
changes are governed by RB-008.

Portfolio PR #39 described Phase 1 PostgreSQL as "completed" and proposed
jsmoley user-scoped quadlets with a plaintext `/etc/portfolio/db-password` seed.
None of that exists on the host and it conflicts with the accepted direction; it
was closed as superseded.

## Decision

| # | Decision |
|---|----------|
| 18 | **Container substrate:** rootless Podman, **system-wide and owned by a dedicated `podman_svc` user** (not `jsmoley`), with subuid/subgid, linger, cgroup v2 delegation, and quadlet-managed units. Services are available system-wide but run under `podman_svc`. |
| 19 | **Resource budgets:** Ollama gets `MemoryHigh=10G`, `MemoryMax=12G` (soft throttle before hard stop). Each container/API gets its own memory/CPU cap, healthcheck, and restart policy; OS and page-cache headroom is reserved. |
| 20 | **OpenBao reintroduced as the secrets authority** on loopback/overlay only. KV v2 holds third-party tokens; PKI issues DB TLS certificates; the database engine issues short-lived, renewable dynamic DB credentials (JIT per-service leases with renewal, not per-SQL-query minting). OpenBao's own listener TLS is self-managed internally; it does **not** replace Caddy or the Cloudflare Tunnel for public TLS. |
| 21 | **No plaintext static DB password seed.** Static `/etc/portfolio/db-password` from PR #39 is rejected; credentials come from OpenBao. |
| 22 | **Shared PostgreSQL:** one instance, separate database and role per service (`portfolio` first), TLS via OpenBao PKI, dynamic credentials via the OpenBao database engine, no host or public port. Local-always and off-host-when-reachable backup/restore must be tested before real data is stored. |
| 23 | **Client-facing outage contract:** no markdown fallback. Serve a branded 503/unavailable page and granular per-component outage messages in the portfolio UI when the API/DB is degraded; use tight timeouts, a circuit breaker, and `no-store` on errors. External upstream data is ingested asynchronously into Postgres, never fetched synchronously on a user request. |
| 24 | **Provisioning repo holds both toolchains, cleanly separated:** `ansible/` for host OS/baseline convergence and `tofu/` for infrastructure resources (shared Podman networks/volumes/containers, Postgres DBs/roles/grants, OpenBao mounts/policies/auth/PKI, Cloudflare DNS where needed). Separate gated workflows: plan by default, explicit `confirm_apply=APPLY` for apply. Local encrypted OpenTofu state initially; no state or secrets in git. Dispatch remains a convenience on the self-hosted runner; the local CLI is the break-glass fallback. |
| 25 | **Steady-state package policy:** NetBird version pinning removed from `network_guard` (provisioning #12, `0b96b3a`); updates follow normal OS policy. Emergency pinning is a documented manual break-glass action. The RB-008 dead-man helper/timer stays. |
| 26 | **Network and firewall changes stay local/console**, never dispatched from CI; RB-008 dead-man timer, second verified session, and console break-glass remain mandatory. |
| 27 | **Planning and docs split:** GitHub Projects v2 is the kanban/planning surface; the `homelab` repo is narrowed to durable artifacts (ADRs, architecture, runbooks). Work status lives in issues/PRs/board, not in docs. Any PR that changes behavior must update the relevant docs as part of the same PR. |
| 28 | **Observability stays rough for now:** health endpoints, journald, and Caddy JSON logs until Prometheus/Grafana/Loki are introduced in a later phase. |

## Consequences

**Positive**

- One shared, budgeted container substrate supports multiple services without
  Docker's root daemon or nftables/iptables rewriting, and without k3s overhead
  on a single host that also runs Ollama.
- OpenBao gives short-lived DB credentials, centralized third-party tokens, and
  PKI-issued DB TLS without baking static secrets into host files.
- Clear separation of Ansible (OS) and OpenTofu (infra) avoids version-bump PR
  toil for ordinary package updates while keeping infra declarative.
- Moving planning to GitHub Projects cuts status-churn commits in `homelab`.

**Negative, accepted**

- OpenBao unseal is an availability dependency on boot; manual unseal with
  offline Shamir shares must be documented and rehearsed (RB / #31).
- Rootless UID mapping under `podman_svc` requires consistent ownership on
  host-mounted volumes.
- OpenTofu state is sensitive even when encrypted locally; a remote backend is
  a later improvement.
- A single shared Postgres instance is a single point of failure until restore
  is tested and off-host backups are reachable.
- Client-facing degradation is explicit (503 + component messages) rather than
  serving stale content; the portfolio must handle those states in the UI.

## Rejected alternatives

- **jsmoley user-scoped rootless Podman quadlets** (PR #39): ties platform
  services to the interactive user's session and UID mapping.
- **Rootful Docker:** persistent root daemon and firewall/nftables interference
  on a default-drop host.
- **Kubernetes (k3s/k0s):** control-plane, CNI, storage, and upgrade overhead
  not justified on one 30 GiB host running Ollama.
- **Static plaintext DB password seed:** unacceptable secret custody; replaced
  by OpenBao dynamic credentials.
- **Markdown/static fallback content:** misleads users about live state;
  replaced by 503 + granular outage messaging.
- **Trello for planning:** disconnects planning from repo issues/PRs.
