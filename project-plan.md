# Self-Hosted Developer Platform

## Project Overview

### Objective

Build a self-hosted developer platform on a Debian/Proxmox host that provides
core services and a quick, disposable environment for developing, testing, and
running projects.

### Primary Application

The portfolio website proves the platform end-to-end.

- **Current state:** Static site served by a Cloudflare Worker.
- **Target state:** Dynamic application backed by the platform PostgreSQL
  service and published through Cloudflare Tunnel and Caddy.
- **Placement:** A Proxmox-managed project environment, separate from the
  host-level core services.

---

## Success Criteria

I should be able to demonstrate:

- Secure remote access using NetBird, with no public SSH
- Core services installed directly on the Debian host and managed by systemd
- Internal DNS through AdGuard Home
- Internal routing and HTTPS termination through Caddy
- Public access through Cloudflare Tunnel
- Proxmox environments that can be quickly created for projects, development,
  and testing
- A Docker-based portfolio deployment in a Proxmox project environment
- CI/CD automation over NetBird and the Proxmox API/management path
- Metrics collection (Prometheus)
- Centralized logging (Loki)
- Documentation and operational runbooks

---

## Target Architecture

```text
Local LAN (vmbr0) ── Debian / Proxmox host
                       ├── Host-level systemd-managed services
                       │   ├── AdGuard Home
                       │   ├── OpenBao
                       │   ├── Caddy
                       │   ├── PostgreSQL
                       │   ├── Prometheus
                       │   ├── Grafana
                       │   ├── Loki
                       │   └── Cloudflare Tunnel
                       ├── NetBird peer / subnet router
                       └── Proxmox
                           ├── private dev network
                           └── private prod network

NetBird hosted management coordinates authorized peers; the Debian host
advertises required project subnets for private routing. AdGuard handles internal
DNS; Caddy handles internal routing and public HTTPS ingress from Cloudflare
Tunnel.

GitHub Actions ── NetBird ── Debian/Proxmox host and project environments
```

Core services run directly on the Debian host OS as systemd-managed services,
not inside Proxmox-managed guests. Docker and Podman are deferred on the host
while its firewall design is resolved. Proxmox remains the fast provisioning
layer for isolated project workloads; Docker may be used inside project VMs,
not nested in LXCs.

Detailed diagrams and the full technical design live in `docs/`.

---

## MVP Scope

### Infrastructure

#### Debian / Proxmox

**Responsibilities:** Run native systemd-managed core services on the host OS
and provide Proxmox-managed environments for projects, development, and testing.

**Deliverables:**
- Stable Debian/Proxmox host
- Host systemd platform-service zone and separate Proxmox private networks for
  dev and prod
- Host `nftables` policy and outbound NAT for project environments
- Documented Proxmox guest provisioning; reusable templates can be added later
- Proxmox backups for project environments
- Protected backups for host service configuration, unit overrides, and data

#### Host platform services

Install platform/core services directly on the host and manage them with
systemd:

- AdGuard Home
- OpenBao
- Caddy
- PostgreSQL
- Prometheus
- Grafana
- Loki
- Cloudflare Tunnel

Use service-specific users where supported, explicit listener addresses,
documented configuration and data paths, and tested startup/backup procedures.
Docker and Podman are not used on the host for now. Project VMs may use Docker
for application workloads.

### Remote Access

#### NetBird

**Responsibilities:** Private remote administration and access to the project
networks.

**Requirements:**
- Use current NetBird-hosted management/control plane
- Install the NetBird peer on the Debian host
- Advertise only required project subnets through the host
- Authorize the dev laptop as the operator peer; do not grant the desktop
  operator access unless explicitly needed
- Replace broad/default access only after a narrower policy has been tested
- SSH and management access remain private; no public SSH

### Internal DNS

#### AdGuard Home

**Responsibilities:** Internal DNS and service discovery for host services
and project environments.

Example records:
```text
openbao.internal
grafana.internal
prometheus.internal
app.internal / www.internal
db.internal
```

AdGuard Home listens for project DNS on the private dev and prod bridges only.
The host LAN is not an allowed DNS client network; local-LAN access to AdGuard,
host services, and project networks is blocked.

### Reverse Proxy and Public Access

#### Caddy

**Responsibilities:** Internal reverse proxy/routing and HTTPS termination.
Public traffic arrives through Cloudflare Tunnel; no public host ports are
opened.

#### Cloudflare Tunnel

Runs as a systemd-managed host service and forwards public requests to Caddy.
Caddy routes to the portfolio application in its Proxmox project environment.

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
- Host service, Proxmox guest, and application metrics

#### Grafana
- Infrastructure, project environment, and portfolio dashboards

#### Loki
- Centralized logs from host services, project workloads, and project
  environments

---

## Application

### Portfolio Website

**Migration path:**
1. Keep the Cloudflare Worker live during development.
2. Create a Proxmox project environment and deploy the dynamic application as
   a Docker workload.
3. Connect it to host PostgreSQL and OpenBao over the private network.
4. Route public traffic from Cloudflare Tunnel through Caddy to the project
   environment.
5. Document cut-over and rollback.

---

## CI/CD Pipeline

### GitHub Actions Workflow

```text
Push / PR → Lint → Test → Build Docker image
         → Authenticate/connect over NetBird
         → Deploy to the project environment
         → Health check
```

**Primary path:** GitHub Actions joins the NetBird network and reaches the
Proxmox host and authorized project subnet. Use the Proxmox API for environment
lifecycle and SSH/appropriate deployment tooling for application rollout.

**Development:** Use the local workstation over NetBird and spin up isolated
Proxmox environments as needed.

---

## Schedule

### Week 1: Foundation

**Current baseline:** SSH and the Proxmox UI are reachable over NetBird;
direct LAN reachability has not been tested with NetBird disconnected.
Proxmox firewalling and the private dev/prod bridges are configured. AdGuard
Home is running as a systemd service with DNS listeners on the private bridges
and its admin UI on loopback. Host-originated DNS queries to both listeners
succeed; guest-side DNS and egress tests are deferred until the first project
guest. The host nftables input policy permits DNS on the private bridges but
not `vmbr0`; forwarding permits guest egress through `vmbr0` while blocking
RFC1918 destinations, and NAT covers both guest subnets. Inter-bridge
forwarding remains blocked. Stale `vmbr1`, Tailscale, broad container-bridge,
and obsolete NAT rules have been removed. The nftables systemd stop action
flushes the complete ruleset, so do not stop or restart that service while
Proxmox firewalling is active. Docker and Podman are not installed on the host.

- [x] Debian and Proxmox are installed; `vmbr0` is configured
- [x] Host NetBird peer is connected and SSH over NetBird works
- [x] Keep `vmbr0` unchanged; configure separate private Proxmox networks for
      dev and prod, with systemd-managed host services as the platform zone
- [x] Inspect existing LAN, NetBird, and VPN routes for subnet overlap;
      Docker and Podman are not installed on the host
- [x] Configure host firewall policy and outbound NAT using a staged change
      with a tested rollback path; guest-side tests are deferred until the
      first project guest
- [x] NetBird hosted management is in use
- [x] Create and test scoped operator access for the dev laptop; desktop
      access to SSH and the Proxmox UI is denied when the broad default policy
      is disabled
- [ ] Confirm SSH is key-only and not exposed through public port forwarding
- [ ] Verify local-LAN isolation from a LAN-side test device with NetBird
      disconnected
- [x] Defer reusable Proxmox templates; not needed for this phase

**Week 1 Deliverable:** Working host, a safe remote-access baseline, and a
reviewed plan for private project networks. Guest templates are deferred.

### Week 2: Core Platform Services

- [ ] Establish systemd service conventions, users, configuration/data paths,
      and recovery procedures for host services
- [x] Install AdGuard Home as a host service and bind DNS to the private dev
      and prod bridges, excluding the host LAN
- [ ] Configure internal DNS records and verify DNS from a project guest
- [ ] Install OpenBao as a host service and configure secret storage/recovery
- [ ] Install PostgreSQL on the host; configure multiple databases/roles and
      backups
- [ ] Install Caddy as a host service for internal routes and HTTPS
- [ ] Install Prometheus, Grafana, and Loki as host services
- [ ] Install Cloudflare Tunnel as a host service to Caddy; verify no public
      host ports
- [ ] Configure persistent host data and backup/restore procedures

**Week 2 Deliverable:** Operational systemd-managed core services on the host.

### Week 3: Application and CI/CD

- [ ] Configure GitHub Actions workflow and NetBird access
- [ ] Create a Proxmox project environment for the portfolio
- [ ] Build and deploy the portfolio as a Docker workload
- [ ] Connect to PostgreSQL and OpenBao
- [ ] Route public traffic through Cloudflare Tunnel and Caddy
- [ ] Add application metrics and logs
- [ ] Document Cloudflare Worker cut-over and rollback

**Week 3 Deliverable:** Working portfolio deployment through the platform.

### Week 4: Documentation and Presentation

- [ ] Finalize high-level, networking, deployment, and observability diagrams
- [ ] Keep `docs/design.md` aligned with implementation decisions
- [ ] Complete deploy, secrets, backup/restore, project-environment recovery,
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

- [ ] Core services run reliably as systemd-managed native services on the
      Debian host OS; Docker/Podman remain deferred on the host
- [ ] NetBird provides private access to the host and authorized project networks
- [ ] Local LAN cannot access AdGuard, host management, or project networks;
      verify from a LAN-side test device
- [ ] Guest DNS and outbound internet access are verified from a project guest
- [ ] Proxmox project environments can be quickly provisioned and recovered
- [ ] Cloudflare Tunnel publishes the portfolio through Caddy without public
      host ports
- [ ] Portfolio is functional, uses PostgreSQL, and retrieves secrets from
      OpenBao
- [ ] Metrics and logs appear in Grafana/Loki
- [ ] CI/CD deploys over NetBird
- [ ] Core service data and Proxmox project environments have documented
      backups and restore procedures
- [ ] Design docs, diagrams, and runbooks match the implementation

---

## Related Documents

- `docs/design.md` — Technical Design Document
- `docs/architecture/` — Mermaid diagrams
- `docs/runbooks/` — Operational procedures
