# Runbook: OpenBao operations

**ID:** RB-010  
**Last Updated:** 2026-12-26  
**Owner:** jsmoley  
**Last Tested:** 2026-12-26 (init, declarative audit, engine bootstrap, restart-seal/unseal, and Shamir 5/3 break-glass root regeneration all rehearsed on live OpenBao 2.7.4)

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
- `bao` CLI 2.7.4 at `/usr/local/bin/bao` (extracted from the pinned image), on
  `PATH` for normal shells.
- 1Password access to the 5 unseal key shares, plus the second offline custody
  location holding at least one share.
- Internal CA at `/root/openbao-ca/ca.key` (root-only key, `0600`); its public
  CA cert is copied to `/etc/openbao/ca.crt` (`0644`) and client env is set by
  `/etc/profile.d/openbao.sh` + `/etc/environment`:
  `BAO_ADDR=https://127.0.0.1:8200`, `BAO_CACERT=/etc/openbao/ca.crt`.
  `bao` commands then work without per-command flags. **Never** export
  `BAO_TOKEN` in a shell profile or `/etc/environment`; pass bootstrap/recovery
  tokens only for the single command that needs them.
- No public listener; only loopback (and overlay address if explicitly enabled).
- Network/firewall changes follow [RB-008](08-network-safe-apply.md) and are
  never dispatched from CI.

## Procedure

Live paths on benedict (`provisioning` `roles/openbao`, merged in PR #18/#19/#20/#21/#22):
`<OPENBAO_DATA_DIR>` = `/var/lib/openbao` (host, mode `0700`), audit dir
`/var/log/openbao` (host, mode `0750`), `<CONFIG_DIR>` =
`/home/podman_svc/openbao` (TLS under `tls/`, config under `config/`), and
`<BACKUP_DIR>` = `/var/backups/openbao`. Because the container runs as
`openbao` uid `100:1000` under rootless Podman, host dirs are owned by the
mapped subordinate IDs `231171:232071` (subuid/subgid start `231072`), not by
the `podman_svc` login UID.

### 1. Bootstrap and init (once)

1. The `openbao` role renders `openbao.hcl` with PebbleDB storage, TLS listener,
   and **no `seal` stanza** (Shamir default):

   ```hcl
   ui = false
   disable_mlock = true   # rootless container cannot mlock

   storage "pebbledb" {
     path = "/openbao/file"   # host /var/lib/openbao
   }

   listener "tcp" {
     address       = "0.0.0.0:8200"  # published only on 127.0.0.1:8200
     tls_cert_file = "/openbao/tls/openbao.crt"
     tls_key_file  = "/openbao/tls/openbao.key"

     # Loopback-only: keep Shamir 5/3 break-glass root regeneration possible
     # (section 5) without a long-lived privileged token on the host.
     disable_unauthed_generate_root_endpoints = false
     disable_unauthed_rekey_endpoints         = true
   }

   api_addr     = "https://127.0.0.1:8200"
   cluster_addr = "https://127.0.0.1:8201"

   audit "file" "persistent" {
     description = "Persistent audit log on the audit volume"
     options {
       file_path = "/openbao/logs/audit.log"
     }
   }
   ```

   OpenBao 2.4+ refuses `bao audit enable` via the API; audit devices are
   declared in `openbao.hcl` and enabled at start/`SIGHUP`. This writes to
   `/openbao/logs/audit.log` (host `/var/log/openbao/audit.log`).

2. Start the `podman_svc` quadlet (`openbao_start_service: true`, scoped
   `--tags openbao` apply) and verify `bao status` reports
   `Initialized: false`, `Sealed: true`.
3. Initialize with 5 shares and threshold 3 (run in the operator's own terminal
   so shares and root token never enter chat/logs; redirect to a root-only file
   and shred it after custody is recorded):

   ```bash
   sudo -n sh -c 'umask 077; bao operator init \
     -key-shares=5 -key-threshold=3 -format=json > /root/openbao-init.json'
   ```

4. **Read `/root/openbao-init.json` and capture all 6 values BEFORE deleting
   it**: store the 5 unseal keys as 5 separate 1Password items, put at least one
   share in the second offline custody location (`bosco`, Windows 11 host), and
   store the bootstrap root token in 1Password only for the duration of step 5.
   Do not paste shares into chat/logs or commit them. Only after custody is
   verified, shred `/root/openbao-init.json` — shredding it before capturing the
   shares permanently loses access to the initialized store.
   Performed 2026-12-26: shares are in 1Password + offline custody,
   `/root/openbao-init.json` was shredded after the recovery rehearsal passed,
   and the bootstrap root token was revoked.
5. Use the initial root token **once** (in `BAO_TOKEN` for that command only)
   to enable `kv` (KV v2), `pki`, `database`, policies, and the first AppRole.
   The audit device is declarative in `openbao.hcl` (section 1), not enabled via
   API. Then revoke the root token:

   ```bash
   BAO_TOKEN=<bootstrap-root-token> bao token revoke -self
   ```

   Root-token regeneration is covered in section 5; no long-lived root token is
   kept on the host.

### 2. Seal / unseal on boot

Seal (planned maintenance or emergency): `bao operator seal` requires a
root/sudo-capable token in OpenBao 2.7 (no token returns 403). With the root
token revoked after bootstrap, restart the service to seal it cleanly:

```bash
sudo -n -u podman_svc XDG_RUNTIME_DIR=/run/user/104 systemctl --user restart openbao.service
```

If a break-glass root token has been generated (section 5), use it for
`bao operator seal` and revoke the token afterwards.

Unseal — supply 3 distinct shares. OpenBao 2.7.4's `bao operator unseal` does
**not** accept `-` for stdin; run it with no key argument so it prompts
`Key (will be hidden):` (or feed that prompt over a pty), keeping shares out of
shell history and process arguments:

```bash
for i in 1 2 3; do
  bao operator unseal
done
bao status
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

Requires 3 current unseal shares and the OTP generated at start. OpenBao
2.5.3+ disables the unauthenticated `sys/generate-root/*` endpoints by default;
the loopback-only listener in section 1 sets
`disable_unauthed_generate_root_endpoints = false` so Shamir shares remain the
recovery root of trust without keeping a standing privileged token on the host.
Never enable this flag on a non-loopback listener.

In OpenBao 2.6+, `bao operator generate-root` (including `-generate-otp` and
`-decode`) uses the authenticated `/sys/generate-root-token/*` endpoints and
returns 403 without a token. With the bootstrap root token revoked, use the
unauthenticated legacy `/sys/generate-root/*` endpoints and `/sys/decode-token`
on the loopback-only listener instead:

```bash
# Start an attempt; capture OTP and nonce
start=$(bao write -format=json -f sys/generate-root/attempt)
otp=$(printf '%s' "$start" | jq -r '.data.otp')
nonce=$(printf '%s' "$start" | jq -r '.data.nonce')

# Supply 3 distinct unseal shares; key=- reads stdin so shares stay out of argv/history
encoded=""
for i in 1 2 3; do
  read -rsp "Unseal key $i: " share; echo
  resp=$(printf '%s' "$share" | bao write -format=json sys/generate-root/update key=- nonce="$nonce")
  encoded=$(printf '%s' "$resp" | jq -r '.data.encoded_token // empty')
done
unset share

# Decode locally (base64 + XOR with OTP); /sys/decode-token performs the same operation
token=$(bao write -field=token sys/decode-token encoded_token="$encoded" otp="$otp")
```

Use `$token` only for the specific bootstrap/recovery task (e.g.
`BAO_TOKEN="$token" bao operator seal`), then revoke it
(`BAO_TOKEN="$token" bao token revoke -self`) and unset `$otp`, `$encoded`,
`$token`. Prefer AppRole/Agent for normal operations.

### 6. Listener TLS issuance and rotation (L1)

The listener CA is separate from the PKI engine root (cold-boot circularity).
1. Keep the internal CA private key offline or in a `0600` root-owned location
   outside `<OPENBAO_DATA_DIR>` (currently `/root/openbao-ca/ca.key`, mode
   `0600`); publish only the public CA cert to `/etc/openbao/ca.crt` (`0644`).
2. Issue a leaf cert with SANs `127.0.0.1`, `localhost` (and overlay IP only if
   used), and write cert/key with mapped ownership `231171:232071` (key `0600`,
   cert `0644`) in `<CONFIG_DIR>/tls/`. Current leaf issued 2026-12-24, expires
   2029-03-29 (825 days); prefer shorter rotations (e.g. 90 days) going forward.
3. Reload/restart the OpenBao quadlet so it reads the new cert; restart local
   consumers if the CA changed.
4. Record issuance and expiry dates. Rotate before expiry.

The `pki` secrets engine's root CA issues **DB TLS certs** only (ADR 0004 #32),
not the listener cert.

### 7. Engines, policies, and service auth (A1)

File audit is already declared in `openbao.hcl` (section 1) and enabled at
start. Engines were enabled on 2026-12-26 with the bootstrap root token:
`kv` v2 at `kv/`, `pki` at `pki/`, `database` at `database/`, and `approle`
auth at `approle/` (verified via `bao secrets list` / `bao auth list`).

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
sudo -n -u podman_svc XDG_RUNTIME_DIR=/run/user/104 systemctl --user stop openbao.service
sudo install -d -m 0700 -o 231171 -g 232071 /var/backups/openbao
stamp=$(date -u +%Y%m%dT%H%M%SZ)
sudo tar -C "$(dirname <OPENBAO_DATA_DIR>)" -cf - "$(basename <OPENBAO_DATA_DIR>)" \
  | zstd -T0 > "/var/backups/openbao/openbao-$stamp.tar.zst"
sha256sum "/var/backups/openbao/openbao-$stamp.tar.zst" \
  > "/var/backups/openbao/openbao-$stamp.sha256"
sudo -n -u podman_svc XDG_RUNTIME_DIR=/run/user/104 systemctl --user start openbao.service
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
   mapped ownership `231171:232071` and mode `0700`.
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
- Failed root-token generation: `bao delete sys/generate-root/attempt`
  (legacy unauthenticated endpoint; `bao operator generate-root -cancel`
  requires a token).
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
