# Host Baseline

**Status:** Current baseline — cleanup applied 2026-12-22; runtime substrate
and OpenBao added 2026-12-26. Superseded where noted by
[ADR 0003](../decisions/0003-platform-runtime-and-provisioning.md) and
[ADR 0004](../decisions/0004-openbao-secrets-architecture.md).
**Scope:** Bare-metal Debian 13 host serving the portfolio through Cloudflare
Tunnel/Caddy and Ollama through NetBird, with rootless Podman/OpenBao under
`podman_svc`.

The host is a single bare-metal Debian 13 machine. AdGuard Home, dnsmasq,
Proxmox/PVE, LXC, the private bridges, Tailscale, rpcbind, and postfix were
removed on 2026-12-22 and remain absent. Rootless Podman and OpenBao were
reintroduced on 2026-12-26 under dedicated `podman_svc` (ADR 0003 #18,
ADR 0004). Future services are added only when there is an actual need.

Addresses, peer identities, and device names are written as role placeholders
(`<lan-address>`, `<lan-gateway>`, `<overlay-address>`). Real values stay in
gitignored operator configuration, not in this public repository.

## 1. Packages

| Package / source | Current | Target | Action | Why |
| --- | --- | --- | --- | --- |
| `netbird`, `netbird-ui` | Vendor repo enabled; steady-state pinning removed (ADR 0003 #25) | Normal OS update policy; RB-008 dead-man helper retained | **Keep** | Overlay remote access. |
| `caddy` | 2.11.9 (Caddy vendor repo), enabled | Keep | **Keep** | Public loopback origin and the internal Ollama site. |
| `cloudflared` | 2026.12.2-2 (vendor package), enabled | Keep | **Keep** | Outbound tunnel for the public portfolio. |
| `ollama` | Native script install, loopback only | Keep native | **Keep** | Local operator inference service; see §8. |
| `ifupdown`, `nftables`, `chrony`, `smartmontools`, `systemd-resolved` | Installed | Keep | **Keep** | Direct NIC networking, host firewall, time, disk health, host resolver. |
| `openssh-server`, GitHub Actions runner | Installed | Keep | **Keep** | Operator and deployment access over NetBird. |
| AdGuard Home, `dnsmasq` | Removed | Absent | **Absent** | No host DNS server; `.internal` split DNS is no longer pursued. |
| `podman` (rootless) | Podman 5.4.2 under dedicated `podman_svc` (uid 104, linger, subuid/subgid `231072:65536`) | Keep | **Keep** | Container substrate for OpenBao and future services (ADR 0003 #18). No Docker/k3s. |
| OpenBao | Rootless quadlet `openbao.container` under `podman_svc`; `127.0.0.1:8200` TLS, PebbleDB, Shamir 5/3 | Keep | **Keep** | Secrets authority for KV v2, PKI, and dynamic DB creds (ADR 0004). |
| `proxmox-ve`, `pve-*`, `libpve-*`, `proxmox-*`, PVE kernels | Removed; Debian-native boot/LVM packages restored | Absent | **Absent** | Bare metal; no hypervisor layer. |
| LXC packages (`lxc*`, `lxcfs`) | Removed | Absent | **Absent** | No containers; leftovers from the hypervisor era. |
| `tailscale`, Tailscale repo/key | Removed | Absent | **Absent** | Superseded by NetBird. |
| `podman-compose`, Docker, k3s | Absent | Absent | **Absent** | Rootless Podman quadlets only (ADR 0003 #18). |
| `rpcbind`, `postfix` | Removed | Absent | **Absent** | No consumers; wide/listening services removed. |
| `ifupdown2`, bridge utilities | Removed | Absent | **Absent** | Networking uses Debian `ifupdown` on the physical NIC. |

## 2. systemd units

| Unit | State | Action |
| --- | --- | --- |
| `netbird.service` | active, enabled, unpinned (ADR 0003 #25) | **Keep** |
| `caddy.service` | active, enabled; starts after NetBird | **Keep** |
| `openbao.service` (`podman_svc` user quadlet `openbao.container`) | active via `podman_svc` user manager with linger | **Keep** |
| `cloudflared.service` | active, enabled | **Keep** |
| `portfolio.service`, `portfolio-deploy.timer` | active/enabled | **Keep** |
| `ollama.service` | active, enabled, loopback only | **Keep** |
| `nftables.service`, `networking.service`, `systemd-resolved.service` | active, enabled | **Keep** |
| `ssh.service`, `chrony.service`, `smartmontools.service` | active, enabled | **Keep** |
| `actions.runner.jonathansmoley-provisioning.benedict.service` | active, enabled | **Keep** |
| `AdGuardHome.service`, `dnsmasq.service` | removed | **Absent** |
| `lxc*`, `lxcfs*`, PVE/Ceph/frr/zfs/libvirt units | removed | **Absent** |
| `tailscaled.service`, `rpcbind.service`, `postfix.service` | removed | **Absent** |

## 3. Interfaces and routes

| Interface / route | State | Action |
| --- | --- | --- |
| `lo` | Loopback | **Keep** |
| Physical NIC | Up; static `<lan-address>/24`; default via `<lan-gateway>` | **Keep** |
| `wt0` | Up; overlay address `<overlay-address>` | **Keep** |
| Private bridges (`vmbr*`) | Removed; no addresses, routes, NAT, or firewall branches | **Absent** |

There are no bridge forward/NAT rules. NetBird manages its own routing/NAT
rules while running.

## 4. Listeners

| Listener | State | Action |
| --- | --- | --- |
| SSH | `0.0.0.0:22` and `[::]:22`; input firewall permits only overlay access | **Keep** |
| Caddy public origin | `127.0.0.1:8080` -> portfolio `127.0.0.1:4321` | **Keep** |
| Caddy internal site | `<overlay-address>:443` (internal CA) -> Ollama `127.0.0.1:11434` | **Keep** |
| Caddy admin API | `127.0.0.1:2019` | **Keep** |
| Cloudflared metrics | `127.0.0.1:20241` | **Keep** |
| Ollama | `127.0.0.1:11434` | **Keep** |
| OpenBao | `127.0.0.1:8200` TLS (internal CA separate from PKI engine) | **Keep** |
| systemd-resolved stubs | `127.0.0.53:53`, `127.0.0.54:53` | **Keep** |
| NetBird local resolver | Loopback-only; NetBird-managed | **Keep** |
| AdGuard/dnsmasq, bridge IPs, portmapper, local mail | Absent | **Absent** |

No service is intentionally exposed on the LAN or a public interface. Public
traffic reaches the host only through the outbound Cloudflare Tunnel.

## 5. Firewall (`nftables`)

| Rule / policy | State | Action |
| --- | --- | --- |
| Input policy | `drop`; loopback and established/related accepted; ICMP allowed | **Keep** |
| Overlay access | `iifname "wt0" tcp dport { 22, 443 } accept` | **Keep** |
| Forward policy / NAT | No bridge forward or NAT rules | **Keep absent** |
| Local-LAN ingress | Denied by default input policy | **Keep** |

Use [RB-008](../runbooks/08-network-safe-apply.md) for any network-affecting
change.

## 6. Resolver ownership

`systemd-resolved` owns host resolution. `/etc/resolv.conf` points at the
resolved stub, and `/etc/systemd/resolved.conf` sets public upstream DNS
(`DNS=<resolver>` and `Domains=~.`). The host does not run a DNS server, and
there is no split-DNS zone or `*.internal` name service. `ollama.internal` is
a Caddy site name; operators either resolve the overlay address locally or use
an explicit `--resolve`/hosts entry. NetBird's local resolver behavior is
managed by NetBird and is not an AdGuard/dnsmasq remnant.

## 7. Boot, firmware, and pinning

- EFI boot uses the Debian shim/grub entry first; the Proxmox NVRAM entry,
  `/boot/efi/EFI/proxmox`, and `/boot/pve` are removed.
- `/boot/grub/grub.cfg` contains only Debian kernels.
- Steady-state NetBird version pinning was removed (ADR 0003 #25,
  provisioning #12); updates follow normal OS policy. The RB-008 dead-man
  helper/timer stays. Unattended upgrades remain disabled.

## 8. Ollama packaging decision

Ollama stays a **native systemd service** (`/usr/local/bin/ollama`,
`ollama.service`), not a Quadlet/container. It is the one service where
container packaging would fight the Intel iGPU access model; rootless Podman
under `podman_svc` exists only for quadlet services such as OpenBao and the
observability stack (ADR 0003 #18/#19).

Its runtime semantics are captured in
`/etc/systemd/system/ollama.service.d/override.conf`: Intel iGPU access via
`OLLAMA_VULKAN=1` and `OLLAMA_IGPU_ENABLE=1`, loopback bind on
`127.0.0.1:11434`, flash attention, 8192 context, `q4_0` KV cache, one loaded
model and one parallel request, five-minute keep-alive, and
`MemoryHigh=10G`, `MemoryMax=12G`, `MemorySwapMax=0`, and `OOMPolicy=stop`
(ADR 0003 #19). Revisit only if a real packaging or Quadlet requirement appears.

## Applying and verifying changes

1. Review the live state before changing anything; host state can drift.
2. Perform network-affecting steps only under [RB-008](../runbooks/08-network-safe-apply.md).
3. Codify removals and new services in `provisioning` as declared absence or
   explicit roles; do not make hand edits the only record.
4. Update this page in the same change that alters the baseline.

## 9. Secrets custody and backups

OpenBao is the secrets authority (ADR 0004); B1 local-always backup and B2
off-host-when-reachable design are specified in
[Secrets custody and backups](07-secrets-custody-and-backups.md). Shamir shares,
the restic password, and the OpenTofu state passphrase live in separate custody
and are never stored in Git or backups.

## 10. Observability stack (loopback-only)

Prometheus (`127.0.0.1:9090`), Grafana (`127.0.0.1:3000`), Loki
(`127.0.0.1:3100`), and Alloy run as rootless `podman_svc` quadlets alongside
host `prometheus-node-exporter.service` (`127.0.0.1:9100`) and a 30 s cgroup
memory textfile timer. No public, overlay, or LAN listener is added; operator
access is via NetBird SSH port-forward. Metrics/log retention is 7 days/168 h
and excluded from backups. See [RB-011](../runbooks/11-observability-operations.md)
and `provisioning/docs/observability-pattern.md`.

## Related

- [High-level architecture](01-high-level.md)
- [Networking & traffic flows](02-networking.md)
- [Public serving & security posture](05-public-serving.md)
- [Secrets custody and backups](07-secrets-custody-and-backups.md)
- [RB-008: Network changes — safe apply and break-glass](../runbooks/08-network-safe-apply.md)
- [RB-004: Recover host service](../runbooks/04-recover-host-service.md)
- [RB-010: OpenBao operations](../runbooks/10-openbao-operations.md)
- [RB-011: Observability operations](../runbooks/11-observability-operations.md)
