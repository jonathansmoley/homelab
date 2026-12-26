#!/usr/bin/env bash
# B1 local-always backup (ADR 0004 #34, homelab #8).
# Public-safe: no addresses, IDs, or secret values are embedded.
# Usage: sudo backup-b1.sh [--with-openbao]
set -euo pipefail
umask 077

if [[ "$(id -u)" -ne 0 ]]; then
  echo "Run as root" >&2
  exit 1
fi

WITH_OPENBAO=0
case "${1:-}" in
  --with-openbao) WITH_OPENBAO=1 ;;
  "") ;;
  *) echo "usage: $0 [--with-openbao]" >&2; exit 2 ;;
esac

command -v tar >/dev/null
command -v zstd >/dev/null
command -v sha256sum >/dev/null

DEST_DIR="${B1_DEST_DIR:-/var/backups/homelab}"
mkdir -p -m 0700 "$DEST_DIR"

INCLUDES=(
  etc/caddy
  etc/cloudflared
  etc/openbao
  etc/nftables.conf
  etc/systemd/system/caddy.service.d
  etc/systemd/system/ollama.service.d
  etc/systemd/system/portfolio.service
  etc/systemd/system/portfolio-deploy.service
  etc/systemd/system/portfolio-deploy.timer
  var/lib/caddy/.local/share/caddy
  var/lib/netbird
  root/openbao-ca
  home/podman_svc/openbao
  home/jsmoley/repos/provisioning/ansible/group_vars/homelab.yml
  home/jsmoley/repos/provisioning/ansible/inventory/hosts.yml
  home/jsmoley/repos/provisioning/tofu/terraform.tfstate
)
if [[ "$WITH_OPENBAO" -eq 1 ]]; then
  INCLUDES+=(var/lib/openbao)
fi

paths=()
for rel in "${INCLUDES[@]}"; do
  [[ -e "/$rel" ]] && paths+=("$rel")
done

# Never include Shamir shares, unseal material, restic passwords, or age keys
# in a backup (ADR 0004 #34, architecture/07).
EXCLUDES=(
  --exclude='*openbao-init*'
  --exclude='*shamir*'
  --exclude='*unseal*'
  --exclude='*restic-password*'
  --exclude='*.agekey'
  --exclude='*.bak.*'
)

stop_openbao() {
  if [[ "$WITH_OPENBAO" -eq 1 ]]; then
    echo "Stopping podman_svc OpenBao quadlet for consistent PebbleDB archive"
    sudo -u podman_svc XDG_RUNTIME_DIR=/run/user/104 \
      DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/104/bus \
      systemctl --user stop openbao.service
  fi
}
start_openbao() {
  if [[ "$WITH_OPENBAO" -eq 1 ]]; then
    sudo -u podman_svc XDG_RUNTIME_DIR=/run/user/104 \
      DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/104/bus \
      systemctl --user start openbao.service
    echo "OpenBao restarted; unseal with 3 shares per RB-010"
  fi
}
trap start_openbao EXIT

stamp="$(date -u +%Y%m%dT%H%M%SZ)"
archive="${DEST_DIR}/b1-${stamp}.tar.zst"
tmp="${archive}.tmp"

stop_openbao
tar -C / --numeric-owner "${EXCLUDES[@]}" -cf - "${paths[@]}" | zstd -q -T0 -19 -o "$tmp"
mv -f "$tmp" "$archive"
sha256sum "$archive" > "${archive}.sha256"
chmod 0600 "$archive" "${archive}.sha256"

echo "B1 archive: ${archive} ($(stat -c %s "$archive") bytes)"
echo "Checksum:   ${archive}.sha256"

# Local retention: 7 daily + 4 weekly (Sunday) archives.
mapfile -t daily < <(find "$DEST_DIR" -maxdepth 1 -type f -name 'b1-*.tar.zst' | sort -r)
keep=0
for file in "${daily[@]}"; do
  stamp_part="$(basename "$file" .tar.zst)"
  dow="$(date -u -d "${stamp_part:3:8}" +%u 2>/dev/null || echo 0)"
  if [[ "$keep" -lt 7 || ( "$dow" -eq 7 && "$keep" -lt 11 ) ]]; then
    keep=$((keep + 1))
    continue
  fi
  rm -f "$file" "${file}.sha256"
done
