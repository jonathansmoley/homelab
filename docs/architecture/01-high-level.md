# High-Level Architecture

Current state as of 2026-12-22: a minimized bare-metal Debian 13 host with a
direct physical NIC, NetBird overlay, host firewall, Caddy, Cloudflare Tunnel,
the portfolio Node SSR service, Ollama, and the GitHub Actions runner. AdGuard
Home, dnsmasq, OpenBao, Proxmox/PVE, LXC, and all private bridges were removed.

```mermaid
flowchart TB
    Internet((Internet))
    Cloudflare[Cloudflare]
    NetBirdMgmt[NetBird hosted management]
    Remote[Authorized NetBird peers]
    GH[GitHub]
    GHA[GitHub Actions]

    subgraph Host["Bare-metal Debian 13 host"]
        NIC[Physical NIC - direct]
        Firewall[nftables default-deny input]
        Peer[NetBird peer wt0]
        subgraph Core["Native systemd-managed services (current)"]
            Ollama[Ollama - loopback]
            Caddy[Caddy]
            PublicSite[Caddy public loopback site]
            Tunnel[Cloudflare Tunnel]
            Portfolio[Portfolio Node SSR - loopback]
        end
    end

    NetBirdMgmt -. peer coordination .-> Peer
    Remote -->|SSH / HTTPS over overlay| Firewall
    GH --> GHA
    GHA -->|NetBird / SSH| Host
    Firewall --> Peer
    Firewall --> Caddy
    Caddy -->|Loopback upstream| Ollama
    Cloudflare -->|Established tunnel| Tunnel
    Tunnel --> PublicSite
    PublicSite -->|Loopback upstream| Portfolio
    NIC --> Firewall
```

## Current Services

- `netbird.service` provides private remote access on `wt0` using the host's
  pinned 0.85.0 client. Authorized peers reach SSH and Caddy HTTPS on the
  overlay address.
- `caddy.service` serves two isolated sites: `https://ollama.internal` bound to
  the NetBird overlay address with Caddy's internal CA, and the public
  `http://jonathansmoley.com` origin bound to `127.0.0.1:8080`.
- `cloudflared.service` connects outbound to Cloudflare and forwards only the
  public hostname to Caddy's loopback listener.
- `portfolio.service` runs the Astro Node SSR site on `127.0.0.1:4321`;
  `portfolio-deploy.timer` pulls versioned releases.
- `ollama.service` runs on loopback with Intel iGPU acceleration and systemd
  resource limits.
- `nftables.service` enforces a default-deny input policy with only loopback,
  established/related, ICMP, and `wt0` TCP 22/443 allowed.
- `systemd-resolved` owns host DNS with public upstream resolvers. The host
  does not run a DNS server and does not provide a `*.internal` DNS zone.
- A GitHub Actions runner on the host supports the `provisioning` repository.

## Deferred / Not Installed

PostgreSQL, Prometheus, Grafana, Loki, OpenBao/secrets management, and backup
tooling are not installed. They remain candidate future modules, not part of
the running host. The public path and security posture are specified in
[05-public-serving.md](05-public-serving.md); current host state is in
[06-host-baseline.md](06-host-baseline.md), and network flows are in
[02-networking.md](02-networking.md).
