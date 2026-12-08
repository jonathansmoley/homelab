# High-Level Architecture

```mermaid
flowchart TB
    Internet((Internet))
    Cloudflare[Cloudflare]
    NetBirdMgmt[NetBird hosted management]
    Remote[Authorized NetBird peers]
    GH[GitHub]
    GHA[GitHub Actions]

    subgraph Host["Bare-metal Debian 13 host"]
        Peer[NetBird peer]
        Firewall[nftables]
        subgraph Core["Native systemd-managed services"]
            AdGuard[AdGuard Home]
            OpenBao[OpenBao]
            Ollama[Ollama]
            Caddy[Caddy internal TLS proxy]
            PostgreSQL[(PostgreSQL)]
            Prometheus[Prometheus]
            Grafana[Grafana]
            Loki[Loki]
            Tunnel[Cloudflare Tunnel]
        end
        App[Host application workloads]
    end

    NetBirdMgmt -. peer coordination .-> Peer
    Remote -->|NetBird route and split DNS| Peer
    GH --> GHA
    GHA -->|NetBird / SSH| Host
    Remote -->|HTTPS internal services| Caddy
    Caddy -->|Loopback upstreams| Ollama
    Caddy -. planned site .-> OpenBao
    Caddy -. planned site .-> AdGuard
    Caddy --> App
    Cloudflare -->|Established tunnel| Tunnel
    Tunnel --> Caddy
    App --> PostgreSQL
    App -.->|Fetch secrets| OpenBao
    Prometheus --> Core
    Prometheus --> App
    Prometheus --> Grafana
    Loki --> Grafana
    Firewall -. protects .-> Host
```

## Notes

- The host is bare-metal Debian 13 with no hypervisor layer.
- Core services run natively under systemd. Ollama is bound to loopback with
  Intel iGPU acceleration (`OLLAMA_VULKAN=1`, `OLLAMA_IGPU_ENABLE=1`) and
  systemd resource limits. Its dedicated service user has render/video device
  access.
- AdGuard DNS listens on the private bridge addresses, not the LAN or the
  NetBird local DNS listener. NetBird split DNS routes the `internal` domain
  to AdGuard through the advertised private route.
- AdGuard's wildcard `*.internal` rewrite points names at the host's NetBird
  address. Caddy binds only to approved private addresses, uses its internal
  CA, and proxies named services to loopback.
- `ollama.internal` is configured. Caddy sites for `openbao.internal` and
  `adguard.internal` are still to be added after confirming each service's
  local UI/API listener.
- Caddy starts after NetBird and binds only to the NetBird and private bridge
  addresses. Its internal CA root certificate is trusted on the operator
  workstation.
- Host `nftables` denies local-LAN ingress. NetBird access is private and must
  be scoped to required ports. A temporary broad NetBird peer policy remains
  to be narrowed; no public SSH or direct public host ports are used.
- Cloudflare Tunnel provides intentional public ingress to Caddy. Private
  administration sites are not published through the tunnel. The public path
  and its security posture are specified in
  [05-public-serving.md](05-public-serving.md).
- Application deployment targets the Debian host over NetBird/SSH. Container
  runtime selection for application workloads remains subject to firewall
  review.
