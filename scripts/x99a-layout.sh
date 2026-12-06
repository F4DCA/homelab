#!/usr/bin/env bash
# Read-only layout capture for the X99A host, for refreshing the infra docs.
#
# Usage:
#   sudo ./x99a-layout.sh > /root/x99a-layout-$(date +%F).txt
#   SNAPRAID_DIFF=1 sudo ./x99a-layout.sh > ...   # adds the (slow) snapraid diff
#
# Every command here only reads. It never runs a SMART self-test, a
# snapraid sync/scrub/fix, an incus start/stop/delete/copy, apt/pacman, a
# mount/umount, or an lvm operation that activates or changes anything. It
# writes nothing except to stdout, so redirect it and keep umask 077.
#
# Root is needed for smartctl, pvs/vgs/lvs, sgdisk -p, exportfs -v and the
# incus socket; without root the script still runs and marks what it skipped.
#
# Sections follow the shape of docs/machines.md, docs/services.md and
# docs/architecture.md so the output can be pasted into them nearly as is.
set -u
umask 077
export LC_ALL=C
export SYSTEMD_COLORS=0
export SYSTEMD_PAGER=cat

T="${T:-25}"                    # per-command timeout, seconds
HOST="$(hostname -s 2>/dev/null || hostname)"

sec()  { printf '\n========== %s ==========\n' "$*"; }
sub()  { printf '\n----- %s -----\n' "$*"; }
have() { command -v "$1" >/dev/null 2>&1; }
skip() { printf '<skipped: %s>\n' "$*"; }

# run <argv...>: print the command, then its output, tolerant of failure.
run() {
    printf '$ %s\n' "$*"
    timeout "$T" "$@" 2>&1 || printf '<exit %s or timeout>\n' "$?"
}
# runs "<shell string>": same, for pipelines.
runs() {
    printf '$ %s\n' "$1"
    timeout "$T" bash -c "$1" 2>&1 || printf '<exit %s or timeout>\n' "$?"
}
redact() {
    sed -E -e 's#(https?://[^:/[:space:]]+:)[^@[:space:]]+@#\1<redacted>@#g' \
           -e 's/((PASSWORD|PASSWD|TOKEN|SECRET|API[_-]?KEY|PRIVATE[_-]?KEY|CREDENTIAL|AUTH)[A-Za-z0-9_]*[[:space:]]*[=:][[:space:]]*)[^[:space:]"]+/\1<redacted>/Ig'
}

printf 'X99A layout capture\n'
printf 'host:      %s\n' "$HOST"
printf 'collected: %s\n' "$(date -Is)"
printf 'script:    %s\n' "$(basename "$0")"
printf 'uid:       %s (%s)\n' "$(id -u)" "$( [ "$(id -u)" -eq 0 ] && echo root || echo 'NOT root - expect gaps' )"

sec identity
run uname -a
if [ -r /etc/os-release ]; then . /etc/os-release; printf 'os: %s\n' "${PRETTY_NAME:-unknown}"; fi
run uptime
run hostnamectl status

sec cpu-and-memory
run nproc
run lscpu
run free -h
run swapon --show

sec block-devices
run lsblk -o NAME,SIZE,TYPE,FSTYPE,FSVER,LABEL,UUID,MOUNTPOINTS,MODEL,SERIAL,ROTA,TRAN,STATE
sub lsblk-filesystems
run lsblk -f
sub blkid
runs 'blkid -o full 2>/dev/null | sort'
sub partitioned-disk-tables
for d in /dev/sd? /dev/nvme?n?; do
    [ -b "$d" ] || continue
    printf '\n# %s\n' "$d"
    if have sgdisk; then runs "sgdisk -p $d 2>/dev/null"
    elif have parted; then runs "parted -s $d print 2>/dev/null"
    else skip "no sgdisk or parted for $d"; fi
done
sub di<redacted-key>
for d in /dev/sd?; do
    [ -b "$d" ] || continue
    printf '\n# %s\n' "$d"
    runs "udevadm info --query=property --name=$d 2>/dev/null | grep -E '^(ID_MODEL|ID_SERIAL|ID_WWN|ID_ROTA)' "
done

if have lvm; then
    sec lvm
    run pvs
    run vgs
    run lvs -a -o lv_name,vg_name,lv_size,lv_attr,data_percent,metadata_percent,devices
fi

if have btrfs; then
    sec btrfs
    sub btrfs-usage-per-mount
    for m in $(findmnt -l -t btrfs -n -o TARGET 2>/dev/null); do
        printf '\n# %s\n' "$m"
        timeout "$T" btrfs filesystem usage -T "$m" 2>&1 | head -12
    done
    sub btrfs-subvolumes-incus-pool
    runs 'btrfs subvolume list /var/lib/incus/storage-pools/incus-x99a 2>/dev/null | head -20'
fi

sec mounts
runs 'findmnt -R -n -o TARGET,SOURCE,FSTYPE,OPTIONS | grep -vE "^(/proc|/sys|/dev|/run)" '
sub df-local-only
runs 'df -hT -l 2>/dev/null'

sec mergerfs
if have mergerfs; then runs 'mergerfs --version | head -3'; else skip 'mergerfs not in PATH'; fi
sub mergerfs-process
runs 'ps -eo args | grep -m3 "[m]ergerfs" '
sub mergerfs-mount-options
runs 'findmnt -t fuse.mergerfs -n -o TARGET,SOURCE,OPTIONS'
sub mergerfs-fstab-branches
runs 'grep -E "mergerfs|fuse.mergerfs" /etc/fstab'

sec snapraid
if have snapraid; then
    run snapraid --version
else
    skip 'snapraid not in PATH'
fi
sub snapraid.conf
if [ -r /etc/snapraid.conf ]; then redact < /etc/snapraid.conf; else skip '/etc/snapraid.conf unreadable'; fi
sub snapraid-status
if have snapraid; then runs 'snapraid status 2>&1'; else skip 'snapraid not installed'; fi
sub snapraid-smart
if have snapraid; then runs 'snapraid smart 2>&1'; else skip 'snapraid not installed'; fi
if [ "${SNAPRAID_DIFF:-0}" = 1 ] && have snapraid; then
    sub snapraid-diff
    runs 'snapraid diff 2>&1'
fi
sub snapraid-aio-script
runs 'systemctl cat snapraid-aio.service snapraid-aio.timer 2>/dev/null'
runs 'sed -n "1,80p" /opt/snapraid-aio-script/script-config.conf 2>/dev/null'

sec incus
if have incus; then
    run incus version
    sub incus-list
    run incus list -c ns4tm
    sub incus-storage-pools
    run incus storage list
    for p in $(incus storage list -c n --format csv 2>/dev/null | tr -d '"'); do
        sub "incus storage info $p"
        runs "incus storage info $p 2>&1 | head -40"
        sub "incus storage volumes $p"
        runs "incus storage volume list $p 2>&1 | head -40"
    done
    sub incus-profiles
    run incus profile list
    run incus profile show default
    sub incus-instance-configs
    for i in $(incus list -c n --format csv 2>/dev/null | tr -d '"'); do
        printf '\n# instance %s\n' "$i"
        timeout "$T" incus config show "$i" --expanded 2>&1 | redact || printf '<failed: incus config show %s>\n' "$i"
    done
    sub incus-networks
    run incus network list
    sub incus-info-resources
    runs 'incus info --resources 2>&1 | sed -n "1,40p"'
else
    skip 'incus not in PATH'
fi

sec services
sub unit-states
for u in incus.service snapraid-aio.timer snapraid-aio.service docker.service docker.socket \
         syncthing@operator.service nfs-server.service smartd.service sshd.service lvm2-lvmpolld.socket; do
    printf '%-32s %s\n' "$u" "$(systemctl is-active "$u" 2>/dev/null)/$(systemctl is-enabled "$u" 2>/dev/null)"
done
sub timers
run systemctl list-timers --all --no-pager
sub failed-units
runs 'systemctl --failed --no-pager'
sub custom-unit-files
runs 'find /etc/systemd/system /usr/local/lib/systemd/system -maxdepth 1 -type f \( -name "*.service" -o -name "*.timer" \) -printf "%p\n" 2>/dev/null | sort | head -40'

sec nfs
if have exportfs; then run exportfs -v; else skip 'exportfs not in PATH'; fi
sub etc-exports
runs 'grep -vE "^\s*(#|$)" /etc/exports 2>/dev/null'

sec docker
if have docker; then
    run docker ps -a
    run docker images --digests
    run docker volume ls
    run docker network ls
    sub docker-compose-files
    runs 'find /mnt /opt /srv -maxdepth 6 -name docker-compose.y*ml -printf "%p\n" 2>/dev/null | head -20'
else
    skip 'docker not in PATH'
fi

sec network
run ip -br address
runs 'ip -4 route show table all'
sub listening-sockets
runs 'ss -tulpnH 2>/dev/null | sort -k5 | head -60'
if have nft; then
    sub firewall-ruleset
    runs 'nft -s list ruleset 2>/dev/null | head -120'
fi

sec configs
sub etc-fstab
redact < /etc/fstab 2>/dev/null || skip '/etc/fstab unreadable'
sub lvm-conf
runs 'grep -nE "^\s*(issue_discards|umask|devices)" /etc/lvm/lvm.conf 2>/dev/null'
sub fstab-uuid-vs-blkid
runs 'for u in $(grep -oE "UUID=[0-9A-Za-z:-]+" /etc/fstab | cut -d= -f2 | sort -u); do if dev=$(blkid -U "$u" 2>/dev/null); then printf "ok      %s -> %s\n" "$u" "$dev"; else printf "MISSING %s (fstab references a filesystem that does not exist)\n" "$u"; fi; done'
sub smartd-conf
runs 'grep -vE "^\s*(#|$)" /etc/smartd.conf 2>/dev/null | head -20'

sec usr-local-bin
sub inventory
runs 'find /usr/local/bin /usr/local/sbin -maxdepth 1 -type f -printf "%m %10s %p\n" 2>/dev/null | sort -k3'
sub file-types
for f in $(find /usr/local/bin /usr/local/sbin -maxdepth 1 -type f 2>/dev/null | sort); do
    printf '%-44s %s\n' "$f" "$(file -b "$f" 2>/dev/null | cut -c1-60)"
done
sub contents
for f in $(find /usr/local/bin /usr/local/sbin -maxdepth 1 -type f 2>/dev/null | sort); do
    printf '\n----- %s -----\n' "$f"
    size=$(wc -c <"$f" 2>/dev/null || echo 0)
    if [ "${size:-0}" -gt 65536 ]; then
        printf '<skipped: %s bytes>\n' "$size"
        continue
    fi
    if grep -qaE 'BEGIN (RSA |EC |OPENSSH |DSA )?PRIVATE KEY' "$f" 2>/dev/null; then
        printf '<skipped: private key material>\n'
        continue
    fi
    redact <"$f" 2>/dev/null || printf '<unreadable>\n'
done

sec health-summary
sub smart-health-per-disk
for d in /dev/sd? /dev/nvme?n?; do
    [ -b "$d" ] || continue
    if have smartctl && [ "$(id -u)" -eq 0 ]; then
        printf '%-14s %s\n' "$d" "$(smartctl -H "$d" 2>/dev/null | grep -Ei 'result|passed|failed' | head -1)"
    else
        printf '%-14s %s\n' "$d" '<skipped: needs root+smartctl>'
    fi
done
sub free-space-per-branch
runs 'df -h -l 2>/dev/null | grep -E "mnt/(parity|d1|d2|pbs|static|scratch)( |$)" '

printf '\n========== END OF CAPTURE ==========\n'
