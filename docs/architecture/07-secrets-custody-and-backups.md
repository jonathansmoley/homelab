# Secrets Custody and Tiered Backups

**Status:** Accepted design (ADR 0003 #20–#22, ADR 0004, homelab #4/#7/#8).
**Implements:** [ADR 0004](../decisions/0004-openbao-secrets-architecture.md)
decision 34 (B1 + B2) and decision 33 (AppRole + OpenBao Agent).
**Operating procedures:** [RB-002](../runbooks/02-rotate-secrets.md),
[RB-003](../runbooks/03-restore-backup.md),
[RB-010](../runbooks/10-openbao-operations.md).

Real addresses, tunnel IDs, and secret values are operator state, never committed
here. Placeholders (`<bosco-overlay-address>`, `<tunnel-id>`, `<service>`) mark
values supplied at apply time from gitignored files or operator custody.

## 1. Secret inventory and custody (#4)

ADR 0004 supersedes the earlier SOPS + age assumption in homelab #4: OpenBao is
now the secrets authority for application credentials, and no age identity lives
on the host. SOPS + age remains a documented future option for bootstrapping
OpenBao itself only if off-host sealed config is needed; its identity would stay
in offline custody, never on the host.

| Secret / key material | Host location (mode/owner) | Custody & recovery | Rotation |
|-----------------------|----------------------------|--------------------|----------|
| OpenBao Shamir shares (5, threshold 3) | **Never on host disk** | 5 separate 1Password items + 1 share in a second offline custody location (ADR 0004 #30). Recovery via [RB-010](../runbooks/10-openbao-operations.md). | Re-generate with `bao operator generate-root` (legacy Shamir flow) and update all 5 custodians; revoke old root token. |
| OpenBao listener CA key | `/root/openbao-ca/ca.key` (`0600 root`) | Encrypted in B1/B2 (separate from Shamir shares); may also be regenerated and redistributed via `/etc/openbao/ca.crt`. | Mint new internal CA, update `ca.crt` on consumers, restart OpenBao. |
| Caddy internal CA keys + issued certs | `/var/lib/caddy/.local/share/caddy/pki/authorities/local/`, `.../certificates/local/` (`0700 caddy`) | Encrypted in B1/B2. | Stop Caddy, move old local CA state, start Caddy to mint a new CA, re-trust on operator devices (RB-002). |
| Cloudflare Tunnel credentials | `/etc/cloudflared/<tunnel-id>.json` (`0600 root`) | Encrypted in B1/B2. | Replace in Cloudflare dashboard, install new root-only file, restart `cloudflared` (RB-002). |
| NetBird peer identity / state | `/var/lib/netbird/` (`0700 root`) | Encrypted in B1/B2. Re-enrollable from dashboard. | Re-enroll using console or second verified session (RB-008). |
| GitHub Actions runner registration | `/opt/actions-runner/.credentials` and runner service | Regenerated on host; **excluded** from B1/B2. | Re-register runner; rotate repo secrets in GitHub settings. |
| GitHub Actions secrets/vars | GitHub repo settings (`ANSIBLE_HOST`, `ANSIBLE_USER`, `CADDY_INTERNAL_BIND_ADDRESSES`, `TOFU_STATE_PASSPHRASE`) | 1Password + GitHub; never in Git or host backups. | Rotate in GitHub and 1Password together. |
| Restic repository password (B2) | Root-only staging copy `/root/.config/homelab/restic-password` (`0600 root`), not printed in chat/CI | **Copy into 1Password + second offline custody**, then delete the staging copy. Excluded from B1 and B2 so a backup never contains its own key. | Create a new restic repo with a new password, migrate snapshots, then destroy the old repo. |
| OpenTofu encrypted state passphrase | Root-only staging copy `/root/.config/homelab/tofu-state-passphrase` (`0600 root`); `TF_ENCRYPTION` at runtime / `TOFU_STATE_PASSPHRASE` GitHub secret | **Copy into 1Password + second offline custody**, then delete the staging copy. Encrypted `terraform.tfstate` may be in B1/B2; the passphrase is never in Git or backups. | Rotate with OpenTofu `fallback {}` key provider rollover. |
| App service credentials (future) | OpenBao KV v2 / database engine; Agent renders `0600` loopback credentials at boot | JIT leases, no static plaintext DB password seed (ADR 0003 #21). | OpenBao policy/role rotation; dynamic DB creds expire automatically. |

**Rules:** no secret in Git, no Shamir share or restic password in any backup
archive, no secret printed to journals/CI logs. Root-only paths stay `0600` and
are verified by [RB-002](../runbooks/02-rotate-secrets.md).

Both the restic password and the OpenTofu state passphrase were generated
locally on 2026-12-26 into root-only staging files (`0600`) and were never
printed in chat or CI logs; `TOFU_STATE_PASSPHRASE` is set as a GitHub secret
for dispatch. **Operator action:** copy both values into 1Password plus the
second offline custody location, verify the fingerprints, then shred the
staging files with `sudo shred -u /root/.config/homelab/restic-password
/root/.config/homelab/tofu-state-passphrase`.

## 2. Worked example: boot-time secret delivery via OpenBao Agent (#4)

This replaces "decrypt one service environment file at boot" with the accepted
JIT pattern (ADR 0004 #33). No plaintext DB password is staged on disk.

1. Provision an AppRole for `<service>` with a policy allowing
   `read` on `database/creds/<service>-ro`. Deliver `role_id` and a
   **response-wrapped** `secret_id` as `0600` files owned by `podman_svc`
   (via systemd `LoadCredential` or one-time provisioning).
2. Run `openbao-agent` as the service's systemd/quadlet unit with an internal
   loopback-only config:

```hcl
auto_auth {
  method "approle" {
    mount_path = "auth/approle"
    config = {
      role_id_file_path                   = "/etc/credstore/<service>.role_id"
      secret_id_file_path                 = "/etc/credstore/<service>.secret_id"
      remove_secret_id_file_after_reading = true
    }
  }
  sink "file" {
    config = { path = "/run/<service>/agent-token" }
  }
}
cache { use_auto_auth_token = true }
listener "tcp" {
  address     = "127.0.0.1:8100"
  tls_disable = true
}
template {
  source      = "/etc/openbao/agent/<service>-db.env.ctmpl"
  destination = "/run/<service>/db.env"
  perms       = "0600"
  command     = "systemctl --user restart <service>.service"
}
```

3. The template reads `database/creds/<service>-ro` (short-lived TTL 1h /
   max 4h) and renders `PGUSER` / `PGPASSWORD` into `/run/<service>/db.env`
   (tmpfs). The Agent renews the lease; the application makes **one** OpenBao
   call at startup plus renewals, never per user request.
4. OpenBao must be unsealed first (3 shares, RB-010); dependent services fail
   closed until then, by design.

## 3. Tiered backup design (#8)

### Unit and timer layout

| Unit | Schedule | Behavior |
|------|----------|----------|
| `homelab-backup-b1.service` / `.timer` | Daily 03:00 | **Local always.** `scripts/backup-b1.sh` writes `/var/backups/homelab/b1-<timestamp>.tar.zst` + `.sha256` (umask `077`, dir `0700`). Exits non-zero on failure so local backup problems are visible. |
| `homelab-backup-b1-openbao.service` | On demand / before real secrets | Consistent B1 variant that briefly stops the `podman_svc` OpenBao quadlet (`systemctl --user stop openbao.service`) before archiving `/var/lib/openbao`, then restarts it; requires manual 3-share unseal (RB-010). |
| `homelab-backup-b2.service` / `.timer` | Daily 04:00 (deferred with #7) | **Off-host when reachable.** Probes `<bosco-overlay-address>` (ICMP + rest-server TCP with 2 s timeout). If unreachable, logs "skipped: target unreachable" and exits **0**; never fails the host. If reachable, runs encrypted `restic backup` from the local archive staging directory with `RESTIC_PASSWORD` from `/root/.config/homelab/restic-password` and records `/var/lib/homelab/backup-state/last-b2-success`. |
| `homelab-backup-b2-prune.service` / `.timer` | Weekly Sun 05:00 | Separate `restic forget --prune` (retention: 7 daily, 4 weekly, 6 monthly). `restic copy` does **not** propagate deletions, so remote prune is its own job gated on reachability. |
| `homelab-backup-freshness.service` / `.timer` | Daily 09:00 (deferred with #7) | Checks `last-b2-success` age; warns and exits non-zero if older than **14 days**, so a skipped copy cannot silently become "no backups". Does not stop services. |

Local retention: 7 daily + 4 weekly B1 archives in `/var/backups/homelab/`
(401 GiB free; archives of host config/state are small). B1 is a same-disk cache,
**not** durability — durability requires B2.

### Included vs excluded

**Included (encrypted at rest in B1, client-side encrypted again in B2):**
`/etc/caddy/`, `/etc/cloudflared/config.yml` and `<tunnel-id>.json`,
`/etc/openbao/ca.crt`, `/etc/nftables.conf`, systemd overrides/units for
caddy/ollama/portfolio/openbao, `/var/lib/caddy/.local/share/caddy/`,
`/var/lib/netbird/`, `/root/openbao-ca/`, `/home/podman_svc/openbao/`,
`/var/lib/openbao/` (only in the consistent OpenBao variant), gitignored
`provisioning/ansible/{inventory/hosts.yml,group_vars/homelab.yml}`, and
`provisioning/tofu/terraform.tfstate` (encrypted).

**Excluded:** Ollama models, `/var/log` (except the small OpenBao audit log if
explicitly included), `/srv/portfolio/{releases,current,shared}` (reproducible
from GitHub releases), `/opt/actions-runner/_work`, `/tmp`, caches, runner
credentials, `/root/.config/homelab/restic-password`, any `*openbao-init*`,
`*shamir*`, `*unseal*`, age identities, or static service tokens.

### Restore order

1. Stop affected services; preserve failed state.
2. `/etc` configuration and systemd units/overrides (expected root ownership).
3. Caddy internal CA state under `/var/lib/caddy/.local/share/caddy/` (`caddy:caddy`, `0700`) **before** starting `caddy.service`.
4. Cloudflared config + credentials (`0600 root`) before starting `cloudflared.service`.
5. NetBird state (`/var/lib/netbird/`, `0700 root`) — **only under RB-008** with a second verified session or console break-glass.
6. OpenBao listener CA (`/root/openbao-ca/`, `/etc/openbao/ca.crt`) and PebbleDB (`/var/lib/openbao/`, `podman_svc` UID mapping), then start quadlet and unseal with 3 shares per RB-010.
7. OpenTofu encrypted state (with passphrase from separate custody), gitignored operator vars.
8. Future PostgreSQL data, **after** OpenBao is unsealed and dynamic DB credentials are available.
9. Verify: public site `200`, internal Ollama path `200`, `bao status` unsealed, audit log active, no permission errors.

### Non-destructive restore drill (#8 acceptance)

`scripts/restore-drill.sh <b1-archive>` extracts to a root-only scratch directory
under `/tmp`, compares public config/certs with `diff` and sensitive files by
SHA-256 **only** (never printing secret contents), checks ownership/mode
metadata, and removes the scratch directory. Run before storing real data and
after any backup-layout change; record the result in RB-003.

## 4. Preparing `bosco` as the off-host target (#7)

**Decision (2026-12-26): deferred until LAN cooldown.** B2 systemd units,
rest-server/SFTP setup, and the 14-day freshness timer are **not deployed**.
B1 local-always backup is the only active tier; it is a same-disk cache, not
durability, so no real/irreplaceable data is stored until B2 is live and its
restore is rehearsed. Revisit this section once both boxes share a LAN (or
overlay throughput is measured and accepted) and choose rest-server vs SFTP.

ADR 0004 #34 and Decision 9 require the destination to be optional. Before
trusting it for bulk copies:

1. **Measure sustained throughput over NetBird** (RTT has been observed from
   5 ms to 580 ms). From benedict, transfer a 1 GiB test file three times
   (`dd if=/dev/zero of=<scratch>/test.img bs=1M count=1024` then `scp`/`rsync`
   to bosco) and record min/avg/max MiB/s. If throughput is low or erratic,
   B2 carries only small config/state archives; bulk DB dumps wait until both
   boxes share a LAN.
2. **Dedicate the 1.5 TB HDD** on `bosco` and move games to the boot M.2.
3. **Install `rest-server` as a Windows service** bound to
   `<bosco-overlay-address>:8000` only (never `0.0.0.0`), with a dedicated
   data directory and a local non-admin Windows account, plus HTTP basic auth
   (`.htpasswd`). NetBird encrypts the overlay transport; restic adds
   client-side encryption with a password held only in operator custody.
   Any benedict-side firewall change is local/console only (RB-008).
4. **SFTP fallback** if a Windows service is unwanted: enable OpenSSH Server on
   Windows bound to the overlay address with a dedicated backup user, and use a
   restic `sftp:` repository. No new inbound listener is opened on benedict.
5. **Acceptance:** from benedict, complete `restic init`, `restic backup`,
   `restic forget`, and `restic check` against bosco over the overlay, then
   verify the 14-day freshness check passes.

## Related

- [ADR 0003](../decisions/0003-platform-runtime-and-provisioning.md)
- [ADR 0004](../decisions/0004-openbao-secrets-architecture.md)
- [RB-002 Rotate Secrets](../runbooks/02-rotate-secrets.md)
- [RB-003 Restore Backup](../runbooks/03-restore-backup.md)
- [RB-008 Network Changes](../runbooks/08-network-safe-apply.md)
- [RB-010 OpenBao Operations](../runbooks/10-openbao-operations.md)
