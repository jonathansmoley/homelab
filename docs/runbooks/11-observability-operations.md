# Runbook: Observability Operations

**ID:** RB-011  
**Last Updated:** 2026-12-27  
**Owner:** Platform operator  
**Last Tested:** 2026-12-27 (deployment, scrapes, log ingestion, dashboard, idempotence)

## Purpose

Operate the loopback-only metrics and log stack used to watch host memory
contention (especially Ollama's `MemoryHigh=10G` / `MemoryMax=12G` budget under
ADR 0003 #19), the rootless `podman_svc` quadlets, and Caddy/journald logs.
Implementation lives in `provisioning/ansible/roles/observability/` and
`provisioning/docs/observability-pattern.md`.

## When to Use

- Checking memory pressure or OOM risk before starting Ollama workloads
- Investigating a service failure via journald or Caddy access logs
- Rotating the Grafana admin password
- Restarting or rolling back the observability stack

## Prerequisites

- NetBird SSH or physical console access to the host
- NetBird SSH port-forward for a browser (`ssh -N -L 3000:127.0.0.1:3000 <host>`)
- Grafana admin password from 1Password + second offline custody (staged at
  `/home/podman_svc/observability/grafana/admin-password`, `0600`, mapped UID `231543`)
- No firewall/network changes: all endpoints are `127.0.0.1` only

## Architecture summary

| Component | Endpoint | Notes |
| --- | --- | --- |
| `prometheus-node-exporter.service` | `127.0.0.1:9100` | Debian 1.9.0, textfile collector enabled |
| `homelab-cgroup-metrics.timer` | none | Python stdlib, 30 s, emits per-cgroup `memory.current` / `memory.max` |
| `prometheus.service` (`podman_svc`) | `127.0.0.1:9090` | 7-day TSDB, `MemoryMax=1G` |
| `loki.service` (`podman_svc`) | `127.0.0.1:3100` | 168 h filesystem retention, `MemoryMax=1G` |
| `grafana.service` (`podman_svc`) | `127.0.0.1:3000` | `GF_SECURITY_ADMIN_PASSWORD__FILE`, anonymous auth off |
| `alloy.service` (`podman_svc`) | none | ships journald + Caddy access log to Loki |

Rootless Podman's `slirp4netns:allow_host_loopback=true` maps host loopback to
`10.0.2.2` inside containers. No Caddy/Tunnel/overlay route exists for any
observability port. Metrics and logs are ephemeral and **not** in B1/B2 backups.

## Procedure

### A. Health and scrape verification

```bash
systemctl is-active prometheus-node-exporter.service homelab-cgroup-metrics.timer
sudo -u podman_svc XDG_RUNTIME_DIR=/run/user/104 \
  systemctl --user list-units --type=service --all --no-pager | grep -E 'prometheus|grafana|loki|alloy'
curl -s http://127.0.0.1:3000/api/health
curl -s http://127.0.0.1:9090/api/v1/targets | python3 -m json.tool
curl -s http://127.0.0.1:3100/loki/api/v1/labels
sudo -n ss -ltnp | grep -E ':(3000|3100|9090|9100)\b'   # all 127.0.0.1
```

All Prometheus targets (`node`, `prometheus`, `loki`) must be `up`.

### B. Investigate memory contention

1. Forward Grafana locally: `ssh -N -L 3000:127.0.0.1:3000 <host>`, then open
   `http://127.0.0.1:3000` and the **Homelab / Memory Contention** dashboard.
2. Or query Prometheus directly:

```bash
curl -sG --data-urlencode 'query=homelab_cgroup_memory_current_bytes' \
  http://127.0.0.1:9090/api/v1/query
curl -sG --data-urlencode 'query=homelab_cgroup_memory_max_bytes{cgroup="ollama.service"}' \
  http://127.0.0.1:9090/api/v1/query
```

`homelab_cgroup_memory_max_bytes{cgroup="ollama.service"}` should report
`12884901888` (12 GiB). If `current` approaches `max`, Ollama throttles under
`MemoryHigh=10G` and stops allocations at `MemoryMax=12G` (`OOMPolicy=stop`);
stop or unload models before other services are affected.

### C. Query logs (Loki via Grafana Explore or HTTP)

```bash
curl -sG --data-urlencode 'query={job="caddy"}' \
  --data-urlencode "start=$(date -u -d '15 min ago' +%s)000000000" \
  --data-urlencode "end=$(date -u +%s)000000000" \
  http://127.0.0.1:3100/loki/api/v1/query_range
```

Use `query_range` (Loki rejects log queries as instant queries). `job="journald"`
covers systemd journal entries; `job="caddy"` covers `/var/log/caddy/access.log`.

### D. Rotate the Grafana admin password

1. Generate a new password locally (never print it to chat/CI):
   `sudo -u root bash -c 'umask 077; openssl rand -base64 24 > /home/podman_svc/observability/grafana/admin-password.new'`
2. `sudo chown 231543:231543 /home/podman_svc/observability/grafana/admin-password.new`
3. `sudo chmod 0600 ...new && sudo mv -f ...new .../admin-password`
4. Restart Grafana: `sudo -u podman_svc XDG_RUNTIME_DIR=/run/user/104 systemctl --user restart grafana.service`
5. Verify login via the SSH port-forward; copy the new value into 1Password +
   second offline custody, then destroy any staging copies.

### E. Restart / roll back

```bash
# Restart one quadlet:
sudo -u podman_svc XDG_RUNTIME_DIR=/run/user/104 \
  systemctl --user restart <prometheus|grafana|loki|alloy>.service

# Full rollback (removes no data, stops all observability services):
cd /home/jsmoley/repos/provisioning/ansible
ansible-playbook site.yml -e observability_enabled=false -e observability_start_service=false --tags observability
```

Stopping the stack does not affect Caddy, Cloudflare Tunnel, OpenBao, portfolio,
or Ollama. To remove the stack entirely, declare `state: absent` for the units
in a reviewed change rather than deleting files by hand.

## Troubleshooting

- **`alloy.service` exits 125 with `statfs <log path>: permission denied`:**
  `podman_svc` user manager lacks read ACLs on the log path. Re-run
  `ansible-playbook site.yml --tags observability` (it sets ACLs on
  `/var/log/caddy`, `/var/log/journal` and rotation defaults). Do **not**
  terminate the `podman_svc` user manager to refresh groups — that seals OpenBao
  and requires the 3-share unseal (RB-010).
- **`node_exporter` listens on `*:9100` or has no cgroup metrics:** confirm
  `/etc/default/prometheus-node-exporter` has
  `--web.listen-address=127.0.0.1:9100 --collector.textfile.directory=/var/lib/prometheus/node-exporter`,
  then `sudo systemctl restart prometheus-node-exporter.service`. Debian's
  package does **not** support `--collector.cgroup` (only `--collector.cgroups`);
  per-service memory comes from `homelab-cgroup-metrics.timer`.
- **Prometheus target `down`:** check the container with
  `sudo -u podman_svc XDG_RUNTIME_DIR=/run/user/104 podman logs <name>`;
  remember `10.0.2.2` is the container-side host loopback mapping.

## Verification (2026-12-27)

- `ansible-lint`: 0 failures/warnings; second convergence `--tags observability`: `changed=0`.
- QA: all 5 quadlets + `prometheus-node-exporter.service` + `homelab-cgroup-metrics.timer` active; 3/3 Prometheus targets `up`.
- Alloy shipping Caddy access logs (90 entries/10 min sample) and journald logs; Grafana datasources and `Homelab / Memory Contention` dashboard provisioned; Grafana `api/health` `database: ok`.
- Ollama `homelab_cgroup_memory_max_bytes` = `12884901888` (12 GiB); listeners `127.0.0.1` only.

## Related

- [ADR 0003](../decisions/0003-platform-runtime-and-provisioning.md) (#19)
- [Host baseline](../architecture/06-host-baseline.md)
- [RB-004: Recover Host Service](04-recover-host-service.md)
- [RB-010: OpenBao Operations](10-openbao-operations.md)
- `provisioning/docs/observability-pattern.md`
