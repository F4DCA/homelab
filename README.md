# homelab

Four machines run this lab. PG15 holds the Proxmox guests, X99A holds bulk storage and the LAN-side backup server, the B860H answers DNS for the main LAN, and dv6 holds the offsite copy, its Incus guests and the authoring container. Personal devices and unrelated mesh peers are outside the record. The inventories in [`docs/`](docs/) go machine by machine, then cover the network that joins them.

Addresses use the documentation ranges from RFC 5737 and RFC 6598. Hostnames and the domain are placeholders (`example.net`). The topology below is generated from the addressing table in the private repository this is published from.

Facts come from root audits of PG15, X99A and dv6. The base audit was 2026-11-10, the dv6 guest list was rechecked on 2026-11-21, X99A's storage was recaptured on 2026-12-05 and 2026-12-06 after the disk rework, and the proxy-host list was captured on 2026-12-12. Where this file and the per-machine documents disagree, the documents are the record.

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

Each subnet has two routing peers onto the mesh. Hosts appear as boxes and their guests stack inside them. One host on each side also runs DNS for its subnet: the B860H for `192.0.2.0/24` and dv6 for `198.51.100.0/24`. Both run the same Pi-hole and unbound pair.

## Machines

| Machine | LAN | Mesh | Base | Role |
| --- | --- | --- | --- | --- |
| `PG15` | `192.0.2.10` | none on the host; CT 100 is the peer | Debian 13, Proxmox VE | 17 LXC containers and one VM, TLS, the tunnel connector |
| `X99A` | `192.0.2.20` | `100.64.0.13` | Arch Linux, Incus | Bulk storage, LAN PBS, build node, Strata LLM on an RX 6700 XT 12 GB |
| `B860H` | `192.0.2.30` | `100.64.0.12` | Armbian, ZTE ZXV10 B860H v2 | DNS for the main LAN, second routing peer |
| `dv6` | `198.51.100.10` | `100.64.1.11` | Debian 13, Incus | Offsite PBS and DNS, authoring container, Syncthing |

| Machine | CPU | RAM | Storage |
| --- | --- | --- | --- |
| `PG15` | Intel Core i5-9300H, 4C/8T | 16 GB | 476.9 GB NVMe for `local` and `local-lvm`, 931.5 GB HDD for `local-hdd` |
| `X99A` | Intel Xeon E5-2696v4, 22C/44T | 64 GB | 512 GB NVMe, 2× 240 GB SATA SSD, 1 TB parity HDD, 1 TB data HDD, 2× 500 GB HDD, 320 GB USB HDD |
| `B860H` | Amlogic S905X, 4× A53 | 2 GB | 8 GB eMMC |
| `dv6` | Intel Core i7-2720QM, 4C/8T | 16 GB | 119 GB ORICO SSD, 931 GB Toshiba HDD |

All disks report SMART PASSED at the last capture. [docs/machines.md](docs/machines.md) carries each machine's disks, guests and capture dates.

## What runs where

Private service traffic stays on the LAN and the mesh. `overleaf` is the service published through the Cloudflare tunnel. Immich is reachable through CT 101 as `photos.example.net` and stays out of the tunnel.

### PG15

| VMID | Guest | Role | Ports | State |
| --- | --- | --- | --- | --- |
| 100 | `netbird` | Mesh peer, LAN router and SSH jump host | 53, 51820/udp | running |
| 101 | `nginxproxymanager` | TLS termination and reverse proxy | 80, 443, 81 | running |
| 102 | `cloudflared` | Cloudflare Tunnel connector | none | running |
| 103 | `syncthing` | File sync | 8384, 22000, 21027/udp | running |
| 104 | `sftpgo` | SFTP and WebDAV; the `restic` account receives dv6's container snapshots | 2022, 8080, 8090 | running |
| 105 | `baikal` | CalDAV and CardDAV | 80 | running |
| 106 | `ntfy` | Push notifications, alert sink for SMART and SnapRAID | 80 | running |
| 200 | `haos` | Home Assistant OS VM | 8123, 4357, 18555 | running |
| 201 | `agents` | `compute-alt`, the fallback offload node | 22 | running |
| 202 | `llama-server` | llama.cpp embedding server | 10802 | running |
| 203 | `navidrome` | Music streaming | 4533, 7288 | running |
| 204 | `immich` | Photo and video library, out of the tunnel | 2283, 3003 | running |
| 205 | `web-extract` | Former Overleaf container, repurposed | none | running |
| 206 | `convertx` | File format conversion | 3000 | running |
| 207 | `docker-gpu` | Immich ML, SnapOtter | 1349, 3003 | running |
| 208 | `suwayomi` | Manga reader | 4567 | running |
| 209 | `searxng` | Metasearch | 8888 | running |
| 210 | `trilium` | Notes | 8080 | running |

SSH on 22 and loopback-only database, metrics and discovery sockets are omitted except for the `agents` containers, which are SSH-heavy. [docs/architecture.md](docs/architecture.md) has the full inventory with tags, bind mounts and storage.

### X99A

| Guest or service | Address | Ports | Role |
| --- | --- | --- | --- |
| `pbs` (`x99a-pbs`) | `192.0.2.21` | 8007 | PBS VM, datastore `pg15` on a USB-attached disk outside the SnapRAID array |
| `compute` | `192.0.2.22` | 22 | 16 cores, 16 GB, 16 GB rootfs on `ssd`; `ssh compute` as root |
| `win10` | `192.0.2.29` | 22 | Windows 10 Pro VM, 8 cores / 8 GB, no RDP |
| Strata on the host | `192.0.2.20`, mesh `100.64.0.13` | 8080 | Qwen4 with Atomic AD-Q6_K at 524288-token context on the RX 6700 XT 12 GB; API key required |

The 2026-12-18 check measured 1237.7 prefill and 34.2 decode tokens/s at 8k, 1177.6 and 35.4 at about 200k, and 1081.0 and 34.8 at 500k, with one request at a time. Full runs are in the private `workspace/llm-bench` checkout.

Two restic jobs land on different disks. PG15's bind snapshots go to `sftp:restic@192.0.2.20:/mnt/pool/restic-backups` on X99A. dv6's container snapshots go to SFTPGo on PG15 at `sftp://restic@192.0.2.24:2022//`, which lands on PG15's own HDD through the `mp0` bind at `/mnt/hdd/sftpgo`. No Docker containers are running. Bulk storage is mergerfs `/mnt/pool` over `/mnt/d1`, `/mnt/d2` and `/mnt/d3`, with a whole 1 TB `/mnt/parity` disk as SnapRAID parity.

Details: [docs/machines.md](docs/machines.md) and [docs/services.md](docs/services.md).

### B860H

Armbian on a ZTE ZXV10 B860H v2, with Pi-hole and unbound using the same configuration as dv6. unbound listens on `127.0.0.1:5335` over DoT, and the private domain is `example.net`. The B860H is the second NetBird routing peer for `192.0.2.0/24` and is configured as an exit node that nothing selects by default.

### dv6

| Guest or service | Address | Ports | Role |
| --- | --- | --- | --- |
| `pihole` on the host | `198.51.100.10` | 53, 80, 443, 123 | Pi-hole and unbound, DNS for the offsite LAN |
| `agents` (`agents-dv6`) | `198.51.100.11` | 22 | Authoring container and this checkout |
| `routefinder` | `198.51.100.12` | 8000 | Route search, inbound only |
| `overleaf` | `198.51.100.13` | 7777 | Overleaf, published through the Cloudflare tunnel |
| `mcp` | `198.51.100.14` | 3000 | Firecrawl MCP server, streamable HTTP at `/mcp`, no web UI |
| `karakeep` | `198.51.100.15` | 3000 | Bookmark manager, published as `karakeep.example.net` through CT 101 |

The host also runs Proxmox Backup Server on `:8007` with datastore `pg15`, Syncthing and `restic-containers.timer`. Details: [docs/offsite-dv6.md](docs/offsite-dv6.md).

### Notifications

`ntfy` on CT 106 at `192.0.2.38` is the alert sink, published as `ntfy.example.net` by CT 101. `smartd` on PG15, X99A and dv6 posts to `smartd-pg15`, `smartd-x99a` and `smartd-dv6`; the SnapRAID script on X99A posts to `snapraid-x99a`. The server has no login, so the topic name is the only access control, and messages expire after 12 hours. Details: [docs/services.md](docs/services.md#notifications).

## Backups

| Job | Protects | Destination |
| --- | --- | --- |
| PBS `x99a-pbs` | PG15's guests and containers | Datastore on X99A, `:8007` |
| PBS `dv6-pbs` | Offsite copy of PG15's guests | Datastore on dv6, `:8007` |
| `restic-binds` on PG15 | Bind mounts under `/mnt/hdd` | `/mnt/pool/restic-backups` on X99A |
| `restic-containers` on dv6 | Each Incus container, snapshotted, plus the agent workspace | SFTPGo on PG15 at `sftp://restic@192.0.2.24:2022/` |

Both restic jobs keep 7 daily, 4 weekly and 12 monthly snapshots, and PBS prunes separately. Neither restic job is a second copy of the machine it runs on: the bind backup lives on the X99A pool it covers, and the container backup lives on PG15. The two PBS datastores are the independent copies because they sit on different machines.

X99A's bulk storage is a mergerfs union of three data disks at `/mnt/pool` with one 1 TB SnapRAID parity disk. Parity covers one data-disk failure, and the union is one machine rather than a backup. [docs/machines.md](docs/machines.md#disks) records the disks and the array.

## How the machines connect

| Route | Subnet | Routing peers |
| --- | --- | --- |
| `61-Subnets` | `192.0.2.0/24` | `pg15` through CT 100 and `b860h` |
| `20-Subnets` | `198.51.100.0/24` | `dv6` and `agents@dv6` |

| Peer | Mesh address | Advertises |
| --- | --- | --- |
| `pg15` through CT 100 | `100.64.0.11` | `192.0.2.0/24`, with masquerade so a LAN host sees `192.0.2.2` |
| `b860h` | `100.64.0.12` | `192.0.2.0/24` as the second peer |
| `x99a` | `100.64.0.13` | nothing; reached through CT 100 |
| `dv6` | `100.64.1.11` | `198.51.100.0/24` |
| `agents@dv6` | `100.64.1.12` | `198.51.100.0/24` as the second peer |

| From | To | Path | Purpose |
| --- | --- | --- | --- |
| PG15 | `x99a-pbs` `:8007` | LAN | Backup target |
| PG15 | `dv6-pbs` `:8007` | mesh to `100.64.1.11` | Offsite backup target |
| `agents@dv6` | PG15 `:8006` | mesh, route `192.0.2.0/24 dev wt0` | Management API |
| `agents@dv6` | dv6 | LAN or mesh `100.64.1.11` | Host access, PBS |
| Operator | any lab host | `ssh <target>` over the mesh | Direct access |
| Any host | `*.example.net` | CT 101 proxy | Published services |

PG15, dv6 and the B860H are configured as exit nodes, with none selected by default. [docs/network.md](docs/network.md) documents the interfaces, static routes, DNS and TLS behind this.

## Documentation

| Document | Contents |
| --- | --- |
| [docs/machines.md](docs/machines.md) | All four machines: specs, guests, disks, addresses and checks. |
| [docs/architecture.md](docs/architecture.md) | PG15 guest inventory, bind mounts and storage. |
| [docs/network.md](docs/network.md) | PG15 host, bridge, storages, proxy, DNS and mesh. |
| [docs/offsite-dv6.md](docs/offsite-dv6.md) | The offsite node in detail, including PBS and restic. |
| [docs/services.md](docs/services.md) | What listens where, and the alert path. |
| [docs/ports.md](docs/ports.md) | Port map across all four machines. |
| [docs/tofu.md](docs/tofu.md) | OpenTofu workflow for the PG15 guests. |
| [docs/community-scripts.md](docs/community-scripts.md) | Where each PG15 guest came from and what runs inside it. |
| [docs/limitations.md](docs/limitations.md) | What this lab does not protect against. |
| [configs/verbatim/](configs/verbatim/) | Verbatim interfaces and units from the hosts. |
| [scripts/](scripts/) | Read-only capture scripts; they print to stdout and change nothing. |

OpenTofu records the PG15 guests. X99A, dv6 and the B860H are documented here instead of being declared in a configuration language, and [docs/limitations.md](docs/limitations.md) lists what that leaves out.

## Licence

MIT. See [LICENSE](LICENSE).
