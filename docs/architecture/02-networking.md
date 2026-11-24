# Networking & Traffic Flows

## Interfaces and Trust Zones

```mermaid
flowchart LR
    Internet((Internet))
    CF[Cloudflare]
    LAN[Local LAN<br/>vmbr0]
    NBPeers[Authorized NetBird peers]
    NBMgmt[NetBird hosted management]

    subgraph Host["Debian / Proxmox Host"]
        Firewall[nftables<br/>LAN access default drop]
        NAT[Outbound NAT<br/>project networks → internet]
        Peer[NetBird peer / subnet router]
        Tunnel[Cloudflare Tunnel service]
        Caddy[Caddy service]
        AdGuard[AdGuard Home service]

        subgraph Core["Other systemd-managed host services"]
            Bao[OpenBao]
            PG[PostgreSQL]
            Observability[Prometheus / Grafana / Loki]
        end

        subgraph DevNet["Private dev network"]
            Dev[Development VMs]
        end
        subgraph ProdNet["Private prod network"]
            Project[Project / portfolio VMs]
            Test[Temporary test environments]
        end
    end

    LAN --- Firewall
    NBPeers <--> NBMgmt
    NBMgmt -. peer coordination .-> Peer
    NBPeers -->|Authorized overlay route| Peer
    Peer --> DevNet
    Peer --> ProdNet
    DevNet --> NAT
    ProdNet --> NAT
    NAT --> Internet
    Internet --> CF
    CF -->|Tunnel ingress| Tunnel
    Tunnel --> Caddy
```

- The Debian/Proxmox host uses `vmbr0` for the local LAN. Its address is
  deployment-specific (`<LAN_HOST_IP>/<LAN_PREFIX>`).
- Host systemd-managed services form the platform zone. Proxmox guests use separate
  private networks for dev and prod. Their CIDRs, gateways, and guest
  addresses are deployment-specific and must not overlap the LAN, NetBird
  overlay/routes, other VPNs, or container networks used inside project guests.
- Dev and prod can initially use internal Proxmox bridges/VNets without
  physical VLAN tags; router/switch VLAN capability is not yet known.
- Host `nftables` defaults to drop for local-LAN-initiated access to host
  services and project networks. AdGuard Home listens on the private dev and
  prod bridges only; no host-LAN DNS exception is enabled.
- Host NAT allows project guests to make outbound internet connections for
  package and image downloads; it does not allow LAN-initiated access.
- Host `nftables` defaults to drop for forwarding between private zones and
  permits only documented service flows. Dev cannot initiate connections to
  prod.
- The Debian host runs a NetBird peer using NetBird-hosted management and
  advertises only the required project subnets. NetBird policies restrict
  which peers can reach the host and guest addresses.
- No public SSH or other host ports are exposed.

## Internal DNS and Routing

```mermaid
flowchart TB
    LAN[Local LAN client]
    Remote[Authorized NetBird peer]
    Dev[Dev environment]
    Prod[Prod environment]
    AGH[AdGuard Home<br/>systemd service · *.internal]
    Caddy[Caddy<br/>systemd service · internal routing]

    LAN -.->|No access| AGH
    Remote -->|NetBird route + DNS| AGH
    Dev -->|DNS| AGH
    Prod -->|DNS| AGH
    AGH -->|openbao.internal| Bao[OpenBao]
    AGH -->|grafana.internal| Grafana[Grafana]
    AGH -->|prometheus.internal| Prom[Prometheus]
    AGH -->|app.internal / www.internal| Caddy
    AGH -->|db.internal| PG[(PostgreSQL)]
    Caddy -->|Internal routes| Dev
    Caddy -->|Internal routes| Prod
```

AdGuard Home resolves internal names for project environments and, once routes
and policies are configured, authorized NetBird peers. The host LAN is not an
AdGuard client network and must not reach other host services or project guests.
Guest-side DNS access remains to be tested. Caddy provides internal service
routing; PostgreSQL should only be reachable by authorized clients.

## Public Request Path

```mermaid
sequenceDiagram
    participant User as Public User
    participant CF as Cloudflare
    participant Tunnel as Cloudflare Tunnel service
    participant Caddy as Host Caddy service
    participant App as Portfolio project VM (prod network)
    participant OpenBao as Host OpenBao container
    participant DB as Host PostgreSQL container

    User->>CF: Request PORTFOLIO_DOMAIN
    CF->>Tunnel: Route through established tunnel
    Tunnel->>Caddy: Forward request
    Caddy->>Caddy: Terminate public HTTPS
    Caddy->>App: Proxy over project network
    App->>OpenBao: Fetch secrets (if needed)
    App->>DB: Query / write
    DB-->>App: Result
    App-->>Caddy: Response
    Caddy-->>Tunnel: Response
    Tunnel-->>CF: Return response
    CF-->>User: Public response
```

The Tunnel originates from the host and forwards requests to Caddy. Caddy
routes the portfolio request to its Proxmox project environment. No public
ports are opened on the host.

## Management and Deployment Path

```mermaid
sequenceDiagram
    participant Admin as Operator / GitHub Actions
    participant NB as NetBird hosted management
    participant Host as Debian / Proxmox Host
    participant VM as Project VM

    Admin->>NB: Authenticate / obtain peer configuration
    Admin->>Host: Connect through NetBird overlay / subnet route
    Admin->>Host: SSH or scoped Proxmox API
    Host->>VM: Provision/manage via Proxmox
    Admin->>VM: Deploy over authorized private route
```

## Notes

- NetBird replaces Tailscale for private remote access and subnet routing.
- NetBird management is hosted; no self-hosted NetBird control-plane service is
  planned.
- Local LAN access to AdGuard and other host platform services is not enabled;
  public access is through Cloudflare Tunnel and Caddy.
