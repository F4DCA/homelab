#!/usr/bin/env bash
# Read-only layout capture for a lab host, for refreshing the infra docs.
# Written for F4DCA-PG15 (Proxmox VE) and F4DCA-dv6 (Incus + PBS), and it
# adapts to whichever of those it finds.
#
# Usage:
#   sudo ./host-layout.sh > /root/layout-$(hostname -s)-$(date +%F).txt
#   PROFILE=pve   sudo ./host-layout.sh    # force the Proxmox sections
#   PROFILE=incus sudo ./host-layout.sh    # force the Incus/standalone sections
#
# Read-only: no SMART self-tests, no pvesm/pct/qm changes, no incus
# start/stop/delete, no pbs task, no apt, no mounts, no LVM activation.
# Writes nothing; redirect stdout yourself. Root is needed for SMART, LVM,
# sgdisk, Incus and /etc/pve; without root the script still runs and marks
# what it skipped.
#
# Credential-like values in config dumps are redacted, private keys are
# skipped, and files over 64 KiB are listed but not printed.
set -u
umask 077
export LC_ALL=C
export SYSTEMD_COLORS=0
export SYSTEMD_PAGER=cat

T="${T:-25}"
HOST="$(hostname -s 2>/dev/null || hostname)"

sec()  { printf '\n========== %s ==========\n' "$*"; }
sub()  { printf '\n----- %s -----\n' "$*"; }
have() { command -v "$1" >/dev/null 2>&1; }
skip() { printf '<skipped: %s>\n' "$*"; }

run() {
    printf '$ %s\n' "$*"
    timeout "$T" "$@" 2>&1 || printf '<exit %s or timeout>\n' "$?"
}
runs() {
    printf '$ %s\n' "$1"
    timeout "$T" bash -c "$1" 2>&1 || printf '<exit %s or timeout>\n' "$?"
}
redact() {
    sed -E -e 's#(https?://[^:/[:space:]]+:)[^@[:space:]]+@#\1<redacted>@#g' \
           -e 's/((PASSWORD|PASSWD|TOKEN|SECRET|API[_-]?KEY|PRIVATE[_-]?KEY|CREDENTIAL|AUTH|PWHASH|PASSWORD_HASH)[A-Za-z0-9_.-]*[[:space:]]*[=:][[:space:]]*)[^[:space:]"]+/\1<redacted>/Ig' \
           -e 's/(crypted-passwd|password|secret)[[:space:]]*[:=][[:space:]]*[^[:space:]]+/\1: <redacted>/Ig'
}
dump_file() {
    f="$1"
    [ -r "$f" ] || { skip "$f unreadable"; return; }
    printf '\n----- %s -----\n' "$f"
    size=$(wc -c <"$f" 2>/dev/null || echo 0)
    if [ "${size:-0}" -gt 65536 ]; then printf '<skipped: %s bytes>\n' "$size"; return; fi
    if grep -qaE 'BEGIN (RSA |EC |OPENSSH |DSA )?PRIVATE KEY' "$f" 2>/dev/null; then
        printf '<skipped: private key material>\n'; return
    fi
    redact <"$f"
}

PROFILE="${PROFILE:-auto}"
if [ "$PROFILE" = auto ]; then
    if have pveversion; then PROFILE=pve
    elif have incus; then PROFILE=incus
    else PROFILE=plain
    fi
fi

printf 'lab host layout capture\n'
printf 'host:      %s\n' "$HOST"
printf 'profile:   %s\n' "$PROFILE"
printf 'collected: %s\n' "$(date -Is)"
printf 'script:    %s\n' "$(basename "$0")"
printf 'uid:       %s (%s)\n' "$(id -u)" "$( [ "$(id -u)" -eq 0 ] && echo root || echo 'NOT root - expect gaps' )"

sec identity
run uname -a
if [ -r /etc/os-release ]; then . /etc/os-release; printf 'os: %s\n' "${PRETTY_NAME:-unknown}"; fi
run uptime
have hostnamectl && run hostnamectl status
[ "$PROFILE" = pve ] && runs 'pveversion -v 2>/dev/null | head -12'

sec cpu-and-memory
run nproc
runs 'lscpu | sed -n "1,16p"'
run free -h
runs 'swapon --show'

sec block-devices
run lsblk -o NAME,SIZE,TYPE,FSTYPE,FSVER,LABEL,UUID,MOUNTPOINTS,MODEL,SERIAL,ROTA,TRAN,STATE
sub lsblk-filesystems
run lsblk -f
sub blkid
runs 'blkid -o full 2>/dev/null | sort'
sub partitioned-disk-tables
for d in /dev/sd? /dev/nvme?n? /dev/vd?; do
    [ -b "$d" ] || continue
    printf '\n# %s\n' "$d"
    if have sgdisk; then runs "sgdisk -p $d 2>/dev/null"
    elif have parted; then runs "parted -s $d print 2>/dev/null"
    else skip "no sgdisk or parted for $d"; fi
done

if have lvm; then
    sec lvm
    run pvs
    run vgs
    run lvs -a -o lv_name,vg_name,lv_size,lv_attr,data_percent,metadata_percent,devices
fi

if have zpool; then
    sec zfs
    run zpool list -v
    run zpool status
    runs 'zfs list -o name,used,avail,refer,mountpoint,compressratio 2>/dev/null | head -40'
fi

if have btrfs; then
    sec btrfs
    sub btrfs-usage-per-mount
    for m in $(findmnt -l -t btrfs -n -o TARGET 2>/dev/null); do
        printf '\n# %s\n' "$m"
        timeout "$T" btrfs filesystem usage -T "$m" 2>&1 | head -12
    done
fi

sec mounts
runs 'findmnt -R -n -o TARGET,SOURCE,FSTYPE,OPTIONS | grep -vE "^(/proc|/sys|/dev|/run)"'
sub df-local-only
runs 'df -hT -l 2>/dev/null'
sub fstab-uuid-vs-blkid
runs 'for u in $(grep -oE "UUID=[0-9A-Za-z:-]+" /etc/fstab | cut -d= -f2 | sort -u); do if dev=$(blkid -U "$u" 2>/dev/null); then printf "ok      %s -> %s\n" "$u" "$dev"; else printf "MISSING %s (fstab references a filesystem that does not exist)\n" "$u"; fi; done'

if [ "$PROFILE" = pve ]; then
    sec proxmox-ve
    sub storage-status
    run pvesm status
    sub storage.cfg
    dump_file /etc/pve/storage.cfg
    sub backup-jobs
    dump_file /etc/pve/jobs.cfg
    sub containers
    run pct list
    for c in $(pct list 2>/dev/null | awk 'NR>1{print $1}'); do
        printf '\n# CT %s\n' "$c"
        timeout "$T" pct config "$c" 2>&1 | redact
    done
    sub virtual-machines
    run qm list
    for v in $(qm list 2>/dev/null | awk 'NR>1{print $1}'); do
        printf '\n# VM %s\n' "$v"
        timeout "$T" qm config "$v" 2>&1 | redact
    done
    sub cluster-status
    have pvecm && runs 'pvecm status 2>/dev/null'
    sub firewall-status
    have pve-firewall && runs 'pve-firewall status 2>/dev/null'
    sub network-interfaces
    dump_file /etc/network/interfaces
fi

if [ "$PROFILE" = pve ] || [ "$PROFILE" = incus ]; then
    if have incus; then
        sec incus
        run incus version
        sub incus-list
        run incus list -c ns4tm
        sub incus-storage
        run incus storage list
        for p in $(incus storage list -c n --format csv 2>/dev/null | tr -d '"'); do
            printf '\n# pool %s\n' "$p"
            timeout "$T" incus storage info "$p" 2>&1 | head -40
        done
        sub incus-profile-default
        run incus profile show default
        sub incus-instance-configs
        for i in $(incus list -c n --format csv 2>/dev/null | tr -d '"'); do
            printf '\n# instance %s\n' "$i"
            timeout "$T" incus config show "$i" --expanded 2>&1 | redact
        done
        sub incus-networks
        run incus network list
    fi
fi

if have proxmox-backup-manager; then
    sec proxmox-backup-server
    run proxmox-backup-manager version
    sub datastore.cfg
    dump_file /etc/proxmox-backup/datastore.cfg
    sub datastore-list
    run proxmox-backup-manager datastore list
    for ds in $(proxmox-backup-manager datastore list --output-format json 2>/dev/null | tr -d '[]{}"' | tr ',' '\n' | sed -n 's/^name:\(.*\)/\1/p'); do
        printf '\n# datastore %s\n' "$ds"
        timeout "$T" proxmox-backup-manager datastore show "$ds" 2>&1 | redact
    done
    sub certificate
    runs 'proxmox-backup-manager cert info 2>/dev/null | head -20'
    sub jobs
    runs 'proxmox-backup-manager verify-job list 2>/dev/null; proxmox-backup-manager sync-job list 2>/dev/null; proxmox-backup-manager prune-job list 2>/dev/null'
    sub recent-tasks
    runs 'proxmox-backup-manager task list --limit 10 2>/dev/null'
fi

sec services
sub unit-states
for u in pve-cluster pvedaemon pveproxy pvestatd pvescheduler pve-firewall pve-guests \
         proxmox-backup proxmox-backup-proxy incus docker podman syncthing@operator \
         nfs-server smartd sshd pihole-FTL unbound netbird wpa_supplicant \
         snapraid-aio.timer snapraid-aio.service; do
    st=$(systemctl is-active "$u" 2>/dev/null)
    [ "$st" = inactive ] && [ ! -e "/etc/systemd/system/$u" ] && [ ! -e "/lib/systemd/system/$u" ] && continue
    printf '%-32s %s\n' "$u" "$st/$(systemctl is-enabled "$u" 2>/dev/null)"
done
sub timers
run systemctl list-timers --all --no-pager
sub failed-units
runs 'systemctl --failed --no-pager'
sub custom-unit-files
runs 'find /etc/systemd/system /usr/local/lib/systemd/system -maxdepth 1 -type f \( -name "*.service" -o -name "*.timer" \) -printf "%p\n" 2>/dev/null | sort | head -40'

sec usr-local-bin
sub inventory
runs 'find /usr/local/bin /usr/local/sbin -maxdepth 1 -type f -printf "%m %10s %p\n" 2>/dev/null | sort -k3'
sub contents
for f in $(find /usr/local/bin /usr/local/sbin -maxdepth 1 -type f 2>/dev/null | sort); do
    dump_file "$f"
done

sec containers
if have docker; then
    run docker ps -a
    run docker images --digests
    run docker volume ls
    run docker network ls
else
    skip 'docker not present'
fi
if have podman; then
    run podman ps -a
    run podman images --digests
    run podman volume ls
    runs 'ls -la /etc/containers/systemd/users/ /etc/containers/systemd/ 2>/dev/null'
else
    skip 'podman not present'
fi

sec dns
for f in /etc/pihole/pihole.toml /etc/pihole/setupVars.conf /etc/unbound/unbound.conf.d/lemnix.conf; do
    [ -e "$f" ] && dump_file "$f"
done
runs 'pihole-FTL --version 2>/dev/null | head -3'
runs 'grep -rhE "^\s*(interface|port|forward-zone|name|forward-addr)" /etc/unbound/unbound.conf* 2>/dev/null | head -20'

sec syncthing
runs 'systemctl cat syncthing@operator.service 2>/dev/null | sed -n "1,20p"'
runs 'ls -la /mnt/hdd/syncthing 2>/dev/null | head -10'

sec nfs
if have exportfs; then run exportfs -v; else skip 'exportfs not present'; fi
sub etc-exports
runs 'grep -vE "^\s*(#|$)" /etc/exports 2>/dev/null'

sec network
run ip -br address
runs 'ip -4 route show table all'
sub listening-sockets
runs 'ss -tulpnH 2>/dev/null | sort -k5 | head -60'
sub firewall
if have ufw; then run ufw status verbose; fi
if have nft; then runs 'nft -s list ruleset 2>/dev/null | head -80'; fi
if have netbird; then runs 'netbird status 2>/dev/null | head -20'; fi

sec configs
sub etc-fstab
[ -r /etc/fstab ] && redact </etc/fstab || skip '/etc/fstab unreadable'
sub smartd-conf
runs 'grep -vE "^\s*(#|$)" /etc/smartd.conf 2>/dev/null | head -20'
sub pve-netdevs
[ -d /etc/pve ] && runs 'ls -la /etc/pve 2>/dev/null | head -12'

sec health-summary
sub smart-health-per-disk
for d in /dev/sd? /dev/nvme?n? /dev/vd?; do
    [ -b "$d" ] || continue
    if have smartctl && [ "$(id -u)" -eq 0 ]; then
        printf '%-14s %s\n' "$d" "$(smartctl -H "$d" 2>/dev/null | grep -Ei 'result|passed|failed' | head -1)"
    else
        printf '%-14s %s\n' "$d" '<skipped: needs root+smartctl>'
    fi
done
sub free-space
runs 'df -h -l 2>/dev/null | grep -vE "tmpfs|efivarfs" | head -20'

printf '\n========== END OF CAPTURE ==========\n'
