# homelab

Four machines run this lab: **PG15**, **X99A**, the **B860H** and **dv6** with its Incus
guests. Personal devices and unrelated mesh peers are left out. The inventories in
[`docs/`](docs/) go machine by machine, then cover how the network fits together.

Addresses use the documentation ranges from RFC 5737 and RFC 6598. Hostnames and the domain
are placeholders (`example.net`). The topology below is **generated** from the addressing
table in the private repository this is published from, so it moves without hand editing.

Facts here come from root audits of PG15, X99A and dv6: the base audit was 2026-11-10, the dv6
guest list was rechecked 2026-11-21, and X99A's storage was recaptured on 2026-12-05 and
2026-12-06 after the disk rework. Where this file and the per-machine documents disagree, the
documents are the record.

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

Reading it: two subnets, each routed onto the mesh by two peers. Inside each subnet the hosts
are boxes and their guests are stacked inside them. One host on each side is also the subnet's
DNS resolver — the B860H for `192.0.2.0/24`, dv6 for `198.51.100.0/24`, both running the same
Pi-hole + unbound pair.

## Machines

| Machine | LAN | Mesh | Base | Role |
| --- | --- | --- | --- | --- |
| `PG15` | `192.0.2.10` | none on the host; CT 100 is the peer | Debian 13, Proxmox VE | LAN services, TLS, the tunnel, PBS target for X99A |
| `X99A` | `192.0.2.20` | `100.64.0.13` | Arch Linux, Incus | Bulk storage, LAN-side PBS, build node, LLM endpoint |
| `B860H` | `192.0.2.30` | `100.64.0.12` | Armbian, ZTE ZXV10 B860H v2 | DNS for the LAN; second routing peer |
| `dv6` | `198.51.100.10` | `100.64.1.11` | Debian 13, Incus | Offsite PBS, offsite DNS, Syncthing, authoring containers |

## Hardware

| Machine | CPU | RAM | Storage |
| --- | --- | --- | --- |
| `PG15` | Intel Core i5-9300H, 4C/8T | 16 GB | 512 GB NVMe for `local`/`local-lvm`, 1 TB HDD for `local-hdd` |
| `X99A` | Intel Xeon E5-2696v4, 22C/44T | 64 GB | 512 GB NVMe, 240 GB SATA SSD (Incus thin pool), 1 TB parity HDD, 1 TB data HDD, 2× 500 GB HDD, 320 GB USB HDD |
| `B860H` | Amlogic S905X, 4× A53 | 2 GB | 8 GB eMMC |
| `dv6` | Intel Core i7-2720QM, 4C/8T | 16 GB | 120 GB SSD, 1 TB HDD |

All disks report SMART PASSED at the last capture. X99A's spinners are the interesting set:
a 1 TB parity disk in front of three data disks, described in
[`docs/machines.md`](docs/machines.md#disks).

## What runs where

Private service traffic stays on the mesh. Exactly one service is published to the internet:
`overleaf`, through the Cloudflare tunnel. `immich` was withdrawn from the tunnel and is LAN
and mesh only.

### PG15

| VMID | Guest | Role | Ports | State |
| --- | --- | --- | --- | --- |
| 100 | `netbird` | Mesh peer, LAN router, SSH jump host | 53, 51820/udp | running |
| 101 | `nginxproxymanager` | TLS termination and reverse proxy | 80, 443, 81 | running |
| 102 | `cloudflared` | Cloudflare Tunnel connector | none | running |
| 103 | `syncthing` | File sync | 8384, 22000, 21027/udp | running |
| 104 | `sftpgo` | SFTP and WebDAV; the `restic` account receives dv6's container snapshots | 2022, 8080, 8090 | running |
| 105 | `baikal` | CalDAV and CardDAV | 80 | running |
| 106 | `ntfy` | Push notifications; the alert sink for SMART and SnapRAID | 80 | running |
| 200 | `haos` | Home Assistant OS VM | 8123, 4357, 18555 | running |
| 201 | `agents` | **`compute-alt`**, the fallback offload node | 22 | running |
| 202 | `llama-server` | llama.cpp embedding server | 10802 | running |
| 203 | `navidrome` | Music streaming | 4533, 7288 | running |
| 204 | `immich` | Photo and video library; not published | 2283, 3003 | running |
| 205 | `web-extract` | Former Overleaf container, repurposed | — | running |
| 206 | `convertx` | File format conversion | 3000 | running |
| 207 | `docker-gpu` | Immich ML, SnapOtter | 1349, 3003 | running |
| 208 | `suwayomi` | Manga reader | 4567 | running |
| 209 | `searxng` | Metasearch | 8888 | running |
| 210 | `trilium` | Notes | 8080 | running |

SSH on 22 and loopback-only database, metrics and discovery sockets are left out, except on
the `agents` containers, which are SSH-heavy. [`docs/architecture.md`](docs/architecture.md)
has the full inventory: tags, bind mounts and storage.

### X99A

| Guest or service | Address | Ports | Role |
| --- | --- | --- | --- |
| `x99a-pbs` | `192.0.2.21` | 8007 | PBS VM, datastore `pg15` for PG15's guests |
| `compute` | `192.0.2.22` | 22 | Build and offload container, 16 cores / 16 GB; `ssh compute` as root |
| `win10` | `192.0.2.29` | 22 | Windows 10 VM, imported; no RDP, console only |
| LLM endpoint (host user unit) | `192.0.2.20`, mesh `100.64.0.13` | 8080 | Strata serving Qwen4-35B-A3B; API key required |

### dv6

| Guest or service | Address | Ports | Role |
| --- | --- | --- | --- |
| `pihole` (host service) | `198.51.100.10` | 53, 80, 443, 123 | Pi-hole and unbound; DNS and a routing peer for the offsite LAN |
| `agents` (`agents-dv6`) | `198.51.100.11` | 22 | Authoring container and this checkout; also a routing peer |
| `routefinder` | `198.51.100.12` | 8000 | Route search; inbound-only |
| `overleaf` | `198.51.100.13` | 7777 | Overleaf; the one service published through the tunnel |
| `mcp` | `198.51.100.14` | 3000 | Firecrawl MCP server, consumed by the authoring container, no web UI |
| `karakeep` | `198.51.100.15` | 3000 | Bookmark manager, published as `karakeep.example.net` by CT 101 |

The host also runs Proxmox Backup Server on `:8007` (datastore `pg15`) and Syncthing.
Details: [`docs/offsite-dv6.md`](docs/offsite-dv6.md).

### B860H

A single-board Android box running Armbian, with Pi-hole and unbound using the same
configuration as dv6: unbound on `127.0.0.1:5335` over DNS-over-TLS, private domain
`example.net`. It answers DNS for `192.0.2.0/24` and is that subnet's second NetBird routing
peer, alongside CT 100 on PG15.

## Storage on X99A

Bulk storage is a mergerfs union of three data disks at `/mnt/pool`, with a single 1 TB disk
holding SnapRAID parity. Parity covers exactly one data-disk failure, and the union is not a
backup: it is one machine, and a stolen or flooded X99A takes all of it. The parity disk is
sized to the used data on the largest member, so a bigger member does not need a bigger disk
until its data outgrows the current parity file.

`docs/machines.md` records the disks, the array configuration and what a second failure costs.

## Backups

Two independent mechanisms, deliberately landing in different places:

| Job | Protects | Destination |
| --- | --- | --- |
| PBS `x99a-pbs` | PG15's guests and containers | Datastore on X99A, `:8007` |
| PBS `dv6-pbs` | X99A's guests, offsite copy of PG15's | Datastore on dv6, `:8007` |
| `restic-binds` (PG15) | Bind mounts under `/mnt/hdd` | `/mnt/pool/restic-backups` on X99A |
| `restic-containers` (dv6) | Each Incus container, snapshotted, plus the agent workspace | SFTPGo on PG15, `sftp://restic@192.0.2.24:2022/` |

Retention is 7 daily / 4 weekly / 12 monthly for both restic jobs; PBS prunes separately.

Neither restic job is a second copy of what it protects: the bind backup lives on the pool it
covers, and the container backup lives on the machine whose guests the other PBS already
holds. The independent copies are the two PBS datastores, because they are on different
machines.

## How the machines connect

Two routes carry the subnets onto the mesh, and each has two routing peers:

| Route | Subnet | Routing peers |
| --- | --- | --- |
| `61-Subnets` | `192.0.2.0/24` | `pg15` (CT 100) and `b860h` |
| `20-Subnets` | `198.51.100.0/24` | `dv6` and `agents@dv6` |

| Peer | Mesh address | Advertises |
| --- | --- | --- |
| `pg15` (CT 100) | `100.64.0.11` | `192.0.2.0/24`, and masquerades mesh traffic so a LAN host sees `192.0.2.2` |
| `b860h` | `100.64.0.12` | `192.0.2.0/24` as the second peer |
| `x99a` | `100.64.0.13` | nothing; reached through CT 100 |
| `dv6` | `100.64.1.11` | `198.51.100.0/24` |
| `agents@dv6` | `100.64.1.12` | `198.51.100.0/24` as the second peer |

Three peers are also configured as **exit nodes** — `PG15`, `dv6` and the `B860H`. None is
selected by default; the operator picks one in the client when travelling.

| From | To | Path | Purpose |
| --- | --- | --- | --- |
| PG15 | `x99a-pbs` `:8007` | LAN | Backup target |
| PG15 | `dv6-pbs` `:8007` | Mesh to `100.64.1.11` | Backup target, offsite |
| `agents@dv6` | PG15 `:8006` | Mesh, route `192.0.2.0/24 dev wt0` | Management API |
| `agents@dv6` | dv6 | LAN, or mesh `100.64.1.11` | Host access, PBS |
| Operator | any lab host | `ssh <target>` over the mesh | Direct access |
| Any host | `*.example.net` | CT 101 proxy | Published services |

[`docs/network.md`](docs/network.md) documents the interfaces, the static routes, DNS and the
firewall rules behind all of this.

## Alerts

`ntfy` (CT 106, published as `ntfy.example.net` by CT 101) is where the lab sends its alerts.
`smartd` on PG15, X99A and dv6 post to `smartd-pg15`, `smartd-x99a` and `smartd-dv6`; the
SnapRAID script on X99A posts to `snapraid-x99a`. Each host keeps its own SMART topic, so a
silent disk and a quiet host look different.

The server has no login, so the topic name is the only thing protecting a mailbox, and
messages expire after twelve hours. That is acceptable for a device on the LAN and the mesh,
and it is why `ntfy.example.net` is not published through the tunnel. Details:
[`docs/architecture.md`](docs/architecture.md#notifications).

## Documentation

| Document | Contents |
| --- | --- |
| [`docs/architecture.md`](docs/architecture.md) | The `PG15` node: topology, every guest, bind mounts, storage. |
| [`docs/machines.md`](docs/machines.md) | X99A, the B860H and dv6: hardware, disks, array, backups. |
| [`docs/network.md`](docs/network.md) | Subnets, the mesh, the interfaces that carry routes, DNS, TLS, firewall. |
| [`docs/services.md`](docs/services.md) | What listens where, and the alert path. |
| [`docs/ports.md`](docs/ports.md) | Port map across all four machines. |
| [`docs/offsite-dv6.md`](docs/offsite-dv6.md) | The offsite node in detail, including its PBS and restic jobs. |
| [`docs/limitations.md`](docs/limitations.md) | An honest list of what this lab does not protect against. |
| [`docs/tofu.md`](docs/tofu.md), [`docs/community-scripts.md`](docs/community-scripts.md) | How `PG15` is built and rebuilt, and where each guest came from. |
| [`configs/verbatim/`](configs/verbatim/) | Verbatim interfaces and units from the hosts. |
| [`scripts/`](scripts/) | Read-only capture scripts; they print to stdout and change nothing. |

Only `PG15` is managed as code. X99A, dv6 and the B860H are documented here rather than
declared in a configuration language, and [`docs/limitations.md`](docs/limitations.md) says so
plainly.

## Licence

MIT. See [`LICENSE`](LICENSE).
