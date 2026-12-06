# The machines outside F4DCA-PG15

OpenTofu manages one host. Three other machines carry parts of the lab that this repository assumes but does not create: X99A holds the LAN-side PBS and the bulk storage, dv6 holds the offsite copy and the authoring container, and the B860H answers DNS. This document records what they are, how they are addressed, and how to check the links without changing anything. dv6 has its own document in [offsite-dv6.md](offsite-dv6.md); the parts here are the connections.

Everything below was read from `agents-dv6` over the NetBird mesh, or comes from an operator note or host check dated where marked. Items that could not be checked are marked `TODO: operator to confirm`.

## Addressing

| Machine | LAN | NetBird | Notes |
| --- | --- | --- | --- |
| `F4DCA-PG15` | `192.0.2.10` | none on the host | CT 100 `192.0.2.2` is the mesh peer `operator-pg15`, `100.64.0.11`, and a routing peer for `192.0.2.0/24` |
| `F4DCA-X99A` | `192.0.2.20` | `100.64.0.13` | NetBird client active |
| `pbs` (Incus VM, storage `x99a-pbs`) | `192.0.2.21` | none | PBS `:8007`; datastore on a raw disk, name to confirm |
| `compute` (Incus container) | `192.0.2.22` | none | 16 cores, 16 GB, SSH 22, `ssh compute` as root |
| `win10` (Incus VM) | `192.0.2.29` | none | Windows 10 Pro 19045, SSH 22, no RDP |
| `F4DCA-B860H` | `192.0.2.30` | `100.64.0.12` | Pi-hole and unbound; second routing peer for `192.0.2.0/24`, and an exit node |
| `F4DCA-dv6` | `198.51.100.10` | `100.64.1.11` | routing peer for `198.51.100.0/24` (with `agents@dv6`) and an exit node; Pi-hole + unbound resolver for that LAN |
| `agents` (docs call it `agents-dv6`) | `198.51.100.11` | `100.64.1.12` | authoring container, `/mnt/hdd/agents` |
| `routefinder` (Incus guest) | `198.51.100.12` | none | Route search for Jabodetabek public transport, `:8000` |
| `overleaf` (Incus guest) | `198.51.100.13` | none | moved from CT 205, serves Overleaf on `:7777`; public through the Cloudflare tunnel |
| `mcp` (Incus guest) | `198.51.100.14` | none | Firecrawl MCP server on `:3000`, `/mcp` streamable HTTP and `/sse`, no web UI |
| `karakeep` (Incus guest) | `198.51.100.15` | none | bookmark manager on `:3000`, also published as `karakeep.example.net` through CT 101 |

`192.0.2.0/24` is advertised by two NetBird routing peers, `F4DCA-PG15` (CT 100) and `F4DCA-B860H`; `198.51.100.0/24` by two as well, `F4DCA-dv6` and `agents@dv6`. An address in either range therefore works from any peer that accepts the route, without a static route to the lab gateway. `routefinder` (`.26`) is inbound-only; `overleaf` (`.27`) is public through the Cloudflare tunnel.

```topology
# Nodes the addressing table cannot carry: `id | subnet or - | label`.
# Addresses written here are redacted on export like every other address.
CF      | -               | Cloudflare DNS<br/>example.net<br/>public internet
CT100   | 192.0.2.0/24 | CT 100 netbird<br/>100.64.0.11<br/>mesh peer for the LAN
CT101   | 192.0.2.0/24 | CT 101 nginxproxymanager<br/>192.0.2.23<br/>TLS
CT102   | 192.0.2.0/24 | CT 102 cloudflared
GUESTS  | 192.0.2.0/24 | PG15 guests<br/>CT 103-106, 200-203, 205-210
IMMICH  | 192.0.2.0/24 | CT 204 immich
LLM     | 192.0.2.0/24 | LLM endpoint<br/>100.64.0.13:8080

# Guests drawn inside their host's box rather than beside it.
parent PG15: CT100 CT101 CT102 GUESTS IMMICH
parent X99A: PBS COMPUTE WIN10 LLM
parent DV6: AGENTS ROUTEFINDER OVERLEAF MCP KARAKEEP

# Who the subnet is routed by. The LAN's router is CT 100 inside PG15, so it
# cannot be derived from a row; the offsite LAN is dv6 itself.
advertise 192.0.2.0/24: PG15 and B860H
advertise 198.51.100.0/24: dv6 and agents@dv6

# Role lines for the boxes: `label ID | text`. Both resolver/router hosts run
# the same Pi-hole + unbound pair for their own subnet.
label DV6   | dv6<br/>198.51.100.10<br/>DNS + subnet router<br/>Pi-hole + unbound
label B860H | B860H<br/>192.0.2.30<br/>DNS for the LAN<br/>Pi-hole + unbound

# Edges, mermaid syntax, emitted after the generated ones. Everything to the
# left must be an id from this block or from the addressing table.
CT100 -->|"LAN"| CT101
CT101 -->|"LAN proxy"| GUESTS
PG15 -.->|"via CT 100, 100.64.0.11"| MESH
CT101 --- CT102
# PG15 -. "PBS + restic" .-> X99A
PG15 -. "PBS backup" .-> DV6
OVERLEAF -. "public" .-> CT102
KARAKEEP -. "published name" .-> CT101
CT102 -. "tunnel" .-> CF
```

## X99A

Arch Linux (kernel `7.3.6-3-cachyos`) on an Intel Xeon E5-2696v4, 22 cores / 44 threads, with 64 GB RAM, on an INTEL X99-XD3 board (BIOS 5.11, 2025-05-06). It runs Incus 7.7, and its guests sit on the same LAN as PG15 with their own addresses. The Incus API stays on the host's local socket, so nothing in this repository can list or change those guests remotely. The machine dual-boots Windows 11 (`nvme0n1p3`, 160.1 GB, label `Windows 11`).

Networking: bridge `br0` holds `192.0.2.20/24` and is the uplink for every guest (`nictype: bridged`, `parent: br0`); `enp12s0` is the bridge port and carries no address of its own, `wlp11s0` is down, and `wt0` is the NetBird tunnel at `100.64.0.13`. The Incus-managed bridge `incusbr0` (`10.42.0.1/24`) exists but is down and unused. The firewall is UFW with `INPUT policy drop` and `wt0` accepted, plus Docker's chains on the forward path.

### Disks

Read from `lsblk`, `blkid`, `smartctl -x` and `snapraid devices` on 2026-12-05, after the December rework that retired the 2009 Seagate and gave the array a whole 1 TB parity disk. All eight devices report SMART PASSED. Letters move between boots and disk swaps, so match on model and serial; the raw captures live in `configs/audits/`.

| Device | Size | Model / serial | Mountpoint / role |
| --- | --- | --- | --- |
| `nvme0n1` | 512G | Samsung `MZVL2512HCJQ-00BL2` / `<serial>` | `p1` 200M EFI, `p2` 16M MSR, `p3` 160.1G NTFS `Windows 11`, `p4` 917M NTFS, `p5` 800M `/efi`, `p6` 314.9G btrfs `root` mounted `/`, `/home`, `/var/log`, `/var/cache`, `/.snapshots` |
| `sda` | 240G | SanDisk `SSD PLUS 240GB` / `<serial>` | LVM PV for VG `ssd`: thin pool `IncusThinPool` 223.35G backing the Incus pool `ssd` |
| `sdb` | 240G | `EYOTA-256GB` / `<serial>` | `sdb1` NTFS label `SATA SSD`, no Linux mountpoint, idle |
| `sdc` | 1TB | Toshiba `DT01ACA100` / `<serial>` | `sdc1` ext4 on `/mnt/d1`, SnapRAID data `d1` |
| `sdd` | 1TB | Seagate `ST1000NM0033-9ZM173` / `<serial>` | `sdd1` ext4 on `/mnt/parity`, the whole-disk SnapRAID parity |
| `sde` | 500G | WDC `WD5000AAKX-221CA1` / `<serial>` | `sde1` ext4 on `/mnt/d2`, SnapRAID data `d2` |
| `sdf` | 500G | WDC `WD5000AZLX-08K2TA0` / `<serial>` | `sdf1` ext4 on `/mnt/d3`, SnapRAID data `d3` |
| `sdg` | 320G | Toshiba `MQ01ABF032` / `<serial>` | USB-attached; `sdg1` ext4 label `pbs`, **not mounted on the host**: passed to the `pbs` VM as its datastore disk |

Mount names are slots rather than identities: `d2` is the 2012 `WD5000AAKX`, `d3` the `WD5000AZLX`, `d1` the 2018 Toshiba. Every mount is UUID-bound in `/etc/fstab`, so the letters can move without a config change. The 2009 Seagate `ST3500418AS` that held `d1` was retired in December 2026 and kept as a cold spare, and the `ST9500325AS` that held `/mnt/scratch1` is long gone; there is no `static`, `scratch1` or `scratch2` mount.

Bulk storage is the mergerfs union `/mnt/d1:/mnt/d2:/mnt/d3` at `/mnt/pool` (`category.create=mfs`, `inodecalc=path-hash`, `cache.files=off`, `dropcacheonclose=true`), with the whole 1 TB `/mnt/parity` disk as SnapRAID parity. Parity is a file sized to the *used* data on the largest member rather than to that member's capacity, so it grows as the array fills; `snapraid.conf` names three data disks and keeps a content copy on `/var/snapraid` plus one on each of them, with `/Games/` excluded from the array.

The old `/mnt/shared` NTFS volume lived on the parity disk, and the December 2026 rework merged it into the pool root: paths that were `/mnt/shared/<x>` are now `/mnt/pool/<x>`, and Windows no longer has that letter. `snapraid smart`'s failure estimate is a Backblaze-correlated reading of the SMART attributes, not an age model, so it moves when an attribute moves rather than because a disk is old; see [limitations.md](limitations.md#the-x99a-array-has-one-parity-disk-and-no-spare).

`category.create=mfs` gives new files to the branch with the most free space, which after the rework is the 1 TB `d1`. That is now the sensible outcome rather than the accident it used to be: the biggest member is also the newest, so the branch that fills fastest is the one with the most headroom. `epmfs` would keep a directory on one branch instead, which only matters for trees made of many small files.

The PG15 restic destination is `/mnt/pool/restic-backups`, so those snapshots sit on this same pool; they are not a second copy, and the repo now keeps 12 monthlies per tag. PG15's `local` and `local-lvm` are protected by PBS guest snapshots, not by a partition-level backup. The bind mounts under `/mnt/hdd` are covered by `pbs-binds` and `restic`. Backups of the pool go to dv6; the pool itself has no fully healthy copy. The SnapRAID timer runs daily at 04:00.

### Guests

- `pbs` (Incus VM, storage ID `x99a-pbs`) at `192.0.2.21`, 4 cores / 4 GB, a 12 GiB root on the `ssd` pool, rebuilt from scratch on 2026-11-28. Its datastore is **`pg15`**, on `sdg1` (320G Toshiba, ext4 label `pbs`, USB-attached), passed as a raw disk device named `pbs`, so that filesystem is outside the SnapRAID array and has no parity; its protection is the dv6 copy plus PBS `verify`. `F4DCA-PG15`'s `x99a-pbs` storage names `192.0.2.21` with a re-pinned certificate fingerprint and backups work as of 2026-11-28.
- `agents` (documented as `compute`) at `192.0.2.22`, recreated from scratch on 2026-11-28: 16 cores, 16 GB RAM, a 16 GB ext4 rootfs on the `ssd` LVM pool, and login as `root` (the old `.152` / user `compute` guest is gone). No `/dev/dri` is exposed, so the earlier RX 6700 XT passthrough did not survive the rebuild, and there is no `~/work/routefinder` checkout on it yet. It also mounts X99A's mergerfs pool at `/mnt/hdd`, which is where builds and package caches belong — the 16 GB rootfs is not. Container root maps to host uid 1000000, so the host-side directory behind that mount had to be `chown`'d to `1000000:1000000`; it was writable from the node after that change on 2026-11-28. Builds, test suites, package installs and other heavy jobs run here through `ssh compute`, a host alias with its own key that resolves from `agents-dv6` as user `pi`.
- `win10` (Incus VM on the `ssd` LVM pool) at `192.0.2.29`: Windows 10 Pro 19045, 8 cores / 8 GB, an 80 GiB root volume, re-imported 2026-11-28 from an export named `win10-clean-2026-11-28.tar.zst` kept on the array (its mountpoint has since changed with the December rework) after a laborious install. Its 522 MiB recovery partition was deleted that day and `C:` extended to 79.9 GiB over the 16 GiB of unallocated tail space; WinRE now lives on `C:` at `\Recovery\WindowsRE`. RDP is off (`fDenyTSConnections=1`) and the only GUI path is `incus console win10`. Keep the export on the array and on dv6, and snapshot before driver or OS changes; host devices are not in the export.

The host also runs these services that the repo does not model:

- **Qwen4 on Strata** (serving since 2026-12-05): `strata.service` answers on `:8080` with model id `qwen4-35b-a3b-ud-q6_k_xl`, `owned_by: strata`, a 262144-token context and text plus image input; the API requires a key. Endpoint and key: `x99a-llm-serving.md` (private). The earlier Unsloth Studio unit (`unsloth-qwen4.service`) is the previous path, kept for reference; `Qwen3.6-35B-A3B-UD-Q6_K_XL` and Inkling-2-Mini `UD-Q4_K_XL` are parked in `/mnt/pool/models`. Mainline `llama.cpp` still segfaults on Qwen4.
- `smartd` publishes disk-health alerts to ntfy topic `smartd-x99a`; the SnapRAID AIO script publishes to `snapraid-x99a`. See [services.md](services.md#notifications).
- Docker: no containers running at the 2026-11-28 capture. Images remain (`immich-machine-learning:release-rocm`, `minecraft-server:java17`, `mc-backup:latest`, `playit-agent` `latest` and `0.17`), the volume `portainer_data` exists, and the compose files moved with the pool to `/mnt/pool/docker/compose/` (`immich-machine-learning`, `minecraft-server/beyond-depth`, `playit`).
- Three helper scripts in `/usr/local/bin`, captured verbatim in `configs/verbatim/x99a/usr/local/bin/`: `ha-dispatch` (the forced-command entry point for the `homeassistant` account, accepting `shutdown`, `strata-start`, `strata-stop`, `strata-status`, `lock`, `unlock`, `lock-status`), `ha-unlock` (restarts `sddm` and unlocks the `seat0` session), and `smartd-ntfy.sh` (posts to ntfy topic `smartd-x99a`).
- A restic backup destination at `sftp:restic@192.0.2.20:/mnt/pool/restic-backups`.
- NFS: `/etc/exports` still declares `/mnt/pool/pve-backups` for `192.0.2.10`, but `nfs-server.service` is disabled and inactive since 2026-11-28, so nothing is being served. `TODO: re-enable or delete the export.`

## B860H

A ZTE ZXV10 B860H v2, an Android TV box repurposed as a DNS server. Hardware from the B860H family specification and the operator's count:

| Item | Value |
| --- | --- |
| OS | Armbian |
| SoC | Amlogic S905X, 4× Cortex-A53 up to 1.5 GHz, Mali-450MP GPU |
| RAM | 2 GB |
| Storage | 8 GB eMMC |
| Network | 10/100 Ethernet, MT7668 802.11ac Wi-Fi, Bluetooth 4.1 |
| Video | HDMI 2.0a, 4K at 60 Hz, HDR10 |

The `v2` revision is the same S905X board. The operator confirms 2 GB RAM and 8 GB eMMC in this unit, running Armbian; community images and guides cover the v1 and v2 together.

Services: Pi-hole v6 with unbound on `127.0.0.1:5335`, the same configuration as the pair on dv6 since 2026-10-20. Both resolve `example.net` internally and forward over DoT with `#authname` set, because without it unbound strips answers inside the private domain.

The B860H is a second routing peer for `192.0.2.0/24` (route `61-Subnets`, peer `F4DCA-B860H`, `100.64.0.12`) and is configured as an exit node that nothing selects by default.

## Checks

All of these are read-only.

```bash
# which peer is up, what it advertises, and the latency
netbird status -d

# which interface and source address a lab destination uses
ip route get 192.0.2.21

# mesh addressing inside this container
ip -4 addr show wt0

# endpoints that should answer from agents-dv6
for t in 192.0.2.10:8006 192.0.2.21:8007 192.0.2.30:22 \
         192.0.2.2:22 100.64.1.11:22 100.64.1.11:8007; do
  h=${t%:*}; p=${t#*:}
  timeout 2 bash -c "</dev/tcp/$h/$p" 2>/dev/null && echo "$t open" || echo "$t closed"
done
```

To capture what runs on a host without changing it, copy `scripts/collect-services.sh` there and run it:

```bash
./collect-services.sh services-$(hostname -s).txt
```

It records running and enabled units, timers, listening sockets, unit files under `/etc/systemd/system` and `/usr/local/lib/systemd/system`, containers, and cron entries. Credential-like values in unit files are redacted. Send the resulting text file.

For everything else, run `scripts/audit-lab-host.sh` on the host. It writes a directory plus a `.tar.gz` containing `host.txt` and one file per running guest, covering hardware, disks, SMART (as root), network, firewall, packages, config files and services. It is read-only and never calls `sudo`.

For F4DCA-PG15 and F4DCA-dv6 there is `scripts/host-layout.sh`, which detects a Proxmox VE host or an Incus host and captures the matching sections (storages, guest configs, PBS datastores and jobs, Incus pools, services, containers, DNS, firewall). It is also on the sftpgo share at `homelab/audits/`, and its 2026-11-28 output is committed as `configs/audits/pg15-layout-2026-11-28.txt` and `configs/audits/dv6-layout-2026-11-28.txt`. Read-only, prints to stdout.

For a layout-only pass on X99A there is `scripts/x99a-layout.sh`, committed output at `configs/audits/x99a-layout-2026-11-28.txt` (the 20:29 run). It prints to stdout and never writes: disks and partition tables, LVM, btrfs usage, mounts, mergerfs branches, `/etc/snapraid.conf` plus `state`/`smart`, Incus pools and instance configs, unit states, NFS, Docker, UFW, `/etc/fstab` with every `UUID=` resolved against `blkid` (so a dead entry shows as `MISSING`), and the contents of `/usr/local/bin` with credential-like values redacted. `SNAPRAID_DIFF=1` adds the slow `snapraid diff`.

Those captures are from 2026-11-28 and predate the disk changes of early December: the device letters have moved since (the idle EYOTA SSD and the Toshiba PBS datastore are no longer `sda` and `sdb`), and the 500 GB `WD5000AAKX` is not in them at all. Treat every device letter in the captures as historical.

Observed from `agents-dv6` on 2026-11-09, with the X99A and win10 rows re-tested on 2026-11-28:

| Endpoint | Result |
| --- | --- |
| `192.0.2.10:8006` | open, Proxmox API |
| `192.0.2.10:22` | open |
| `192.0.2.2:22` | open, jump host |
| `192.0.2.21:8007` | PBS `pbs` guest; `pvesm status` on PG15 reports it `active` |
| `192.0.2.30:22` | open, B860H |
| `192.0.2.20:22` | filtered |
| `192.0.2.22:22` | open, compute |
| `198.51.100.11:22` | open, this container |
| `198.51.100.14:3000` | open, Firecrawl MCP server; `/health` returns `ok` |
| `198.51.100.12:22` | open, routefinder |
| `198.51.100.13:7777` | open, Overleaf answers `302` on `/` |
| `198.51.100.13:22`, `:80`, `:443` | nothing answered |
| `100.64.1.11:22`, `:8007` | open, dv6 |
| `198.51.100.10:8007` | open, dv6 PBS |

`ip route get 192.0.2.21` returns `dev wt0 table 7120 src 100.64.1.12`, so the lab LAN is reached over the mesh and not through the local gateway.

## Open items

- [x] X99A SMART: all eight devices report PASSED on 2026-12-05; the raw dumps are `configs/audits/x99a-smart-2026-12-05.txt` and `configs/audits/x99a-storage-2026-12-06.txt`.
- [x] X99A: `x99a-pbs` re-pointed at `192.0.2.21`, fingerprint re-pinned, backups working (operator, 2026-11-28).
- [x] X99A: the 2009 Seagate `ST3500418AS` is retired. Its content moved to the array, `data d1` was dropped through the `sync -E` path, and the disk is kept as a cold spare rather than rebuilt.
- [x] X99A: array reshaped in December 2026 — the 1 TB `ST1000NM0033` gave up its NTFS partition and its 480 GB parity partition to become the whole-disk 1 TB parity, the 1 TB `DT01ACA100` took the `d1` slot, and the two 500 GB disks are `d2` (`WD5000AAKX`) and `d3` (`WD5000AZLX`).
- [x] X99A: the reshaped array has been scrubbed at least once (December 2026). `snapraid status`
  reports a small remainder as unscrubbed, which is the normal steady state for a rolling scrub
  rather than a gap: the point is that every block has been read and checked at least once.
- [ ] X99A: pin SCT ERC on the array members (`-l scterc,70,70` in `/etc/smartd.conf`) if `smartctl -l scterc` shows it unset, so one marginal sector cannot stall a `sync` for minutes.
- [ ] X99A: the 240 GB SanDisk behind the Incus pool carries 26 reallocated blocks with 19% of its spare area consumed (`attr 232` = 81). `pbs`, `compute` and `win10` all live on that pool, so watch the trend in the attrlog rather than the single reading.
- [ ] X99A: the 320 GB PBS disk (`sdg1`, USB-attached) shows 20 UDMA CRC errors. Check cable and port before trusting it with the datastore.
- [ ] X99A: `found.000` at the pool root is an NTFS `chkdsk` recovery folder carried over by the December merge. Confirm it holds nothing wanted, then delete it.
- [x] X99A: `-R 5! -R 187! -R 197! -R 198! -R 199!` is already on the disk lines in `/etc/smartd.conf`, so a raw reallocated count that moves is reported even when the normalized value does not. See [services.md](services.md#notifications).
- [x] `ssh compute` from `agents-dv6`: works for user `pi` since 2026-11-28, reaching `192.0.2.22:22` as `root`.
- [x] Restic destination: `sftp:restic@192.0.2.20:/mnt/pool/restic-backups`, with the password in a redacted credential file on PG15.
- [x] X99A LLM: served by Strata as `qwen4-35b-a3b-ud-q6_k_xl` at 256k context, verified against `/v1/models` on 2026-12-06; both old models are parked in `/mnt/pool/models`. Endpoint and key: `x99a-llm-serving.md` (private).
- [x] What the `homeassistant` account on X99A may run: `/usr/local/bin/ha-dispatch` via forced command, actions `shutdown`, `strata-start`, `strata-stop`, `strata-status`, `lock`, `unlock`, `lock-status`; anything else answers `denied`. `lock`/`unlock` drive `qdbus6 org.kde.Shutdown` and `/usr/local/bin/ha-unlock`.
- [ ] Whether the Pi-hole and unbound configuration on the B860H still matches the dv6 pair.
