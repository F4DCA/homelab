# Machines

Four machines carry this lab. PG15 runs the Proxmox guests, X99A holds bulk storage and the LAN-side backup server, the B860H resolves names for the main LAN, and dv6 holds the offsite copy, its Incus guests and the authoring container. Each section below starts with the hardware, then lists what runs on the machine and how it reaches the others.

OpenTofu records 18 guest definitions on PG15. It has no view of X99A, dv6 or the B860H, so those machines are recorded here and in [offsite-dv6.md](offsite-dv6.md). The inventory was read from `agents-dv6` over the NetBird mesh, with host checks dated where they matter. Claims that could not be checked carry `TODO: operator to confirm`.

## F4DCA-PG15

### Specs

| Item | Value |
| --- | --- |
| Node name | `F4DCA-PG15` |
| Role | Proxmox VE host for 17 LXC containers and one QEMU VM |
| LAN | `192.0.2.10/24` on `vmbr0`, gateway `192.0.2.1` |
| Mesh | No `wt0` on the host. CT 100 at `192.0.2.2` is the peer `operator-pg15`, `100.64.0.11`, and advertises `192.0.2.0/24` |
| OS | Debian 13, `pve-manager/9.2.21`, kernel `7.0.14-24-pve` |
| CPU | Intel Core i5-9300H, 4 cores / 8 threads (`cpus=8`) |
| RAM | 16 GB, 15 GiB reported through the API; 8 GiB swap |
| Storage | 476.9 GB NVMe holding VG `pve` for `local` and `local-lvm`; 931.5 GB HDD for `local-hdd` on `/mnt/hdd` |
| API | `https://192.0.2.10:8006/` |
| Bridge | `vmbr0`, port `nic0`, STP off. `nic1` and `wlo1` exist but are inactive; no SDN zones or vnets |
| Alias | The operator calls the host `pve`, but API paths and import IDs use `F4DCA-PG15` |

`vmbr0` carries a `post-up` route for `100.64.0.0/16` through `192.0.2.2` and a MASQUERADE rule for traffic to `192.0.2.20`. The 18 guests and their bind mounts are listed in [architecture.md](architecture.md).

### What runs here

CT 100 is the mesh peer and SSH jump, CT 101 terminates TLS for published names, and CT 102 holds the Cloudflare tunnel connector. CT 201 is the `compute-alt` fallback for X99A's `compute` guest: 6 cores, 6 GB, `/mnt/hdd/agents`, GPU devices passed through, SSH alias `compute-alt` for user `compute`. CT 205 keeps its VMID and address but now runs `web-extract`; Overleaf moved to dv6. All 18 guests were running at the 2026-11-28 capture.

### How it connects

Backups go from PG15 to `x99a-pbs` on the LAN and to `dv6-pbs` through the mesh, both on `:8007`. Bind mounts under `/mnt/hdd` have two separate jobs: `pbs-binds` writes to dv6, and `restic-binds` writes to X99A's mergerfs pool. SMART alerts go to the `ntfy` guest on CT 106, topic `smartd-pg15`. A clone on `agents-dv6` reaches the management API with an explicit route through CT 100. The mesh wiring and host interfaces are in [network.md](network.md).

## F4DCA-X99A

### Specs

| Item | Value |
| --- | --- |
| Role | Bulk storage, LAN-side PBS, build node, LLM endpoint |
| LAN | `192.0.2.20/24` on bridge `br0` |
| Mesh | `100.64.0.13` on `wt0`; the client is active but advertises no subnet |
| OS | Arch Linux, kernel `7.3.6-3-cachyos`, Incus 7.7 |
| CPU | Intel Xeon E5-2696v4, 22 cores / 44 threads |
| RAM | 64 GB |
| GPU | AMD Radeon RX 6700 XT 12 GB (`gfx1031`, ROCm/HIP), used by Strata and not passed to the Incus `compute` guest |
| Board | INTEL X99-XD3, BIOS 5.11 (2025-05-06) |
| Other | Dual-boots Windows 11 from `nvme0n1p3` (160.1 GB). `enp12s0` is the bridge port, `wlp11s0` is down, and the unused `incusbr0` holds `10.42.0.1/24` |

The Incus API stays on the host's local socket. Nothing in this repository can list or change those guests remotely. UFW drops incoming traffic by default and accepts `wt0`; Docker chains remain on the forward path.

### Disks

Read from `lsblk`, `blkid`, `smartctl -x` and `snapraid devices` on 2026-12-05, after the December rework that retired the 2009 Seagate and gave the array a whole 1 TB parity disk. All eight devices report SMART PASSED. Device letters move between boots and swaps, so match on model and serial. Raw captures are in `configs/audits/`.

| Device | Size | Model / serial | Mountpoint / role |
| --- | --- | --- | --- |
| `nvme0n1` | 512G | Samsung `MZVL2512HCJQ-00BL2` / `<serial>` | `p1` 200M EFI, `p2` 16M MSR, `p3` 160.1G NTFS `Windows 11`, `p4` 917M NTFS, `p5` 800M `/efi`, `p6` 314.9G btrfs `root` mounted `/`, `/home`, `/var/log`, `/var/cache`, `/.snapshots` |
| `sda` | 240G | SanDisk `SSD PLUS 240GB` / `<serial>` | LVM PV for VG `ssd`: thin pool `IncusThinPool` 223.35G backing the Incus pool `ssd` |
| `sdb` | 240G | `EYOTA-256GB` / `<serial>` | `sdb1` NTFS label `SATA SSD`, no Linux mountpoint, idle |
| `sdc` | 1TB | Toshiba `DT01ACA100` / `<serial>` | `sdc1` ext4 on `/mnt/d1`, SnapRAID data `d1` |
| `sdd` | 1TB | Seagate `ST1000NM0033-9ZM173` / `<serial>` | `sdd1` ext4 on `/mnt/parity`, the whole-disk SnapRAID parity |
| `sde` | 500G | WDC `WD5000AAKX-221CA1` / `<serial>` | `sde1` ext4 on `/mnt/d2`, SnapRAID data `d2` |
| `sdf` | 500G | WDC `WD5000AZLX-08K2TA0` / `<serial>` | `sdf1` ext4 on `/mnt/d3`, SnapRAID data `d3` |
| `sdg` | 320G | Toshiba `MQ01ABF032` / `<serial>` | USB-attached; `sdg1` ext4 label `pbs`, not mounted on the host. It is passed to the `pbs` VM as its datastore disk |

Mount names are slots rather than identities. `d2` is the 2012 `WD5000AAKX`, `d3` the `WD5000AZLX`, and `d1` the 2018 Toshiba. `/etc/fstab` binds every mount by UUID, so letters can move. The 2009 Seagate `ST3500418AS` that held `d1` was retired in December 2026 and kept as a cold spare. The `ST9500325AS` that held `/mnt/scratch1` is gone, and there is no `static`, `scratch1` or `scratch2` mount.

Bulk storage is mergerfs `/mnt/d1:/mnt/d2:/mnt/d3` at `/mnt/pool`, with `category.create=mfs`, `inodecalc=path-hash`, `cache.files=off` and `dropcacheonclose=true`. SnapRAID uses the whole 1 TB `/mnt/parity` disk. The parity file is sized to the used data on the largest member rather than to its capacity, so it grows as the array fills. `snapraid.conf` names three data disks, keeps a content copy on `/var/snapraid` and one on each data disk, and excludes `/Games/`. `mfs` places new files on the member with the most free space, which after the rework is the 1 TB `d1`; `epmfs` would keep a directory on one branch and only matters for trees of many small files.

The old `/mnt/shared` NTFS volume lived on the parity disk. The December 2026 rework merged it into the pool root, so `/mnt/shared/<x>` is now `/mnt/pool/<x>` and Windows no longer has that letter. `snapraid smart` reports a Backblaze-correlated estimate, not an age model, so the figure moves with the SMART attributes. [limitations.md](limitations.md#the-x99a-array-has-one-parity-disk-and-no-spare) explains what one parity disk covers.

PG15's restic destination is `/mnt/pool/restic-backups` on this same pool, protected by SnapRAID but not a second machine copy. The pool's own backup goes to dv6. `local` and `local-lvm` on PG15 have PBS guest snapshots instead. Bind mounts under PG15's `/mnt/hdd` use `pbs-binds` and `restic`. SnapRAID's timer runs daily at 04:00.

### Guests

- `pbs` (Incus VM, storage ID `x99a-pbs`) at `192.0.2.21`, 4 cores / 4 GB, a 12 GiB root on the `ssd` pool, rebuilt on 2026-11-28. Its datastore is `pg15` on `sdg1`, a USB-attached 320 GB Toshiba disk passed through as a raw device. That filesystem sits outside SnapRAID, so its protection is the dv6 copy plus PBS `verify`. PG15's `x99a-pbs` storage points at `192.0.2.21` with a re-pinned fingerprint, and backups work as of 2026-11-28.
- `compute` at `192.0.2.22`, recreated on 2026-11-28 with 16 cores, 16 GB RAM and a 16 GB ext4 root on the `ssd` pool. Login is `root`; the old `.152` guest and its `compute` user are gone. No `/dev/dri` survives the rebuild and there is no `~/work/routefinder` checkout. X99A's mergerfs pool is mounted at `/mnt/hdd`, which is where builds and package caches belong given the 16 GB root filesystem. Container root maps to host uid `1000000`, so the host directory behind the mount had to be chowned to `1000000:1000000`. `ssh compute` is the alias from `agents-dv6`; heavy jobs run there through `ssh compute`.
- `win10` at `192.0.2.29` is a Windows 10 Pro 19045 VM on the `ssd` pool with 8 cores / 8 GB and an 80 GiB root. It was re-imported on 2026-11-28 from `win10-clean-2026-11-28.tar.zst` on the array. Its 522 MiB recovery partition was removed that day and `C:` extended to 79.9 GiB; WinRE now lives at `\Recovery\WindowsRE`. RDP is off (`fDenyTSConnections=1`) and the only console path is `incus console win10`. Keep the export on the array and dv6, and snapshot before driver or OS changes.

### Host services

The current LLM is Strata on `:8080`, serving the Atomic AD-Q6_K Qwen4 model at 524288-token context with an API key. It runs on the RX 6700 XT through the `hip-rx6000` engine, with KV in int8 and expert weights shared with system RAM. The 2026-12-18 check measured 1237.7 prefill and 34.2 decode tokens/s at 8k, 1177.6 and 35.4 at about 200k, and 1081.0 and 34.8 at 500k, with one request at a time. The older Unsloth and llama.cpp units are disabled, and the earlier models sit in `/mnt/pool/models`. The endpoint, config and benchmark record are in `x99a-llm-serving.md` (private) and in `workspace/llm-bench` on the authoring host.

`smartd` posts to ntfy topic `smartd-x99a`; the SnapRAID AIO script posts to `snapraid-x99a`. No Docker containers run at the 2026-11-28 capture, though images and compose files remain under `/mnt/pool/docker/compose/`. Three helper scripts are captured verbatim in `configs/verbatim/x99a/usr/local/bin/`: `ha-dispatch` accepts the Home Assistant forced commands (`shutdown`, `strata-start`, `strata-stop`, `strata-status`, `lock`, `unlock`, `lock-status`), `ha-unlock` restarts `sddm` and unlocks `seat0`, and `smartd-ntfy.sh` posts the SMART alerts.

A restic destination lives at `sftp:restic@192.0.2.20:/mnt/pool/restic-backups`. `/etc/exports` still declares `/mnt/pool/pve-backups` for `192.0.2.10`, but `nfs-server.service` has been disabled and inactive since 2026-11-28. `TODO: re-enable or remove the export.`

### How it connects

The Incus guests share the main LAN through `br0`, and PG15's host MASQUERADE rule rewrites traffic to `192.0.2.20` so the NAS replies to PG15. X99A runs NetBird on `wt0` but advertises no subnet, so mesh peers reach it through CT 100. The LLM port is allowed from PG15 and from `wt0`, not from the whole LAN. Karakeep on dv6 calls this endpoint for tagging; PG15's CT 202 serves its embedding model.

## F4DCA-B860H

### Specs

| Item | Value |
| --- | --- |
| Role | DNS for `192.0.2.0/24`, second NetBird routing peer for that subnet |
| LAN | `192.0.2.30/24` |
| Mesh | `100.64.0.12` |
| Hardware | ZTE ZXV10 B860H v2, Amlogic S905X (4× Cortex-A53 up to 1.5 GHz, Mali-450MP), 2 GB RAM, 8 GB eMMC |
| Network | 10/100 Ethernet, MT7668 802.11ac Wi-Fi, Bluetooth 4.1 |
| Video | HDMI 2.0a, 4K at 60 Hz, HDR10 |
| OS | Armbian |

The operator confirms 2 GB of RAM and 8 GB of eMMC in this unit. Community images and guides treat the v1 and v2 together; the hardware is the same S905X board.

### What runs here

Pi-hole v6 forwards to unbound on `127.0.0.1:5335`. The configuration matches the dv6 pair as of 2026-10-20: `example.net` resolves internally and upstream queries go over DoT with `#authname` set, because without it unbound strips answers inside the private domain.

### How it connects

The B860H is the second routing peer in the `61-Subnets` NetBird route for `192.0.2.0/24`, alongside CT 100 on PG15. It is configured as an exit node that no peer selects by default. `TODO: operator to confirm` whether its Pi-hole and unbound configuration still matches dv6.

## F4DCA-dv6

### Specs

| Item | Value |
| --- | --- |
| Role | Offsite PBS and DNS, Incus guests, Syncthing, authoring container |
| LAN | `198.51.100.10/24` on `eno1` |
| Mesh | `100.64.1.11/16` on `wt0`, FQDN `operator-dv6.example.net` |
| OS | Debian 13 (trixie), kernel `6.12.115+deb13.1-amd64` |
| CPU | Intel Core i7-2720QM, 4 cores / 8 threads |
| RAM | 16 GB; 6 GB swap LV |
| Root disk | ORICO 119.2G `/dev/sda`, ext4 LVM root with 68G free at capture |
| Data disk | Toshiba `MK1059GSM` 931.5G `/dev/sdb1` on `/mnt/hdd`, 330G free at capture |
| Incus pools | `btrfs-ssd` (40G loop, 24G used) and `btrfs-hdd` (256G loop on `/mnt/hdd`, 20G used) |
| Hardware | HP Pavilion dv6, BIOS F.13 (2011-04-25) |

Both disks report SMART PASSED at the 2026-11-10 root audit. SSH uses `ssh dv6` with user `hermes` and host `100.64.1.11`. [offsite-dv6.md](offsite-dv6.md) carries the service table, PBS retention, restic script and OpenTofu runner details.

### What runs here

PBS 4.2.9 listens on `:8007` with datastore `pg15` on `/mnt/hdd/pbs`. Pi-hole and unbound answer DNS for `198.51.100.0/24`. Syncthing, NetBird and `restic-containers.timer` run on the host; the timer writes container snapshots to SFTPGo on PG15 at 00:30. Five Incus guests were running at the 2026-11-28 capture:

| Guest | Address | Pool | Role |
| --- | --- | --- | --- |
| `agents` (`agents-dv6`) | `198.51.100.11`, mesh `100.64.1.12` | `btrfs-ssd` | Authoring container and this checkout at `/mnt/hdd/agents/workspace/f4-infra`; also a routing peer for the offsite LAN |
| `routefinder` | `198.51.100.12` | `btrfs-hdd` | Public transport route search on `:8000`, inbound only |
| `overleaf` | `198.51.100.13` | `btrfs-hdd` | Overleaf on `:7777`, published through the Cloudflare tunnel |
| `mcp` | `198.51.100.14` | `btrfs-hdd` | Firecrawl MCP server on `:3000`, streamable HTTP at `/mcp` and SSE at `/sse` |
| `karakeep` | `198.51.100.15` | `btrfs-hdd` | Bookmark manager on `:3000`, published as `karakeep.example.net` through CT 101 |

Addresses on this LAN come from Incus DHCP and have moved before: the 2026-11-15 record had `agents` at `.25` and `karakeep` at `.34`. Reverse lookups from dv6's Pi-hole are the quick way to recheck them.

### How it connects

dv6 and `agents@dv6` both advertise `198.51.100.0/24` onto the mesh. PG15 reaches `dv6-pbs` over `:8007` through the tunnel, and the authoring container reaches PG15's API with a route through CT 100. Karakeep calls X99A's LLM and CT 202's embedding server over the mesh. CT 101 on PG15 forwards `karakeep.example.net`, `daybook.example.net`, `hermes.example.net`, `opencode.example.net` and `pi.example.net` to services here.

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

`192.0.2.0/24` has two routing peers, `F4DCA-PG15` through CT 100 and `F4DCA-B860H`. `198.51.100.0/24` also has two, `F4DCA-dv6` and `agents@dv6`. `routefinder` accepts inbound traffic only; `overleaf` is the service published through the Cloudflare tunnel.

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

For PG15 and dv6 there is `scripts/host-layout.sh`, which detects a Proxmox VE or Incus host and captures the matching sections: storages, guest configs, PBS datastores and jobs, Incus pools, services, containers, DNS and firewall. It is also on the sftpgo share under `homelab/audits/`. Its 2026-11-28 output is committed as `configs/audits/pg15-layout-2026-11-28.txt` and `configs/audits/dv6-layout-2026-11-28.txt`. It prints to stdout.

For a layout-only pass on X99A there is `scripts/x99a-layout.sh`, with committed output at `configs/audits/x99a-layout-2026-11-28.txt` from the 20:29 run. It prints disks and partition tables, LVM, btrfs usage, mounts, mergerfs branches, `/etc/snapraid.conf` plus `state` and `smart`, Incus pools and instance configs, unit states, NFS, Docker, UFW, `/etc/fstab` with `UUID=` values resolved against `blkid`, and the contents of `/usr/local/bin` with credential-like values redacted. `SNAPRAID_DIFF=1` adds the slow `snapraid diff`.

Those captures predate the disk changes of early December. Device letters have moved, the idle EYOTA SSD and Toshiba PBS datastore are no longer `sda` and `sdb`, and the 500 GB `WD5000AAKX` does not appear in them. Treat every device letter in the captures as historical.

Observed from `agents-dv6` on 2026-11-09, with the X99A and win10 rows retested on 2026-11-28:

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

`ip route get 192.0.2.21` returns `dev wt0 table 7120 src 100.64.1.12`, so the lab LAN is reached over the mesh rather than through the local gateway.

## Open items

- [x] X99A SMART: all eight devices report PASSED on 2026-12-05. Raw dumps are `configs/audits/x99a-smart-2026-12-05.txt` and `configs/audits/x99a-storage-2026-12-06.txt`.
- [x] X99A: `x99a-pbs` re-pointed at `192.0.2.21`, fingerprint re-pinned, backups working (operator, 2026-11-28).
- [x] X99A: the 2009 Seagate `ST3500418AS` was retired. Its content moved to the array, `data d1` was dropped through the `sync -E` path, and the disk is kept as a cold spare.
- [x] X99A: array reshaped in December 2026. The 1 TB `ST1000NM0033` became the whole-disk parity, the 1 TB `DT01ACA100` took the `d1` slot, and the two 500 GB disks are `d2` (`WD5000AAKX`) and `d3` (`WD5000AZLX`).
- [x] X99A: the reshaped array has been scrubbed at least once in December 2026. `snapraid status` reports a small unscrubbed remainder, which is the normal steady state for a rolling scrub. Every block has been read and checked at least once.
- [ ] X99A: pin SCT ERC on the array members with `-l scterc,70,70` in `/etc/smartd.conf` if `smartctl -l scterc` shows it unset, so one marginal sector cannot stall a `sync` for minutes.
- [ ] X99A: the 240 GB SanDisk behind the Incus pool carries 26 reallocated blocks with 19% of spare area consumed (`attr 232` = 81). `pbs`, `compute` and `win10` all live on that pool, so watch the attrlog trend rather than one reading.
- [ ] X99A: the 320 GB PBS disk (`sdg1`, USB-attached) shows 20 UDMA CRC errors. Check the cable and port before trusting it with the datastore.
- [ ] X99A: `found.000` at the pool root is an NTFS `chkdsk` recovery folder carried over by the December merge. Confirm it holds nothing wanted, then delete it.
- [x] X99A: `-R 5! -R 187! -R 197! -R 198! -R 199!` is already on the disk lines in `/etc/smartd.conf`, so a raw reallocated count that moves is reported even when the normalized value does not. See [services.md](services.md#notifications).
- [x] `ssh compute` from `agents-dv6` works for user `pi` since 2026-11-28, reaching `192.0.2.22:22` as `root`.
- [x] Restic destination: `sftp:restic@192.0.2.20:/mnt/pool/restic-backups`, with the password in a redacted credential file on PG15.
- [x] X99A LLM: served by Strata with the Atomic AD-Q6_K model at 524288-token context, verified in `x99a-llm-serving.md` (private) and the `llm-bench` tuning record.
- [x] The `homeassistant` account on X99A may run `/usr/local/bin/ha-dispatch` through a forced command with actions `shutdown`, `strata-start`, `strata-stop`, `strata-status`, `lock`, `unlock` and `lock-status`. Anything else answers `denied`. `lock` and `unlock` drive `qdbus6 org.kde.Shutdown` and `/usr/local/bin/ha-unlock`.
- [ ] Whether the Pi-hole and unbound configuration on the B860H still matches the dv6 pair.
- [ ] TODO 2026-12-12: LXC `dashboard` at `198.51.100.17` runs a static Homer PWA launcher on `:13813`, intended to be published as `dash.example.net` through CT 101. Add it to the addressing table and ports doc after its host placement is confirmed.
