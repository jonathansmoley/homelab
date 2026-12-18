# Runbook: Network Changes — Safe Apply & Break-Glass

**ID:** RB-008  
**Last Updated:** 2026-12-18  
**Owner:** Platform operator  
**Last Tested:** 2026-12-18 (harmless labeled `nftables` rule; success-cancel via a second verified session and 10-minute timed auto-revert both passed)

## Purpose

Make host network and firewall changes with a bounded blast radius: every
change is labeled, armed with a dead-man timer, and automatically reverted
unless confirmed from a second verified session. Provide a console path for
the case where the overlay itself is the failure.

This is stricter than application deploys. Network changes are **local /
console operations only**. They are never dispatched through the self-hosted
runner and never auto-applied from CI.

## When to Use

- Any `nftables` rule add, replace, or delete
- Changes to NetBird DNS/resolver settings, routes, or interface bindings
- Changes to AdGuard bind addresses or nameserver groups
- sshd listen addresses or authentication changes
- Any change that can cut off overlay access to the host

## Prerequisites

- Root shell on the host, or physical / hypervisor console access
- A second verified session from a different authorized overlay peer
- Root-only state directory: `/var/lib/homelab/network-deadman`
- Helper: `/usr/local/sbin/homelab-network-deadman`
- Templated units: `homelab-network-deadman@.service`, `homelab-network-deadman@.timer`
- The helper addresses the full `family table chain` tuple:
  `nft -a list chain inet homelab input`; omitting the table name makes the
  revert silently skip.
- Current ruleset snapshot saved to a root-only file before the change
- Syntax check available: `nft -c -f <file>`
- NetBird version pin/hold in place (see §5)

## Procedure

### 1. Classify and freeze

- [ ] Confirm the change is network-affecting; if yes, stay local/console.
- [ ] Do not use `workflow_dispatch` or the runner for this change.
- [ ] Record the start time and a unique change id, e.g. `dns-20261218-01`.

### 2. Pre-flight

1. Save the current ruleset to a root-only snapshot:
   `nft list ruleset > /var/lib/homelab/network-deadman/<id>.ruleset`.
2. Validate the intended change in check mode before applying:
   `nft -c -f <change-file>`.
3. Confirm overlay health from the second peer (`netbird status --detail`,
   expected connected peer count). Do not proceed on a degraded overlay unless
   you are on console.
4. Confirm console access before touching DNS, routes, or sshd.

### 3. Apply with the dead-man switch

1. Add the change as a **labeled** rule. In `nft`, the comment follows the
   verdict, for example:
   `nft add rule inet homelab input ... accept comment "homelab-deadman-<id>"`.
2. Capture its handle:
   `nft -a list chain inet homelab input | grep 'homelab-deadman-<id>'`.
3. Store the handle in the root-only state directory.
4. Arm the timer (default **10 minutes**):
   `systemctl start homelab-network-deadman@<id>.timer`.
5. Verify both the rule and the active timer before leaving the session.

If the timer fires, the helper deletes that specific rule by handle and logs
the revert to the journal. It does **not** flush the ruleset.

### 4. Confirm from a second verified session

1. Connect from a different authorized overlay peer, or the console.
2. Refresh sudo credentials in that session (`sudo -v`).
3. Run the change-specific verification checks.
4. Only then cancel the timer:
   `homelab-network-deadman confirm <id>`. This stops the timer and clears its
   state; the confirmed rule stays in place. For a temporary test rule, delete
   it by handle after confirmation. Log the confirmation time.

### 5. Pin NetBird when changing the overlay

- Keep `netbird` and `netbird-ui` on the verified version.
- Use an apt preference plus `apt-mark hold`; do not rely on repo pinning alone.
- Leave unattended upgrades disabled.

### 6. Break-glass (overlay unavailable or DNS lost)

1. Use physical / hypervisor console, not the overlay.
2. Stop the NetBird service to clear overlay DNS and routes:
   `systemctl stop netbird.service`.
3. Cancel any armed timer and delete the labeled rule by handle, or restore
   the saved ruleset snapshot from the root-only path. Do not blindly flush
   the ruleset.
4. Verify host-local resolution and that management access is restored.
5. Re-enable only after the change is understood; re-test from a second peer.

## Verification

- [ ] Before change: syntax check passed and ruleset snapshot saved
- [ ] Labeled rule present with a captured handle
- [ ] Dead-man timer active immediately after apply
- [ ] Second verified session completed the change-specific checks
- [ ] Either timer cancelled after confirmation, or rule auto-deleted on expiry
- [ ] Journal contains the arm / cancel / revert event with the change id
- [ ] No broad firewall rule or wildcard listener left behind
- [ ] NetBird version still pinned

### Test evidence (2026-12-18)

- Success path: a harmless labeled rule was armed, cancelled from a second
  verified session (ambrose → benedict), and `CONFIRM` was logged. The temporary
  rule was then deleted by handle.
- Auto-revert path: armed 08:49:30, reverted 08:59:30 by the 10-minute timer;
  `REVERT ... deleted` was logged and `nft list ruleset` matched the pre-change
  snapshot exactly.
- The first auto-revert attempt failed because the helper omitted the table
  name in its `nft` command. It was fixed before the passing retest; see
  Rollback below.

## Rollback

- Preferred: let the timer fire, or cancel then delete the labeled rule by
  handle using the helper.
- If the helper is unavailable, restore the pre-change ruleset snapshot from
  the root-only path and verify with `nft list ruleset`.
- If management access is lost, use the console path in §6 first; do not keep
  retrying over the broken overlay.
- If the journal shows `REVERT-SKIP` while the rule is still present, the
  helper's handle lookup is wrong. Verify with
  `nft -a list chain inet homelab input`; the helper must include the table
  name between family and chain. Fix the helper before relying on it again.
- Preserve the failed ruleset and journal excerpt for the post-incident note.

## Related

- [Host baseline & prune list](../architecture/06-host-baseline.md)
- [RB-009: NetBird DNS / :53 migration](09-netbird-dns-migration.md)
- [RB-004: Recover host service](04-recover-host-service.md)
- [Networking & traffic flows](../architecture/02-networking.md)
- [Dispatch runner model](../../../provisioning/docs/dispatch-runner.md) — explicitly **not** used for network changes
