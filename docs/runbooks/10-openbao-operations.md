# Runbook: OpenBao operations

**ID:** RB-010  
**Last Updated:** 2026-12-24  
**Owner:** jsmoley  
**Last Tested:** Not yet tested (design procedure; OpenBao is not deployed)

## Purpose

Bootstrap, unseal, rotate keys and certificates, manage engine configuration,
and back up/restore the single-node OpenBao instance that serves KV v2, PKI,
and dynamic database credentials. Implements [ADR 0004](../decisions/0004-openbao-secrets-architecture.md)
and [ADR 0003](../decisions/0003-platform-runtime-and-provisioning.md).

## When to Use

- First deployment / initialization of OpenBao.
- After a host reboot or service restart (unseal).
- Scheduled unseal-key rotation, storage-encryption-key rotation, root-token
  regeneration, or listener certificate rotation.
- Creating a KV mount, PKI role, database role, or AppRole for a new service.
- Taking or restoring a backup.

## Prerequisites

- Access to the `podman_svc` systemd user manager (linger enabled, ADR 0003 #18).
- `bao` CLI available on the host (matching the deployed OpenBao version).
- 1Password access to the 5 unseal key shares, plus the second offline custody
  location holding at least one share.
- Internal CA and its leaf certificate for `127.0.0.1:8200` (L1, ADR 0004 #31).
- No public listener; only loopback (and overlay address if explicitly enabled).
- Network/firewall changes follow [RB-008](08-network-safe-apply.md) and are
  never dispatched from CI.

## Procedure

Paths below are planned, not yet created: `<OPENBAO_DATA_DIR>` (e.g.
`/var/lib/openbao`, owned by `podman_svc`), `<CONFIG_DIR>` (quadlet/config
directory for `podman_svc`), and `<BACKUP_DIR>` (`/var/backups/openbao`).

### 1. Bootstrap and init (once)

1. Configure `openbao.hcl` with PebbleDB storage, loopback TLS listener, and
   **no `seal` stanza** (Shamir default):

   ```hcl
   storage "pebbledb" {
     path = "/var/lib/openbao"
   }

   listener "tcp" {
     address     = "127.0.0.1:8200"
     tls_cert_file = "<CONFIG_DIR>/tls/openbao.crt"
     tls_key_file  = "<CONFIG_DIR>/tls/openbao.key"
   }

   audit {
     file_path = "/var/log/openbao/audit.log"
   }

   ui = false
   disable_mlock = false
   ```

2. Start the `podman_svc` quadlet and verify `bao status` reports
   `Initialized: false`, `Sealed: true`.
3. Initialize with 5 shares and threshold 3:

   ```bash
   bao operator init -key-shares=5 -key-threshold=3
   ```

4. **Immediately** store the 5 unseal keys as 5 separate 1Password items and
   place at least one share in the second offline custody location. Do not write
   shares to host disk, logs, shell history, or git.
5. Use the initial root token **once** to enable `kv` (KV v2), `pki`,
   `database`, the audit device, policies, and the first AppRole. Then revoke it:

   ```bash
   bao token revoke -self
   ```

   Root-token regeneration is covered in section 5; no long-lived root token is
   kept on the host.

### 2. Seal / unseal on boot

Seal (planned maintenance or emergency):

```bash
BAO_ADDR=https://127.0.0.1:8200 bao operator seal
```

Unseal — supply 3 distinct shares. Use `-` to read from stdin so shares never
appear in shell history or process arguments:

```bash
for i in 1 2 3; do
  read -rsp "Unseal key $i: " share; echo
  printf '%s' "$share" | BAO_ADDR=https://127.0.0.1:8200 bao operator unseal -
done
unset share
BAO_ADDR=https://127.0.0.1:8200 bao status
```

Verification: `Sealed: false`, `Unseal Progress: 0/3`, `Initialized: true`.
Consumers (OpenBao Agent, API, Postgres dynamic creds) fail closed until
unsealed. There is no auto-unseal in this configuration (ADR 0004 #30).

### 3. Rotate unseal keys (Shamir rekey, 5/3)

OpenBao 2.4+ uses `operator rotate-keys`; `operator rekey` is deprecated.

```bash
BAO_ADDR=https://127.0.0.1:8200 bao operator rotate-keys -init -key-shares=5 -key-threshold=3
# Record the returned nonce; then supply 3 EXISTING shares against that nonce:
for i in 1 2 3; do
  read -rsp "Current unseal key $i: " share; echo
  printf '%s' "$share" | BAO_ADDR=https://127.0.0.1:8200 bao operator rotate-keys -nonce="<NONCE>" -
done
unset share
```

Store the 5 **new** shares in 1Password and the offline location, then verify a
seal/unseal cycle with the new shares before deleting the old items. Optional
verification: `bao operator rotate-keys -verify -nonce="<VERIFY_NONCE>"`.

### 4. Rotate storage encryption key (online)

Rotates the key ring used to encrypt PebbleDB data; no downtime and no change
to unseal keys:

```bash
BAO_ADDR=https://127.0.0.1:8200 bao operator rotate
```

Record the new `Key Term` in the operator log.

### 5. Regenerate the root token (break-glass only)

Requires 3 current unseal shares and the OTP generated at start:

```bash
otp=$(bao operator generate-root -generate-otp)
BAO_ADDR=https://127.0.0.1:8200 bao operator generate-root -init -otp="$otp"
# Supply 3 unseal shares with the returned nonce:
for i in 1 2 3; do
  read -rsp "Unseal key $i: " share; echo
  printf '%s' "$share" | BAO_ADDR=https://127.0.0.1:8200 bao operator generate-root -otp="$otp" -nonce="<NONCE>" -
done
unset share
# Decode the returned encoded token:
BAO_ADDR=https://127.0.0.1:8200 bao operator generate-root -decode="<ENCODED>" -otp="$otp"
```

Use the token for the specific bootstrap/recovery task, then revoke it
(`bao token revoke -self`) and unset `$otp`. Prefer AppRole/Agent for normal
operations.

### 6. Listener TLS issuance and rotation (L1)

The listener CA is separate from the PKI engine root (cold-boot circularity).
1. Keep the internal CA private key offline or in a `0600` root-owned location
   outside `<OPENBAO_DATA_DIR>`.
2. Issue a 90-day leaf cert with SANs `127.0.0.1`, `localhost` (and overlay IP
   only if used), and write cert/key `0600` owned by `podman_svc`.
3. Reload/restart the OpenBao quadlet so it reads the new cert; restart local
   consumers if the CA changed.
4. Record issuance and expiry dates. Rotate before expiry.

The `pki` secrets engine's root CA issues **DB TLS certs** only (ADR 0004 #32),
not the listener cert.

### 7. Engines, policies, and service auth (A1)

Enable engines (once): `kv` v2 at `kv/`, `pki` at `pki/`, `database` at
`database/`, and file audit at `/var/log/openbao/audit.log`.

- **KV v2:** third-party tokens, path per service (e.g. `kv/portfolio/<name>`).
- **PKI:** generate an internal root CA in `pki/`; define a DB-cert role with
  short TTL (e.g. 24h); consumers request certs via policy.
- **Database engine:** configure a Postgres connection using bootstrap
  credentials delivered out-of-band (never a plaintext file committed to a
  repo); define `portfolio-ro` with `default_ttl=1h`, `max_ttl=4h`.
- **AppRole + Agent:** create a policy-scoped role per service; generate
  `role_id` and a response-wrapped `secret_id` and deliver via systemd
  `LoadCredential` or a `0600` file owned by `podman_svc`. OpenBao Agent
  authenticates, caches a short-lived token on a loopback socket/file, and
  renews DB leases. Applications must bound DB connection lifetime so rotated
  credentials are picked up on reconnect.

### 8. Backup (B1 local, B2 off-host)

**Important:** PebbleDB has no `operator snapshot` command. Take a consistent
filesystem copy while OpenBao is stopped (or use a filesystem snapshot).

B1 — local compressed archive:

```bash
# Run user-manager commands as podman_svc (UID assigned in provisioning #14):
sudo -u podman_svc XDG_RUNTIME_DIR=/run/user/<PODMAN_SVC_UID> systemctl --user stop openbao.service
sudo install -d -m 0700 -o podman_svc -g podman_svc /var/backups/openbao
stamp=$(date -u +%Y%m%dT%H%M%SZ)
sudo tar -C "$(dirname <OPENBAO_DATA_DIR>)" -cf - "$(basename <OPENBAO_DATA_DIR>)" \
  | zstd -T0 > "/var/backups/openbao/openbao-$stamp.tar.zst"
sha256sum "/var/backups/openbao/openbao-$stamp.tar.zst" \
  > "/var/backups/openbao/openbao-$stamp.sha256"
sudo -u podman_svc XDG_RUNTIME_DIR=/run/user/<PODMAN_SVC_UID> systemctl --user start openbao.service
# then unseal (section 2)
```

B2 — encrypted off-host copy to `bosco` when reachable (restic repository
initialized separately with its own encryption password held outside OpenBao):

```bash
restic -r <BOSCO_RESTIC_REPO> backup /var/backups/openbao
```

Retention: keep recent local archives plus periodic off-host snapshots; prune
according to [homelab #8](https://github.com/jonathansmoley/homelab/issues/8).
**Never** store Shamir shares or any future static seal key in the same backup.

### 9. Restore

1. Stop OpenBao and move the current data dir aside (do not delete it).
2. Verify the archive checksum, then extract into `<OPENBAO_DATA_DIR>` with
   ownership `podman_svc:podman_svc` and mode `0700`.
3. Start OpenBao and unseal with 3 shares from 1Password (section 2).
4. Verify `bao status`, mounts (`bao secrets list`), audit device, policies,
   AppRoles, PKI root/roles, and database roles/leases.
5. Re-issue any rotated listener certs or response-wrapped secret-ids as needed,
   and confirm a service can fetch a fresh dynamic DB credential.

## Verification

- `bao status`: `Initialized: true`, `Sealed: false`, correct version.
- `bao audit list`, `bao secrets list`, `bao auth list` match expected config.
- `bao read database/creds/portfolio-ro` returns a short-lived credential, and
  the credential is revoked on lease expiry.
- Backup archive checksum matches and a restore rehearsal succeeds.

## Rollback

- Failed unseal-key rotation: `bao operator rotate-keys -cancel`, keep old
  1Password shares; no data loss.
- Failed root-token generation: `bao operator generate-root -cancel`.
- Failed certificate rotation: restore the previous cert/key pair `0600` and
  reload OpenBao; then unseal if it sealed.
- Failed restore: stop OpenBao, restore the moved-aside original data dir,
  start and unseal.

## Related

- [ADR 0003](0003-platform-runtime-and-provisioning.md),
  [ADR 0004](0004-openbao-secrets-architecture.md)
- [RB-002](02-rotate-secrets.md), [RB-003](03-restore-backup.md),
  [RB-008](08-network-safe-apply.md)
- [homelab #31](https://github.com/jonathansmoley/homelab/issues/31),
  [#4](https://github.com/jonathansmoley/homelab/issues/4),
  [#7](https://github.com/jonathansmoley/homelab/issues/7),
  [#8](https://github.com/jonathansmoley/homelab/issues/8)
