#!/usr/bin/env bash
# Read-only service inventory for one lab host.
#
# Usage:
#   scripts/collect-services.sh [output-file]
#
# Default output: ./services-<hostname>-<timestamp>.txt
# Run it on the host being documented. Root is not required, but `ss -p` only
# shows process names when run as root. Nothing is changed on the host.
set -u
export SYSTEMD_COLORS=0
export SYSTEMD_PAGER=cat

out="${1:-services-$(hostname -s)-$(date +%Y%m%d-%H%M%S).txt}"
have() { command -v "$1" >/dev/null 2>&1; }

# Unit files can carry credentials in Environment= lines. Strip the values
# before the file leaves the host.
redact() {
  sed -E \
    -e 's#(https?://[^:/[:space:]]+:)[^@[:space:]]+@#\1<redacted>@#g' \
    -e 's/((PASSWORD|PASSWD|TOKEN|SECRET|API[_-]?KEY|PRIVATE[_-]?KEY|CREDENTIAL)[A-Za-z0-9_]*[[:space:]]*[=:][[:space:]]*)[^[:space:]"]+/\1<redacted>/Ig'
}

section() { printf '\n========== %s ==========\n' "$*"; }

collect() {
  section identity
  printf 'host: %s\n' "$(hostname -f 2>/dev/null || hostname)"
  printf 'user: %s (euid %s)\n' "$(id -un)" "$EUID"
  printf 'collected: %s\n' "$(date -Is)"
  uname -a
  [ -r /etc/os-release ] && cat /etc/os-release
  uptime 2>/dev/null || true

  section "running services"
  systemctl list-units --type=service --state=running --no-pager 2>&1

  section "enabled unit files"
  systemctl list-unit-files --state=enabled --no-pager 2>&1

  section "timers"
  systemctl list-timers --all --no-pager 2>&1

  section "listening sockets"
  ss -tulpn 2>/dev/null || ss -tuln 2>/dev/null || true

  section "custom unit files under /etc/systemd/system"
  find /etc/systemd/system -maxdepth 1 -type f \
    \( -name '*.service' -o -name '*.socket' -o -name '*.timer' -o -name '*.path' \) \
    -printf '%f\n' 2>/dev/null | sort -u | while IFS= read -r unit; do
      printf '\n----- %s -----\n' "$unit"
      systemctl cat "$unit" 2>&1 | redact
    done

  section "unit files under /usr/local/lib/systemd/system"
  find /usr/local/lib/systemd/system -maxdepth 1 -type f \
    \( -name '*.service' -o -name '*.socket' -o -name '*.timer' -o -name '*.path' \) \
    -printf '%f\n' 2>/dev/null | sort -u | while IFS= read -r unit; do
      printf '\n----- %s -----\n' "$unit"
      systemctl cat "$unit" 2>&1 | redact
    done

  section containers
  if have docker; then
    echo '--- docker ps -a ---'
    docker ps -a --no-trunc 2>&1
  fi
  if have podman; then
    echo '--- podman ps -a ---'
    podman ps -a --no-trunc 2>&1
  fi
  if have incus; then
    echo '--- incus list ---'
    incus list 2>&1
  fi

  section "scheduled jobs"
  if have crontab; then
    echo '--- crontab -l ---'
    crontab -l 2>&1
  fi
  if [ -d /etc/cron.d ]; then
    echo '--- /etc/cron.d ---'
    find /etc/cron.d -maxdepth 1 -type f -print 2>/dev/null | sort | while IFS= read -r f; do
      printf '\n----- %s -----\n' "$f"
      redact <"$f"
    done
  fi
}

main() {
  echo "# Service inventory"
  echo "# output: $out"
  collect
}

main >"$out" 2>&1
printf 'wrote %s (%s bytes)\n' "$out" "$(wc -c <"$out")"
