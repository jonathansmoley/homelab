# Networking & Traffic Flows

## Interfaces and Trust Zones

```mermaid
flowchart LR
    Internet((Internet))
    CF[Cloudflare]
    LAN[Local LAN]
    NBPeers[Authorized NetBird peers]
    NBMgmt[NetBird hosted management]

    subgraph Host["Bare-metal Debian host"]
        Firewall[nftables - LAN ingress denied]
        Peer[NetBird peer / route advertiser]
        DNS[AdGuard Home DNS]
        Proxy[Caddy - internal TLS]
        Tunnel[Cloudflare Tunnel]
        Services[Loopback-bound host services]
    end

    NBPeers <--> NBMgmt
    NBMgmt -. peer coordination .-> Peer
    NBPeers -->|Split DNS + private route| DNS
    NBPeers -->|HTTPS on approved interface| Proxy
    Proxy -->|Loopback upstreams| Services
    Internet --> CF
    CF -->|Established outbound tunnel| Tunnel
    Tunnel --> Proxy
    LAN -.->|Denied| Firewall
```

- Debian 13 runs directly on bare metal; private bridge interfaces are used
  for authorized DNS and routing paths.
- The host's LAN interface is not an allowed service ingress path.
- AdGuard Home DNS listens on the private bridge addresses only. It excludes
  the LAN address and the address used by NetBird's local DNS forwarder.
- NetBird advertises the required private route. Split DNS sends the
  `internal` match domain to AdGuard over the authorized route.
- AdGuard has a wildcard `*.internal` rewrite to the host's NetBird address.
  Individual HTTPS names also require matching Caddy site blocks.
- Caddy binds only to the approved NetBird and private bridge addresses;
  internal sites use Caddy's internal CA and proxy to loopback services.
- Host `nftables` denies local-LAN ingress and permits only explicitly
  configured NetBird service traffic, including HTTPS to Caddy and DNS to
  AdGuard. The current broad NetBird test policy must be narrowed to the
  required operator flows.
- Cloudflare Tunnel is an outbound connection to Caddy. It does not require
  public SSH or direct public host ports. The public-serving policy — topology,
  headers, edge controls, caching, `www`, and cutover — is specified in
  [05-public-serving.md](05-public-serving.md).

## Internal DNS and Routing

```mermaid
flowchart TB
    Remote[Authorized NetBird peer]
    NB[NetBird split DNS: internal]
    AGH[AdGuard DNS listeners on private bridges]
    Wildcard[*.internal rewrite -> host NetBird address]
    Caddy[Caddy internal HTTPS sites]
    Ollama[Ollama loopback API]
    Bao[OpenBao UI/API]
    AGHUI[AdGuard web UI]

    Remote --> NB --> AGH
    AGH --> Wildcard --> Caddy
    Caddy --> Ollama
    Caddy -. planned .-> Bao
    Caddy -. planned .-> AGHUI
```

`ollama.internal` is the currently configured Caddy route. The wildcard DNS
rewrite makes names resolve to the host's NetBird address, but each service
still needs a Caddy site block and a loopback upstream. Add `openbao.internal`
and `adguard.internal` only after verifying their UI/API listeners. The LAN is
not an AdGuard client network.

The proposed resolver move — NetBird to loopback, AdGuard to the overlay
`:53` address — and its rollback are specified in
[RB-009](../runbooks/09-netbird-dns-migration.md). It is not yet applied.

## Firewall Policy

- Input policy is default-deny. Keep LAN ingress blocked.
- Permit only documented NetBird source/destination ports, including DNS to
  AdGuard and HTTPS to Caddy.
- Do not infer access from DNS resolution: DNS names resolving to the NetBird
  address do not grant route or firewall permission.
- Keep admin APIs loopback-only unless there is a specific authorized client
  path and a narrow firewall rule.
- Make remote firewall changes with syntax validation, a fresh backup, a
  labeled timed rollback, and a verified second NetBird session. Follow
  [RB-008](../runbooks/08-network-safe-apply.md); do not stop or restart
  firewall services as a shortcut.

## Management and Deployment Path

```mermaid
sequenceDiagram
    participant Admin as Operator / GitHub Actions
    participant NB as NetBird hosted management
    participant Host as Debian host
    participant App as Host application service

    Admin->>NB: Authenticate as authorized peer
    Admin->>Host: Connect through NetBird
    Admin->>Host: Deploy over scoped SSH
    Host->>App: Start / verify systemd service
```

## Notes

- NetBird management is hosted; no self-hosted control plane is planned.
- Local-LAN access to host services is denied. Public access, when intended,
  is through Cloudflare Tunnel and an explicit Caddy route.
- Keep actual host addresses, NetBird peer addresses, and device identities
  in private operator configuration, not repository documentation.
- The current→target inventory of packages, units, listeners, and firewall
  rules is in [06-host-baseline.md](06-host-baseline.md). It is a prune plan,
  not an executed change.
