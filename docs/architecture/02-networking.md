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
        NIC[Physical NIC - direct ifupdown]
        Firewall[nftables - default-deny input]
        Peer[NetBird peer on wt0]
        Proxy[Caddy - internal TLS]
        PublicProxy[Caddy - loopback HTTP]
        Tunnel[Cloudflare Tunnel]
        Portfolio[Portfolio Node SSR]
        Ollama[Ollama loopback API]
    end

    NBPeers <--> NBMgmt
    NBMgmt -. peer coordination .-> Peer
    NBPeers -->|SSH / HTTPS to overlay address| Firewall
    Firewall --> Peer
    Firewall --> Proxy
    Proxy -->|Loopback upstream| Ollama
    Internet --> CF
    CF -->|Established outbound tunnel| Tunnel
    Tunnel -->|Loopback HTTP 127.0.0.1:8080| PublicProxy
    PublicProxy -->|Loopback HTTP 127.0.0.1:4321| Portfolio
    LAN -.->|Denied by input policy| Firewall
    NIC --> Firewall
```

- Debian 13 runs directly on bare metal.
- The physical NIC is configured with static IPv4 addressing by Debian
  `ifupdown`; there are no `vmbr*` bridges, VLAN anchors, or subnet routes.
- The host has one overlay address on NetBird's `wt0` interface. Authorized
  peers reach SSH on port 22 and Caddy's internal HTTPS site on port 443 through
  that overlay address.
- Host `nftables` has a default-deny input policy. It permits loopback,
  established/related traffic, ICMP, and TCP 22/443 entering on `wt0`. There
  are no forward or NAT rules.
- Cloudflare Tunnel is an outbound connection to Caddy's public loopback
  listener. It requires no public SSH, public port, port forward, or origin
  certificate. The public-serving policy is in
  [05-public-serving.md](05-public-serving.md).

## Name Resolution and Internal Access

The host does not run AdGuard Home, dnsmasq, or any other DNS server. Host
resolution is owned by `systemd-resolved`, with upstream resolvers configured
in `/etc/systemd/resolved.conf`. There is no host-provided `*.internal` zone or
NetBird split-DNS nameserver group.

`https://ollama.internal` remains a Caddy site bound to the host's NetBird
overlay address with Caddy's internal CA. Because the host no longer resolves
`*.internal`, an operator workstation must either use a local hosts entry
pointing `ollama.internal` at `<overlay-address>` or pass the mapping directly,
for example:

```sh
curl -sk --resolve ollama.internal:443:<overlay-address> https://ollama.internal/api/tags
```

The operator workstation trusts Caddy's internal CA root certificate. Admin
APIs (Caddy admin, Cloudflared metrics, Ollama) stay on loopback and are not
reachable directly over NetBird.

## Firewall Policy

- Input policy is default-deny. Keep LAN ingress blocked.
- Permit only documented overlay ports: SSH (22) and HTTPS (443) on `wt0`.
- Do not infer access from name resolution: DNS names resolving to the overlay
  address do not grant route or firewall permission.
- Keep admin APIs loopback-only unless there is a specific authorized client
  path and a narrow firewall rule.
- Make remote firewall changes with syntax validation, a fresh backup, a
  labeled timed rollback, and a verified second NetBird session. Follow
  [RB-008](../runbooks/08-network-safe-apply.md); do not stop or restart
  firewall services as a shortcut.
- [RB-009](../runbooks/09-netbird-dns-migration.md) is superseded: AdGuard and
  the bridge-based DNS migration no longer exist.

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
  is through Cloudflare Tunnel and the explicit Caddy public site.
- Keep actual host addresses, NetBird peer addresses, and device identities
  in private operator configuration, not repository documentation.
- The current inventory of packages, units, listeners, and firewall rules is
  in [06-host-baseline.md](06-host-baseline.md).
