# Runbook: NetBird DNS / :53 Migration & Rollback (Superseded)

**ID:** RB-009
**Last Updated:** 2026-12-22
**Status:** Superseded — do not execute.

## Why this is superseded

This runbook described moving NetBird's local resolver to loopback and moving
AdGuard Home onto the overlay `:53` address. On 2026-12-22 AdGuard Home,
dnsmasq, and the private bridges were removed from the host. The host no longer
runs a DNS server, and split DNS for `*.internal` is no longer pursued.

## Current state

- Host resolution is owned by `systemd-resolved`; `/etc/resolv.conf` points at
  the resolved stub and `/etc/systemd/resolved.conf` sets public upstream DNS.
- NetBird continues to manage its own local resolver behavior for its routing
  domain; that is expected and is not an AdGuard or dnsmasq remnant.
- No listener on the host serves `*.internal` DNS.
- `https://ollama.internal` is still a Caddy internal-CA site bound to the
  NetBird overlay address. Operators use a local hosts entry or an explicit
  `--resolve` mapping; see [Networking & traffic flows](../architecture/02-networking.md).

There is no migration or rollback procedure to run. Use
[RB-008](08-network-safe-apply.md) for any future network-affecting change and
[06-host-baseline.md](../architecture/06-host-baseline.md) for the current host
baseline.

## Related

- [RB-008: Network changes — safe apply & break-glass](08-network-safe-apply.md)
- [Host baseline](../architecture/06-host-baseline.md)
- [Networking & traffic flows](../architecture/02-networking.md)
- [RB-004: Recover host service](04-recover-host-service.md)
