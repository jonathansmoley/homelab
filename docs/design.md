# Technical Design Document

**Project:** Self-Hosted Developer Platform
**Status:** Superseded pending rewrite — see note below.

> **Note (2026-12-08):** this document lags the live host in both directions and
> is scheduled for replacement. The decisions that supersede it live in
> [`decisions/0001-platform-direction.md`](decisions/0001-platform-direction.md)
> and [`decisions/0002-portfolio-first-public-serving.md`](decisions/0002-portfolio-first-public-serving.md).
> The current milestone is serving the portfolio publicly; the rewrite is tracked
> on the [wayfinder map #1](https://github.com/jonathansmoley/homelab/issues/1).
>
> **Cleanup note (2026-12-22):** AdGuard Home, dnsmasq, OpenBao, Proxmox/PVE,
> LXC, and all private bridges were removed. The current host baseline is
> [`docs/architecture/06-host-baseline.md`](architecture/06-host-baseline.md);
> the rest of this document is historical target design.

---

## Documentation Principles

- Every service must have a documented recovery path.
- Diagrams live in version control and are updated with architecture changes.
- Keep operational runbooks and design documentation aligned with the running
  system.

## 1. Overview

### Purpose

Build a self-hosted developer platform on bare-metal Debian 13. Core services
are installed directly on the host and managed by systemd. The Debian host is
also the target for application workloads; any container runtime remains
subject to firewall review.

### Primary Application

The portfolio website demonstrates the platform end-to-end. The target is a
dynamic application using host PostgreSQL and OpenBao, deployed on the Debian
host and published through Caddy and Cloudflare Tunnel.

### Scope (MVP)

In scope:

- NetBird remote access and subnet routing
- Host-level systemd-managed services: AdGuard Home, OpenBao, Ollama, Caddy,
  PostgreSQL, Prometheus, Grafana, Loki, and Cloudflare Tunnel
- Host-based application development and deployment
- Internal split DNS and routing; Cloudflare Tunnel public ingress
- GitHub Actions CI/CD over NetBird
- Metrics, centralized logging, backup and recovery documentation

Out of scope:

- Kubernetes, Nomad, Consul, or service mesh
- High availability or multi-node clusters
- Full Terraform / declarative IaC
- Complex authentication or multi-tenancy

## 2. Requirements

### Functional Requirements

| ID    | Requirement                                                                                                    | Priority |
| ----- | -------------------------------------------------------------------------------------------------------------- | -------- |
| FR-1  | Secure remote administration of the Debian host without public SSH                                           | Must     |
| FR-2  | Centralized secret storage and retrieval through OpenBao                                                       | Must     |
| FR-3  | Internal split DNS through AdGuard Home for host services and authorized peers                                    | Must     |
| FR-4  | Internal routing through Caddy and public ingress through Cloudflare Tunnel                                    | Must     |
| FR-5  | Deploy host applications through a documented, repeatable service lifecycle                                    | Must     |
| FR-6  | Build, test, and deploy the portfolio on the Debian host                                                       | Must     |
| FR-7  | Collect and visualize host-service and application metrics                                                     | Must     |
| FR-8  | Aggregate platform and application logs                                                                       | Must     |
| FR-9  | Persist portfolio data in PostgreSQL                                                                           | Must     |
| FR-10 | Document and test backup, restore, and recovery procedures                                                     | Must     |

### Non-Functional Requirements

| ID    | Requirement                                                     | Notes                                               |
| ----- | --------------------------------------------------------------- | --------------------------------------------------- |
| NFR-1 | Management access uses NetBird; no public SSH                   | NetBird-hosted management/control plane             |
| NFR-2 | Secrets are not committed to Git                                | OpenBao is the source of truth                      |
| NFR-3 | Services restart after host reboot                               | systemd units |
| NFR-4 | Documentation is sufficient to operate and recover the platform | Design, diagrams, and runbooks                      |
| NFR-5 | Keep the MVP feasible for one operator                          | Prefer distro packages and simple systemd units      |

### Constraints

- Single bare-metal Debian 13 host
- Core services and applications run on the Debian host OS
- Limited hardware resources; measure and document them
- A public domain, Cloudflare account, and GitHub account are available
- The current portfolio is a static Cloudflare Worker; migration is deliberate

## 3. System Architecture

```mermaid
flowchart TB
    Internet((Internet))
    CF[Cloudflare]
    NB[NetBird hosted management]
    Remote[Authorized remote peers]
    GH[GitHub]
    GHA[GitHub Actions]

    subgraph Host["Bare-metal Debian 13 host"]
        NetBird[NetBird peer / route advertiser]
        subgraph Core["Host services - systemd"]
            AGH[AdGuard Home]
            Bao[OpenBao]
            Ollama[Ollama]
            Caddy[Caddy]
            PG[(PostgreSQL)]
            Prom[Prometheus]
            Grafana[Grafana]
            Loki[Loki]
            Tunnel[Cloudflare Tunnel]
        end
        App[Host application workloads]
    end

    NB -. peer coordination .-> NetBird
    NB -. peer coordination .-> Remote
    Remote -->|Split DNS and HTTPS| NetBird
    GH --> GHA
    GHA -->|NetBird / SSH| Host
    Internet --> CF
    CF -->|Tunnel ingress| Tunnel
    Tunnel --> Caddy
    Caddy --> Ollama
    Caddy --> Bao
    Caddy --> AGH
    Caddy --> App
    App --> PG
    App -.->|Fetch secrets| Bao
    Prom --> Core
    Prom --> App
    Prom --> Grafana
    Loki --> Grafana
```

### Component Responsibilities

| Component          | Location                    | Primary Responsibilities                                   |
| ------------------ | --------------------------- | ---------------------------------------------------------- |
| Debian host        | Single physical host        | Native platform services and application workload lifecycle |
| NetBird peer       | Debian host                 | Private remote access and route advertisement for authorized peers |
| NetBird management | NetBird-hosted              | Peer management and network coordination                   |
| AdGuard Home       | Debian host / systemd       | Split DNS on private listeners; no host-LAN listener |
| OpenBao            | Debian host / systemd       | Secret storage and credentials                             |
| Ollama             | Debian host / systemd       | Local inference API; loopback-only upstream                |
| Caddy              | Debian host / systemd       | Internal HTTPS reverse proxy                               |
| PostgreSQL         | Debian host / systemd       | Shared database service with multiple databases/roles      |
| Prometheus         | Debian host / systemd       | Metrics collection and storage                             |
| Grafana            | Debian host / systemd       | Dashboards and visualization                               |
| Loki               | Debian host / systemd       | Log aggregation                                            |
| Cloudflare Tunnel  | Debian host / systemd       | Public ingress to Caddy without public host ports          |
| Portfolio          | Debian host                 | Application demonstrating the platform                     |
| GitHub Actions     | External                    | Build, test, and deployment automation                     |

The core services are native host processes managed by systemd. Ollama,
OpenBao, and AdGuard admin interfaces are intended to remain bound to loopback
behind Caddy. Caddy is exposed only on approved private interfaces.

Detailed diagrams live in `docs/architecture/`.

## 4. Networking

### Interfaces, Subnets, and Isolation

- Local-LAN ingress to host services is denied by host `nftables`.
- Bind host platform services only to the required addresses; avoid wildcard
  listeners where a service should not be reachable on every interface.
- AdGuard DNS listens on the private bridge addresses, excluding LAN and the
  NetBird local DNS listener address.
- NetBird advertises the required private route and split DNS sends the
  `internal` domain to AdGuard through that route.
- A wildcard `*.internal` rewrite points to the host's NetBird address.
  Caddy has a private HTTPS site for `ollama.internal`; additional names need
  explicit Caddy sites and verified loopback upstreams.
- Host `nftables` denies local-LAN ingress and permits only explicit NetBird
  service flows. There is no LAN DNS exception.
- Keep each service's listener and firewall allowance aligned; open no service
  port until its authorized clients and route are documented.
- Make remote firewall changes with syntax validation, a fresh backup, a
  tested timed rollback, and a verified second NetBird session.
- NetBird is installed on the Debian host and uses hosted management. It
  advertises the private route required for DNS access.
- Split DNS directs `internal` requests to AdGuard. Peer policies must be
  scoped to approved DNS, SSH, and HTTPS access; temporary broad test policies
  are not the target state.
- No public SSH or direct public management ports are exposed.

### Internal DNS and Routing

- AdGuard's `*.internal` rewrite resolves names to the host's NetBird address
  for authorized NetBird peers. The LAN is not an allowed DNS client network.
- Caddy site blocks select the loopback upstream for each service.
- `ollama.internal` is configured; `openbao.internal` and `adguard.internal`
  still need Caddy sites after confirming the UI/API listener addresses.
- When proxied, OpenBao should advertise its internal HTTPS URL so clients and
  redirects do not fall back to a loopback or raw host address.
- Keep each admin UI bound to loopback; confirm the actual listener before
  configuring its Caddy upstream. Clients use Caddy over NetBird after its
  site and policy are configured.
- Caddy starts after NetBird and binds only to approved private interfaces.
  The operator workstation trusts Caddy's internal CA root certificate.

### Zone Access Policy

Inter-zone routing is default-deny. Add only the flows required by the
workload:

| Source | Destination | Permitted purpose |
|--------|-------------|-------------------|
| Local LAN | Debian host services | No access |
| NetBird admin peers | Debian host | SSH, scoped to approved peers |
| NetBird operator peers | Host platform services | Private UIs/APIs explicitly needed |
| NetBird peers | AdGuard | Split DNS over TCP/UDP 53 through approved route |
| NetBird peers | Caddy | HTTPS to explicitly configured internal sites |
| Caddy | Ollama; OpenBao and AdGuard UI after setup | Loopback reverse-proxy upstreams |
| Host applications | OpenBao, PostgreSQL | Application-scoped local access |
| Host Prometheus | Host services | Metrics scrape ports only |

These are intended flows; each must be confirmed against live listeners and
firewall rules. Temporary broad NetBird access must be replaced with scoped
policy before the design is considered complete.

### Public Exposure

- Cloudflare Tunnel runs as a systemd-managed service on the Debian host and
  forwards public requests to Caddy. No public ports are opened on the host.
- Caddy terminates public HTTPS and routes only explicitly published host
  applications.
- Other services remain private unless intentionally published through Caddy.

### Traffic Flow Principles

1. Local LAN → host services: denied.
2. Authorized peer → NetBird split DNS → AdGuard.
3. Authorized peer → NetBird HTTPS → Caddy → loopback service.
4. Public client → Cloudflare Tunnel → Caddy → explicitly public application.
5. GitHub Actions → NetBird → host SSH and authorized deployment targets.

See [Networking & traffic flows](architecture/02-networking.md).

## 5. Security Model

### Trust Boundaries

- **Internet** → untrusted
- **Cloudflare Tunnel** → public ingress to explicitly routed services
- **NetBird peers** → authenticated private network; access limited by policy
- **Local LAN** → no access to host services
- **NetBird peers** → scoped access to approved host services
- **OpenBao** → root of trust for application secrets

### Key Controls

| Control              | Implementation                                                                                             |
| -------------------- | ---------------------------------------------------------------------------------------------------------- |
| Remote access        | NetBird-hosted management, host peer, subnet route, and access policies                                    |
| Secrets              | OpenBao; applications retrieve only required secrets                                                       |
| Network segmentation | Host `nftables` and scoped NetBird policies |
| Public exposure      | Cloudflare Tunnel to Caddy; no public host ports                                                           |
| Least privilege      | Restrict service users, SSH deployment credentials, and service credentials                                |
| Recovery             | Protected host service config/data, PostgreSQL dumps, offline OpenBao recovery keys                         |

Co-locating platform services and applications on one host is a deliberate
MVP tradeoff: a host failure affects the whole platform. Protect host data
and keep tested backups off-host where possible.

## 6. Deployment Strategy

### Placement

- Core platform services are installed directly on the Debian host and managed
  by systemd. Prefer Debian packages where suitable; use vendor packages or
  binaries with documented systemd units otherwise. Host containers remain
  deferred until the firewall design is revisited.
- Applications run directly on Debian under systemd or a separately approved
  host container runtime.
- The portfolio is deployed to the Debian host; its final runtime is still to
  be selected.

### Core Service Lifecycle

- Keep non-secret service configuration and unit overrides documented in the
  platform repository; keep secrets and Caddy's CA private key out of Git.
- Persist service state in documented host paths with service-appropriate
  ownership and permissions.
- Back up Caddy's internal CA securely; operator workstations trust its root
  certificate for private HTTPS sites.
- Enable services at boot and document upgrade, rollback, and recovery steps.
- Do not grant application workloads privileged host access.

### CI/CD

```text
Push / PR
  → Lint and test
  → Build deployment artifact
  → Authenticate to NetBird network
  → Deploy to Debian host over SSH
  → Health check
```

GitHub Actions uses NetBird for private network access and scoped deployment
SSH credentials. Do not add a persistent self-hosted runner until there is an
operational need and an explicit threat model.

### Application Lifecycle

- Portfolio source and deployment artifact are built through CI.
- Runtime configuration and secrets come from OpenBao.
- Caddy routes traffic to the host application.
- Rollback restores a known-good release and, when needed, PostgreSQL data.

## 7. Observability

### Metrics

Prometheus collects Debian host-service and application metrics. Grafana
dashboards cover host health and portfolio performance.

### Logging

Loki aggregates host systemd journal logs and application logs. Avoid shipping
secrets or sensitive payloads in logs.

### Principles

- Keep observability services as systemd-managed host services for now.
- Make dashboards and log queries reproducible from documentation.
- Monitor the health of the host and the core services as well as workloads.

## 8. Backup and Recovery

### Host Core Services

- Back up host service configuration, systemd unit overrides, and persistent
  data to protected storage.
- Include `/etc/caddy/Caddyfile`, Caddy service overrides, the Caddy internal
  CA state under `/var/lib/caddy/`, and service-specific overrides such as the
  Ollama systemd drop-in. Keep CA private keys and secret-bearing configs
  protected and out of Git.
- Ollama runs as its dedicated service user with Intel iGPU access. Its
  systemd drop-in caps memory at 8 GiB, disables service swap, limits loaded
  models and parallel requests to one, and enables the configured Vulkan,
  iGPU, flash-attention, quantized KV-cache, and context settings. The drop-in
  is `/etc/systemd/system/ollama.service.d/override.conf`.
- PostgreSQL logical backups use `pg_dump` against the host PostgreSQL service.
- Store OpenBao unseal/recovery keys offline and back up its storage data
  according to the selected backend's recovery procedure.

### Recovery Objectives

- Restore core host services and their persistent data after host-level
  service or data failure.
- Restore PostgreSQL to a known-good state.
- Restore the Debian host services and redeploy applications from source or
  verified artifacts.

Every procedure must have a corresponding runbook and be tested.

## 9. Tradeoffs

| Decision               | Chosen Approach                                       | Alternatives Considered                   | Rationale                                                            |
| ---------------------- | ----------------------------------------------------- | ----------------------------------------- | -------------------------------------------------------------------- |
| Remote access          | NetBird-hosted management with split DNS             | Tailscale, self-hosted NetBird management | Hosted management avoids operating a control plane |
| Service placement      | Native systemd-managed services on Debian host        | Containers / separate service host         | Simple initial deployment with explicit listeners                    |
| Host container runtime | Deferred pending firewall review                     | Docker or Podman on the host              | Avoid unmanaged firewall interactions                                |
| Reverse proxy          | Caddy                                                 | Traefik, Nginx                            | Internal routing and HTTPS with simple configuration                 |
| Public ingress         | Cloudflare Tunnel → Caddy                             | Public host ports                         | No inbound public host ports                                         |
| Secrets                | OpenBao                                               | Vault, plain files, cloud secret managers | Self-hosted secret store                                             |
| DNS                    | AdGuard Home                                          | CoreDNS, dnsmasq                          | Internal DNS and service discovery                                   |
| Database               | Host PostgreSQL system service                        | Separate database server                  | Shared instance with separate databases/roles for MVP                |

## 10. Operational Model

- Single operator
- Deploy host services through reviewed, repeatable procedures.
- Update core systemd-managed services through reviewed configuration and
  repeatable deployment steps.
- Every service must document monitoring, secret handling, network exposure,
  and recovery.

## 11. Future Work

- Ansible for idempotent host configuration after service state stabilizes
- Infrastructure-as-code, if host or network resource management later needs it
- High availability or multi-node services
- More advanced environment promotion workflows
- NetBird self-hosted management, if hosted management is no longer desired
- Kubernetes/Nomad or other orchestration
- Automated secret rotation

## 12. Definition of Done

- [ ] Core services run reliably as systemd-managed native services on Debian
- [ ] NetBird provides authorized remote access and split DNS to host services
- [ ] Local LAN cannot reach AdGuard or host management;
      verify from a LAN-side test device
- [ ] Cloudflare Tunnel reaches Caddy without public host ports
- [ ] Portfolio is public, uses PostgreSQL, and retrieves secrets from OpenBao
- [ ] Metrics and logs appear in Grafana/Loki
- [ ] CI/CD deploys over NetBird
- [ ] Host service data recovery is documented and tested
- [ ] Design, diagrams, and runbooks match the implementation

## Appendix A – Related Documents

- `architecture/` – diagrams
- `runbooks/` – operational procedures
- `decisions/` – architecture decision records
- Project plan: `../project-plan.md`
