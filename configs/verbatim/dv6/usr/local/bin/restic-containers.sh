#!/bin/bash
set -euo pipefail

export RESTIC_REPOSITORY="sftp://restic@192.0.2.24:2022//"
export RESTIC_PASSWORD_FILE="/etc/restic-password"
export RESTIC_CACHE_DIR="/var/cache/restic"

mountpoint -q /mnt/hdd/incus/btrfs-pool || { echo "btrfs-hdd not mounted" >&2; exit 1; }

names=$(incus list -f csv -c n) || { echo "incus list failed" >&2; exit 1; }

while IFS= read -r name; do
  [ -n "$name" ] || continue
  incus snapshot delete "$name" restic 2>/dev/null || true
  incus snapshot create "$name" restic </dev/null
  trap 'incus snapshot delete "$name" restic 2>/dev/null || true' EXIT
  restic backup /var/lib/incus/storage-pools/*/*-snapshots/"$name"/restic --tag incus
  incus snapshot delete "$name" restic
  trap - EXIT
done <<<"$names"

restic backup /mnt/hdd/agents /mnt/hdd/karakeep --tag incus

restic forget --tag incus --keep-daily 7 --keep-weekly 4 --keep-monthly 12 --prune
