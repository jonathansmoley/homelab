# Self-Hosted Developer Platform

> **Note (2026-12-08):** the scope and schedule below predate the December 2026
> direction review and no longer hold. See
> [`docs/decisions/0002-portfolio-first-public-serving.md`](docs/decisions/0002-portfolio-first-public-serving.md)
> for the current milestone and
> [`docs/decisions/0001-platform-direction.md`](docs/decisions/0001-platform-direction.md)
> for the platform direction. The
> [wayfinder map #1](https://github.com/jonathansmoley/homelab/issues/1) holds
> the plan that replaces this one.
>
> **Cleanup note (2026-12-22):** AdGuard Home, dnsmasq, OpenBao, Proxmox/PVE,
> LXC, and the private bridges have been removed. See
> [`docs/architecture/06-host-baseline.md`](docs/architecture/06-host-baseline.md)
> for the current bare-metal baseline.

## Project Overview

### Objective

Build a self-hosted developer platform on a bare-metal Debian host. Run core
services natively under systemd and use NetBird for private remote access.

### Primary Application

The portfolio website proves the platform end-to-end.

- **Current state:** Static site served by a Cloudflare Worker.
- **Target state:** Dynamic application backed by the host PostgreSQL service
  and published through Cloudflare Tunnel and Caddy.
- **Placement:** On the Debian host, isolated as a dedicated service or
  application container once the host runtime and firewall policy are settled.

---

## Success Criteria

I should be able to demonstrate:

- Secure remote access using NetBird, with no public SSH
- Core services installed directly on the Debian host and managed by systemd
- Internal DNS through AdGuard Home
- Internal routing and HTTPS termination through Caddy
- Public access through Cloudflare Tunnel
- Applications deployed directly on Debian as systemd services or approved
  host-level containers
- CI/CD automation over NetBird and SSH
- Metrics collection (Prometheus)
- Centralized logging (Loki)
- Documentation and operational runbooks

---

## Target Architecture

```text
Internet ── Cloudflare Tunnel ── Caddy ── host applications
                                  │
NetBird peers ── NetBird route ──┼── Debian 13 host services
                                  │   ├── AdGuard Home
                                  │   ├── OpenBao
                                  │   ├── Ollama
                                  │   ├── PostgreSQL
                                  │   ├── Prometheus / Grafana / Loki
                                  │   └── application workloads
                                  └── nftables (host firewall)

AdGuard split DNS resolves *.internal to the host's NetBird address.
NetBird-hosted management coordinates peers; the host advertises the required
private route. Caddy binds only to approved private addresses and routes
internal HTTPS names to loopback-bound services.

GitHub Actions ── NetBird ── Debian host (SSH/deployment)
```

Core services run directly on Debian under systemd. Ollama is loopback-only
behind Caddy, running under a dedicated service user with Intel iGPU access and
systemd resource limits. Caddy serves internal HTTPS over NetBird and the
private bridge interfaces, while the host LAN is excluded. Its internal CA is
trusted on the operator workstation. Application container use remains a
separate decision and must fit the host firewall design.

Detailed diagrams and the full technical design live in `docs/`.

---

## MVP Scope

### Infrastructure

#### Debian host

**Responsibilities:** Run the native systemd-managed platform services and
host applications on bare-metal Debian.

**Deliverables:**
- Stable Debian 13 host with NetBird remote access
- Host `nftables` policy that denies local-LAN ingress and permits only
  documented NetBird service flows
- Documented systemd service deployment and recovery
- Protected backups for host service configuration, unit overrides, and data

#### Host platform services

Install platform/core services directly on the host and manage them with
systemd:

- AdGuard Home
- OpenBao
- Ollama
- Caddy
- PostgreSQL
- Prometheus
- Grafana
- Loki
- Cloudflare Tunnel

Use service-specific users where supported, explicit listener addresses,
documented configuration and data paths, and tested startup/backup procedures.
Service web UIs bind to loopback and are exposed through Caddy only when
explicitly configured. Ollama is bound to loopback with documented systemd
resource limits and Intel iGPU acceleration.

### Remote Access

#### NetBird

**Responsibilities:** Private remote administration and access to approved
host services.

**Requirements:**
- Use current NetBird-hosted management/control plane
- Install the NetBird peer on the Debian host
- Advertise only the required private route through the host
- Authorize the dev laptop as the operator peer; do not grant the desktop
  operator access unless explicitly needed
- Replace broad/default access only after a narrower policy has been tested
- SSH and management access remain private; no public SSH

### Internal DNS

#### AdGuard Home

**Responsibilities:** Split DNS and service discovery for authorized NetBird
peers and host services.

Example records:
```text
openbao.internal
adguard.internal
ollama.internal
grafana.internal
prometheus.internal
app.internal / www.internal
db.internal
```

AdGuard DNS listens on the approved private host addresses, excluding the LAN
and NetBird's local DNS listener address. NetBird split DNS sends the
`internal` domain to AdGuard over an authorized private route. A wildcard DNS
rewrite points `*.internal` to the host's NetBird address; Caddy site blocks
must exist for each HTTPS service name. The current Caddy site is
`ollama.internal`; OpenBao and AdGuard dashboard sites remain to be added
after their local listener ports are confirmed.

### Reverse Proxy and Public Access

#### Caddy

**Responsibilities:** Internal reverse proxy/routing and HTTPS termination.
Public traffic arrives through Cloudflare Tunnel; no public host ports are
opened.

#### Cloudflare Tunnel

Runs as a systemd-managed host service and forwards public requests to Caddy.
Caddy routes only deliberately published applications; internal management
sites remain private to NetBird.

### Secrets Management

#### OpenBao

**Responsibilities:** Secret storage, credential management, and secure
application configuration. OpenBao is Vault-compatible and open source.

Examples include database credentials, Cloudflare credentials, and deployment
credentials. The portfolio application retrieves its secrets from OpenBao at
runtime.

### Database

#### PostgreSQL

**Responsibilities:** Persistent storage for the portfolio and other projects.

**Requirements:**
- One PostgreSQL service installed on the Debian host and managed by systemd
- Multiple databases, schemas, and roles as needed
- `pg_dump` backups and a documented restore procedure

### Observability

#### Prometheus
- Host and application metrics

#### Grafana
- Host and portfolio dashboards

#### Loki
- Centralized logs from host services and application workloads

---

## Application

### Portfolio Website

**Migration path:**
1. Keep the Cloudflare Worker live during development.
2. Deploy the application on Debian using an explicitly chosen service runtime.
3. Connect it to host PostgreSQL and OpenBao using scoped local credentials.
4. Route public traffic from Cloudflare Tunnel through Caddy to the application.
5. Document cut-over and rollback.

---

## CI/CD Pipeline

### GitHub Actions Workflow

```text
Push / PR → Lint → Test → Build artifact
         → Authenticate/connect over NetBird
         → Deploy to Debian host
         → Health check
```

**Primary path:** GitHub Actions joins the NetBird network and reaches the
Debian host over SSH for deployment.

**Development:** Use the local workstation over NetBird and develop/test
applications on the host or in an explicitly selected local environment.

---

## Schedule

### Week 1: Foundation

**Current baseline:** Bare-metal Debian 13 host, NetBird peer, and host
`nftables` are in use. Local-LAN ingress is denied. Caddy HTTPS and AdGuard DNS
are allowed only on their specified private/NetBird paths. NetBird split DNS
sends `internal` queries to AdGuard over the advertised private route. AdGuard
DNS binds only to the private bridge addresses. A wildcard `*.internal`
rewrite points to the host's NetBird address. Caddy terminates internal TLS on
approved private interfaces; the Ollama site is configured and verified from
an authorized workstation. The temporary broad NetBird test policy must be
narrowed to the documented operator access before this baseline is considered
complete. Direct LAN isolation testing remains open.

- [x] Install Debian 13 and configure NetBird remote access
- [x] Configure host `nftables` with default-deny local-LAN ingress
- [x] Configure AdGuard DNS listeners on private addresses, excluding LAN and
      NetBird's own local DNS listener
- [x] Configure NetBird split DNS and the `*.internal` rewrite
- [x] Configure Caddy internal TLS and the Ollama reverse-proxy site
- [ ] Replace temporary broad NetBird access with scoped rules for SSH, DNS,
      and HTTPS
- [ ] Verify LAN isolation from a LAN-side test device

### Week 2: Core Platform Services

- [ ] Establish systemd service conventions, users, configuration/data paths,
      and recovery procedures for host services
- [x] Install AdGuard Home, configure private DNS listeners and wildcard rewrite
- [x] Install Caddy and configure internal TLS / Ollama proxy
- [x] Install Ollama as a loopback-only systemd service
- [x] Install OpenBao as a host service
- [ ] Add `openbao.internal` and `adguard.internal` Caddy sites; confirm each
      service's loopback UI/API listener and verify access over NetBird
- [ ] Complete OpenBao initialization, offline recovery-key handling, and
      service access policy
- [ ] Install PostgreSQL on the host; configure multiple databases/roles and
      backups
- [ ] Install Prometheus, Grafana, and Loki as host services
- [ ] Install Cloudflare Tunnel as a host service to Caddy; verify no public
      host ports
- [ ] Configure persistent host data and backup/restore procedures, including
      Caddy internal CA and service overrides

**Week 2 Deliverable:** Operational systemd-managed core services on the host.

### Week 3: Application and CI/CD

- [ ] Configure GitHub Actions workflow and NetBird access
- [ ] Deploy the portfolio directly on the Debian host using an approved runtime
- [ ] Connect the application to PostgreSQL and OpenBao with scoped credentials
- [ ] Route public traffic through Cloudflare Tunnel and Caddy
- [ ] Add application metrics and logs
- [ ] Document Cloudflare Worker cut-over and rollback

**Week 3 Deliverable:** Working portfolio deployment through the platform.

### Week 4: Documentation and Presentation

- [ ] Finalize high-level, networking, deployment, and observability diagrams
- [ ] Keep `docs/design.md` aligned with implementation decisions
- [ ] Complete deploy, secrets, backup/restore, host service recovery,
      application onboarding, and portfolio cut-over runbooks
- [ ] Prepare the project demonstration

**Week 4 Deliverable:** Publicly presentable engineering project.

---

## Explicitly Out of Scope (v2)

- Kubernetes / Nomad / Consul / service mesh
- Full Terraform / declarative IaC
- High availability or multi-node clusters
- Distributed databases
- OpenTelemetry distributed tracing
- Self-hosted GitHub runner as the primary deploy path

---

## Definition of Done

- [ ] Core services run reliably as systemd-managed native services on Debian
- [ ] NetBird provides private access to authorized host services
- [ ] Local LAN cannot access AdGuard or host management;
      verify from a LAN-side test device
- [ ] Cloudflare Tunnel publishes the portfolio through Caddy without public
      host ports
- [ ] Portfolio is functional, uses PostgreSQL, and retrieves secrets from OpenBao
- [ ] Metrics and logs appear in Grafana/Loki
- [ ] CI/CD deploys over NetBird
- [ ] Core service data has documented backups and tested restore procedures
- [ ] Design docs, diagrams, and runbooks match the implementation

---

## Related Documents

- `docs/design.md` — Technical Design Document
- `docs/architecture/` — Mermaid diagrams
- `docs/runbooks/` — Operational procedures
