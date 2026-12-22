# Runbook: Rotate Secrets

**ID:** RB-002  
**Last Updated:** 2026-12-22  
**Owner:** Platform operator  
**Last Tested:** Not yet tested

## Purpose

Rotate host platform credentials safely. The host does **not** run OpenBao or
another centralized secret store; platform secrets are root-only files and
operator-held state. The SOPS + age custody design remains open in homelab #4.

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
| Cloudflare Tunnel credentials | `/etc/cloudflared/<tunnel-id>.json`, root-only `0600`, referenced by `/etc/cloudflared/config.yml` | Regenerate/replace in Cloudflare, install the new root-only file, restart `cloudflared`, confirm tunnel connections and public `200`. |
| Caddy internal CA | `/var/lib/caddy/.local/share/caddy/pki/authorities/local/` and issued certs under `/var/lib/caddy/.local/share/caddy/certificates/` | Back up first. To rotate, stop Caddy, move/remove the old local CA state, start Caddy to mint a new CA, then update trust on operator devices. Internal clients must re-trust the new root. |
| NetBird peer state | `/var/lib/netbird/` (root-only profile, private keys, state) | Re-enroll from the NetBird dashboard. This can cut overlay access: use console or a second peer and follow [RB-008](08-network-safe-apply.md). |
| GitHub Actions runner / CI secrets | Runner registration on the host and repository secrets/variables in GitHub | Re-register the runner or rotate repository secrets in GitHub settings; never place values in Git or logs. |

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
- [RB-001 Deploy Service](01-deploy-service.md)
- [RB-004 Recover Host Service](04-recover-host-service.md)
- [RB-008 Network Changes](08-network-safe-apply.md)
