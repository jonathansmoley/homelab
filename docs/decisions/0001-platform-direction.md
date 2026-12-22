# ADR 0001: Platform direction after the 2026-12 review

> **Historical record (2026-12-22):** This ADR captures the 2026-12-07
> direction. The cleanup later removed AdGuard Home, dnsmasq, OpenBao,
> Proxmox/PVE, LXC, and the private bridges; `*.internal` split DNS is no
> longer pursued. For current state see
> [Host baseline](../architecture/06-host-baseline.md).


- **Status:** Accepted, partially superseded by
  [ADR 0002](0002-portfolio-first-public-serving.md) — specifically decision
  13's "portfolio stays on the Worker" clause and the immediate sequencing.
- **Date:** 2026-12-07
- **Deciders:** jsmoley
- **Tracking:** Wayfinder map [#1](https://github.com/jonathansmoley/homelab/issues/1)

## Context

The repository described a nine-service self-hosted platform but contained only
documentation. A read-only audit of the live host found the description and the
machine had drifted in both directions:

- Three abandoned layers remained in place: a half-removed Proxmox install, a
  disabled Tailscale install, and Podman with no containers.
- Two private bridges were down with no carrier and existed only as address
  anchors, with a NAT table, dead firewall branches and a flapping subnet route
  to match.
- Some documented work was already done (the `*.internal` sites), and some
  documented work did not exist (PostgreSQL, observability, backups).
- No configuration was in Git, and no backup tooling was installed.
- The hardware was almost entirely idle: 30 GiB of RAM with about 1.3 GiB used,
  and a 443 GiB root at 5%.

The cost driver is operator attention, not capacity. Each service implicitly
requires a listener, a service account, a unit, a config, a data path, a firewall
rule, a reverse-proxy site, a DNS name, a backup and a runbook — around a dozen
hand-made surfaces, none reviewed, none reproducible.

## Decision

The platform direction is recorded in the register below. Detail and open work
live on the wayfinder map; this record keeps the decisions themselves stable.

| # | Decision |
|---|----------|
| 1 | The next effort produces a target-state spec and an ordered migration plan. It does not rebuild the host. |
| 2 | The platform's purpose is a homelab jump point and daily driver that hosts the portfolio, with learning as a real goal. |
| 3 | "Simpler" means fewer manual steps and boring, bundled defaults. |
| 4 | The host is cleaned up in place. No reinstall, no Proxmox. |
| 5 | The network collapses to one overlay address. The private bridges, subnet route and NAT table go; AdGuard owns `:53`; the overlay resolver moves to loopback. |
| 6 | Configuration is managed with Ansible. Debian packages first, Quadlet for what has no package, Compose for local development only. |
| 7 | Wave 1 services: NetBird, Caddy, AdGuard, PostgreSQL, cloudflared, the portfolio, Ollama and restic. |
| 8 | Secrets are encrypted with SOPS and age. |
| 9 | Backups run to a local repository every time, and copy off-host when the second box is reachable. The off-host copy is best-effort and never fails the job. |
| 10 | The host, its services and the tunnel are codified. Cloudflare DNS and overlay policy stay documented and manual. |
| 11 | NetBird stays for wave 1. Its DNS coupling is fixed rather than the transport replaced. Tailscale is pruned. |
| 12 | Bare WireGuard and other overlays are evaluated in a bounded spike, as evidence for a later decision. |
| 13 | This repository is public: no secrets, no public addresses, no credentials. |

## Consequences

**Positive**

- Every piece of host state gets a declared home in Git, and convergence is
  testable by re-running the playbook.
- The single-address network removes the class of bug caused by two dead
  interface anchors.
- The backup design still works when the second box is off, which is its normal
  state.

**Negative, accepted**

- Ansible on one host is overhead relative to a shell script. It is accepted
  because the goal is reviewable, repeatable configuration rather than the
  fewest lines.
- In-place cleanup leaves state that cannot be proven absent. The prune pass and
  the fresh-host check are the mitigation, not a guarantee.
- The local backup repository shares a disk with the source data. It is a fast
  restore cache, not durability. Only the off-host copy counts as a backup.
- Wave 1 keeps a hosted overlay control plane.

**Follow-ups**

- Observability and dynamic secrets (OpenBao) are deferred modules.
- Append-only off-host backups and a second off-site copy are deferred hardening.
- The ordered ticket graph is on the map.

## Rejected alternatives

- **Reinstall on a clean base, or NixOS** — too far along, and a declarative OS is
  a larger bet than this platform justifies. Ansible over SSH keeps the option to
  test convergence against a fresh machine.
- **Return to Proxmox with VMs or LXC** — the hypervisor was already dropped, and
  it adds a layer without removing a manual step.
- **A self-hosted PaaS (Coolify, Dokploy, Komodo)** — a second control plane and
  its own database for one host.
- **Terraform or OpenTofu for the host** — deferred. Provisioning a machine that
  already exists is not the problem; configuration drift is.
- **Ansible as "future work" while hand-building** — superseded by decision 6.
- **Ansible Vault for all secrets** — it only helps the playbook layer, while
  services need secrets at runtime. SOPS + age covers both and bridges to
  OpenBao later.
