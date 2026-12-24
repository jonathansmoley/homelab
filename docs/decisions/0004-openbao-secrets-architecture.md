# ADR 0004: OpenBao secrets architecture and operating model

- **Status:** Accepted
- **Date:** 2026-12-24
- **Deciders:** jsmoley
- **Tracking:** [homelab #31](https://github.com/jonathansmoley/homelab/issues/31),
  [homelab #4](https://github.com/jonathansmoley/homelab/issues/4),
  [homelab #7](https://github.com/jonathansmoley/homelab/issues/7),
  [homelab #8](https://github.com/jonathansmoley/homelab/issues/8),
  [provisioning #14](https://github.com/jonathansmoley/provisioning/issues/14),
  [homelab #32](https://github.com/jonathansmoley/homelab/issues/32)
- **Implements:** [ADR 0003](0003-platform-runtime-and-provisioning.md) decisions
  20, 21, 22 and 24.
- **Operational procedure:** [RB-010](../runbooks/10-openbao-operations.md).

## Context

ADR 0003 reintroduces OpenBao as the secrets authority: KV v2 for third-party
tokens, PKI for DB TLS certificates, and the database secrets engine for
short-lived dynamic Postgres credentials. It does not replace Caddy or the
Cloudflare Tunnel for public TLS. OpenBao is not deployed yet; this record fixes
the architecture before any real secret or database is created.

The host is a single Debian machine (20 GiB used of 443 GiB, 401 GiB available)
with nftables default-drop input, an RB-008 network-change guard, and no NAS.
The operator uses 1Password for password management and a second Windows 11 host
(`bosco`) that can serve as an off-host backup target.

OpenBao 2.7 documents PebbleDB as a durable single-server backend with no HA,
and provides `operator rotate-keys` (v2.4+) as the replacement for the
deprecated `operator rekey`.

## Decision

Each row records what is accepted **now** and the **documented long-term switch**
to implement later if the stated trigger occurs. Long-term switches are design
notes only — not implemented and not active defaults.

| # | Area | Now (accepted) | Long-term switch (documented, not implemented) |
|---|------|----------------|-----------------------------------------------|
| 29 | **Storage backend** | `storage "pebbledb"` on a dedicated host-owned directory (planned `/var/lib/openbao`, owned by `podman_svc`). Durable single-node KV; no HA. Backups are consistent filesystem copies (no `operator snapshot`). | Move to integrated storage (Raft) only if a second OpenBao node / HA is required, via a documented storage migration. |
| 30 | **Seal / unseal** | Default **Shamir seal, 5 shares / threshold 3**, no `seal` stanza. Shares stored as 5 separate 1Password items, plus one share in a second offline custody location so loss of 1Password access does not lock out recovery. Manual unseal on boot (3× `bao operator unseal`); shares are never written to host disk. Initial root token is bootstrap-only and revoked after setup. | Switch to **auto-unseal via off-host Cloud KMS** (S3) or a **PKCS#11/HSM** (S5) through OpenBao's documented seal migration if manual unseal becomes an availability burden. Explicitly reject `static` auto-unseal with a key sitting beside PebbleDB on the same disk: that moves the key next to the ciphertext and adds no protection (S2 is acceptable only if a trusted external source injects the key at boot). |
| 31 | **Listener TLS** | **L1:** bind `127.0.0.1:8200` only with TLS from a small internal CA; leaf cert SANs `127.0.0.1`, `localhost` (and overlay IP only if explicitly needed), 90-day validity, documented rotation/reload. The listener CA is separate from the PKI engine's root CA, avoiding cold-boot circularity. Caddy and the Cloudflare Tunnel remain unchanged. | Add mutual TLS (client-cert verification) on the listener if the number of local consumers grows; keep public TLS on Caddy/Cloudflare Tunnel. |
| 32 | **Secret engines** | `kv` (KV v2) for third-party tokens; `pki` for short-lived DB TLS certificates; `database` for dynamic Postgres credentials with per-service roles (e.g. `portfolio-ro`, TTL 1h / max 4h). Audit device enabled. No static DB password seed. | Extend policies/roles per new service; no architecture change needed. |
| 33 | **Service auth** | **A1:** AppRole per service + OpenBao Agent sidecar. `role_id` and a response-wrapped `secret_id` are delivered via systemd `LoadCredential` or a `0600` file owned by `podman_svc`; Agent authenticates, caches a short-lived token, and serves it over a loopback socket/file. Apps consume short-lived DB leases (one OpenBao call at startup + lease renewal, never per user request). | Upgrade to **`cert` auth (mTLS)** (A2) using PKI-issued client certs per service if/when mTLS is wanted across services. Static service tokens are rejected except for one-time bootstrap. |
| 34 | **Backup / restore** | **Tiered B1 + B2:** B1 = stop OpenBao briefly and write a compressed `tar.zst` archive of the PebbleDB directory under `/var/backups/openbao/` with checksum and retention ("local always"). B2 = encrypted restic snapshot pushed to `bosco` when reachable ("off-host when reachable"). Shamir shares and any future seal key material are **never** stored alongside backups. Rehearse restore before storing real secrets. | Add **B3** off-site encrypted cloud (rclone crypt / restic to OneDrive or Google Drive) or a NAS once available; keep client-side encryption and separate key custody. |
| 35 | **Deployment posture** | Rootless Podman quadlet under dedicated `podman_svc` (ADR-0003 #18), managed by that user's systemd manager with linger so it is available system-wide without a `jsmoley` login. No host or public port beyond loopback. Per-service memory/CPU cap and healthcheck (ADR-0003 #19). | Revisit placement only if a dedicated secrets host or HSM is introduced. |

## Consequences

**Positive**

- No external KMS or cloud dependency on day one; the root of trust is offline
  Shamir shares held in 1Password plus a second custody location.
- Consumers never hold long-lived secrets: OpenBao Agent mediates authentication
  and lease renewal, so users never interact with the OpenBao API directly.
- Local and off-host backup tiers fit existing hardware (401 GiB free on benedict,
  `bosco` as second host) without buying a NAS first.
- Every short-term choice has a documented migration path; seal migration,
  storage migration, and auth upgrade are deliberate future changes.

**Negative, accepted**

- Reboot requires an operator to unseal OpenBao with 3 shares; dependent services
  fail closed until then. This is intentional availability vs. security trade-off.
- Backups require stopping OpenBao (or a filesystem snapshot) because PebbleDB
  has no online snapshot command; brief planned downtime during backup.
- 1Password is a recovery dependency; the second offline custody share mitigates
  total loss of access but not delayed recovery.
- `bosco` off-host backups are best-effort when that host is reachable; B1 local
  archive is the guaranteed tier until a NAS/cloud target is added.

## Rejected alternatives

- **Raft / Integrated Storage now:** HA is unnecessary on one host and adds
  consensus operational surface.
- **`static` seal with key next to PebbleDB:** convenience auto-unseal that
  co-locates key and ciphertext; rejected as security theater.
- **Cloud KMS auto-unseal now:** adds a cloud account, host credentials, and
  recurring dependency before the platform has a consumer.
- **`transit` seal from a second OpenBao:** boot-order circularity on one host.
- **Plain HTTP loopback listener:** loopback TLS gives defense-in-depth against
  other local processes at low cost.
- **OpenBao PKI issuing its own listener cert:** cold-boot circularity (PKI is
  unavailable until unsealed).
- **Static service tokens or plaintext DB password seed:** contradict JIT
  credentials and ADR 0003 #21.
- **Backups that include unseal shares:** would let anyone with the archive
  decrypt everything.

## Follow-ups

- Implement RB-010 procedures and mark them tested on first real deployment
  (homelab #31).
- Resolve secret custody details (homelab #4), `bosco` backup target setup
  (homelab #7), and tiered backup design (homelab #8) before storing real data.
- Coordinate `podman_svc` substrate and cgroup budgets (provisioning #14) and
  shared PostgreSQL with dynamic creds (homelab #32).
