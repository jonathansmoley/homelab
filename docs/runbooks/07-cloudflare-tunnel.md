# Runbook: Cloudflare Tunnel

**ID:** RB-007  
**Last Updated:** 2026-12-09  
**Owner:** Platform operator  
**Last Tested:** 2026-12-09 (staging route only; origin not yet live)

## Purpose

Install, configure, verify, and recover the locally-managed Cloudflare Tunnel
that publishes the public portfolio hostnames from the Debian host to the
loopback Caddy listener. The tunnel dials out; it needs no inbound port, port
forward, or origin certificate.

## When to Use

- Building the public-serving path for the first time
- Rebuilding the host or restoring the tunnel after a failure
- Rotating tunnel credentials
- Adding a public hostname to the tunnel
- Diagnosing a public `502`, `530`, or `1033`

Not for the Worker cutover itself. Use RB-006 for the binding swap and rollback.

## Prerequisites

- Debian host with outbound HTTPS and QUIC access
- Root or `sudo` on the host
- Cloudflare zone access to authorize the tunnel and edit DNS
- A loopback origin, normally Caddy on `127.0.0.1:8080`
- The private `provisioning` repo for operator state: tunnel name, tunnel ID,
  account/zone identifiers, and the scoped API token

Do not commit `cert.pem`, the tunnel credentials JSON, an API token, or an
account/zone identifier to this repository. A tunnel ID is operator state; record
it in the private repo.

## Procedure

### 1. Install `cloudflared`

Use Cloudflare's package repository so upgrades are package-managed and
reviewable:

```bash
sudo mkdir -p --mode=0755 /usr/share/keyrings
curl -fsSL https://pkg.cloudflare.com/cloudflare-main.gpg \
  | sudo tee /usr/share/keyrings/cloudflare-main.gpg >/dev/null
echo 'deb [signed-by=/usr/share/keyrings/cloudflare-main.gpg] https://pkg.cloudflare.com/cloudflared any main' \
  | sudo tee /etc/apt/sources.list.d/cloudflared.list
sudo apt-get update
sudo apt-get install -y cloudflared
cloudflared --version
```

Keep `no-autoupdate` in the config and the systemd unit; update through
`apt-get`, not the binary's self-updater.

### 2. Authorize the zone

```bash
sudo cloudflared tunnel login
```

Open the printed URL on any browser, select the zone, and authorize. On success,
`cloudflared` writes `/root/.cloudflared/cert.pem`.

On a headless host the callback may fail with:

```text
ERR Failed to write the certificate.
error="Failed to fetch resource"
```

The browser then downloads the credential instead. Transfer that file to the
host and install it root-only:

```bash
scp ~/Downloads/cert.pem <host>:/tmp/cert.pem
ssh <host> 'sudo install -D -m 600 -o root -g root /tmp/cert.pem /root/.cloudflared/cert.pem && rm /tmp/cert.pem'
```

Do not paste the login callback URL into a ticket, chat, or log. Current
`cloudflared` versions may write an Argo Tunnel token (base64 JSON with
`accountID`, `apiToken`, and `zoneID`) rather than an X.509 certificate. Keep the
filename `cert.pem`; `cloudflared` accepts it there.

Verify the credential is usable:

```bash
sudo cloudflared tunnel list
```

An empty table is valid. `Cannot determine default origin certificate path`
means the file is missing or unreadable.

### 3. Create or inspect the tunnel

Inspect existing tunnels before creating another:

```bash
sudo cloudflared tunnel list
sudo cloudflared tunnel info <TUNNEL_NAME>
```

A tunnel may be idle and still be remotely managed. In the API, a
dashboard-created tunnel reports `config_src: cloudflare` and
`remote_config: true`; a local `/etc/cloudflared/config.yml` does not override
it. Use a locally-managed tunnel for the ingress in this repo.

Create one if needed:

```bash
sudo cloudflared tunnel create <TUNNEL_NAME>
```

The command prints the tunnel ID and writes
`/root/.cloudflared/<TUNNEL_ID>.json`. Record the ID in the private
`provisioning` repo.

### 4. Install configuration and credentials

```bash
sudo install -d -m 700 /etc/cloudflared
sudo install -m 600 "/root/.cloudflared/<TUNNEL_ID>.json" \
  "/etc/cloudflared/<TUNNEL_ID>.json"
```

Write `/etc/cloudflared/config.yml`:

```yaml
tunnel: <TUNNEL_ID>
credentials-file: /etc/cloudflared/<TUNNEL_ID>.json
no-autoupdate: true
metrics: 127.0.0.1:20241

ingress:
  - hostname: staging.jonathansmoley.com
    service: http://127.0.0.1:8080
  - hostname: jonathansmoley.com
    service: http://127.0.0.1:8080
  - hostname: www.jonathansmoley.com
    service: http://127.0.0.1:8080
  - service: http_status:404
```

Rules:

- Put specific hostnames before the catch-all. `http_status:404` is required.
- Public hostnames only. Never add `.internal` names, admin paths, SSH, or
  management hostnames.
- `http://` is correct for a loopback origin; the tunnel encrypts transport.
- Ingress alone publish nothing. A hostname goes live only when its DNS route
  points at the tunnel.
- Keeping the apex and `www` in ingress before cutover is safe. They stay on the
  Worker until their DNS records are changed.

Validate before starting:

```bash
sudo chmod 600 /etc/cloudflared/config.yml
sudo cloudflared tunnel --config /etc/cloudflared/config.yml ingress validate
sudo cloudflared tunnel --config /etc/cloudflared/config.yml ingress rule \
  https://staging.jonathansmoley.com/
```

The credentials JSON is the first intended SOPS/age migration target once the
private `provisioning` repo owns host state. Until then it is root-only on the
host.

### 5. Run under systemd

Write `/etc/systemd/system/cloudflared.service`:

```ini
[Unit]
Description=Cloudflare Tunnel
Documentation=https://developers.cloudflare.com/cloudflare-one/
After=network-online.target
Wants=network-online.target

[Service]
Type=notify
ExecStart=/usr/bin/cloudflared --no-autoupdate --config /etc/cloudflared/config.yml tunnel run
Restart=on-failure
RestartSec=5s
TimeoutStartSec=30s
NoNewPrivileges=yes
PrivateTmp=yes
ProtectSystem=strict
ProtectHome=yes
MemoryMax=256M
CapabilityBoundingSet=
LockPersonality=yes
RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX
RestrictNamespaces=yes
SystemCallArchitectures=native

[Install]
WantedBy=multi-user.target
```

Enable and start:

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now cloudflared
sudo systemctl status cloudflared --no-pager
sudo journalctl -u cloudflared -n 30 --no-pager
```

If startup times out under `Type=notify`, change it to `Type=simple`,
`daemon-reload`, and restart. Do not also run the unit created by
`cloudflared service install` with the same name.

### 6. Route DNS

Route only the hostname that should serve now. For the #18 build that is the
staging host:

```bash
sudo cloudflared tunnel route dns <TUNNEL_NAME> staging.jonathansmoley.com
```

This creates a proxied CNAME to `<TUNNEL_ID>.cfargotunnel.com`. Use
`--overwrite-dns` only after confirming the existing record is expendable.

Do not route the apex or `www` until RB-006 detaches the Worker Custom Domain.
The Worker owns the apex binding; creating a tunnel record first is the wrong
order.

### 7. Scoped automation credential

Interactive setup uses `cert.pem`. Any script that creates DNS routes or inspects
tunnels should use a scoped API token instead:

- Account → Cloudflare Tunnel → Edit
- Zone → DNS → Edit
- Zone → Zone → Read

Store the token in the private `provisioning` repo or the host secret store. Do
not reuse the credential inside `cert.pem`, and do not put either token in this
repository.

### 8. Verify

```bash
systemctl is-enabled cloudflared
systemctl is-active cloudflared
sudo cloudflared tunnel info <TUNNEL_NAME>
dig +short staging.jonathansmoley.com
curl -sSI https://staging.jonathansmoley.com/ | sed -n '1,12p'
sudo ss -ltnp | grep -E ':(20241|8080|4321)\b'
```

Expected:

- Unit is `enabled` and `active (running)`.
- `tunnel info` lists one or more connectors and edge locations.
- `dig` returns Cloudflare anycast addresses, not the host's ISP address.
- Before #19, `curl` returns `502`: the tunnel is connected but
  `127.0.0.1:8080` is not listening. That is success for the tunnel milestone.
- After #19, the same command returns the Caddy site.
- `20241`, `8080`, and `4321` bind loopback only. Nothing binds `0.0.0.0` or the
  LAN address.
- `530` or `1033` means the tunnel is not connected. Check the unit and journal.

`Unable to reach the origin service ... connection refused` in the journal is
expected until the Caddy site exists.

## Rollback

1. Stop and disable the tunnel on the host:

   ```bash
   sudo systemctl disable --now cloudflared
   ```

2. Remove the DNS route in the Cloudflare dashboard or API. `cloudflared` has no
   route-delete subcommand.

3. Delete the tunnel only after its routes and connectors are gone:

   ```bash
   sudo cloudflared tunnel delete <TUNNEL_NAME>
   ```

4. Remove `/etc/cloudflared/<TUNNEL_ID>.json` and `/etc/cloudflared/config.yml`
   if the tunnel is retired. Keep `/root/.cloudflared/cert.pem` while other
   tunnels are managed from this host.

5. For a failed public cutover, follow RB-006: reattach the Worker Custom
   Domain after removing the apex tunnel record.

## Related

- [Spec: Public Serving & Security Posture](../architecture/05-public-serving.md)
- [Runbook: Portfolio Cut-over / Rollback](06-portfolio-cutover-rollback.md)
- [Runbook: Recover Host Service](04-recover-host-service.md)
- [ADR 0002: Portfolio-first public serving](../decisions/0002-portfolio-first-public-serving.md)
- Cloudflare Tunnel documentation: <https://developers.cloudflare.com/cloudflare-one/connections/connect-networks/>
- Cloudflare package repository: <https://pkg.cloudflare.com/>
