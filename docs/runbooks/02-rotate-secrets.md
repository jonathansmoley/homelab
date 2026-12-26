# Runbook: Rotate Secrets

**ID:** RB-002  
**Last Updated:** 2026-12-26  
**Owner:** Platform operator  
**Last Tested:** Not yet tested (full rotation rehearsal pending real data)

## Purpose

Rotate host platform credentials safely. [ADR 0004](../decisions/0004-openbao-secrets-architecture.md)
makes OpenBao the secrets authority for application credentials (JIT via AppRole
+ Agent); host/platform identity material remains root-only files and
operator-held custody. See [Secrets custody and backups](../architecture/07-secrets-custody-and-backups.md)
for the full inventory, rotation notes, and boot-time secret delivery example.

## When to Use

- Suspected or confirmed credential compromise
- Scheduled rotation
- Replacing a peer, tunnel, or service identity
- Before decommissioning an old credential

## Prerequisites

- NetBird SSH or physical console access to the host
- Access to the relevant provider dashboard (Cloudflare, NetBird, GitHub)
- A second verified session for any change that can affect overlay access
- Root-only backup of the current file/state before replacement

## Current secret inventory

| Secret | Location | Rotation notes |
| --- | --- | --- |
| OpenBao Shamir shares (5 / threshold 3) | Never on host disk; 5 separate 1Password items + 1 share in a second offline custody location | Follow [RB-010](10-openbao-operations.md) break-glass root regeneration, then rotate shares across all custodians; bootstrap root token is always revoked. |
| OpenBao listener CA key | `/root/openbao-ca/ca.key` (`0600 root`), public CA at `/etc/openbao/ca.crt` and `/root/openbao-ca/ca.crt` | Mint a new internal CA, update `ca.crt` on consumers, restart the OpenBao quadlet and unseal with 3 shares. Separate from the PKI engine root. |
| Cloudflare Tunnel credentials | `/etc/cloudflared/<tunnel-id>.json`, root-only `0600`, referenced by `/etc/cloudflared/config.yml` | Regenerate/replace in Cloudflare, install the new root-only file, restart `cloudflared`, confirm tunnel connections and public `200`. |
| Caddy internal CA | `/var/lib/caddy/.local/share/caddy/pki/authorities/local/` and issued certs under `/var/lib/caddy/.local/share/caddy/certificates/local/` (`0700 caddy`) | Back up first. To rotate, stop Caddy, move/remove the old local CA state, start Caddy to mint a new CA, then update trust on operator devices. Internal clients must re-trust the new root. |
| NetBird peer state | `/var/lib/netbird/` (`0700 root`: profile, private keys, state) | Re-enroll from the NetBird dashboard. This can cut overlay access: use console or a second peer and follow [RB-008](08-network-safe-apply.md). |
| B2 restic repository password | `/root/.config/homelab/restic-password` (`0600 root`), also in 1Password + second offline custody; **excluded from all backups** | Create a new restic repo with a new password, migrate snapshots, then destroy the old repo. |
| OpenTofu state passphrase | `TF_ENCRYPTION` at runtime / `TOFU_STATE_PASSPHRASE` GitHub secret; 1Password + GitHub | Rotate with OpenTofu `fallback {}` key provider rollover; never store the passphrase in Git or backups. |
| GitHub Actions runner / CI secrets | Runner registration on the host and repository secrets/variables in GitHub | Re-register the runner or rotate repository secrets in GitHub settings; never place values in Git or logs. |
| Service AppRole credentials (future) | `role_id` + response-wrapped `secret_id` (`0600 podman_svc`), consumed by OpenBao Agent | Re-provision the AppRole and Agent template; dynamic DB leases expire automatically. |

## Procedure

1. **Identify the secret and consumers** — record the location, service,
   owner, and how the service reads it (startup file, environment, or
   provider-managed identity).
2. **Back up the current material** — root-only copy with restrictive
   permissions (for example under `/root/backups/`).
3. **Generate and stage the replacement** — create the new value in the
   provider or offline, and write it to the root-only destination with the
   expected ownership and mode.
4. **Propagate and restart only the affected service** — validate config
   first where supported, restart the unit, and confirm it is active.
5. **Verify the dependent path** — public site, internal Ollama path, or
   overlay SSH as applicable.
6. **Revoke the old credential** — remove or disable it at the provider once
   the new one is confirmed working.

## Verification

- [ ] Affected service is active and healthy
- [ ] Relevant endpoint or overlay path works with the new credential
- [ ] Old credential no longer works or is revoked
- [ ] File ownership/modes remain root-only (or `caddy:caddy` for Caddy state)
- [ ] No secret value was printed to the journal, shell history, Git, or docs

## Rollback

1. Restore the previous root-only file/state from backup, or restore the old
   provider credential while it is still valid.
2. Restart only the affected service and re-run verification.
3. If overlay access is affected, use the console/break-glass path in
   [RB-008](08-network-safe-apply.md) before retrying.

## Related

- [Host baseline](../architecture/06-host-baseline.md)
- [Secrets custody and backups](../architecture/07-secrets-custody-and-backups.md)
- [RB-001 Deploy Service](01-deploy-service.md)
- [RB-004 Recover Host Service](04-recover-host-service.md)
- [RB-010 OpenBao Operations](10-openbao-operations.md)
- [RB-008 Network Changes](08-network-safe-apply.md)
