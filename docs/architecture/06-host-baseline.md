# Host Baseline & Prune List

**Status:** Inventory 2026-12-18; proposed target, **not applied**.
**Scope:** Bare-metal Debian host that runs NetBird, AdGuard Home, Caddy,
Cloudflare Tunnel, and the portfolio service.

This is the working inventory for homelab #6. It records what exists now, the
target state, and the keep/remove/replace decision. It is a **documentation
change only**: nothing is removed or reconfigured here. Codifying declared
absence in `provisioning` is a separate change under the
[minimum-viable Ansible pattern](../../../provisioning/docs/ansible-pattern.md).

Addresses, peer identities, and device names are written as role placeholders
(`<overlay-address>`, `<bridge-mgmt>`, `<bridge-isolated-a/b>`). Real values
stay in gitignored operator configuration, not in this public repository.

## 1. Packages

| Package / source | Current | Target | Action | Why / verification |
| --- | --- | --- | --- | --- |
| `netbird`, `netbird-ui` | 0.85.0, vendor repo enabled | Same version, pinned | **Keep + pin** | Overlay remote access; pin and hold per RB-008. |
| AdGuard Home (vendor binary) | Installed, systemd-managed | Keep | **Keep** | Split DNS; rewrites verified specific-before-wildcard. |
| `caddy`, `cloudflared` | Distro/vendor packages, enabled | Keep | **Keep** | Public ingress path and internal TLS. |
| `tailscale`, `tailscale-archive-keyring`, vendor repo | Installed; repo commented out; units disabled | Absent | **Remove** | Superseded by NetBird; no active peer or listener. |
| `proxmox-ve`, `pve-*`, `libpve-*`, `proxmox-*`, PVE kernels | Installed; no enabled PVE service; enterprise source disabled | Absent | **Remove** | Half-removed hypervisor stack; no workloads. Confirm no boot dependence before removal. |
| `podman`, `podman-compose` | Installed; no containers | Absent | **Remove** | Empty runtime; container adoption deferred by design. |
| LXC packages (`lxc*`, `lxcfs`) | Installed; no containers | Absent | **Remove** | Empty runtime; leftover from hypervisor era. |
| `rpcbind` | Installed, active, listening on all addresses | Absent | **Remove** | Portmapper has no consumer; wide listener. |
| `postfix` | Installed, active, loopback `:25`, empty queue | Absent | **Remove** | No local mail consumer identified; confirm before removal. |
| `ollama` | Installed, loopback only | Keep | **Keep** | Local operator inference service. |

## 2. systemd units

| Unit | Current | Target | Action |
| --- | --- | --- | --- |
| `netbird.service` | active, enabled | active, enabled, version-held | **Keep** |
| `AdGuardHome.service` | active, enabled, web UI loopback-only | Keep | **Keep** |
| `caddy.service` | active, enabled | Keep | **Keep** |
| `cloudflared.service` | active, enabled | Keep | **Keep** |
| `portfolio.service`, `portfolio-deploy.timer` | active/enabled | Keep | **Keep** |
| `chronyd`, `ssh.service` | active, enabled | Keep; sshd config replaced | **Replace config** |
| `tailscaled.service`, `tailscale-wait-online.service` | disabled, inactive | Absent | **Remove** |
| `caddy-api.service`, `podman*.service`, `lxc@.service` | disabled | Absent | **Remove** |
| `lxc.service`, `lxc-net.service`, `lxc-monitord.service`, `lxcfs.service` | active/enabled | Absent | **Remove** (after confirming no containers) |
| `rpcbind.service`, `postfix.service` | active/enabled | Absent | **Remove** |
| `unattended-upgrades` | inactive | inactive | **Keep** (updates stay operator-controlled) |

## 3. Interfaces and routes

| Interface / route | Current | Target | Action |
| --- | --- | --- | --- |
| `lo` | Loopback | Keep | **Keep** |
| Physical LAN link | No address; no service bound | Unaddressed, no ingress | **Keep** |
| `<bridge-mgmt>` | Up; default route; DNS/HTTPS listeners | Keep | **Keep** |
| `<bridge-isolated-a/b>` | Down / no-carrier; DNS and HTTPS listeners configured | Keep until clients are defined; document no-carrier | **Keep + review** |
| NetBird interface (`wt0`) | Up; overlay route and local DNS listener | Keep; DNS moves to loopback | **Keep** |
| Forward/NAT rules | Isolated bridges → management bridge; masquerade | Keep, narrow to documented flows | **Replace after review** |

## 4. Listeners

| Listener | Current | Target | Action |
| --- | --- | --- | --- |
| NetBird local DNS | `<overlay-address>:53` (UDP/TCP) | `127.0.0.1:5053` | **Replace** — see RB-009 |
| AdGuard DNS | `<bridge-mgmt>:53`, `<bridge-isolated-a>:53` | Add `<overlay-address>:53`; keep bridge listeners | **Replace** — see RB-009 |
| systemd-resolved stubs | `127.0.0.53:53`, `127.0.0.54:53` | Keep | **Keep** |
| sshd | `0.0.0.0:22` and `[::]:22`; password auth enabled | Bind only to approved private interfaces; key-only | **Replace** |
| Portmapper | `0.0.0.0:111` | Absent | **Remove** |
| Local mail | `127.0.0.1:25` | Absent | **Remove** |
| Caddy | `127.0.0.1:8080` (origin), `127.0.0.1:2019` (admin), private `:443` sites | Keep | **Keep** |
| AdGuard web UI | `127.0.0.1:3000` | Keep | **Keep** |
| Cloudflared metrics | Loopback only | Keep | **Keep** |
| Operator tooling (inference, agent) | Loopback only | Keep | **Keep** |
| NetBird internals (WireGuard port, local proxy, ephemeral loopback port) | As installed | Keep; no manual rule | **Keep** |

## 5. Firewall (`nftables`)

| Rule / policy | Current | Target | Action |
| --- | --- | --- | --- |
| Input and forward policies | `drop` | `drop` | **Keep** |
| Loopback, established/related, ICMP | Accepted | Keep | **Keep** |
| Overlay SSH and HTTPS | Allowed from overlay interface | Keep, scoped to approved peers | **Keep + review** |
| Overlay DNS to management bridge | Allowed on `:53` | Redirect to overlay AdGuard listener | **Replace** — see RB-009 |
| Isolated bridge DNS/HTTPS allowances | Broad | Narrow to documented clients | **Replace after review** |
| Ad-hoc changes | Not labeled | Every temporary change labeled and dead-man armed | **Replace** — see RB-008 |
| Forward/masquerade | Isolated bridges to management bridge | Keep, no LAN ingress | **Keep + review** |

## 6. Resolver ownership

`/etc/resolv.conf` is a regular file whose contents describe a
systemd-resolved stub configuration. The target is a single documented owner
for host resolution; the discrepancy is a **preflight check in RB-009**, not a
change in this inventory. Do not rewrite resolver files during the DNS
migration unless the preflight explicitly requires it.

## 7. Version pinning

No apt preference or hold currently pins NetBird. The target is an apt
preference plus `apt-mark hold` for `netbird` and `netbird-ui` at the verified
version, with no unattended upgrades. Vendor repos for superseded products
should be absent, not merely commented out.

## Applying this list

1. Review this table against live state before each removal; host state drifts.
2. Perform network-affecting steps only under [RB-008](../runbooks/08-network-safe-apply.md).
3. Land removals as declared absence in `provisioning`, then apply through the
   accepted Ansible pattern; do not hand-remove and call it done.
4. Update this table in the same PR that changes the target state.

## Related

- [Networking & traffic flows](02-networking.md)
- [RB-008: Network changes — safe apply and break-glass](../runbooks/08-network-safe-apply.md)
- [RB-009: NetBird DNS / :53 migration](../runbooks/09-netbird-dns-migration.md)
- [RB-004: Recover host service](../runbooks/04-recover-host-service.md)
