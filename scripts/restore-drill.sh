#!/usr/bin/env bash
# Non-destructive B1 restore drill (homelab #8 acceptance).
# Extracts a B1 archive to a root-only scratch directory, diffs public config
# and certificates, and compares sensitive files by SHA-256 only (never prints
# secret contents). Usage: sudo restore-drill.sh <b1-archive.tar.zst>
set -euo pipefail
umask 077

if [[ "$(id -u)" -ne 0 ]]; then
  echo "Run as root" >&2
  exit 1
fi
if [[ $# -ne 1 || ! -f "$1" ]]; then
  echo "usage: $0 <b1-archive.tar.zst>" >&2
  exit 2
fi

archive="$1"
if ! sha256sum -c "${archive}.sha256" >/dev/null 2>&1; then
  echo "Archive checksum verification FAILED" >&2
  exit 1
fi
echo "Checksum: OK"

scratch_base="${TMPDIR:-/tmp/opencode}"
mkdir -p -m 0700 "$scratch_base"
scratch="$(mktemp -d "${scratch_base}/homelab-restore-drill.XXXXXX")"
cleanup() { rm -rf -- "$scratch"; }
trap cleanup EXIT

tar -C "$scratch" --numeric-owner -xpf "$archive"

# Public config / certificates: exact content diff.
PUBLIC=(
  etc/caddy/Caddyfile
  etc/cloudflared/config.yml
  etc/openbao/ca.crt
  etc/nftables.conf
  etc/systemd/system/ollama.service.d/override.conf
  var/lib/caddy/.local/share/caddy/pki/authorities/local/root.crt
  var/lib/caddy/.local/share/caddy/pki/authorities/local/intermediate.crt
)

# Sensitive files: SHA-256 only, never print contents.
SENSITIVE=(
  var/lib/caddy/.local/share/caddy/pki/authorities/local/root.key
  var/lib/caddy/.local/share/caddy/pki/authorities/local/intermediate.key
  var/lib/caddy/.local/share/caddy/certificates/local/ollama.internal/ollama.internal.key
  root/openbao-ca/ca.key
  home/jsmoley/repos/provisioning/ansible/group_vars/homelab.yml
  home/jsmoley/repos/provisioning/ansible/inventory/hosts.yml
)

diffs=0
for rel in "${PUBLIC[@]}"; do
  if [[ ! -f "/$rel" ]]; then
    echo "SKIP (absent on host): $rel"
    continue
  fi
  if [[ ! -f "$scratch/$rel" ]]; then
    echo "FAIL (missing from archive): $rel" >&2
    diffs=$((diffs + 1))
    continue
  fi
  if ! diff -u "/$rel" "$scratch/$rel"; then
    echo "FAIL (content differs): $rel" >&2
    diffs=$((diffs + 1))
  else
    echo "MATCH (diff): $rel"
  fi
done

for rel in "${SENSITIVE[@]}"; do
  [[ -f "/$rel" ]] || continue
  if [[ ! -f "$scratch/$rel" ]]; then
    echo "FAIL (missing from archive): $rel" >&2
    diffs=$((diffs + 1))
    continue
  fi
  live_hash="$(sha256sum "/$rel" | awk '{print $1}')"
  restored_hash="$(sha256sum "$scratch/$rel" | awk '{print $1}')"
  if [[ "$live_hash" != "$restored_hash" ]]; then
    echo "FAIL (hash differs): $rel" >&2
    diffs=$((diffs + 1))
  else
    echo "MATCH (sha256 only): $rel"
  fi
done

# Sensitive credential files with operator-specific names (no values printed).
while IFS= read -r -d '' live; do
  rel="${live#/}"
  restored="$scratch/$rel"
  if [[ ! -f "$restored" ]] || \
     [[ "$(sha256sum "$live" | awk '{print $1}')" != "$(sha256sum "$restored" | awk '{print $1}')" ]]; then
    echo "FAIL (hash differs or missing): $rel" >&2
    diffs=$((diffs + 1))
  else
    echo "MATCH (sha256 only): $rel"
  fi
done < <(find /etc/cloudflared -maxdepth 1 -type f -name '*.json' -print0 2>/dev/null)

echo "=== Ownership / mode sample (live vs restored) ==="
for rel in "${PUBLIC[@]:0:4}" "${SENSITIVE[@]:0:2}"; do
  [[ -e "/$rel" && -e "$scratch/$rel" ]] || continue
  live_stat="$(stat -c '%U:%G %a' "/$rel")"
  restored_stat="$(stat -c '%U:%G %a' "$scratch/$rel")"
  echo "$rel: live=${live_stat} restored=${restored_stat}"
done

if [[ "$diffs" -ne 0 ]]; then
  echo "Restore drill FAILED: ${diffs} mismatch(es)" >&2
  exit 1
fi
echo "Restore drill PASSED: all compared files match; scratch directory removed."
