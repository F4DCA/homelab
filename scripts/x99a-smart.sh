#!/usr/bin/env bash
# Read-only SMART capture for the X99A host, for refreshing the infra docs.
#
#   sudo bash x99a-smart.sh
#
# The log is written next to this script, so it lands in the sftpgo share when
# the script is run from there, and is teed to the terminal while it runs.
# Override the path:
#   OUT=/root/x99a-smart.txt sudo -E bash x99a-smart.sh
#
# Every command here only reads: no self-test is started, no attribute is
# written, no snapraid sync/scrub/fix, no mount or LVM change. Root is needed
# for the device nodes; without it the script still runs and marks what it
# skipped.
#
# `smartctl -x` is a superset of `-a`: identity, health, all attributes, the
# extended error log and the self-test log. `-l scterc` is read separately so
# the error-recovery setting is easy to grep; SCT ERC is what stops a consumer
# drive stalling a sync for minutes on one marginal sector.
set -u
umask 077
export LC_ALL=C
export SYSTEMD_COLORS=0

T="${T:-60}"                    # per-command timeout, seconds

sec()  { printf '\n========== %s ==========\n' "$*"; }
sub()  { printf '\n----- %s -----\n' "$*"; }
run()  {
    printf '$ %s\n' "$*"
    timeout "$T" "$@" 2>&1 || printf '<exit %s or timeout>\n' "$?"
}

# Log destination: beside this script by default, /root if that is not writable
# (an sshfs share mounted with default_permissions can refuse root).
selfdir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" 2>/dev/null && pwd)" || selfdir=/root
OUT="${OUT:-$selfdir/x99a-smart-$(date +%F).txt}"
if ! : 2>/dev/null >"$OUT"; then
    OUT="/root/x99a-smart-$(date +%F).txt"
    printf 'NOTE: %s is not writable, falling back to %s\n' "$selfdir" "$OUT"
fi

{
printf 'X99A SMART capture\n'
printf 'host:      %s\n' "$(hostname -s 2>/dev/null || hostname)"
printf 'collected: %s\n' "$(date -Is)"
printf 'kernel:    %s\n' "$(uname -r)"
printf 'uid:       %s (%s)\n' "$(id -u)" \
    "$( [ "$(id -u)" -eq 0 ] && echo root || echo 'NOT root - expect gaps' )"
printf 'log:       %s\n' "$OUT"
command -v smartctl >/dev/null 2>&1 || printf 'WARNING: smartctl not in PATH\n'

sec mapping
run lsblk -o NAME,SIZE,TYPE,FSTYPE,LABEL,MOUNTPOINTS,MODEL,SERIAL,TRAN,ROTA

sec smart-per-disk
for d in /dev/sd? /dev/nvme?n?; do
    [ -b "$d" ] || continue
    printf '\n===== %s (%s) =====\n' "$d" "$(lsblk -dno MODEL "$d" 2>/dev/null)"
    case "$d" in
        /dev/nvme*) dt=(-d nvme) ;;
        *)          dt=() ;;
    esac
    # A USB-bridged disk answers only with -d sat. Probe with -i first so a
    # bridge does not silently produce an empty dump.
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
# smartd -A appends date;attr;normalized;raw per observation. The last line is
# current and the sequence is the trend, which a snapshot cannot show.
sub attrlog-files
run sh -c 'ls -la /var/lib/smartmontools/ 2>/dev/null | head -40'
sub attrlog-latest
run sh -c '
for f in /var/lib/smartmontools/attrlog.*.ata.csv; do
    [ -r "$f" ] || continue
    printf "%-46s %8s h  realloc=%-4s pending=%-4s lines=%s\n" \
        "$(basename "$f" .ata.csv)" \
        "$(awk -F";" "\$2==9{print \$4}" "$f" | tail -1)" \
        "$(awk -F";" "\$2==5{print \$4}" "$f" | tail -1)" \
        "$(awk -F";" "\$2==197{print \$4}" "$f" | tail -1)" \
        "$(wc -l < "$f")"
done'

sec snapraid-smart
if command -v snapraid >/dev/null 2>&1; then
    sub table
    run snapraid smart
    sub verbose
    run snapraid smart -v
else
    printf '<skipped: snapraid not in PATH>\n'
fi

sec health-summary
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
