# homelab

A single-host self-hosted platform: bare-metal Debian 13, systemd, NetBird,
Caddy, Cloudflare Tunnel, the portfolio site, and Ollama.

## Where to start

- **[docs/architecture/06-host-baseline.md](docs/architecture/06-host-baseline.md)** —
  current host state, packages, units, listeners, firewall, and the Ollama
  packaging decision.
- **[docs/architecture/02-networking.md](docs/architecture/02-networking.md)** —
  direct NIC networking, NetBird overlay, firewall, and name resolution.
- **[docs/architecture/05-public-serving.md](docs/architecture/05-public-serving.md)** —
  the public path, headers, edge controls, and cutover posture.
- **[docs/architecture/03-deployment.md](docs/architecture/03-deployment.md)** —
  host convergence and the pull-based portfolio artifact deploy.
- **[docs/runbooks/](docs/runbooks/)** — operational procedures, with tested
  status recorded in each runbook.
- **[docs/decisions/](docs/decisions/)** — decision records; older records may
  contain superseded services and are retained for provenance.

Operator state and Ansible/OpenTofu content live in the separate `provisioning`
repo. The public `homelab` repo holds durable artifacts only (ADRs, architecture,
runbooks); planning and work status live on the
[Homelab Projects v2 board](https://github.com/users/jonathansmoley/projects/3)
and in per-repo issues/PRs. Any PR that changes host behavior or an operating
procedure must update the relevant document in the same PR.

