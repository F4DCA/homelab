#!/usr/bin/env bash
# Read-only host and guest audit for the lab.
#
# Usage:
#   ./audit-lab-host.sh [output-directory]
#
# It writes only inside the output directory (default:
# ./lab-audit-<hostname>-<timestamp>) and the tar.gz next to it. It never
# starts, stops, installs, or edits anything, and it never calls sudo.
# Run it as root to include SMART, dmidecode, firewall rules and guest exec;
# without root those sections say what was skipped.
#
# The output is designed to be sent: credential-like values in unit and
# config files are redacted, private keys are skipped, and EnvironmentFile
# contents are not read.
set -u
umask 077
export LC_ALL=C
export SYSTEMD_COLORS=0
export SYSTEMD_PAGER=cat

HOST="$(hostname -s 2>/dev/null || hostname)"
STAMP="$(date +%Y%m%d-%H%M%S)"
OUTDIR="${1:-lab-audit-${HOST}-${STAMP}}"
case "$OUTDIR" in
  /*) ;;
  *) OUTDIR="$PWD/$OUTDIR" ;;
esac
mkdir -p "$OUTDIR/guests" || exit 1
OUTDIR="$(cd "$OUTDIR" && pwd)"

have() { command -v "$1" >/dev/null 2>&1; }
section() { printf '\n========== %s ==========\n' "$*"; }
sub() { printf '\n----- %s -----\n' "$*"; }
t() {
  local seconds="$1"
  shift
  if have timeout; then timeout "$seconds" "$@"; else "$@"; fi
}

# Redact values that look like credentials. This is deliberately broad.
redact() {
  sed -E \
    -e 's#(https?://[^:/[:space:]]+:)[^@[:space:]]+@#\1<redacted>@#g' \
    -e 's/((PASSWORD|PASSWD|TOKEN|SECRET|API[_-]?KEY|PRIVATE[_-]?KEY|CREDENTIAL|AUTH)[A-Za-z0-9_]*[[:space:]]*[=:][[:space:]]*)[^[:space:]"]+/\1<redacted>/Ig'
}

dump_file() {
  local f="$1"
  [ -f "$f" ] || return 0
  sub "$f"
  if grep -qaiE 'BEGIN (RSA |EC |OPENSSH |DSA )?PRIVATE KEY' "$f"; then
    echo '<skipped: private key material>'
    return 0
  fi
  local size
  size="$(wc -c <"$f" 2>/dev/null || echo 0)"
  size="${size//[!0-9]/}"
  if [ "${size:-0}" -gt 1048576 ]; then
    echo "<skipped: $size bytes>"
    return 0
  fi
  redact <"$f"
}

dump_path() {
  local p="$1"
  if [ -d "$p" ]; then
    find "$p" -maxdepth 2 -type f \
      ! -name '*.key' ! -name '*.pem' ! -name '*.crt' ! -name 'id_*' \
      -print 2>/dev/null | sort | while IFS= read -r f; do
        dump_file "$f"
      done
  else
    dump_file "$p"
  fi
}

CONFIG_PATHS=(
  /etc/hostname
  /etc/hosts
  /etc/resolv.conf
  /etc/fstab
  /etc/crypttab
  /etc/network/interfaces
  /etc/network/interfaces.d
  /etc/NetworkManager/NetworkManager.conf
  /etc/NetworkManager/conf.d
  /etc/nftables.conf
  /etc/nftables.d
  /etc/sysctl.conf
  /etc/sysctl.d
  /etc/ssh/sshd_config
  /etc/ssh/sshd_config.d
  /etc/apt/sources.list
  /etc/apt/sources.list.d
  /etc/apt/preferences.d
  /etc/pacman.conf
  /etc/pacman.d/mirrorlist
  /etc/snapraid.conf
  /etc/samba/smb.conf
  /etc/exports
  /etc/docker/daemon.json
  /etc/containers/registries.conf
  /etc/containers/registries.conf.d
  /etc/cron.d
  /etc/crontab
  /etc/rc.local
  /etc/default/grub
  /etc/vzdump.conf
  /etc/modprobe.d
  /etc/lact
)

# Guest probe. This is a POSIX shell fragment executed inside each running
# container/VM. It only reads. The quoted heredoc keeps every $ literal.
GUEST_PROBE=$(cat <<'GUEST_EOS'
set -u
export LC_ALL=C
export SYSTEMD_COLORS=0
export SYSTEMD_PAGER=cat
section() { printf '\n========== %s ==========\n' "$*"; }
sub() { printf '\n----- %s -----\n' "$*"; }
have() { command -v "$1" >/dev/null 2>&1; }
redact() {
  sed -E \
    -e 's#(https?://[^:/[:space:]]+:)[^@[:space:]]+@#\1<redacted>@#g' \
    -e 's/((PASSWORD|PASSWD|TOKEN|SECRET|API[_-]?KEY|PRIVATE[_-]?KEY|CREDENTIAL|AUTH)[A-Za-z0-9_]*[[:space:]]*[=:][[:space:]]*)[^[:space:]"]+/\1<redacted>/Ig'
}
dump_file() {
  f="$1"
  [ -f "$f" ] || return 0
  sub "$f"
  if grep -qaiE 'BEGIN (RSA |EC |OPENSSH |DSA )?PRIVATE KEY' "$f"; then
    echo '<skipped: private key material>'
    return 0
  fi
  size="$(wc -c <"$f" 2>/dev/null || echo 0)"
  size="$(printf '%s' "$size" | tr -cd '0-9')"
  if [ "${size:-0}" -gt 1048576 ]; then
    echo "<skipped: $size bytes>"
    return 0
  fi
  redact <"$f"
}
dump_path() {
  p="$1"
  if [ -d "$p" ]; then
    find "$p" -maxdepth 2 -type f \
      ! -name '*.key' ! -name '*.pem' ! -name '*.crt' ! -name 'id_*' \
      -print 2>/dev/null | sort | while IFS= read -r f; do
        dump_file "$f"
      done
  else
    dump_file "$p"
  fi
}

section identity
printf 'hostname: %s\n' "$(hostname -f 2>/dev/null || hostname)"
printf 'user: %s (euid %s)\n' "$(id -un)" "$(id -u)"
printf 'collected: %s\n' "$(date -Is)"
uname -a
[ -r /etc/os-release ] && cat /etc/os-release
uptime 2>/dev/null || true

section network
if have ip; then
  ip -d addr 2>&1
  ip route show table all 2>&1
  ip rule show 2>&1
fi
if have ss; then ss -tulpn 2>&1; fi
if have resolvectl; then resolvectl status 2>&1; fi
[ -r /etc/resolv.conf ] && sub /etc/resolv.conf && cat /etc/resolv.conf
[ -r /etc/hosts ] && sub /etc/hosts && cat /etc/hosts

section services
if have systemctl; then
  systemctl list-units --type=service --state=running --no-pager 2>&1
  systemctl list-unit-files --state=enabled --no-pager 2>&1
  systemctl list-timers --all --no-pager 2>&1
  systemctl list-sockets --all --no-pager 2>&1
  systemctl --failed --no-pager 2>&1
  section custom-unit-files
  find /etc/systemd/system /usr/local/lib/systemd/system -maxdepth 1 -type f \
    \( -name '*.service' -o -name '*.socket' -o -name '*.timer' -o -name '*.path' \) \
    -printf '%p\n' 2>/dev/null | sort -u | while IFS= read -r f; do
      sub "$f"
      systemctl cat "$(basename "$f")" 2>&1 | redact
    done
  section user-unit-files
  find /home /root -maxdepth 6 -path '*/.config/systemd/user/*' -type f -print 2>/dev/null |
    sort | while IFS= read -r f; do dump_file "$f"; done
  section user-app-configs
  find /home /root -maxdepth 5 -path '*/.config/lact/*' -type f -print 2>/dev/null |
    sort | while IFS= read -r f; do dump_file "$f"; done
else
  echo '<systemctl not installed>'
fi

section processes
if have ps; then ps -eo pid,user,etime,comm,args --sort=comm 2>&1 | redact; fi

section containers
if have docker; then
  echo '--- docker ps -a ---'; docker ps -a --no-trunc 2>&1
  echo '--- docker images ---'; docker images --digests 2>&1
  echo '--- docker volumes ---'; docker volume ls 2>&1
  echo '--- docker networks ---'; docker network ls 2>&1
fi
if have podman; then
  echo '--- podman ps -a ---'; podman ps -a --no-trunc 2>&1
  echo '--- podman volumes ---'; podman volume ls 2>&1
  echo '--- podman networks ---'; podman network ls 2>&1
fi
if have incus; then incus list 2>&1; fi

section storage
df -hT 2>&1
if have lsblk; then lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINTS,MODEL,SERIAL,ROTA,TRAN,STATE 2>&1; fi
if have findmnt; then findmnt -R -n -o TARGET,SOURCE,FSTYPE,OPTIONS 2>&1; fi
free -h 2>&1
if have lscpu; then lscpu 2>&1; fi

section scheduled-jobs
if have crontab; then
  echo '--- crontab -l ---'; crontab -l 2>&1 | redact
fi
if [ -d /etc/cron.d ]; then
  find /etc/cron.d -maxdepth 1 -type f -print 2>/dev/null | sort | while IFS= read -r f; do
    dump_file "$f"
  done
fi

section packages
if have dpkg-query; then
  dpkg-query -W -f='${Package}\t${Version}\t${Architecture}\n' 2>&1
elif have pacman; then
  pacman -Q 2>&1
elif have rpm; then
  rpm -qa 2>&1
else
  echo '<no supported package manager>'
fi

section config-files
for p in /etc/hostname /etc/hosts /etc/resolv.conf /etc/fstab /etc/crypttab \
         /etc/network/interfaces /etc/network/interfaces.d \
         /etc/nftables.conf /etc/nftables.d /etc/sysctl.conf /etc/sysctl.d \
         /etc/ssh/sshd_config /etc/ssh/sshd_config.d \
         /etc/apt/sources.list /etc/apt/sources.list.d /etc/pacman.conf \
         /etc/pacman.d/mirrorlist /etc/cron.d /etc/crontab /etc/rc.local \
         /etc/docker/daemon.json /etc/lact; do
  dump_path "$p"
done

section users
getent passwd 2>&1
getent group 2>&1
who 2>&1 || true
GUEST_EOS
)

audit_guests() {
  section guests
  local any=0
  if have pct && pct list >/dev/null 2>&1; then
    any=1
    echo '--- pct list ---'
    pct list 2>&1
    pct list 2>/dev/null | awk 'NR > 1 && $2 == "running" { print $1 }' | while IFS= read -r vmid; do
      local name safe
      name="$(pct config "$vmid" 2>/dev/null | awk -F': ' '$1 == "hostname" { print $2; exit }')"
      [ -n "$name" ] || name="ct-${vmid}"
      safe="$(printf '%s' "$name" | tr -c 'A-Za-z0-9._-' '_')"
      sub "guest ${name} (${vmid})"
      t 180 pct exec "$vmid" -- sh -c "$GUEST_PROBE" >"$OUTDIR/guests/${safe}-${vmid}.txt" 2>&1
      echo "saved guests/${safe}-${vmid}.txt"
    done
    echo '--- qm list ---'
    qm list 2>&1
    qm list 2>/dev/null | awk 'NR > 1 && $3 == "running" { print $1 }' | while IFS= read -r vmid; do
      sub "VM ${vmid} via qm guest exec"
      t 60 qm guest exec "$vmid" -- /bin/sh -c "$GUEST_PROBE" >"$OUTDIR/guests/vm-${vmid}.json" 2>&1
      echo "saved guests/vm-${vmid}.json"
    done
  fi
  if have incus && incus list >/dev/null 2>&1; then
    any=1
    echo '--- incus list ---'
    incus list 2>&1
    incus list --format csv -c n,s,t 2>/dev/null | while IFS=, read -r name state type; do
      [ "$state" = "RUNNING" ] || continue
      [ "$name" = "$HOST" ] && continue
      local safe
      safe="$(printf '%s' "$name" | tr -c 'A-Za-z0-9._-' '_')"
      sub "guest ${name} (${type})"
      t 180 incus exec "$name" -- sh -c "$GUEST_PROBE" >"$OUTDIR/guests/incus-${safe}.txt" 2>&1
      echo "saved guests/incus-${safe}.txt"
    done
  fi
  [ "$any" -eq 1 ] || echo '<no pct/incus access; guest audit skipped>'
}

collect_host() {
  echo "# Lab audit"
  echo "# host: $HOST"
  echo "# output: $OUTDIR"
  echo "# read-only: yes; sudo: not used"
  echo

  section identity
  printf 'hostname: %s\n' "$(hostname -f 2>/dev/null || hostname)"
  printf 'user: %s (euid %s)\n' "$(id -un)" "$EUID"
  printf 'collected: %s\n' "$(date -Is)"
  uname -a
  [ -r /etc/os-release ] && cat /etc/os-release
  uptime 2>/dev/null || true
  if have systemd-detect-virt; then systemd-detect-virt 2>&1; fi
  [ -r /proc/cmdline ] && sub /proc/cmdline && cat /proc/cmdline

  section hardware
  if have lscpu; then lscpu 2>&1; fi
  free -h 2>&1
  if have lspci; then lspci -nnk 2>&1; fi
  if [ "$EUID" -eq 0 ] && have dmidecode; then
    t 20 dmidecode -t system -t baseboard -t processor -t memory 2>&1
  else
    echo '<skipped: dmidecode requires root and the tool>'
  fi
  if have nvidia-smi; then t 20 nvidia-smi -q 2>&1; fi
  if have rocm-smi; then t 20 rocm-smi 2>&1; fi
  if have lact; then t 10 lact --help 2>&1; fi
  if have lactd; then t 10 lactd --version 2>&1; fi
  if have sensors; then t 20 sensors 2>&1; fi

  section storage
  df -hT 2>&1
  if have lsblk; then lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINTS,MODEL,SERIAL,ROTA,TRAN,STATE 2>&1; fi
  if have findmnt; then findmnt -R -n -o TARGET,SOURCE,FSTYPE,OPTIONS 2>&1; fi
  if have nvme; then nvme list 2>&1; fi
  if have pvs; then pvs 2>&1; fi
  if have vgs; then vgs 2>&1; fi
  if have lvs; then lvs -a -o +devices 2>&1; fi
  [ -r /proc/mdstat ] && sub /proc/mdstat && cat /proc/mdstat
  SMARTCTL="$(command -v smartctl 2>/dev/null || true)"
  if [ -z "$SMARTCTL" ] && [ -x /usr/sbin/smartctl ]; then SMARTCTL=/usr/sbin/smartctl; fi
  if [ -n "$SMARTCTL" ]; then
    if [ "$EUID" -eq 0 ] && have lsblk; then
      for d in $(lsblk -dno NAME,TYPE 2>/dev/null | awk '$2 == "disk" && $1 !~ /^(loop|ram|sr|zram)/ { print $1 }'); do
        sub "/dev/$d"
        t 15 "$SMARTCTL" -a "/dev/$d" 2>&1
      done
    elif [ "$EUID" -ne 0 ]; then
      echo '<skipped: smartctl requires root>'
    else
      echo '<skipped: lsblk not installed>'
    fi
  else
    echo '<skipped: smartctl not installed>'
  fi
  if have snapraid; then
    section snapraid
    snapraid status 2>&1
    [ -r /etc/snapraid.conf ] && dump_file /etc/snapraid.conf
  fi
  if have mergerfs; then
    section mergerfs
    mergerfs --version 2>&1
    mount 2>/dev/null | grep -i mergerfs || true
  fi

  section network
  if have ip; then
    ip -d addr 2>&1
    ip route show table all 2>&1
    ip rule show 2>&1
  fi
  if have bridge; then
    bridge -d link 2>&1
    bridge vlan show 2>&1
  fi
  if have ss; then ss -tulpn 2>&1; fi
  if have ethtool; then
    for i in /sys/class/net/*; do
      [ -e "$i" ] || continue
      ethtool -i "${i##*/}" 2>&1
    done
  fi
  if have nmcli; then nmcli -g NAME,UUID,TYPE,DEVICE con show 2>&1; fi
  if have resolvectl; then resolvectl status 2>&1; fi

  section services
  if have systemctl; then
    systemctl list-units --type=service --state=running --no-pager 2>&1
    systemctl list-unit-files --state=enabled --no-pager 2>&1
    systemctl list-timers --all --no-pager 2>&1
    systemctl list-sockets --all --no-pager 2>&1
    systemctl --failed --no-pager 2>&1
    section custom-unit-files
    find /etc/systemd/system /usr/local/lib/systemd/system /run/systemd/system \
      -maxdepth 1 -type f \
      \( -name '*.service' -o -name '*.socket' -o -name '*.timer' -o -name '*.path' \) \
      -printf '%p\n' 2>/dev/null | sort -u | while IFS= read -r f; do
        sub "$f"
        systemctl cat "$(basename "$f")" 2>&1 | redact
      done
    section user-unit-files
    find /home /root -maxdepth 6 -path '*/.config/systemd/user/*' -type f -print 2>/dev/null |
      sort | while IFS= read -r f; do dump_file "$f"; done
    section user-app-configs
    find /home /root -maxdepth 5 -path '*/.config/lact/*' -type f -print 2>/dev/null |
      sort | while IFS= read -r f; do dump_file "$f"; done
  else
    echo '<systemctl not installed>'
  fi

  section processes
  if have ps; then ps -eo pid,user,etime,comm,args --sort=comm 2>&1 | redact; fi

  section containers
  if have docker; then
    echo '--- docker ps -a ---'; docker ps -a --no-trunc 2>&1
    echo '--- docker images ---'; docker images --digests 2>&1
    echo '--- docker volumes ---'; docker volume ls 2>&1
    echo '--- docker networks ---'; docker network ls 2>&1
    if docker compose version >/dev/null 2>&1; then docker compose ls 2>&1; fi
  fi
  if have podman; then
    echo '--- podman ps -a ---'; podman ps -a --no-trunc 2>&1
    echo '--- podman volumes ---'; podman volume ls 2>&1
    echo '--- podman networks ---'; podman network ls 2>&1
  fi
  if have incus; then
    echo '--- incus list ---'; incus list 2>&1
    echo '--- incus storage ---'; incus storage list 2>&1
  fi
  if have pct; then echo '--- pct list ---'; pct list 2>&1; fi
  if have qm; then echo '--- qm list ---'; qm list 2>&1; fi
  section compose-files
  find /opt /srv /home /root -maxdepth 4 -type f \
    \( -name 'docker-compose*.y*ml' -o -name 'compose.y*ml' \) \
    -print 2>/dev/null | sort | while IFS= read -r f; do dump_file "$f"; done

  section firewall
  if [ "$EUID" -eq 0 ]; then
    if have nft; then nft list ruleset 2>&1; fi
    if have iptables-save; then iptables-save 2>&1; fi
    if have ip6tables-save; then ip6tables-save 2>&1; fi
    if have ufw; then ufw status verbose 2>&1; fi
    if have firewall-cmd; then firewall-cmd --state 2>&1; firewall-cmd --list-all 2>&1; fi
  else
    echo '<skipped: firewall rules require root>'
  fi

  section scheduled-jobs
  if have crontab; then
    echo '--- crontab -l ---'; crontab -l 2>&1
  fi
  if [ "$EUID" -eq 0 ]; then
    for u in $(getent passwd 2>/dev/null | awk -F: '$7 !~ /(nologin|false)$/ { print $1 }'); do
      out="$(crontab -l -u "$u" 2>&1 | redact)" || true
      case "$out" in
        *"no crontab for"*) ;;
        *) sub "crontab for $u"; printf '%s\n' "$out" ;;
      esac
    done
  fi
  if [ -d /etc/cron.d ]; then
    find /etc/cron.d -maxdepth 1 -type f -print 2>/dev/null | sort | while IFS= read -r f; do
      dump_file "$f"
    done
  fi

  section users
  getent passwd 2>&1
  getent group 2>&1
  who 2>&1 || true
  if have loginctl; then loginctl list-sessions 2>&1; fi
  if have last; then last -n 20 2>&1; fi

  section packages
  if have dpkg-query; then
    dpkg-query -W -f='${Package}\t${Version}\t${Architecture}\n' 2>&1
    echo '--- apt-mark showmanual ---'
    apt-mark showmanual 2>&1
  elif have pacman; then
    pacman -Q 2>&1
    echo '--- explicitly installed ---'
    pacman -Qe 2>&1
  elif have rpm; then
    rpm -qa 2>&1
  else
    echo '<no supported package manager>'
  fi

  section kernel
  uname -a
  [ -r /proc/cmdline ] && sub /proc/cmdline && cat /proc/cmdline
  if have lsmod; then lsmod 2>&1; fi
  if have sysctl; then sysctl -a 2>&1; fi
  if have journalctl; then
    section recent-errors
    journalctl -p err -b --no-pager 2>&1 | redact | tail -n 200
  fi

  section config-files
  for p in "${CONFIG_PATHS[@]}"; do dump_path "$p"; done

  audit_guests
}

collect_host >"$OUTDIR/host.txt" 2>&1

{
  echo "host: $HOST"
  echo "collected: $(date -Is)"
  echo "output: $OUTDIR"
  echo "files:"
  find "$OUTDIR" -type f -printf '%s %p\n' 2>/dev/null | sort -k2
} >"$OUTDIR/manifest.txt" 2>&1

if have tar; then
  tar_err="${OUTDIR}.tar.err"
  t 120 tar -czf "${OUTDIR}.tar.gz" -C "$(dirname "$OUTDIR")" "$(basename "$OUTDIR")" 2>"$tar_err" || true
  [ -s "$tar_err" ] && cat "$tar_err" >&2
  rm -f "$tar_err"
  printf 'wrote %s\n' "$OUTDIR"
  printf 'wrote %s\n' "${OUTDIR}.tar.gz"
else
  printf 'wrote %s (tar not installed)\n' "$OUTDIR"
fi
