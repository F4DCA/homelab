# PG15 guests

`F4DCA-PG15` at `192.0.2.10` runs 17 LXC containers and one QEMU VM. It shares the LAN with X99A and the B860H and reaches the offsite node dv6 through NetBird; those machines are in [machines.md](machines.md) and [offsite-dv6.md](offsite-dv6.md). All 18 guests were running at the 2026-11-28 capture. CT 201 is back in service as the `compute-alt` fallback node, and CT 205 keeps its VMID but runs `web-extract`.

The operator's nickname for the node is `pve`. Anything that takes a node identifier needs `F4DCA-PG15`, including `id = "F4DCA-PG15/<vmid>"` and `/api2/json/nodes/F4DCA-PG15/...`. OpenTofu records these 18 guests, along with the other lab facts in `docs/`, and creates nothing on its own.

## Host

| Item | Value |
|---|---|
| Node name | `F4DCA-PG15` |
| Proxmox VE | `pve-manager/9.2.21` |
| Kernel | `7.0.14-24-pve` |
| CPU | Intel Core i5-9300H, 4 cores / 8 threads (`cpus=8`) |
| RAM | 16 GB, 15 GiB reported through the API; 8 GiB swap |
| GPU | NVIDIA devices passed to CT 201, CT 204 and CT 207; `nvidia-init.service` initializes them at boot |
| Disks | 476.9 GB NVMe (`MZVL8512HELU-00BTW`, `/dev/nvme0n1`) holding VG `pve` for `local` and `local-lvm`; 931.5 GB HDD (`ST1000LM049-2GH172`) for `local-hdd` on `/mnt/hdd` |
| Hardware | HP Pavilion Gaming Laptop 15-dk0xxx, serial `CND0216PDB`, BIOS F.63 (2023-04-06) |
| Uptime | 3 days at the 2026-11-28 capture, 19 days at the 2026-11-10 audit |
| API | `https://192.0.2.10:8006/` |
| Bridge | `vmbr0` at `192.0.2.10/24`, gateway `192.0.2.1`, port `nic0`, STP off |
| Unused NICs | `nic1` and `wlo1` exist but are inactive (`method: manual`) |
| SDN | none; `/cluster/sdn/vnets` and `/cluster/sdn/zones` are empty |

`vmbr0` carries a `post-up` route for `100.64.0.0/16` through `192.0.2.2` and a MASQUERADE rule for `192.0.2.20`. The host setup is in [network.md](network.md).

## Topology

```mermaid
graph TD
    clients(["Operator / NetBird peers"])

    cf["Cloudflare DNS<br/>*.example.net"]

    subgraph pg15["F4DCA-PG15 .133, Proxmox VE :8006"]
        jump["CT 100 netbird<br/>192.0.2.2<br/>NetBird peer + subnet router"]
        npm["CT 101 nginxproxymanager<br/>192.0.2.23<br/>TLS termination + proxy hosts"]
        agents["CT 201 agents<br/>192.0.2.25<br/>compute-alt container"]
        fleet["CT 102-106, 202-210<br/>VM 200 haos<br/>one service per guest"]
    end

    b860h["F4DCA-B860H, 192.0.2.30<br/>Pi-hole + unbound"]

    x99a["x99a, 192.0.2.20<br/>PBS at 192.0.2.21:8007<br/>Strata :8080"]

    subgraph offsite["offsite"]
        dv6["F4DCA-dv6 .5, 100.64.1.11 (NetBird wt0)<br/>PBS :8007, datastore pg15 (dv6-pbs)<br/>Pi-hole + unbound, DNS for 198.51.100.0/24<br/>Syncthing :8384<br/>Incus: agents .36, routefinder .26:8000, overleaf .27:7777"]
    end

    clients -. "NetBird" .-> jump
    cf -. "public names" .-> clients
    jump -->|"LAN 192.0.2.0/24"| npm
    npm -->|"HTTP to backend LAN address"| fleet
    b860h -.->|"DNS for the LAN"| jump
    jump <-.->|"NetBird mesh"| dv6
    agents -.->|"git push / git clone"| dv6
    fleet -.->|"PBS backup → x99a-pbs"| x99a
    fleet -.->|"PBS backup → dv6-pbs"| dv6
```

Operator access is over the NetBird mesh. Only `overleaf` uses the Cloudflare path; Immich is LAN and mesh only. The path for a proxied service is:

1. `*.example.net` resolves in the Cloudflare zone.
2. Cloudflare public hostnames go through the tunnel connector CT 102 `cloudflared` to CT 101 NPM (`192.0.2.23`).
3. CT 101 terminates TLS and forwards per proxy host.
4. CT 101 forwards to the backend's LAN address and port over plain HTTP. The current forward targets were captured from the NPM UI on 2026-12-12 in [network.md](network.md#nginx-proxy-manager-on-ct-101).

CT 100 is the router between the NetBird overlay and the LAN. It advertises `192.0.2.0/24`, forwards with `net.ipv4.ip_forward=1`, and masquerades mesh traffic so a LAN host sees `192.0.2.2`. The reverse direction needs a static route: the host `pve` and CT 101 carry `ip route ... 100.64.0.0/16 via 192.0.2.2`. CT 201, `compute` and the B860H do not have that route. The mechanism and rebuild steps are in [network.md](network.md#mesh-wiring-netbird-on-ct-100).

Backups flow from every guest to both PBS datastores over `:8007`: `x99a-pbs` at `192.0.2.21` since the 2026-11-28 rebuild and `dv6-pbs` at `100.64.1.11`, both with datastore name `pg15`. Both storages use `root@pam` and `prune-backups: keep-all=1`.

SMART and SnapRAID alerts go to CT 106 `ntfy` rather than through Proxmox. Topics and per-host paths are in [services.md](services.md#notifications).

## Guest inventory

There are 18 guests: 17 LXC containers (`100` to `106`, `201` to `210`) and VM `200`. Values were read from `/api2/json/cluster/resources`, the per-guest `config` endpoints and the root guest audit on 2026-11-10. VMID `211` does not exist and must not appear in `imports.tf` or `guests.tf`. `TODO: reconcile the CT 205 row with what `web-extract` actually does.`

The 17 containers share the same shape: `unprivileged=1`, `features=nesting=1,keyctl=1`, `arch=amd64`, `ostype=debian`, `onboot=1`, rootfs on `local-lvm`, one `net0` on `vmbr0` with a static IPv4 and `gw=192.0.2.1`. Every NIC uses `mtu = 0` and `vlan_id = 0`. Interface files for the host, CT 100, CT 101 and CT 102 are in [network.md](network.md#recorded-interfaces); CT 102 carries only the dv6-LAN route. The other 14 containers use the default configuration recorded in `guests.tf`. Each guest's `description` is the community-scripts HTML banner described in [community-scripts.md](community-scripts.md#the-description-field-is-the-installers-html-banner).

| VMID | hostname | kind | storage | IP | resources | tags | service |
|---|---|---|---|---|---|---|---|
| 100 | netbird | LXC | `local-lvm` | `192.0.2.2/24` | 1c / 128M / 4G | `network;vpn` | NetBird mesh peer and subnet router |
| 101 | nginxproxymanager | LXC | `local-lvm` | `192.0.2.23/24` | 2c / 256M / 8G | `proxy` | Nginx Proxy Manager: TLS termination and proxy hosts |
| 102 | cloudflared | LXC | `local-lvm` | `192.0.2.41/24` | 1c / 128M / 2G | `network` | Cloudflare Tunnel connector; tunnel and zone wiring `TODO` |
| 103 | syncthing | LXC | `local-lvm` | `192.0.2.40/24` | 2c / 256M / 8G | `sync` | Syncthing file sync; peers and shared folders `TODO`; `mp0` `/mnt/hdd/syncthing` |
| 104 | sftpgo | LXC | `local-lvm` | `192.0.2.24/24` | 2c / 128M / 4G | `sftp;webdav` | SFTP / WebDAV server with separately rooted accounts: `agents` at `/agents/`, `restic` at `/restic/`, `operator` at `/` for X99A's `/mnt/pg15` sshfs mount; host directory `mp0` `/mnt/hdd/sftpgo` |
| 105 | baikal | LXC | `local-lvm` | `192.0.2.39/24` | 1c / 128M / 4G | `caldav;carddav` | Baïkal CalDAV / CardDAV server; DAV base URL `TODO` |
| 106 | ntfy | LXC | `local-lvm` | `192.0.2.38/24` | 1c / 128M / 2G | `notification` | ntfy push server; receives `smartd-pg15`, `smartd-x99a`, `smartd-dv6` and `snapraid-x99a`; no login, 12 h cache |
| 200 | haos | QEMU VM | `local-lvm` | DHCP, guest-controlled | 2c / 4096M / 32G | `automation;home` | Home Assistant OS: `q35`, `ovmf`, `efidisk0` 4M, `scsi0` 32G `discard=on,ssd=1`, `serial0=socket`, agent on; smart-home entities `TODO` |
| 201 | agents | LXC | `local-lvm` | `192.0.2.25/24` | 6c / 6144M / 16G | `ai;automation` | `compute-alt`, the fallback offload node for X99A's `compute`: SSH alias `compute-alt`, user `compute`, Debian 13, `mp0` `/mnt/hdd/agents`, GPU devices `/dev/dri/renderD128`, `/dev/dri/card1` and the NVIDIA set |
| 202 | llama-server | LXC | `local-lvm` | `192.0.2.26/24` | 4c / 2048M / 16G | `ai` | llama.cpp embedding server on `:10802` through `llama-server-embedding.service` |
| 203 | navidrome | LXC | `local-lvm` | `192.0.2.32/24` | 2c / 256M / 8G | `music` | Navidrome music streaming; library `mp0` `/mnt/hdd/syncthing/Music`; scan schedule `TODO` |
| 204 | immich | LXC | `local-lvm` | `192.0.2.33/24` | 4c / 6144M / 32G | `ai;photos` | Immich photo library with NVIDIA devices passed through; PostgreSQL and Redis are local; four `mp*` mounts below. LAN and mesh only |
| 205 | web-extract | LXC | `local-lvm` | `192.0.2.27/24` | 2c / 4096M / 16G | `ai` | Running, repurposed from Overleaf, which now runs as an Incus guest on dv6. The 20:44 capture showed `parent: vzdump` and a `lock: backup` with a `snap_vm-205-disk-0_vzdump` LV from an in-flight job; both were gone by 21:17. Purpose `TODO` |
| 206 | convertx | LXC | `local-lvm` | `192.0.2.34/24` | 2c / 512M / 12G | `file-processing` | ConvertX file conversion; supported converters `TODO` |
| 207 | docker-gpu | LXC | `local-lvm` | `192.0.2.35/24` | 6c / 6144M / 64G | `ai;file-processing` | Docker stack: Immich ML `:3003`, SnapOtter `:1349`, internal PostgreSQL and Redis, NVIDIA devices `/dev/nvidia*` and `/dev/nvidia-caps/*` |
| 208 | suwayomi | LXC | `local-lvm` | `192.0.2.36/24` | 2c / 1024M / 12G | `entertainment;manga` | Suwayomi manga reader through Docker Compose; library `mp0` `/mnt/hdd/suwayomi` |
| 209 | searxng | LXC | `local-lvm` | `192.0.2.28/24` | 2c / 128M / 8G | `search` | SearXNG metasearch; enabled upstream engines `TODO` |
| 210 | trilium | LXC | `local-lvm` | `192.0.2.37/24` | 1c / 512M / 4G | `notes` | Trilium Notes; ETAPI endpoint and sync job `TODO` |

### Bind mounts

Each `mp*` entry is a host-path bind mount from `/mnt/hdd`, the `local-hdd` storage. That directory is outside the container rootfs and outside a backup of the container volume, so a recreated guest without its mounts starts with empty data and the wrong paths. CT 201 mounts one path, `/mnt/hdd/agents`; the older `hermes-agent`, `sftpgo/agents`, `syncthing/Documents` and `Documents` entries are gone.

| Guest | Host path (`local-hdd`, `/mnt/hdd`) | Container path |
|---|---|---|
| 103 syncthing | `syncthing` | `/mnt/hdd/syncthing` |
| 104 sftpgo | `sftpgo` | `/mnt/hdd/sftpgo` |
| 201 agents | `agents` | `/mnt/hdd/agents` |
| 203 navidrome | `syncthing/Music` | `/mnt/hdd/syncthing/Music` |
| 204 immich | `immich/immich-lxc` | `/mnt/hdd/immich` |
| 204 immich | `immich/external-libraries` | `/mnt/hdd/external-libraries` |
| 204 immich | `syncthing/WhatsApp/Media/WhatsApp Images` | `/mnt/hdd/external-libraries/whatsapp/WhatsApp Images` |
| 204 immich | `syncthing/WhatsApp/Media/WhatsApp Video` | `/mnt/hdd/external-libraries/whatsapp/WhatsApp Video` |
| 208 suwayomi | `suwayomi` | `/mnt/hdd/suwayomi` |

## Storage layout

| Storage ID | Type | Backing | Content types | Free / total |
|---|---|---|---|---|
| `local` | `dir` | `/var/lib/vz` on the node's root filesystem | `vztmpl`, `iso`, `backup`, `import` | 81G / 94G, 12.4% used |
| `local-lvm` | `lvmthin` | VG `pve`, thinpool `data` (348.8G, 54.4% data / 2.3% meta) | `rootdir`, `images` | 159G / 349G, 54.4% used |
| `local-hdd` | `dir` | `/mnt/hdd`, the 931.5G HDD | `images`, `rootdir` | 580G / 916G, 31.6% used |
| `x99a-pbs` | `pbs` | PBS at `192.0.2.21`, datastore `pg15`, nodes `F4DCA-PG15` | `backup` | 264G / 292G, 28G used |
| `dv6-pbs` | `pbs` | PBS at `100.64.1.11`, datastore `pg15` | `backup` | 330G / 916G, 58.9% used |

The free-space figures come from `pvesm status` on 2026-11-28 and `/nodes/F4DCA-PG15/storage/status` at capture. Every guest rootfs and VM `200`'s `scsi0` plus `efidisk0` lives on `local-lvm`. `local-hdd` backs all bind mounts above. There is no `x99a-hdd` storage; the X99A-side datastore is the PBS storage `x99a-pbs`.

## Old DNS alias

`netbird-jump.example.net` points at `192.0.2.2` (CT 100). It was the SSH alias for the old CT 201 workflow before that work moved to dv6. The container itself is named `netbird`, and nothing in the lab uses the alias now.

## How OpenTofu fits here

- Every `proxmox_virtual_environment_container` and `proxmox_virtual_environment_vm` resource corresponds to a guest that already exists on `F4DCA-PG15`. `imports.tf` carries the import blocks with `id = "F4DCA-PG15/<vmid>"`, and `guests.tf` carries the matching configuration.
- No resource creates a guest that is absent from the host. Adding one is a separate, deliberate change.
- A correct plan ends at `0 to destroy, 0 to replace`, ideally with no changes at all.
- When the provider reports an attribute the API token cannot read or write, such as privileged-container `features`, the diff goes to the operator and is resolved with `ignore_changes` or a token change. The live guest is not rewritten to match code.
- Data under `/mnt/hdd` is host state. The repo can describe a bind mount but cannot restore its contents.
- State lives on whichever clone holds `terraform.tfstate`, normally dv6. The portable copy is the SOPS-encrypted `secrets/terraform.tfstate.sops.json`.
- The Proxmox endpoint and API token live in SOPS-encrypted `secrets/proxmox.sops.env` and reach the provider through the environment.
