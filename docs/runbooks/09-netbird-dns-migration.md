# Runbook: NetBird DNS / :53 Migration & Rollback

**ID:** RB-009  
**Last Updated:** 2026-12-18  
**Owner:** Platform operator  
**Last Tested:** Not yet tested (desk-checked against NetBird 0.85.0; live migration deliberately deferred)

## Purpose

Move NetBird's local DNS resolver off the overlay address onto loopback, so
AdGuard Home can serve DNS on the overlay `:53` address used by split-DNS
clients. Document the exact reverse path. **This is research and a runbook,
not an executed change.**

## When to Use

- NetBird's local resolver currently owns `<overlay-address>:53`
- Split DNS clients should query AdGuard at `<overlay-address>:53`
- Before any NetBird version change that touches DNS behavior

## Current state (verified 2026-12-18)

- NetBird CLI/daemon **0.85.0**; the older “0.84 installed / 0.85 available”
  wording in the tracker is stale.
- Active profile has `CustomDNSAddress` empty; NetBird listens on
  `<overlay-address>:53` (UDP/TCP).
- AdGuard listens on `<bridge-mgmt>:53` and `<bridge-isolated-a>:53`, with
  `ambrose.internal`, `bosco.internal`, and `*.internal` rewrites in
  specific-before-wildcard order.
- systemd-resolved owns `127.0.0.53:53` and `127.0.0.54:53`;
  `127.0.0.1:53` is free but is not the chosen target.
- Firewall allows overlay-interface DNS to `<bridge-mgmt>:53`, not to the
  overlay address.
- Overlay was degraded during inventory (0/2, then 1/2 peers); it must be
  healthy before this change.

## Target state

| Component | From | To |
| --- | --- | --- |
| NetBird local resolver | `<overlay-address>:53` | `127.0.0.1:5053` |
| AdGuard DNS bind | bridge addresses only | bridge addresses **plus** `<overlay-address>:53` |
| Dashboard nameserver group | previous bridge/overlay value | `<overlay-address>:53` |
| Firewall DNS rule | overlay → `<bridge-mgmt>:53` | overlay → `<overlay-address>:53` |
| Host `/etc/resolv.conf` | static file with stub-style contents | unchanged by this runbook; preflight only |

`127.0.0.1:5053` is the documented NetBird example address and avoids the
systemd-resolved stubs. The setting is a client profile value
(`--dns-resolver-address`); an empty string clears it. A `netbird up` on an
already-connected peer ignores flags, so `netbird down` must come first. Expect
a brief overlay interruption.

## Prerequisites

- RB-008 dead-man switch tested, including timed auto-revert
- Overlay healthy from a second verified peer (not degraded)
- Console / break-glass access available
- Root-only backup of AdGuard config, active NetBird profile, and nftables ruleset
- Current rewrites verified in specific-before-wildcard order
- No public listener or port forward for DNS

## Procedure — migrate

1. **Preflight**
   - [ ] `netbird status --detail` shows expected peers from two sessions
   - [ ] `ss -lntup` confirms current `:53` owners
   - [ ] AdGuard rewrites confirmed; no wildcard shadowing specific names
   - [ ] `/etc/resolv.conf` ownership noted; no in-place rewrite planned
   - [ ] Backups saved to a root-only path
2. **Move NetBird off overlay `:53`**
   1. `netbird down`
   2. `netbird up --dns-resolver-address 127.0.0.1:5053`
   3. Confirm NetBird no longer owns `<overlay-address>:53` and now owns
      `127.0.0.1:5053`.
3. **Bind AdGuard on overlay `:53`**
   - Add `<overlay-address>` to `bind_hosts` using the operator-only config
     path; never commit the real config.
   - Restart only `AdGuardHome.service`.
4. **Point the dashboard nameserver group**
   - Set the group to `<overlay-address>:53`; keep the `internal` match domain.
5. **Update the firewall under RB-008**
   - Add a labeled rule for overlay DNS to `<overlay-address>:53`.
   - Arm the 10-minute dead-man timer and capture the old rule handle.
   - Remove the old overlay → `<bridge-mgmt>:53` rule only after the new rule
     verifies from the second session.
6. **Verify from the second verified session**
   - [ ] `dig @<overlay-address> ambrose.internal` returns the intended target
   - [ ] Wildcard and specific rewrites still resolve in the right order
   - [ ] `dig @127.0.0.1 -p 5053 <internal-name>` reaches NetBird's resolver
   - [ ] `netbird status --detail` peers connected
   - [ ] Public site still returns 200 through the tunnel (no DNS regression)
7. **Stabilize**
   - Cancel the dead-man timer only after verification.
   - Observe for 24 hours before treating the migration as complete.

## Rollback

1. Arm a fresh RB-008 timer for the firewall change.
2. Delete the labeled overlay-DNS rule; restore the old overlay →
   `<bridge-mgmt>:53` rule from the saved handle/snapshot.
3. `netbird down`, then `netbird up --dns-resolver-address ""` to clear the
   custom resolver. Confirm NetBird reclaims `<overlay-address>:53`.
4. Remove `<overlay-address>` from AdGuard `bind_hosts`; restart AdGuard.
5. Restore the previous dashboard nameserver group.
6. Verify port owners, `dig` results, peer health, and public site from the
   second session. Cancel the timer only after verification.
7. If access is lost, use RB-008 §6 console break-glass; stop NetBird first.

## Verification checklist

- [ ] `:53` owner changed from NetBird to AdGuard on the overlay address
- [ ] NetBird resolver on `127.0.0.1:5053`
- [ ] Split DNS works from a second overlay peer
- [ ] Firewall has no stale overlay → bridge DNS rule
- [ ] Rollback rehearsed from a second session
- [ ] NetBird version remains pinned at 0.85.0

## Research notes

- NetBird CLI documents `--dns-resolver-address` as a saved client setting;
  `""` clears it. Reconfiguring a connected peer requires `netbird down` first.
- NetBird DNS troubleshooting notes that the local resolver prefers `:53` and
  falls back to another port with firewall redirection when `:53` is held;
  setting the address explicitly avoids that ambiguity.
- The 0.85 upgrade already happened before this runbook; treat any further
  upgrade as a separate change with its own rollback.

## Related

- [RB-008: Network changes — safe apply & break-glass](08-network-safe-apply.md)
- [Host baseline & prune list](../architecture/06-host-baseline.md)
- [Networking & traffic flows](../architecture/02-networking.md)
- [RB-004: Recover host service](04-recover-host-service.md)
