# ADR 0002: Portfolio-first public serving

- **Status:** Accepted
- **Date:** 2026-12-08
- **Deciders:** jsmoley
- **Tracking:** Wayfinder map [#1](https://github.com/jonathansmoley/homelab/issues/1)
- **Supersedes:** ADR 0001 decision 13's "portfolio stays on the Worker until the
  platform is ready", and the immediate sequencing in ADR 0001.
- **Partially superseded by:** [ADR 0003](0003-platform-runtime-and-provisioning.md)
  (public-safe `provisioning` repo with Ansible + OpenTofu split, and the
  runtime/secrets/fallback direction).

## Context

ADR 0001 put a platform spec and migration plan first and left the portfolio on
its Cloudflare Worker. Reviewing the live state showed that ordering was
inverted: there is no operational primary at all, so durability work (backups)
would be protecting nothing.

Three facts changed the cost estimate:

- The portfolio is **content-in-Git**. There is no database, no uploads and no
  runtime state, so it is reproducible from source. Backups are not the binding
  constraint.
- The site is Astro 7 with `output: 'server'` running on a Cloudflare Worker
  custom domain. The host already has the required Node 24 and is almost
  entirely idle, so the runtime exists without new capacity.
- `docs/architecture/02-networking.md` already fixes the public shape: an
  outbound Cloudflare Tunnel to Caddy, default-deny input, no public host
  ports, admin APIs on loopback, and no internal names in tunnel ingress.

The portfolio is also meant to grow dynamic content, so static-only is too
narrow a destination.

## Decision

| # | Decision |
|---|----------|
| 14 | Portfolio public serving is the first operational milestone. Backups move to the backlog until a primary exists. |
| 15 | The portfolio runs as Node SSR on the host, to allow future dynamic content. Static-only is rejected. |
| 16 | Ansible content lives in the private `provisioning` repo. The public `homelab` repo keeps design docs and the map. |
| 17 | Deploys are artifact-based: CI publishes a versioned release; the host pulls it, swaps a symlink, restarts and health-checks. No CI peer joins the private overlay. |

Repositories follow a one-ticket-one-PR rule: platform tickets in `homelab`,
application changes in `portfolio`, infrastructure as code in `provisioning`.
Native issue dependencies cannot cross repositories, so cross-repo edges are
recorded in ticket bodies and comments and mirrored on the map.

## Consequences

**Positive**

- The first milestone produces a working public service, not more planning.
- The path needs no port forwarding, no public listener, no origin certificate
  and no firewall change: the tunnel dials out, the origin hop is loopback, and
  the existing `input`/loopback rules already permit it.
- Pull-based deploys keep CI off the private overlay and remove deploy keys.
- The private provisioning repo can hold inventory and operator detail without
  leaking it into a public repository.

**Negative, accepted**

- An SSR runtime exists before the host is codified. The portable parts are
  written straight into Ansible, but the first pass will be informed by a
  working system rather than designed in the abstract.
- Backups are deferred. This is safe only while the portfolio remains stateless;
  PostgreSQL or user content changes that immediately.
- The Cloudflare Worker stays deployed as rollback until the cutover has been
  stable. Its content will be frozen once `main` moves to the Node runtime.
- CSP is harder than on a static site: Astro and Svelte emit inline scripts, so
  the policy starts in report-only.
- The public `homelab` repo cannot contain the full operational picture. That is
  intentional, not a documentation gap.

**Follow-ups**

- The platform spec and migration plan become the next milestone.
- Backups reopen once the portfolio is live and stable.
- Observability stays at one external uptime check; the full module is fog.
- `docs/runbooks/06-portfolio-cutover-rollback.md` must be reduced to real
  prerequisites before it is used. Its current Grafana/Loki/PostgreSQL
  preconditions do not exist.

## Rejected alternatives

- **Static-only portfolio** — narrower than the stated purpose of self-hosting
  for dynamic content.
- **Keep serving from the Cloudflare Worker** — defeats the point of the
  exercise and leaves the host with nothing public to justify it.
- **CI pushes over NetBird** — adds a CI peer plus deploy keys and an inbound
  path, for a deploy that happens rarely.
- **Hand-build the host config** — repeats the drift that caused this review. The
  `provisioning` repo exists and is private, so there is no reason to.
