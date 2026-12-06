#!/usr/bin/env bash
# Read-only storage capture for the X99A host: block layout, filesystems,
# mergerfs branches, SnapRAID state and full SMART, in one file.
#
#   sudo bash x99a-storage.sh
#   SLOW=1 sudo bash x99a-storage.sh    # adds a du of each branch (minutes)
#
# The log is written next to this script, so it lands in the sftpgo share when
# run from there, and is teed to the terminal. Override:
#   OUT=/root/storage.txt sudo -E bash x99a-storage.sh
#
# Read-only throughout: no mkfs, no wipefs, no mount/umount, no LVM change, no
# snapraid sync/scrub/fix, no self-test started. Safe to run while a sync is in
# progress; `snapraid status` then shows the progress instead of a summary.
set -u
umask 077
export LC_ALL=C
export SYSTEMD_COLORS=0
export SYSTEMD_PAGER=cat

T="${T:-60}"                    # per-command timeout, seconds
SLOW="${SLOW:-0}"

sec()  { printf '\n========== %s ==========\n' "$*"; }
sub()  { printf '\n----- %s -----\n' "$*"; }
run()  {
    printf '$ %s\n' "$*"
    timeout "$T" "$@" 2>&1 || printf '<exit %s or timeout>\n' "$?"
}
runs() {
    printf '$ %s\n' "$1"
    timeout "$T" bash -c "$1" 2>&1 || printf '<exit %s or timeout>\n' "$?"
}

selfdir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" 2>/dev/null && pwd)" || selfdir=/root
OUT="${OUT:-$selfdir/x99a-storage-$(date +%F).txt}"
if ! : 2>/dev/null >"$OUT"; then
    OUT="/root/x99a-storage-$(date +%F).txt"
    printf 'NOTE: %s is not writable, falling back to %s\n' "$selfdir" "$OUT"
fi

{
printf 'X99A storage capture\n'
printf 'host:      %s\n' "$(hostname -s 2>/dev/null || hostname)"
printf 'collected: %s\n' "$(date -Is)"
printf 'kernel:    %s\n' "$(uname -r)"
printf 'uid:       %s (%s)\n' "$(id -u)" \
    "$( [ "$(id -u)" -eq 0 ] && echo root || echo 'NOT root - expect gaps' )"
printf 'log:       %s\n' "$OUT"

sec block-devices
sub lsblk
run lsblk -o NAME,SIZE,TYPE,FSTYPE,FSVER,LABEL,UUID,MOUNTPOINTS,MODEL,SERIAL,TRAN,ROTA,WWN
sub lsblk-filesystems
run lsblk -f
sub blkid
runs 'blkid -o full 2>/dev/null | sort'
sub partition-tables
for d in /dev/sd? /dev/nvme?n?; do
    [ -b "$d" ] || continue
    printf '\n# %s\n' "$d"
    if command -v sgdisk >/dev/null 2>&1; then runs "sgdisk -p $d 2>/dev/null"
    elif command -v parted >/dev/null 2>&1; then runs "parted -s $d print 2>/dev/null"
    else printf '<skipped: no sgdisk or parted>\n'; fi
done
sub mdstat
run sh -c 'cat /proc/mdstat 2>/dev/null || true'

if command -v lvm >/dev/null 2>&1; then
    sec lvm
    run pvs
    run vgs
    runs 'lvs -a -o lv_name,vg_name,lv_size,lv_attr,data_percent,metadata_percent,devices 2>/dev/null'
fi

sec filesystems-and-mounts
sub findmnt
runs 'findmnt -R -n -o TARGET,SOURCE,FSTYPE,OPTIONS | grep -vE "^(/proc|/sys|/dev|/run)"'
sub df
run df -hT -l
sub space-per-branch
runs 'df -h -l 2>/dev/null | grep -E "mnt/(d1|d2|d3|d4|parity|shared|pool|pbs)"'
if [ "$SLOW" = 1 ]; then
    sub du-per-branch
    for m in /mnt/d1 /mnt/d2 /mnt/d3 /mnt/d4 /mnt/parity; do
        [ -d "$m" ] || continue
        printf '\n# %s\n' "$m"
        timeout 1800 du -shx --max-depth=1 "$m" 2>/dev/null | sort -h | tail -15
    done
fi

sec mergerfs
if command -v mergerfs >/dev/null 2>&1; then runs 'mergerfs --version | head -3'; else printf '<mergerfs not in PATH>\n'; fi
sub process
runs 'ps -eo args | grep -m3 "[m]ergerfs"'
sub mount-options
runs 'findmnt -t fuse.mergerfs -n -o TARGET,SOURCE,OPTIONS'
sub fstab-branches
runs 'grep -E "mergerfs|fuse.mergerfs" /etc/fstab'
sub pool-top-level
runs 'ls -la /mnt/pool 2>/dev/null | head -30'

sec snapraid
if command -v snapraid >/dev/null 2>&1; then run snapraid --version; else printf '<snapraid not in PATH>\n'; fi
sub conf
if [ -r /etc/snapraid.conf ]; then run cat /etc/snapraid.conf; else printf '<unreadable>\n'; fi
sub devices
runs 'snapraid devices 2>&1'
sub status
runs 'snapraid status 2>&1'
sub diff
runs 'snapraid diff 2>&1 | tail -30'
sub smart
runs 'snapraid smart 2>&1'
sub smart-verbose
runs 'snapraid smart -v 2>&1'
sub aio-timer
run systemctl is-active snapraid-aio.timer
run systemctl is-enabled snapraid-aio.timer

sec smart-per-disk
for d in /dev/sd? /dev/nvme?n?; do
    [ -b "$d" ] || continue
    printf '\n===== %s (%s) =====\n' "$d" "$(lsblk -dno MODEL "$d" 2>/dev/null)"
    case "$d" in
        /dev/nvme*) dt=(-d nvme) ;;
        *)          dt=() ;;
    esac
    if ! timeout "$T" smartctl "${dt[@]}" -i "$d" >/dev/null 2>&1; then
        printf '<probe without -d failed; retrying as -d sat>\n'
        dt=(-d sat)
    fi
    printf '$ smartctl %s -x %s\n' "${dt[*]:-}" "$d"
    timeout "$T" smartctl "${dt[@]}" -x "$d" 2>&1 || printf '<exit %s or timeout>\n' "$?"
    printf '$ smartctl %s -l scterc %s\n' "${dt[*]:-}" "$d"
    timeout "$T" smartctl "${dt[@]}" -l scterc "$d" 2>&1 || printf '<exit %s or timeout>\n' "$?"
done

sec smartd-attribute-history
sub attrlog-files
runs 'ls -la /var/lib/smartmontools/ 2>/dev/null | head -40'
sub attrlog-latest
runs '
for f in /var/lib/smartmontools/attrlog.*.ata.csv; do
    [ -r "$f" ] || continue
    printf "%-46s %8s h  realloc=%-4s pending=%-4s lines=%s\n" \
        "$(basename "$f" .ata.csv)" \
        "$(awk -F";" "\$2==9{print \$4}" "$f" | tail -1)" \
        "$(awk -F";" "\$2==5{print \$4}" "$f" | tail -1)" \
        "$(awk -F";" "\$2==197{print \$4}" "$f" | tail -1)" \
        "$(wc -l < "$f")"
done'

if command -v incus >/dev/null 2>&1; then
    sec incus-storage
    run incus storage list
    runs 'incus storage info ssd 2>&1 | head -30'
    runs 'incus list -c ns4tm 2>&1'
fi

sec configs
sub etc-fstab
if [ -r /etc/fstab ]; then run cat /etc/fstab; else printf '<unreadable>\n'; fi
sub smartd-conf
runs 'grep -vE "^\s*(#|$)" /etc/smartd.conf 2>/dev/null'
sub exports
runs 'grep -vE "^\s*(#|$)" /etc/exports 2>/dev/null'

sec health-summary
sub smart-health-per-disk
for d in /dev/sd? /dev/nvme?n?; do
    [ -b "$d" ] || continue
    printf '%-14s %-24s %s\n' "$d" \
        "$(lsblk -dno MODEL "$d" 2>/dev/null | cut -c1-24)" \
        "$(timeout "$T" smartctl -H "$d" 2>/dev/null | grep -Ei 'result|passed|failed' | head -1)"
done

printf '\n========== END OF CAPTURE ==========\n'
} 2>&1 | tee "$OUT"

chmod 0644 "$OUT" 2>/dev/null || true
printf '\nwrote: %s (%s bytes)\n' "$OUT" "$(wc -c <"$OUT" 2>/dev/null || echo '?')"
