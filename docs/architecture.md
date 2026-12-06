# Architecture

The lab is a single Proxmox VE node, **`F4DCA-PG15`** (`192.0.2.10`), running 17 LXC
containers plus one QEMU VM, with an offsite node (`dv6`) providing backups and the OpenTofu
runner. All 17 containers are running again as of 2026-11-28: CT 201 `agents` is the `compute-alt`
fallback node, and CT 205 was repurposed from `overleaf` to `web-extract`. The other machines
in the lab, X99A and the B860H, are outside this document; see [machines.md](machines.md). `pve` is the operator's nickname for `F4DCA-PG15`, not the
node name: anything that takes a node identifier, such as `id = "F4DCA-PG15/<vmid>"` or
`/api2/json/nodes/F4DCA-PG15/...`, must use `F4DCA-PG15`. This repo describes that reality;
it does not create it (see [How this repo models reality](#how-this-repo-models-reality)).

## Host

| Item | Value |
|---|---|
| Node name | `F4DCA-PG15` |
| Proxmox VE | `pve-manager/9.2.21` |
| Kernel | `7.0.14-24-pve` |
| CPU | Intel Core i5-9300H, 4 cores / 8 threads (`cpus=8`) |
| RAM | 16 GB (15 GiB reported by the API), 8 GiB swap |
| Disks | 476.9 GB NVMe (Samsung `MZVL8512HELU-00BTW`, `/dev/nvme0n1`) holding VG `pve` → `local` and `local-lvm`; 931.5 GB HDD (Seagate `ST1000LM049-2GH172`) → `local-hdd` on `/mnt/hdd` |
| Hardware | HP Pavilion Gaming Laptop 15-dk0xxx, serial `CND0216PDB`, BIOS F.63 (2023-04-06) |
| Uptime | 3 days at the 2026-11-28 capture (19 days at the 2026-11-10 audit) |
| API | `https://192.0.2.10:8006/` |
| Bridge | `vmbr0` = `192.0.2.10/24`, gw `192.0.2.1`, ports `nic0`, STP off |
| Unused NICs | `nic1` and `wlo1` exist but are inactive (`method: manual`) |
| SDN | none; `/cluster/sdn/vnets` and `/cluster/sdn/zones` are empty |

`vmbr0` carries a `post-up` route for `100.64.0.0/16` via `192.0.2.2` (the NetBird
jump host) and a MASQUERADE rule for `192.0.2.20`.

## Topology

```mermaid
graph TD
    clients(["Operator / NetBird peers"])

    cf["Cloudflare DNS<br/>*.example.net"]

    subgraph pg15["F4DCA-PG15 .133, Proxmox VE :8006"]
        jump["CT 100 netbird<br/>192.0.2.2<br/>NetBird peer + subnet router"]
        npm["CT 101 nginxproxymanager<br/>192.0.2.23<br/>TLS termination + proxy hosts"]
        agents["CT 201 agents<br/>192.0.2.25<br/>build container"]
        fleet["CT 102-106, 202-210<br/>VM 200 haos<br/>one service per guest"]
    end

    b860h["F4DCA-B860H, 192.0.2.30<br/>Pi-hole + unbound"]

    x99a["x99a, 192.0.2.20<br/>PBS at 192.0.2.21:8007<br/>datastore TODO (x99a-pbs)<br/>Strata :8080"]

    subgraph offsite["offsite"]
        dv6["F4DCA-dv6 .5, 100.64.1.11 (NetBird wt0)<br/>PBS :8007, datastore pg15 (dv6-pbs)<br/>Pi-hole + unbound, DNS for 198.51.100.0/24<br/>Syncthing :8384, OpenTofu runner<br/>Incus: agents .25, routefinder .26:8000, overleaf .27:7777"]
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

Operator access is over the NetBird mesh. The Cloudflare path below exists only for
`overleaf`; `immich` was withdrawn from the tunnel, so it is LAN and mesh only now.

Traffic path for a proxied service:

1. `*.example.net` resolves in the Cloudflare zone.
2. Cloudflare public hostnames go through the tunnel connector CT 102 `cloudflared` to
   CT 101 NPM (`192.0.2.23`).
3. CT 101 terminates TLS and forwards per proxy host.
4. Only `overleaf` is published this way. All other service traffic stays on
   the NetBird mesh. CT 101 forwards to the backend's LAN address and port over plain HTTP.
   Services still published on the host are reached as `192.0.2.10:<port>`;
   containerized backends are reached on their own LAN IP. Exact forward target per proxy
   host: **TODO: read from the NPM database.**

CT 100 is also the only router between the NetBird overlay and the LAN. It advertises
`192.0.2.0/24`, forwards with `net.ipv4.ip_forward=1`, and masquerades mesh traffic so a
LAN host sees `192.0.2.2`. The reverse direction is not automatic: a host that needs to
start traffic into the mesh carries `ip route ... 100.64.0.0/16 via 192.0.2.2`, which
today means the host `pve` and CT 101. CT 201 has no overlay route either; `compute` and the B860H do not have
that route. The full
mechanism and the rebuild procedure are in
[network.md](network.md#10-mesh-wiring-netbird-on-ct-100).

Backups flow from every guest to both PBS datastores over `:8007`: `x99a-pbs`
(`192.0.2.21` since the 2026-11-28 rebuild; it was `.151`) and `dv6-pbs` (`100.64.1.11`, datastore `pg15`); both datastores are named `pg15`.
Both storages use `root@pam` and `prune-backups: keep-all=1`.

SMART and SnapRAID alerts do not go through Proxmox. They go to CT 106 `ntfy`, the lab's
push sink. The topics and the per-host paths are in
[services.md](services.md#notifications).

## Guest inventory

18 guests: 17 LXC (`100` to `106`, `201` to `210`) plus VM `200`. All of them were running at
the 2026-11-28 capture. CT 201 `agents` is back in use as an authoring/build container, and
CT 205 keeps its VMID but now runs `web-extract`; both stay in `guests.tf` so a plan does not
destroy them. `TODO: reconcile the CT 205 row with what `web-extract` actually does.` Every value below was read from
`/api2/json/cluster/resources`, the per-guest `config` endpoints, and the root guest audit
on 2026-11-10; nothing here is guessed. VMID `211` does not exist and must not appear in
`imports.tf` or `guests.tf`.

All 17 containers share the same shape: `unprivileged=1`,
`features=nesting=1,keyctl=1`, `arch=amd64`, `ostype=debian`, `onboot=1`, rootfs on
`local-lvm`, one `net0` on `vmbr0` with a static IPv4 and `gw=192.0.2.1`. Every NIC
carries `mtu = 0` and `vlan_id = 0`, so there is no per-guest MTU override and no VLAN tag.
The interface files for the host, CT 100, CT 101 and CT 102 are recorded in
[network.md](network.md#recorded-etcnetworkinterfaces); CT 102 carries
only the dv6-LAN route. The other 14 containers use the default configuration, and
`guests.tf` is what Proxmox is configured to hand the guest.
Their `description` is the community-scripts HTML banner (logo, service name, donation and
script links). See [community-scripts.md](community-scripts.md#guest-provenance).

| VMID | hostname | kind | storage | IP | resources | tags | service |
|---|---|---|---|---|---|---|---|
| 100 | netbird | LXC | `local-lvm` | `192.0.2.2/24` | 1c / 128M / 4G | `network;vpn` | NetBird mesh peer and subnet router |
| 101 | nginxproxymanager | LXC | `local-lvm` | `192.0.2.23/24` | 2c / 256M / 8G | `proxy` | Nginx Proxy Manager: TLS termination and proxy hosts; proxy host table lives in its DB, **TODO** |
| 102 | cloudflared | LXC | `local-lvm` | `192.0.2.254/24` | 1c / 128M / 2G | `network` | Cloudflare Tunnel connector; tunnel/zone wiring **TODO** |
| 103 | syncthing | LXC | `local-lvm` | `192.0.2.254/24` | 2c / 256M / 8G | `sync` | Syncthing file sync; peers and shared folders **TODO**; `mp0` `/mnt/hdd/syncthing` |
| 104 | sftpgo | LXC | `local-lvm` | `192.0.2.24/24` | 2c / 128M / 4G | `sftp;webdav` | SFTP / WebDAV file server; each account is rooted separately — `agents` at `/agents/` (this workspace), `restic` at `/restic/` (dv6's container snapshots), `operator` at `/` (X99A's `/mnt/pg15` sshfs mount); host dir `mp0` `/mnt/hdd/sftpgo` |
| 105 | baikal | LXC | `local-lvm` | `192.0.2.254/24` | 1c / 128M / 4G | `caldav;carddav` | Baïkal CalDAV / CardDAV server; DAV base URL **TODO** |
| 106 | ntfy | LXC | `local-lvm` | `192.0.2.254/24` | 1c / 128M / 2G | `notification` | ntfy push notification server; receives SMART topics `smartd-pg15`, `smartd-x99a`, `smartd-dv6` and SnapRAID topic `snapraid-x99a`; no auth, 12 h cache. See [services.md](services.md#notifications) |
| 200 | haos | QEMU VM | `local-lvm` | no static IP (guest-controlled, `net0` on `vmbr0`) | 2c / 4096M / 32G | `automation;home` | Home Assistant OS: `q35`, `ovmf`, `efidisk0` 4M, `scsi0` 32G `discard=on,ssd=1`, `serial0=socket`, QEMU agent on; smart-home entities **TODO** |
| 201 | agents | LXC | `local-lvm` | `192.0.2.25/24` | 6c / 6144M / 16G | `ai;automation` | **`compute-alt`.** The fallback offload node for X99A's `compute`: SSH alias `compute-alt`, user `compute`, same key. Debian 13, `mp0` `/mnt/hdd/agents`, GPU devices `/dev/dri/renderD128`, `/dev/dri/card1` and the NVIDIA set passed through |
| 202 | llama-server | LXC | `local-lvm` | `192.0.2.26/24` | 4c / 2048M / 16G | `ai` | llama.cpp embedding server on `:10802` via `llama-server-embedding.service`; see [community-scripts.md](community-scripts.md#ct-202-llama-server) |
| 203 | navidrome | LXC | `local-lvm` | `192.0.2.254/24` | 2c / 256M / 8G | `music` | Navidrome music streaming; library is `mp0` `/mnt/hdd/syncthing/Music`; scan schedule **TODO** |
| 204 | immich | LXC | `local-lvm` | `192.0.2.254/24` | 4c / 6144M / 32G | `ai;photos` | Immich photo/video library (NVIDIA devices passed through); PostgreSQL and Redis are local; four `mp*` mounts below |
| 205 | web-extract | LXC | `local-lvm` | `192.0.2.27/24` | 2c / 4096M / 16G | `ai` | **Running, repurposed.** Former Overleaf container; Overleaf itself runs as the Incus guest `overleaf` on dv6 (`198.51.100.13`). Its config carries `parent: vzdump`; the 20:44 capture also showed `lock: backup` from the in-flight vzdump to `x99a-pbs`, with the 16G `snap_vm-205-disk-0_vzdump` LV as that job's temporary snapshot — both gone by the 21:17 re-capture. Purpose of `web-extract` **TODO** |
| 206 | convertx | LXC | `local-lvm` | `192.0.2.254/24` | 2c / 512M / 12G | `file-processing` | ConvertX file format conversion; supported converters **TODO** |
| 207 | docker-gpu | LXC | `local-lvm` | `192.0.2.254/24` | 6c / 6144M / 64G | `ai;file-processing` | Docker stack: Immich ML `:3003`, SnapOtter `:1349`, PostgreSQL and Redis internal; NVIDIA devices (`/dev/nvidia*`, `/dev/nvidia-caps/*`) |
| 208 | suwayomi | LXC | `local-lvm` | `192.0.2.254/24` | 2c / 1024M / 12G | `entertainment;manga` | Suwayomi manga reader (Docker Compose); library is `mp0` `/mnt/hdd/suwayomi` |
| 209 | searxng | LXC | `local-lvm` | `192.0.2.28/24` | 2c / 128M / 8G | `search` | SearXNG metasearch; enabled upstream engines **TODO** |
| 210 | trilium | LXC | `local-lvm` | `192.0.2.254/24` | 1c / 512M / 4G | `notes` | Trilium Notes; ETAPI endpoint and sync job **TODO** |

### Bind mounts

Every `mp*` below is a host-path bind mount into the container, and the host path always
lives on `local-hdd` (`/mnt/hdd`). That HDD is the reason recreating a guest is not free:
the mount source is outside the container rootfs and outside any backup of the container
volume, so a recreated guest without its `mp*` blocks comes up with empty data and the
wrong paths. As of 2026-11-28 `201` mounts a single path, `/mnt/hdd/agents`; the older
`hermes-agent`, `sftpgo/agents`, `syncthing/Documents` and `Documents` entries are gone.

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
| `local` | `dir` | `/var/lib/vz` on the node's root filesystem | `vztmpl`, `iso`, `backup`, `import` | 81G / 94G (12.4% used) |
| `local-lvm` | `lvmthin` | VG `pve`, thinpool `data` (348.8G, 54.4% data / 2.3% meta) | `rootdir`, `images` | 159G / 349G (54.4% used) |
| `local-hdd` | `dir` | `/mnt/hdd`, the 931.5G HDD | `images`, `rootdir` | 580G / 916G (31.6% used) |
| `x99a-pbs` | `pbs` | PBS at `192.0.2.21`, datastore `pg15`, `nodes F4DCA-PG15` | `backup` | 264G / 292G (28G used, 9.7%) |
| `dv6-pbs` | `pbs` | PBS at `100.64.1.11`, datastore `pg15` | `backup` | 330G / 916G (58.9% used) |

Free/total figures are `pvesm status` on 2026-11-28.

Two vzdump jobs write everything to PBS: `backup-6d050660-1114` daily at 00:00 to `dv6-pbs`, and `backup-3ee823cd-1aaf` daily at 02:00 to `x99a-pbs` with `compress zstd`. Both run `all 1`, `mode snapshot`, `notification-system`.

Every guest rootfs (and VM `200`'s `scsi0` plus `efidisk0`) lives on `local-lvm`.
`local-hdd` backs all bind mounts listed above. Both PBS storages are shared (`shared=1`),
use `root@pam`, keep all backups (`prune-backups: keep-all=1`), and pin a fingerprint:
`7f:b7:55:b4:…:4d:0d:4d:d3` for `x99a-pbs`, `fd:35:52:30:…:b0:26:c4:0a` for `dv6-pbs`.
There is no `x99a-hdd` storage; the x99a-side datastore is the PBS storage `x99a-pbs`.

Free/total figures are from `/nodes/F4DCA-PG15/storage/status` at capture (2026-11-07);
treat them as a baseline, not a live guarantee.

## DNS name from the old agents workflow

`netbird-jump.example.net` points at `192.0.2.2` (CT 100). It was the SSH alias for the
old CT 201 `agents` container before that work moved to dv6. The container itself is named
`netbird`, and the current infrastructure does not use the alias.

## How this repo models reality

- **Brownfield import, never create.** Every `proxmox_virtual_environment_container` and
  `proxmox_virtual_environment_vm` in this repo corresponds to a guest that already exists
  on `F4DCA-PG15`. `imports.tf` carries the `import` blocks
  (`id = "F4DCA-PG15/<vmid>"`); `guests.tf` carries the configuration that matches the live
  object.
- **No resource is created by this repo that does not already exist.** Adding a new guest
  is a separate, deliberate change, not a side effect of a plan.
- **Acceptance bar: `0 to destroy, 0 to replace`.** A plan is only correct when it shows
  no destroy and no replace for any guest. The end state is a plan with no changes at all.
- **Drift is resolved by reading, not by forcing.** When the provider reports an attribute
  the API token cannot read or write (for example privileged-container `features`), the
  diff is reported to the operator and resolved with `lifecycle { ignore_changes = [...] }`
  or a token change, never by rewriting the live guest to match the code.
- **Bind mounts make recreation lossy.** Data under `/mnt/hdd` is host state: the repo can
  describe the mount, not restore its contents.
- **State lives offsite.** `terraform.tfstate` is produced on `dv6` and snapshotted,
  SOPS-encrypted, as `secrets/terraform.tfstate.sops.json`. A fresh clone can restore state
  without access to the host. When `dv6` is unavailable, plan/apply run in whichever clone
  currently holds the state (see [offsite-dv6.md](offsite-dv6.md)).
- **Secrets never enter the repo in plaintext.** The Proxmox endpoint and API token live in
  the SOPS-encrypted `secrets/proxmox.sops.env`; the provider reads them from the
  environment.
