# Technical Design Document

**Project:** Self-Hosted Developer Platform
**Status:** Planning / Draft

---

## Documentation Principles

- Every service must have a documented recovery path.
- Diagrams live in version control and are updated with architecture changes.
- Keep operational runbooks and design documentation aligned with the running
  system.

## 1. Overview

### Purpose

Build a self-hosted developer platform on a Debian/Proxmox host. Core platform
services are installed directly on the Debian host and managed by systemd,
outside Proxmox guests. Docker and Podman are deferred on the host while the
firewall design is resolved. Proxmox is the quick-provisioning environment for
project, development, and testing workloads.

### Primary Application

The portfolio website demonstrates the platform end-to-end. The target is a
dynamic application using host PostgreSQL and OpenBao, deployed as a Docker
workload in a Proxmox-managed project environment and published through Caddy
and Cloudflare Tunnel.

### Scope (MVP)

In scope:

- NetBird remote access and subnet routing
- Host-level systemd-managed services: AdGuard Home, OpenBao, Caddy,
  PostgreSQL, Prometheus, Grafana, Loki, and Cloudflare Tunnel
- Proxmox project environments for development, testing, and project workloads
- Internal DNS and routing; Cloudflare Tunnel public ingress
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
| FR-1  | Secure remote administration of the Debian/Proxmox host and authorized project environments without public SSH | Must     |
| FR-2  | Centralized secret storage and retrieval through OpenBao                                                       | Must     |
| FR-3  | Internal DNS through AdGuard Home for core services and projects                                               | Must     |
| FR-4  | Internal routing through Caddy and public ingress through Cloudflare Tunnel                                    | Must     |
| FR-5  | Quickly provision isolated Proxmox environments for projects, development, and testing                         | Must     |
| FR-6  | Build, test, and deploy the portfolio as a Docker workload in a project environment                            | Must     |
| FR-7  | Collect and visualize host-service, project, and application metrics                                            | Must     |
| FR-8  | Aggregate platform and project logs                                                                            | Must     |
| FR-9  | Persist portfolio data in PostgreSQL                                                                           | Must     |
| FR-10 | Document and test backup, restore, and recovery procedures                                                     | Must     |

### Non-Functional Requirements

| ID    | Requirement                                                     | Notes                                               |
| ----- | --------------------------------------------------------------- | --------------------------------------------------- |
| NFR-1 | Management access uses NetBird; no public SSH                   | NetBird-hosted management/control plane             |
| NFR-2 | Secrets are not committed to Git                                | OpenBao is the source of truth                      |
| NFR-3 | Services restart after host or guest reboot                     | systemd units; guest startup policy |
| NFR-4 | Documentation is sufficient to operate and recover the platform | Design, diagrams, and runbooks                      |
| NFR-5 | Keep the MVP feasible for one operator                          | Prefer distro packages and simple systemd units      |

### Constraints

- Single Debian/Proxmox host
- Core services share the physical host with Proxmox but run on its
  Debian host OS, not inside PVE-managed guests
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

    subgraph Host["Debian / Proxmox Host · LAN_HOST_IP/LAN_PREFIX"]
        NetBird[NetBird peer / subnet router]
        subgraph Core["Host services - systemd"]
            AGH[AdGuard Home]
            Bao[OpenBao]
            Caddy[Caddy]
            PG[(PostgreSQL)]
            Prom[Prometheus]
            Grafana[Grafana]
            Loki[Loki]
            Tunnel[Cloudflare Tunnel]
        end
        PVE[Proxmox]
        subgraph DevNet["Proxmox private dev network"]
            Dev[Development environments]
        end
        subgraph ProdNet["Proxmox private prod network"]
            Portfolio[Portfolio Docker workload]
            Test[Short-lived test environments]
        end
    end

    NB -. peer coordination .-> NetBird
    NB -. peer coordination .-> Remote
    Remote -->|Authorized overlay route| NetBird
    NetBird --> DevNet
    NetBird --> ProdNet
    GH --> GHA
    GHA -->|NetBird / Proxmox API / SSH| Host
    Internet --> CF
    CF -->|Tunnel ingress| Tunnel
    Tunnel --> Caddy
    Caddy --> Portfolio
    Portfolio --> PG
    Portfolio -.->|Fetch secrets| Bao
    Prom --> Core
    Prom --> DevNet
    Prom --> ProdNet
    Prom --> Grafana
    Loki --> Grafana
```

### Component Responsibilities

| Component          | Location                    | Primary Responsibilities                                   |
| ------------------ | --------------------------- | ---------------------------------------------------------- |
| Debian / Proxmox   | Single physical host        | Host OS services and Proxmox project environment lifecycle |
| NetBird peer       | Debian host                 | Private remote access and route advertisement for authorized project networks |
| NetBird management | NetBird-hosted              | Peer management and network coordination                   |
| AdGuard Home       | Debian host / systemd       | Internal DNS on private dev/prod bridges; no host-LAN listener |
| OpenBao            | Debian host / systemd       | Secret storage and credentials                             |
| Caddy              | Debian host / systemd       | Internal routing and HTTPS termination                     |
| PostgreSQL         | Debian host / systemd       | Shared database service with multiple databases/roles      |
| Prometheus         | Debian host / systemd       | Metrics collection and storage                             |
| Grafana            | Debian host / systemd       | Dashboards and visualization                               |
| Loki               | Debian host / systemd       | Log aggregation                                            |
| Cloudflare Tunnel  | Debian host / systemd       | Public ingress to Caddy without public host ports          |
| Portfolio          | Proxmox project environment | Docker workload demonstrating the platform                 |
| GitHub Actions     | External                    | Build, test, and deployment automation                     |

The core services are native host processes managed by systemd, not Docker
containers or Proxmox guests. They form the platform service zone on Debian.
Proxmox provides distinct private networks for dev and prod workloads.
Proxmox-managed VMs may run Docker-based project workloads; LXCs may be used
for quick environments that do not require a nested Docker runtime.

Detailed diagrams live in `docs/architecture/`.

## 4. Networking

### Interfaces, Subnets, and Isolation

- `vmbr0` is the current local-LAN connection and default route. Leave it and
  its address unchanged while making changes remotely.
- The Proxmox bridge is configured VLAN-aware, but the upstream router/switch
  trunk and inter-VLAN firewall capability have not been verified. Do not
  infer physical VLAN support from the Proxmox setting alone.
- Bind host platform services only to the required host addresses; avoid
  wildcard listeners where a service should not be reachable on every
  interface. Create separate Proxmox private networks for dev and prod. These
  need not use physical VLANs;
  their CIDRs must be unique and not overlap the LAN, NetBird overlay/routes,
  VPNs, or container networks used inside project guests.
- Host `nftables` defaults to drop for local-LAN-initiated access to host
  services and for forwarding between private networks. The sole LAN exception
  is TCP/UDP port 53 to AdGuard Home.
- Host firewall policy must explicitly control host-service listeners and
  forwarding between private networks.
- Do not stop or restart the nftables service casually: its configured stop
  action flushes the complete ruleset. Make firewall changes in staged,
  reversible steps.
- Host NAT allows project environments to make outbound internet connections
  for package and image downloads.
- NetBird is installed on the Debian host and uses NetBird-hosted management.
  The host advertises only required project subnets to authorized peers; final
  routes and guest addressing remain to be finalized.
- NetBird policies restrict remote peer access. No public SSH or management
  ports are exposed.

### Internal DNS and Routing

- AdGuard Home on the host resolves `*.internal` for project environments and
  authorized NetBird peers through configured private routes. The host LAN is
  not an allowed DNS client network.
- Caddy on the host routes internal requests to host services and project
  workloads. Example names include `openbao.internal`, `grafana.internal`,
  `prometheus.internal`, `app.internal`, and `db.internal`.
- LAN clients cannot reach AdGuard, host services, or project environments.

### Zone Access Policy

Inter-zone routing is default-deny. Add only the flows required by the
workload:

| Source | Destination | Permitted purpose |
|--------|-------------|-------------------|
| Local LAN | Host and project networks | No access |
| NetBird admin peers | Debian host | SSH and Proxmox management, scoped to approved peers |
| NetBird operator peers | Host platform services | Private UIs/APIs explicitly needed |
| Dev environments | AdGuard | DNS |
| Dev environments | OpenBao | Application-scoped secret retrieval |
| Dev environments | PostgreSQL | Development database/role only, if needed |
| Dev environments | Caddy | Internal routes and preview access, if needed |
| Prod environments | AdGuard, OpenBao, PostgreSQL | DNS and application-scoped runtime access |
| Host Caddy | Project workload | Configured reverse-proxy upstream only |
| Host Prometheus | Host and project workloads | Metrics scrape ports only |
| Project workloads | Host Loki | Log ingestion endpoint only |
| Dev/prod environments | Internet | Outbound updates/downloads through host NAT |

Dev must not reach prod. Project environments must not reach the Proxmox
management API or host control interfaces. Local LAN clients must not initiate
connections to AdGuard, the host, or project environments.

### Public Exposure

- Cloudflare Tunnel runs as a systemd-managed service on the Debian host and
  forwards public requests to Caddy. No public ports are opened on the host.
- Caddy terminates public HTTPS and routes the portfolio hostname to the
  portfolio workload in its Proxmox project environment.
- Other services remain private unless intentionally published through Caddy.

### Traffic Flow Principles

1. Local LAN → host and project networks: denied.
2. Project environments → internet: outbound through host NAT.
3. Remote administration → NetBird → host and explicitly authorized project
   routes.
4. Internal service access → AdGuard DNS and Caddy routing.
5. Public client → Cloudflare Tunnel → host Caddy → project workload.
6. GitHub Actions → NetBird → Proxmox API and authorized deployment targets.

See [Networking & traffic flows](architecture/02-networking.md).

## 5. Security Model

### Trust Boundaries

- **Internet** → untrusted
- **Cloudflare Tunnel** → public ingress to explicitly routed services
- **NetBird peers** → authenticated private network; access limited by policy
- **Local LAN** → no access to AdGuard, host services, or project networks
- **Proxmox project environments** → isolated, disposable workloads
- **OpenBao** → root of trust for application secrets

### Key Controls

| Control              | Implementation                                                                                             |
| -------------------- | ---------------------------------------------------------------------------------------------------------- |
| Remote access        | NetBird-hosted management, host peer, subnet route, and access policies                                    |
| Secrets              | OpenBao; applications retrieve only required secrets                                                       |
| Network segmentation | Separate Proxmox private networks, host `nftables`, outbound NAT, and NetBird policies |
| Public exposure      | Cloudflare Tunnel to Caddy; no public host ports                                                           |
| Least privilege      | Restrict service users, Proxmox API tokens, and service credentials                                         |
| Recovery             | Protected host service config/data, Proxmox guest backups, PostgreSQL dumps, offline OpenBao recovery keys |

Co-locating platform services with Proxmox on one host is a deliberate MVP
tradeoff: a host failure affects both core services and project environments.
Protect host data and keep tested backups off-host where possible.

## 6. Deployment Strategy

### Placement

- Core platform services are installed directly on the Debian host and managed
  by systemd. Prefer Debian packages where suitable; use vendor packages or
  binaries with documented systemd units otherwise. Host containers are
  deferred until the firewall design is revisited.
- Project applications run in Proxmox-managed project environments and use
  Docker initially where containerized deployment is useful.
- The portfolio is a Docker workload in a Proxmox project VM. Avoid running
  Docker inside an LXC; use a VM when Docker is needed.
- Proxmox is used for quickly creating, cloning, testing, and removing project
  and development environments; the former fixed `platform-core` / `apps` /
  `dev` VM plan is not used.

### Core Service Lifecycle

- Keep non-secret service configuration and unit overrides documented in the
  platform repository; keep secrets out of Git.
- Persist service state in documented host paths with service-appropriate
  ownership and permissions.
- Enable services at boot and document upgrade, rollback, and recovery steps.
- Do not grant project workloads privileged host access.

### CI/CD

```text
Push / PR
  → Lint and test
  → Build Docker image
  → Authenticate to NetBird network
  → Deploy to authorized Proxmox project VM
  → Health check
```

GitHub Actions uses NetBird for private network access and a scoped Proxmox API
token and/or deployment SSH credentials. Select the least-privilege mechanism
before enabling automation. Proxmox API is used to provision environments;
application deployment targets the selected project VM.

### Application Lifecycle

- Portfolio source and Docker image are built through CI.
- Runtime configuration and secrets come from OpenBao.
- Caddy routes traffic to the current project environment.
- Rollback redeploys a known-good image/environment and, when needed, restores
  PostgreSQL data.

## 7. Observability

### Metrics

Prometheus collects Debian host-service, Proxmox guest, and application
metrics, including Docker workloads in project VMs. Grafana dashboards cover
host health, project environments, and portfolio performance.

### Logging

Loki aggregates host systemd journal logs and project application logs,
including container logs from project VMs. Avoid shipping secrets or sensitive
payloads in logs.

### Principles

- Keep observability services as systemd-managed host services for now.
- Make dashboards and log queries reproducible from documentation.
- Monitor the health of the host and the core services as well as workloads.

## 8. Backup and Recovery

### Host Core Services

- Back up host service configuration, systemd unit overrides, and persistent
  data to protected storage.
- PostgreSQL logical backups use `pg_dump` against the host PostgreSQL service.
- Store OpenBao unseal/recovery keys offline and back up its storage data
  according to the selected backend's recovery procedure.

### Proxmox Project Environments

- Back up important project VMs with Proxmox backup tooling; disposable
  development/test environments may be recreated as needed. Reusable templates
  are deferred until they are useful.
- Keep project data that must survive guest rebuilds on protected storage or
  in host PostgreSQL backups.

### Recovery Objectives

- Restore core host services and their persistent data after host-level
  service or data failure.
- Restore PostgreSQL to a known-good state.
- Recreate a project environment and redeploy its application from source/image.

Every procedure must have a corresponding runbook and be tested.

## 9. Tradeoffs

| Decision               | Chosen Approach                                       | Alternatives Considered                   | Rationale                                                            |
| ---------------------- | ----------------------------------------------------- | ----------------------------------------- | -------------------------------------------------------------------- |
| Remote access          | NetBird-hosted management with host peer/subnet route | Tailscale, self-hosted NetBird management | Selected NetBird; hosted management avoids operating a control plane |
| Core service placement | Native systemd-managed services on Debian host       | Dedicated core VM / LXC per service       | Simple initial deployment, separate from PVE guests                  |
| Project isolation      | Proxmox quick-provisioned environments                | Fixed three-VM topology                   | Supports disposable project, development, and test workloads         |
| Host container runtime | Deferred while firewall design is resolved           | Docker or Podman on the host              | Avoid a second host container firewall manager for now               |
| Project workload       | Docker in Proxmox VMs when useful                     | Native guest services                    | Disposable environments can use containers without nesting in LXCs   |
| Reverse proxy          | Caddy                                                 | Traefik, Nginx                            | Internal routing and HTTPS with simple configuration                 |
| Public ingress         | Cloudflare Tunnel → Caddy                             | Public host ports                         | No inbound public host ports                                         |
| Secrets                | OpenBao                                               | Vault, plain files, cloud secret managers | Self-hosted secret store                                             |
| DNS                    | AdGuard Home                                          | CoreDNS, dnsmasq                          | Internal DNS and service discovery                                   |
| Database               | Host PostgreSQL system service                        | One database per project                  | Shared instance with separate databases/roles for MVP                |

## 10. Operational Model

- Single operator
- Create Proxmox project environments as needed; reusable templates are
  deferred for now.
- Update core systemd-managed services through reviewed configuration and
  repeatable deployment steps.
- Every service must document monitoring, secret handling, network exposure,
  and recovery.

## 11. Future Work

- Infrastructure-as-code and automated guest provisioning
- High availability or multi-node services
- More advanced environment promotion workflows
- NetBird self-hosted management, if hosted management is no longer desired
- Kubernetes/Nomad or other orchestration
- Automated secret rotation

## 12. Definition of Done

- [ ] Core services run reliably as systemd-managed native services on Debian
      host OS; host Docker/Podman remain deferred for now
- [ ] NetBird provides authorized remote access and routes to project
      environments
- [ ] Local LAN cannot reach AdGuard, host management, or project networks;
      verify from a LAN-side test device
- [ ] Proxmox project environments can be created and removed quickly
- [ ] Cloudflare Tunnel reaches Caddy without public host ports
- [ ] Portfolio is public, uses PostgreSQL, and retrieves secrets from OpenBao
- [ ] Metrics and logs appear in Grafana/Loki
- [ ] CI/CD deploys over NetBird
- [ ] Host service data and project environment recovery are documented and
      tested
- [ ] Design, diagrams, and runbooks match the implementation

## Appendix A – Related Documents

- `architecture/` – diagrams
- `runbooks/` – operational procedures
- `decisions/` – architecture decision records
- Project plan: `../project-plan.md`
