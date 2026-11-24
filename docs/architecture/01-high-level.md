# High-Level Architecture

```mermaid
flowchart TB
    Internet((Internet))
    Cloudflare[Cloudflare]
    NetBirdMgmt[NetBird hosted management]
    Remote[Authorized remote peers]
    GH[GitHub]
    GHA[GitHub Actions]

    subgraph Host["Debian / Proxmox Host · LAN_HOST_IP/LAN_PREFIX"]
        Peer[NetBird peer / subnet router]
        subgraph Core["Host services managed by systemd"]
            AdGuard[AdGuard Home]
            OpenBao[OpenBao]
            Caddy[Caddy]
            PostgreSQL[(PostgreSQL)]
            Prometheus[Prometheus]
            Grafana[Grafana]
            Loki[Loki]
            Tunnel[Cloudflare Tunnel]
        end
        Proxmox[Proxmox]
        subgraph DevNet["Proxmox private dev network"]
            Dev[Development environments]
        end
        subgraph ProdNet["Proxmox private prod network"]
            Portfolio[Portfolio Docker workload]
            Test[Short-lived test environments]
        end
    end

    NetBirdMgmt -. peer coordination .-> Peer
    NetBirdMgmt -. peer coordination .-> Remote
    Remote -->|Authorized overlay route| Peer
    Peer --> DevNet
    Peer --> ProdNet
    GH --> GHA
    GHA -->|NetBird / Proxmox API / SSH| Host
    Internet --> Cloudflare
    Cloudflare -->|Tunnel ingress| Tunnel
    Tunnel --> Caddy
    Caddy --> Portfolio
    Portfolio --> PostgreSQL
    Portfolio -.->|Fetch secrets| OpenBao
    Prometheus --> Core
    Prometheus --> DevNet
    Prometheus --> ProdNet
    Prometheus --> Grafana
    Loki --> Grafana
```

## Notes

- Core services run directly on Debian and are managed by systemd, separate
  from Proxmox-managed guests. Docker and Podman are deferred on the host for
  now.
- NetBird uses hosted management. The Debian host runs the peer and advertises
  the authorized project subnet; remote peers access only what policy permits.
- Host systemd services form the platform zone. Proxmox provides separate
  private networks for dev and prod and is the quick-provisioning environment for project,
  development, and test workloads. The portfolio is a prod workload.
- Use Proxmox VMs for Docker-based project workloads; do not nest Docker inside
  an LXC.
- AdGuard Home provides internal DNS. Caddy handles internal routing and
  receives public requests from the host's Cloudflare Tunnel.
- The host firewall blocks local-LAN-initiated access to platform services and
  project networks, except DNS to AdGuard Home on TCP/UDP 53. Forwarding
  between project networks is denied unless explicitly allowed.
- No public ports are opened on the host.
