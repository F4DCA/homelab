# homelab

Four machines run this lab: PG15, X99A, the B860H and dv6 with its Incus guests. Personal
devices and unrelated NetBird peers are left out. The inventories in [`docs/`](docs/) go
machine by machine, then cover how the network fits together.

The hardware, guests and ports below come from root audits of PG15, X99A and dv6: the base
audit was 2026-11-10, the dv6 guest list was rechecked 2026-11-21, and the X99A storage was
recaptured on 2026-12-05 and 2026-12-06 after the disk rework. Addresses use the
documentation ranges from RFC 5737; the topology diagram below is generated from the
addressing table in the private repository, so it moves without hand editing.

## Topology

<!-- topology:start -->
```mermaid
%%{init: {"flowchart": {"curve": "linear"}}}%%
flowchart TB
    subgraph NET_192_0_2_0_24["192.0.2.0/24 (advertised by PG15 and B860H)"]
        direction TB
        subgraph PG15["PG15<br/>192.0.2.10"]
            direction TB
            CT100["CT 100 netbird<br/>100.64.0.11<br/>mesh peer for the LAN"]
            CT101["CT 101 nginxproxymanager<br/>192.0.2.23<br/>TLS"]
            CT102["CT 102 cloudflared"]
            GUESTS["PG15 guests<br/>CT 103-106, 200-203, 205-210"]
            IMMICH["CT 204 immich"]
            CT100 ~~~ CT101
            CT101 ~~~ CT102
            CT102 ~~~ GUESTS
            GUESTS ~~~ IMMICH
        end
        subgraph X99A["X99A<br/>192.0.2.20"]
            direction TB
            PBS["pbs<br/>192.0.2.21"]
            COMPUTE["compute<br/>192.0.2.22"]
            WIN10["win10<br/>192.0.2.29"]
            LLM["LLM endpoint<br/>100.64.0.13:8080"]
            PBS ~~~ COMPUTE
            COMPUTE ~~~ WIN10
            WIN10 ~~~ LLM
        end
        B860H["B860H<br/>192.0.2.30<br/>DNS for the LAN<br/>Pi-hole + unbound"]
    end
    MESH(("NetBird mesh"))
    X99A -.->|"100.64.0.13"| MESH
    B860H -.->|"100.64.0.12"| MESH
    CT100 -->|"LAN"| CT101
    CT101 -->|"LAN proxy"| GUESTS
    PG15 -.->|"via CT 100, 100.64.0.11"| MESH
    CT101 --- CT102
    %% not drawn (cross-subnet): PG15 -. "PBS backup" .-> DV6
    %% not drawn (cross-subnet): OVERLEAF -. "public" .-> CT102
    %% not drawn (cross-subnet): KARAKEEP -. "published name" .-> CT101
    %% not drawn (cross-subnet): CT102 -. "tunnel" .-> CF
```

```mermaid
%%{init: {"flowchart": {"curve": "linear"}}}%%
flowchart TB
    subgraph NET_198_51_100_0_24["198.51.100.0/24 (advertised by dv6 and agents@dv6)"]
        direction TB
        subgraph DV6["dv6<br/>198.51.100.10<br/>DNS + subnet router<br/>Pi-hole + unbound"]
            direction TB
            AGENTS["agents<br/>198.51.100.11"]
            ROUTEFINDER["routefinder<br/>198.51.100.12"]
            OVERLEAF["overleaf<br/>198.51.100.13"]
            MCP["mcp<br/>198.51.100.14"]
            KARAKEEP["karakeep<br/>198.51.100.15"]
            AGENTS ~~~ ROUTEFINDER
            ROUTEFINDER ~~~ OVERLEAF
            OVERLEAF ~~~ MCP
            MCP ~~~ KARAKEEP
        end
    end
    MESH(("NetBird mesh"))
    DV6 -.->|"100.64.1.11"| MESH
    AGENTS -.->|"100.64.1.12"| MESH
    %% not drawn (cross-subnet): PG15 -. "PBS backup" .-> DV6
    %% not drawn (cross-subnet): OVERLEAF -. "public" .-> CT102
    %% not drawn (cross-subnet): KARAKEEP -. "published name" .-> CT101
```

<!-- topology:end -->

## Machines

| Machine | LAN | NetBird | OS | Role |
| --- | --- | --- | --- | --- |
| `PG15` | `192.0.2.10` | none (CT 100 is the peer) | Debian 13, Proxmox VE | 17 LXC containers and one VM |
| `X99A` | `192.0.2.20` | `100.64.0.13` | Arch Linux, Incus | Bulk storage, LAN-side PBS, compute, LLM server |
| `B860H` | `192.0.2.30` | `100.64.0.12` | Armbian, ZTE ZXV10 B860H v2 | Pi-hole and unbound |
| `dv6` | `198.51.100.10` | `100.64.1.11` | Debian 13, Incus | Offsite PBS, offsite DNS, Syncthing, authoring container |

## Hardware

| Machine | CPU | RAM | Storage |
| --- | --- | --- | --- |
| `PG15` | Intel Core i5-9300H, 4C/8T | 16 GB | 1 TB HDD, 512 GB NVMe |
| `X99A` | Intel Xeon E5-2696v4, 22C/44T | 64 GB | 512 GB NVMe, 240 GB SATA SSD, 1 TB HDD, 320 GB HDD, 3× 500 GB HDD |
| `B860H` | Amlogic S905X, 4× A53 | 2 GB | 8 GB eMMC |
| `dv6` | Intel Core i7-2720QM, 4C/8T | 16 GB | 120 GB SSD, 1 TB HDD |

All disks report SMART PASSED.

## What runs where

Private service traffic stays on the NetBird mesh. Only `overleaf` and `immich` are
published through the Cloudflare tunnel.

### PG15

| VMID | Guest | Role | Ports | State |
| --- | --- | --- | --- | --- |
| 100 | `netbird` | NetBird peer and SSH jump host | 53, 51820/udp | running |
| 101 | `nginxproxymanager` | TLS termination and reverse proxy | 80, 443, 81 | running |
| 102 | `cloudflared` | Cloudflare Tunnel connector | none | running |
| 103 | `syncthing` | File sync | 8384, 22000, 21027/udp | running |
| 104 | `sftpgo` | SFTP and WebDAV; the `restic` account holds dv6's container snapshots | 2022, 8080, 8090 | running |
| 105 | `baikal` | CalDAV and CardDAV | 80 | running |
| 106 | `ntfy` | Push notifications; alert sink for SMART and SnapRAID | 80 | running |
| 200 | `haos` | Home Assistant OS VM | 8123, 4357, 18555 | running |
| 201 | `agents` | Former authoring container | 22 | stopped |
| 202 | `llama-server` | llama.cpp embedding server | 10802 | running |
| 203 | `navidrome` | Music streaming | 4533, 7288 | running |
| 204 | `immich` | Photo and video library; public via Cloudflare tunnel | 2283, 3003 | running |
| 205 | `overleaf` | Former Overleaf container | none | stopped |
| 206 | `convertx` | File format conversion | 3000 | running |
| 207 | `docker-gpu` | Immich ML, SnapOtter | 1349, 3003 | running |
| 208 | `suwayomi` | Manga reader | 4567 | running |
| 209 | `searxng` | Metasearch | 8888 | running |
| 210 | `trilium` | Notes | 8080 | running |

SSH on 22 and loopback-only database, metrics and discovery sockets are left out, except on
the `agents` containers, which are SSH-heavy.

[`docs/architecture.md`](docs/architecture.md) has the full inventory: tags, bind mounts and
storage.

### X99A

| Guest or service | Address | Ports | Role |
| --- | --- | --- | --- |
| `proxmox-backup-server` (`x99a-pbs`) | `192.0.2.21` | 8007 | PBS, datastore `pg15` |
| `agents` (`compute`) | `192.0.2.22` | 22 | 16 cores, 16 GB, 16 GB rootfs on the `ssd` pool; `ssh compute` as root |
| Strata (host user unit) | `192.0.2.20` | 8080 | LLM server, Qwen4-35B-A3B |

Two restic jobs, and they land on different disks. PG15's bind snapshots go to
`/mnt/pool/restic-backups` on X99A, which is the pool it protects, so it is not a second copy.
dv6's container snapshots go to the SFTPGo tree on PG15 (CT 104) at
`sftp://restic@192.0.2.24:2022/`, which lands on PG15's own HDD — so each job survives the loss
of the other machine, and neither survives the loss of the one it writes to. The `restic`
account there is rooted at `/restic/`, separate from the other accounts on that server. The
Immich ML container is stopped. Bulk storage is mergerfs `/mnt/pool` over `/mnt/d1`,
`/mnt/d2` and `/mnt/d3` (1 TB + 500 GB + 500 GB), with a whole 1 TB `/mnt/parity` disk as
SnapRAID parity.

Details: [`docs/machines.md`](docs/machines.md).

### dv6

| Guest or service | Address | Ports | Role |
| --- | --- | --- | --- |
| `pihole` (host service) | `198.51.100.10` | 53, 80, 443, 123 | Pi-hole and unbound; DNS for the offsite LAN |
| `agents` (`agents-dv6`) | `198.51.100.11` | 22 | Authoring container and this checkout |
| `routefinder` | `198.51.100.12` | 8000 | Route search; inbound-only |
| `overleaf` | `198.51.100.13` | 7777 | Overleaf; public via Cloudflare tunnel |
| `mcp` | `198.51.100.14` | 3000 | Firecrawl MCP server; consumed by the authoring container, no web UI |
| `karakeep` | `198.51.100.15` | 3000 | Bookmark manager; published as `karakeep.example.net` by CT 101 |

The host also runs Proxmox Backup Server on `:8007` (datastore `pg15`) and Syncthing.
Details: [`docs/machines.md`](docs/machines.md).

### B860H

Pi-hole v6 and unbound, using the same configuration as dv6: unbound on
`127.0.0.1:5335` over DoT, private domain `example.net`. The public `example.net` zone is at
Cloudflare, and NPM issues its certificates with the Cloudflare DNS challenge.

## Alerts

`ntfy` (CT 106, `192.0.2.8`, published as `ntfy.example.net` by CT 101) is where this lab
sends its alerts. `smartd` on PG15, X99A and dv6 post to `smartd-pg15`, `smartd-x99a` and
`smartd-dv6`; the SnapRAID script on X99A posts to `snapraid-x99a`. Each host keeps its
own SMART topic, so a silent disk and a quiet host look different.

The server has no login, so the topic name is the only thing protecting a mailbox, and
messages expire after twelve hours. That is fine for a device on the LAN and the mesh, and
it is why `ntfy.example.net` is not published through the tunnel. Details:
[`docs/architecture.md`](docs/architecture.md#notifications).

## How the machines connect

| From | To | Path | Purpose |
| --- | --- | --- | --- |
| PG15 | `x99a-pbs` `:8007` | LAN `192.0.2.0/24` | Backup target `x99a-pbs` |
| PG15 | dv6 `:8007` | NetBird tunnel to `100.64.1.11` | Backup target `dv6-pbs` |
| `agents-dv6` | PG15 `:8006` | NetBird, route `192.0.2.0/24 dev wt0 table 7120` | Management API |
| `agents-dv6` | dv6 | LAN `198.51.100.0/24`, or NetBird `100.64.1.11` | Host access, PBS |
| Operator | Any lab host | `ssh <target>` over NetBird | Direct mesh access |
| Any lab host | `*.example.net` | CT 101 proxy | Published services |

| Peer | NetBird IP | Advertises |
| --- | --- | --- |
| `pg15` (CT 100) | `100.64.0.11` | `192.0.2.0/24` |
| `b860h` | `100.64.0.12` | none |
| `x99a` | `100.64.0.13` | none |
| `dv6` | `100.64.1.11` | `198.51.100.0/24` |

CT 100 is the only router between the overlay and the lab LAN. It advertises
`192.0.2.0/24` and masquerades mesh traffic, so a LAN host sees `192.0.2.2`. dv6 advertises
its own LAN, so a mesh peer reaches the Incus guests directly. The B860H and X99A advertise
nothing and are reached through CT 100.

## Documentation

| Document | Contents |
| --- | --- |
| [`docs/architecture.md`](docs/architecture.md) | The `PG15` node: topology, every guest, bind mounts, storage. |
| [`docs/machines.md`](docs/machines.md) | X99A, the B860H and dv6: what they are, what they run, what they back up. |
| [`docs/network.md`](docs/network.md) | Subnets, the mesh, the interfaces that carry routes, DNS, TLS, firewall. |
| [`configs/verbatim/`](configs/verbatim/) | Verbatim interfaces and units from the hosts. |
