# Public Serving & Security Posture

**Status:** Accepted spec — milestone 1\
**Tracking:** [wayfinder #16](https://github.com/jonathansmoley/homelab/issues/16)\
**Applies to:** `jonathansmoley.com` served from the homelab host

## Destination

`jonathansmoley.com` and `www.jonathansmoley.com` are served from the host
through an outbound Cloudflare Tunnel to Caddy to an Astro Node SSR service.

No public listener, no port forward, no origin certificate, no firewall change.
The Cloudflare Worker stays deployed and re-attachable as the rollback until the
cutover has been stable.

## Topology

```mermaid
flowchart LR
    Client[Client] -->|HTTPS 443| CF[Cloudflare edge]
    CF -->|outbound QUIC tunnel| T[cloudflared]
    T -->|HTTP| C[Caddy 127.0.0.1:8080]
    C -->|HTTP| N[Node SSR 127.0.0.1:4321]
    N --> FS[(dist/ + node_modules)]
```

| Hop | Transport | Encrypted by |
|---|---|---|
| Client → Cloudflare edge | HTTPS, TLS 1.2+ | Cloudflare Universal SSL |
| Cloudflare edge → `cloudflared` | QUIC tunnel, dialled out from the host | the tunnel |
| `cloudflared` → Caddy | plain HTTP on loopback | loopback |
| Caddy → Node | plain HTTP on loopback | loopback |

Listeners:

- `cloudflared` — no inbound listener. Metrics on `127.0.0.1:20241`.
- `caddy` — public site on `127.0.0.1:8080`. Internal sites are unchanged and
  stay on the overlay address with the internal CA.
- `node` — `127.0.0.1:4321` (`HOST=127.0.0.1`, `PORT=4321`).

Nothing binds `0.0.0.0`, the LAN address, or a public interface for the public
site. The public and internal listeners are deliberately separate: a tunnel
hostname can only reach the loopback listener, and an internal name can only
reach the overlay listener.

## Trust zones

| Zone | Reachable from | Names | TLS |
|---|---|---|---|
| Public | Internet, through the tunnel only | `jonathansmoley.com`, `www.jonathansmoley.com` | Cloudflare edge |
| Internal | Authorized NetBird peers | `*.internal` | Caddy internal CA |
| Admin | Authorized NetBird peers | overlay address | SSH |

The tunnel ingress contains public hostnames only. No `.internal` name, no
admin path, and no `:443` listener is published.

## TLS

- The edge terminates client TLS with Cloudflare Universal SSL.
- Minimum TLS 1.2; TLS 1.3 enabled. Legacy ciphers off.
- SSL/TLS mode is **Full**. `Flexible` is wrong for this path: it invites
  redirect loops and assumes a plaintext edge leg. `Full (strict)` has nothing
  to validate because the tunnel ingress is `http://127.0.0.1:8080`.
- The origin hop is loopback HTTP. The public site gets **no ACME certificate
  and no internal-CA certificate**. The existing internal sites keep the
  internal CA and must not be reused for the public name.
- Always Use HTTPS is on.

**Verification**

```sh
curl -sSI https://jonathansmoley.com | sed -n '1,20p'
openssl s_client -connect jonathansmoley.com:443 \
  -servername jonathansmoley.com </dev/null 2>/dev/null \
  | openssl x509 -noout -issuer -subject -dates
curl -sS -o /dev/null -w '%{http_code} %{redirect_url}\n' http://jonathansmoley.com
```

Expect a Cloudflare-issued certificate, a 2xx over HTTPS, and a 301 to HTTPS
from plain HTTP.

## Security headers

Headers are set at the origin (Caddy) except HSTS, which is set at the edge so
it applies to cached and edge-generated responses too. CSP must match the
generated document, so it belongs to the application, not the edge.

| Header | Where | Value | Verify |
|---|---|---|---|
| `Strict-Transport-Security` | Edge | `max-age=15552000; includeSubDomains` — **no `preload`** | `curl -sSI` |
| `Content-Security-Policy` | App (Caddy fallback) | report-only first, then enforced with hashes/nonces | response header + browser console |
| `X-Content-Type-Options` | Origin | `nosniff` | `curl -sSI` |
| `Referrer-Policy` | Origin | `strict-origin-when-cross-origin` | `curl -sSI` |
| `Permissions-Policy` | Origin | `camera=(), microphone=(), geolocation=(), payment=(), usb=()` | `curl -sSI` |
| Frame protection | Origin | CSP `frame-ancestors 'none'` and `X-Frame-Options: DENY` | `curl -sSI` |
| `Cross-Origin-Opener-Policy` | Origin | `same-origin` | `curl -sSI` |
| `Server`, `X-Powered-By` | Origin | removed | `curl -sSI` |
| `Access-Control-Allow-Origin` | Origin | absent unless an API needs it | `curl -sSI` |

**CSP sequencing.** Astro and Svelte emit inline scripts and styles. Start with
`Content-Security-Policy-Report-Only`, collect violations from the staging
hostname, then enforce the narrowest policy that works. Do not ship an
enforcing policy held together by `'unsafe-inline'`. HSTS is enabled only after
the staging hostname has been verified end to end, and never with `preload`.

## Edge controls

| Control | Setting | Verify |
|---|---|---|
| HTTPS | Always Use HTTPS, Automatic HTTPS Rewrites | plain-HTTP request redirects |
| TLS | minimum 1.2, TLS 1.3 on | `openssl s_client -tls1_1` fails |
| Managed WAF | enable the managed ruleset the plan includes | record coverage or gap |
| Rate limit | 120 requests / 60 s per IP, managed challenge | request burst |
| Bot Fight Mode | enabled, with the health check exempted if needed | synthetic bot request challenged |
| Cache | `/_astro/*` eligible, long edge and browser TTL; HTML uncached or ≤ 60 s | `cf-cache-status` |
| Access | no Cloudflare Access on public hostnames | unauthenticated request succeeds |

If the zone's plan does not include managed WAF rules, record that as a
documented gap rather than pretending it is on. Bot Fight Mode can challenge
legitimate automated clients; if the external uptime check trips it, exempt the
check's user agent or disable the feature and record why.

**Rate-limit check**

```sh
for i in $(seq 1 200); do
  curl -s -o /dev/null -w '%{http_code}\n' https://jonathansmoley.com/
done | sort | uniq -c
```

Expect some `429` or a managed challenge before the burst ends.

**Cache check**

```sh
curl -sSI https://jonathansmoley.com/_astro/<hashed-asset>.js \
  | grep -iE 'cf-cache-status|cache-control'
```

Expect a `HIT` after a warm request and an `immutable` browser TTL for hashed
assets. HTML must not be cached long enough to strand a deploy.

## `www` and the canonical host

The canonical host is the apex. `www.jonathansmoley.com` does not resolve today.

- Add a proxied DNS record for `www` to the tunnel and include it in tunnel
  ingress.
- Caddy answers `www` with a permanent redirect to the apex, preserving path
  and query:

  ```
  www.jonathansmoley.com {
      redir https://jonathansmoley.com{uri} permanent
  }
  ```

- Verify: `curl -sSI 'https://www.jonathansmoley.com/foo?x=1'` returns `301`
  with `Location: https://jonathansmoley.com/foo?x=1`.

Prefer the Caddy redirect over an edge redirect rule: the DNS shape stays
uniform, the rule lives in Git, and there is one fewer dashboard setting to
forget.

## Logging and uptime

- Caddy writes JSON access logs to `/var/log/caddy/access.log`, rotated and
  retained at least 14 days. Access logs only: no request bodies, cookies, or
  authorization headers.
- Node writes to journald: `journalctl -u portfolio`.
- One external HTTPS check every 5 minutes against `https://jonathansmoley.com/`
  with an email alert. It must be independent of the host, so it notices the
  host or tunnel being down. Record the provider in the private `provisioning`
  repo, not here.
- Cloudflare analytics is a secondary signal, never the alert source.
- No Prometheus, Grafana, or Loki in this milestone.

## Origin lock

The host must remain unreachable except through the tunnel.

- No `A`/`AAAA` record points at the host's ISP address. The only public records
  are proxied records to the tunnel.
- No router port-forward or DMZ entry targets the host. Record the router's
  configuration in the private `provisioning` repo.
- `cloudflared` exposes no inbound listener; its metrics endpoint is loopback.
- No public-site service binds a public or LAN interface.
- The firewall needs no change: input is default-deny, loopback is allowed, and
  there is no output chain, so the tunnel's outbound dial already works.

**External verification** (run from outside the network):

```sh
nmap -Pn -p 22,80,443,8006,8080,4321 <WAN_IP>   # expect closed/filtered
dig +short jonathansmoley.com                    # expect Cloudflare addresses only
dig +short www.jonathansmoley.com                # expect Cloudflare addresses only
dig +short ollama.internal                       # expect empty publicly
```

Repeat after any network change. Store the real WAN address only in the private
repo.

## Cutover and rollback

The apex is still a Cloudflare Worker **Custom Domain**, attached by
`wrangler deploy --domain`, which owns the DNS binding. A locally-managed tunnel
now terminates on the host and routes the staging hostname; the apex and `www`
do not point at it, and `www` has no record. Cutover is therefore a binding
swap, not a DNS-only change.

**Cutover**

1. Verify the staging hostname through the same tunnel: content, headers, TLS,
   assets, cache, rate limit.
2. Freeze Worker deploys and record the live Worker version.
3. Detach the Worker custom domain from the apex; record the exact settings.
4. Create the proxied apex CNAME to `<tunnel-id>.cfargotunnel.com`.
5. Verify the apex serves the host: content, headers, TLS, assets, no 5xx.
6. Watch for 24 hours before declaring success.

**Rollback**

1. Remove the tunnel apex record.
2. Reattach the Worker custom domain (dashboard, or `wrangler deploy --domain`).
3. Verify the apex serves the Worker again.
4. Capture logs and fix before retrying.

The Worker stays deployed until the cutover is stable. After `main` moves to
the Node adapter, `deploy.yml` must not deploy it to the Worker; disable the
workflow or gate it to a release branch, and record which commit is frozen.

See [RB-006](../runbooks/06-portfolio-cutover-rollback.md).

## External verification checklist

- [ ] `curl -sSI https://jonathansmoley.com` returns 200 with the header set.
- [ ] Certificate valid, Cloudflare-issued, TLS below 1.2 refused.
- [ ] `www` returns a 301 to the apex with path and query preserved.
- [ ] Hashed assets are cached; HTML is not stranded by the cache.
- [ ] A request burst is rate-limited.
- [ ] No port on the WAN address is open.
- [ ] `*.internal` does not resolve publicly.
- [ ] Internal sites still work from the overlay with the internal CA.
- [ ] The external uptime check is green and a test alert is delivered.

## Out of scope

- Cloudflare Access, mTLS, and custom WAF rules beyond managed defaults.
- A full observability stack.
- Cloudflare DNS as code (OpenTofu).
- Dynamic application endpoints. The runtime allows them later; this milestone
  has no database, forms, or uploads.

## Ticket mapping

| Area | Ticket |
|---|---|
| This spec | #16 |
| Node SSR runtime | #17 |
| Tunnel, DNS, cutover plan | #18 |
| Public Caddy site and headers | #19 |
| Artifact deploy | #20 |
| Verification, monitoring, cutover | #21 |
