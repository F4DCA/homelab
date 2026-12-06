#!/usr/bin/env bash
# Generate the mermaid topology from the addressing table in docs/machines.md.
#
#   scripts/gen-topology.sh --src docs/machines.md --print
#   scripts/gen-topology.sh --src docs/machines.md --out README.md
#
# One diagram per subnet. Nodes, addresses and grouping come from the
# `## Addressing` table; what a table cannot carry lives in a fenced ```topology
# block in the same file, as data rather than mermaid:
#
#   id | subnet or - | label          a node the table does not list
#   parent HOST: CHILD CHILD          draw those guests inside their host's box
#   A -->|"label"| B                  an edge
#
# Why one diagram per subnet: dagre ranks a cluster after anything it points at,
# so an arrow between two host boxes stacks them instead of placing them side by
# side. Edges that would cross a diagram are emitted as mermaid comments, so the
# source still records them.
#
# In the output file the whole set is replaced between
#   <!-- topology:start -->  ...  <!-- topology:end -->
# and everything outside those markers is left alone. The fences are emitted by
# this script, so the markers sit outside them.
set -u
export LC_ALL=C

src=""; out=""; print_only=0
while [ $# -gt 0 ]; do
    case "$1" in
        --src) src="${2:-}"; shift 2 ;;
        --out) out="${2:-}"; shift 2 ;;
        --print) print_only=1; shift ;;
        -h|--help) sed -n '2,23p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) printf 'unknown argument: %s\n' "$1" >&2; exit 2 ;;
    esac
done
[ -n "$src" ] && [ -r "$src" ] || { printf 'need --src pointing at a readable file\n' >&2; exit 2; }
[ "$print_only" = 1 ] || [ -n "$out" ] || { printf 'need --out or --print\n' >&2; exit 2; }

ip_of() { printf '%s' "$1" | grep -oE '[0-9]{1,3}(\.[0-9]{1,3}){3}' | head -1; }
# display name: the first backticked token if there is one, else up to "("
disp_of() {
    local n="$1" s
    if printf '%s' "$n" | grep -q '`'; then
        s="$(printf '%s' "$n" | sed -E 's/^[^`]*`([^`]*)`.*$/\1/')"
    else
        s="$(printf '%s' "$n" | sed -E 's/\(.*//')"
    fi
    s="$(printf '%s' "$s" | sed -E 's/^ +//; s/ +$//')"
    printf '%s' "${s#F4DCA-}"
}
id_of() { printf '%s' "$1" | tr '[:lower:]' '[:upper:]' | tr -c 'A-Z0-9\n' '_' | sed 's/_*$//'; }

declare -a ids=() disps=() labels=() nets=() meshes=() notes_=()
declare -a xn_id=() xn_grp=() xn_lab=() xedges=()
declare -A parent_of=() label_of=() adv_of=()
in_addr=0 in_topo=0

while IFS= read -r line; do
    case "$line" in
        '## Addressing'*) in_addr=1; continue ;;
        '## '*) in_addr=0 ;;
    esac
    if [ "$in_addr" = 1 ]; then
        case "$line" in
            '| Machine'*|'| ---'*) continue ;;
            '|'*)
                IFS='|' read -r _ name lan mesh notes _ <<<"$line"
                disp="$(disp_of "$name")"; id="$(id_of "$disp")"
                [ -n "$id" ] || continue
                lip="$(ip_of "$lan")"; mip="$(ip_of "$mesh")"
                net="-"
                [ -n "$lip" ] && net="$(printf '%s' "$lip" | sed -E 's/\.[0-9]+$/.0\/24/')"
                ids+=("$id"); disps+=("$disp"); labels+=("$lip"); nets+=("$net")
                meshes+=("${mip:--}"); notes_+=("$notes")
                continue ;;
        esac
    fi
    case "$line" in
        '```topology'*) in_topo=1; continue ;;
        '```'*) if [ "$in_topo" = 1 ]; then in_topo=0; continue; fi ;;
    esac
    if [ "$in_topo" = 1 ]; then
        case "$line" in ''|\#*) continue ;; esac
        case "$line" in
            'advertise '*)
                spec="${line#advertise }"
                adv_of["$(printf '%s' "${spec%%:*}" | tr -d ' ')"]="$(
                    printf '%s' "${spec#*:}" | sed 's/^ *//; s/ *$//')"
                continue ;;
            'label '*)
                spec="${line#label }"
                label_of["$(printf '%s' "${spec%%|*}" | tr -d ' ')"]="$(
                    printf '%s' "${spec#*|}" | sed 's/^ *//; s/ *$//')"
                continue ;;
            'parent '*)
                spec="${line#parent }"
                phost="$(printf '%s' "${spec%%:*}" | tr -d ' ')"
                for c in ${spec#*:}; do parent_of["$c"]="$phost"; done
                continue ;;
        esac
        if printf '%s' "$line" | grep -qE -- '->|~~~|---'; then
            xedges+=("$line")
        else
            IFS='|' read -r xid xgrp xlab <<<"$line"
            xid="$(printf '%s' "${xid:-}" | tr -d ' ')"
            [ -n "$xid" ] || continue
            xn_id+=("$xid"); xn_grp+=("$(printf '%s' "${xgrp:--}" | tr -d ' ')")
            xn_lab+=("$(printf '%s' "${xlab:-}" | sed 's/^ *//; s/ *$//')")
        fi
    fi
done <"$src"

[ "${#ids[@]}" -gt 0 ] || { printf 'no addressing rows found in %s\n' "$src" >&2; exit 2; }

# node_line KIND INDEX — the kind has to be explicit: a bare index would let a
# position in the extras array index into the table arrays and draw a stranger.
node_line() {
    case "${1:-}" in
        ids)
            if [ -n "${label_of[${ids[$2]}]:-}" ]; then
                printf '%s["%s"]' "${ids[$2]}" "${label_of[${ids[$2]}]}"
            else
                printf '%s["%s<br/>%s"]' "${ids[$2]}" "${disps[$2]}" "${labels[$2]}"
            fi ;;
        xn)  printf '%s["%s"]' "${xn_id[$2]}" "${xn_lab[$2]}" ;;
    esac
}
has_children() {
    local h="$1" c
    for c in "${!parent_of[@]}"; do [ "${parent_of[$c]}" = "$h" ] && return 0; done
    return 1
}
children_of() {
    local h="$1" i j
    local -a kid=() line=()
    for i in "${!ids[@]}"; do
        [ "${parent_of[${ids[$i]}]:-}" = "$h" ] || continue
        kid+=("${ids[$i]}"); line+=("$(node_line ids "$i")")
    done
    for i in "${!xn_id[@]}"; do
        [ "${parent_of[${xn_id[$i]}]:-}" = "$h" ] || continue
        kid+=("${xn_id[$i]}"); line+=("$(node_line xn "$i")")
    done
    for j in "${!kid[@]}"; do printf '            %s\n' "${line[$j]}"; done
    # Siblings with no edge between them share a rank and lay out side by side.
    # Invisible links give each its own rank, so a host's guests stack down the
    # page instead of marching across it.
    for ((j = 0; j < ${#kid[@]} - 1; j++)); do
        printf '            %s ~~~ %s\n' "${kid[$j]}" "${kid[$((j + 1))]}"
    done
}
# which subnet an id belongs to; a node the table did not place takes the subnet
# of whatever it is linked to, two hops at most
netof() {
    local k="$1" d="${2:-0}" i e l r
    for i in "${!ids[@]}"; do [ "${ids[$i]}" = "$k" ] && { printf '%s' "${nets[$i]}"; return; }; done
    for i in "${!xn_id[@]}"; do [ "${xn_id[$i]}" = "$k" ] && { printf '%s' "${xn_grp[$i]}"; return; }; done
    if [ "$d" -lt 2 ]; then
        for e in "${xedges[@]}"; do
            l="${e%% *}"; r="${e##* }"
            [ "$l" = "$k" ] && { netof "$r" "$((d + 1))"; return; }
            [ "$r" = "$k" ] && { netof "$l" "$((d + 1))"; return; }
        done
    fi
    printf '%s' "-"
}

emit_net() {
    local n="$1" gid adv i j e l r ln rn
    gid="NET_$(printf '%s' "$n" | tr -c 'A-Za-z0-9\n' '_')"
    adv="${adv_of[$n]:-}"
    printf '```mermaid\n'
    printf '%s\n' '%%{init: {"flowchart": {"curve": "linear"}}}%%'
    printf 'flowchart TB\n'
    printf '    subgraph %s["%s"]\n        direction TB\n' "$gid" "$n${adv:+ (advertised by $adv)}"
    for i in "${!ids[@]}"; do
        [ "${nets[$i]}" = "$n" ] || continue
        [ -z "${parent_of[${ids[$i]}]:-}" ] || continue
        if has_children "${ids[$i]}"; then
            if [ -n "${label_of[${ids[$i]}]:-}" ]; then
                printf '        subgraph %s["%s"]\n            direction TB\n' \
                    "${ids[$i]}" "${label_of[${ids[$i]}]}"
            else
                printf '        subgraph %s["%s<br/>%s"]\n            direction TB\n' \
                    "${ids[$i]}" "${disps[$i]}" "${labels[$i]}"
            fi
            children_of "${ids[$i]}"
            printf '        end\n'
        else
            printf '        %s\n' "$(node_line ids "$i")"
        fi
    done
    for i in "${!xn_id[@]}"; do
        [ "$(netof "${xn_id[$i]}")" = "$n" ] || continue
        [ -z "${parent_of[${xn_id[$i]}]:-}" ] || continue
        printf '        %s\n' "$(node_line xn "$i")"
    done
    printf '    end\n'
    printf '    MESH(("NetBird mesh"))\n'
    for i in "${!ids[@]}"; do
        [ "${meshes[$i]}" = "-" ] && continue
        [ "${nets[$i]}" = "$n" ] || continue
        printf '    %s -.->|"%s"| MESH\n' "${ids[$i]}" "${meshes[$i]}"
    done
    for e in "${xedges[@]}"; do
        l="${e%% *}"; r="${e##* }"
        ln="$(netof "$l")"; rn="$(netof "$r")"
        if [ "$ln" = "$n" ] && [ "$rn" = "$n" ]; then
            printf '    %s\n' "$e"
        elif [ "$ln" = "$n" ] || [ "$rn" = "$n" ]; then
            printf '    %%%% not drawn (cross-subnet): %s\n' "$e"
        fi
    done
    printf '```\n'
}

emit() {
    declare -a order=()
    for n in "${nets[@]}"; do
        case "$n" in -) continue ;; esac
        printf '%s\n' "${order[@]:-}" | grep -qxF "$n" || order+=("$n")
    done
    for n in "${order[@]}"; do emit_net "$n"; printf '\n'; done
}

if [ "$print_only" = 1 ]; then emit; exit 0; fi

grep -q 'topology:start' "$out" || { printf '%s has no <!-- topology:start --> marker\n' "$out" >&2; exit 2; }

tmp="$(mktemp)"; trap 'rm -f "$tmp"' EXIT
emit >"$tmp"
awk -v gen="$tmp" '
    /<!-- topology:start -->/ { print; while ((getline l < gen) > 0) print l; skip=1; next }
    /<!-- topology:end -->/   { skip=0 }
    skip != 1                 { print }
' "$out" >"$tmp.out" && mv "$tmp.out" "$out"
printf 'wrote %s diagrams (%s nodes) into %s\n' \
    "$(grep -c '^```mermaid' "$out")" "${#ids[@]}" "$out"
