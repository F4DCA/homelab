# Community scripts and host-side steps

Everything in this repo that OpenTofu cannot express: the Proxmox API token, the
community-script provenance of each guest, and in-guest service layouts.

> **Never run these from an agent.** Per `AGENTS.md` Rule 8, the agent does not run
> commands on the Proxmox host and does not run community scripts. The commands below are
> run by a human, in a root shell on `F4DCA-PG15`, and the results are recorded here.

Provenance below was checked against the
[`community-scripts/ProxmoxVE`](https://github.com/community-scripts/ProxmoxVE) catalog on
2026-11-07. Scripts are not pinned by this repo; the upstream default branch is what runs.

## Proxmox API token

`bpg/proxmox` authenticates as a dedicated token identity, `terraform@pve!provider`, with
privilege separation (`--privsep 1`) and a custom least-privilege role. No root credentials,
no `PVEAdmin`.

Full runbook (role definitions, every `pveum` command, the 403-escalation procedure, and
rotation/revocation) is `api-token-setup.md` (private).

Baseline in force while the repo is import-only (reads + `tofu plan`):

```bash
pveum role add TerraformReadOnly --privs "Sys.Audit VM.Audit Datastore.Audit SDN.Audit"
```

Grant it to **both** the user and the token: Proxmox computes a separated token's effective
rights as the intersection of the user's ACLs and the token's ACLs, so a token-only grant
authorizes nothing.

```bash
pveum acl modify /nodes   --users  terraform@pve            --roles TerraformReadOnly
pveum acl modify /nodes   --tokens 'terraform@pve!provider' --roles TerraformReadOnly
## repeat for /vms, /storage, /sdn; see api-token-setup.md
```

**Privilege model recorded for this lab:** least privilege. `TerraformReadOnly` is granted
first; `TerraformConfig` (drift writes, power state, bridge attach) and `TerraformLifecycle`
(create/clone/snapshot for a rebuild) are defined in the runbook and granted only when the
repo actually does that work. Tier C can delete guests; treat it as break-glass.

The token secret is printed **once** by `pveum user token add`. Put it into the encrypted env
file and nowhere else:

```bash
sops secrets/proxmox.sops.env     # edit PROXMOX_VE_API_TOKEN=terraform@pve!provider=<secret>
sops -d secrets/proxmox.sops.env  # verify
```

Never write the token into a `.tf` file, a `terraform.tfvars`, a README, or a commit. The
provider reads `PROXMOX_VE_ENDPOINT` and `PROXMOX_VE_API_TOKEN` from the environment; `mise`
exports them from the decrypted SOPS file. If the token is lost, delete and recreate it with
`pveum user token remove terraform@pve provider` → `pveum user token add ...`.

## Guest provenance

The live host `F4DCA-PG15` (Proxmox VE `pve-manager/9.2.21`, `192.0.2.10:8006`) holds
**17 LXC containers and 1 QEMU VM**. All were running on 2026-11-28: CT 201 `agents` is back in
service as a build container, and CT 205 keeps its VMID but now runs `web-extract` — the Overleaf
work it used to host lives in the Incus guest `overleaf` on dv6. Every LXC was created with a community script (upstream
invocation form:
`bash -c "$(curl -fsSL https://raw.githubusercontent.com/community-scripts/ProxmoxVE/main/<path>)"`).
Three apps (202, 205 as `web-extract`, 208) have no matching script in the current upstream catalog; their
rows carry `TODO: confirm provenance`, built manually or from a removed/forked script.

The parameter columns below are **read from the live guest configs** on 2026-11-10
(`GET /api2/json/nodes/F4DCA-PG15/lxc/<vmid>/config`, `.../qemu/200/config`). They are the
values an import must reproduce. Every LXC also has `unprivileged=1`,
`features=nesting=1,keyctl=1`, `arch=amd64`, `ostype=debian`, `onboot=1`, its rootfs on
`local-lvm`, and a single `eth0` on `vmbr0` with a static IPv4 and `gw=192.0.2.1`.

| VMID | guest | community-script | cores | RAM (MB) | swap (MB) | rootfs | bridge / IPv4 | tags |
|---|---|---|---|---|---|---|---|---|
| 100 | `netbird` | `ct/netbird.sh` | 1 | 128 | 128 | `local-lvm` 4G | `vmbr0` `192.0.2.2/24` | `network;vpn` |
| 101 | `nginxproxymanager` | `ct/nginxproxymanager.sh` | 2 | 256 | 256 | `local-lvm` 8G | `vmbr0` `192.0.2.23/24` | `proxy` |
| 102 | `cloudflared` | `ct/cloudflared.sh` | 1 | 128 | 128 | `local-lvm` 2G | `vmbr0` `192.0.2.254/24` | `network` |
| 103 | `syncthing` | `ct/syncthing.sh` | 2 | 256 | 256 | `local-lvm` 8G | `vmbr0` `192.0.2.254/24` | `sync` |
| 104 | `sftpgo` | `ct/sftpgo.sh` | 2 | 128 | 128 | `local-lvm` 4G | `vmbr0` `192.0.2.24/24` | `sftp;webdav` |
| 105 | `baikal` | `ct/baikal.sh` | 1 | 128 | 128 | `local-lvm` 4G | `vmbr0` `192.0.2.254/24` | `caldav;carddav` |
| 106 | `ntfy` | `ct/ntfy.sh` | 1 | 128 | 128 | `local-lvm` 2G | `vmbr0` `192.0.2.254/24` | `notification` |
| 200 | `haos` (VM) | `vm/haos-vm.sh` | 2 | 4096 | n/a | `local-lvm` 32G `scsi0` + 4M EFI | `vmbr0` **DHCP**, no static IPv4 | `automation;home` |
| 201 | `agents` (`compute-alt`) | `ct/hermesagent.sh` | 6 | 6144 | 2048 | `local-lvm` 16G | `vmbr0` `192.0.2.25/24` | `ai;automation` |
| 202 | `llama-server` | No `ct/llama-server.sh` in the current catalog | 4 | 2048 | 0 | `local-lvm` 16G | `vmbr0` `192.0.2.26/24` | `ai` |
| 203 | `navidrome` | `ct/navidrome.sh` | 2 | 256 | 256 | `local-lvm` 8G | `vmbr0` `192.0.2.254/24` | `music` |
| 204 | `immich` | `ct/immich.sh` | 4 | 6144 | 2048 | `local-lvm` 32G | `vmbr0` `192.0.2.254/24` | `ai;photos` |
| 205 | `web-extract` (was `overleaf`) | No `ct/overleaf.sh` in the current catalog; current purpose **TODO** | 2 | 4096 | 512 | `local-lvm` 16G | `vmbr0` `192.0.2.27/24` | `ai` |
| 206 | `convertx` | `ct/convertx.sh` | 2 | 512 | 512 | `local-lvm` 12G | `vmbr0` `192.0.2.254/24` | `file-processing` |
| 207 | `docker-gpu` | `TODO: confirm provenance` | 6 | 6144 | 2048 | `local-lvm` 64G | `vmbr0` `192.0.2.254/24` | `ai;file-processing` |
| 208 | `suwayomi` | No `ct/suwayomi.sh` in the current catalog | 2 | 1024 | 1024 | `local-lvm` 12G | `vmbr0` `192.0.2.254/24` | `entertainment;manga` |
| 209 | `searxng` | `ct/searxng.sh` | 2 | 128 | 128 | `local-lvm` 8G | `vmbr0` `192.0.2.28/24` | `search` |
| 210 | `trilium` | `ct/trilium.sh` | 1 | 512 | 512 | `local-lvm` 4G | `vmbr0` `192.0.2.254/24` | `notes` |

The script version each guest was built from is not tracked upstream and cannot be recovered
after the fact; `TODO: record the install date per guest if it matters for a rebuild`.

### VM 200 (`haos`) specifics

QEMU guests carry fields LXC does not, so the import needs all of these:

| field | live value |
|---|---|
| `machine` | `q35` |
| `bios` | `ovmf` |
| EFI disk | `efidisk0` on `local-lvm`, `efitype=4m`, size 4M |
| system disk | `scsi0` on `local-lvm`, size 32G, `discard=on,ssd=1`, `scsihw=virtio-scsi-pci` |
| NIC | `net0` virtio on `vmbr0`, **DHCP** (no `ip=` set) |
| console | `serial0=socket` |
| guest agent | `agent=enabled=1` |
| other | `ostype=l26`, `cpu=host`, `balloon=2048`, `onboot=1`, `usb0=host=0665:5161` |

### The `description` field is the installer's HTML banner

Every guest's Proxmox `description` is the community-scripts HTML banner (logo, "<App> LXC"
heading, donation and script links) written by the installer. That is the current host state,
so an import must keep it verbatim or every `tofu plan` reports drift. Replacing the banner
with a one-line status comment is a **write** to the guest config and therefore needs a
write-capable token tier (`TerraformConfig`, see the privilege model above); it is out of
scope for the read-only import baseline.

### Read-only provenance capture (human, on `F4DCA-PG15`)

```bash
pct list
pct config <vmid>            # per guest: cores, memory, swap, rootfs, mpX, net0, features, tags
qm config <vmid>             # VM 200
cat /etc/pve/storage.cfg     # storage IDs, types, content lists, paths
cat /etc/pve/user.cfg        # token identity and ACL metadata (no secrets)
```

These commands are for a human. The agent uses the Proxmox REST API with the
`terraform@pve!provider` token instead. The host the operator calls `pve` is named
`F4DCA-PG15`; API paths therefore use `/nodes/F4DCA-PG15/...`, and `pve` is only a nickname.

## Host directories and bind mounts

Bind mounts are host paths, not storage volumes. The guest config records only the path, and
reinstalling the community script does **not** recreate it. A guest restored without its
mount starts with an empty directory (and Docker/Compose stacks write into it). Every path
below lives under `/mnt/hdd`, the HDD exported as the `local-hdd` storage (`dir`, `/mnt/hdd`,
content `images,rootdir`). The HDD itself must be mounted before those guests start.

| host path (`local-hdd`) | guest | mount point in guest |
|---|---|---|
| `/mnt/hdd/syncthing` | 103 `syncthing` | `/mnt/hdd/syncthing` |
| `/mnt/hdd/sftpgo` | 104 `sftpgo` | `/mnt/hdd/sftpgo` |
| `/mnt/hdd/agents` | 201 `agents` | `/mnt/hdd/agents` |
| `/mnt/hdd/syncthing/Music` | 203 `navidrome` | `/mnt/hdd/syncthing/Music` |
| `/mnt/hdd/immich/immich-lxc` | 204 `immich` | `/mnt/hdd/immich` |
| `/mnt/hdd/immich/external-libraries` | 204 `immich` | `/mnt/hdd/external-libraries` |
| `/mnt/hdd/syncthing/WhatsApp/Media/WhatsApp Images` | 204 `immich` | `/mnt/hdd/external-libraries/whatsapp/WhatsApp Images` |
| `/mnt/hdd/syncthing/WhatsApp/Media/WhatsApp Video` | 204 `immich` | `/mnt/hdd/external-libraries/whatsapp/WhatsApp Video` |
| `/mnt/hdd/suwayomi` | 208 `suwayomi` | `/mnt/hdd/suwayomi` |

The live entries are `mp0`/`mp1`/`mp2`/`mp3` with a plain host `path` and `mp=` only, no
`size`, `ro`, or `backup` flags are set, so the guest config does not make the mount contents
part of the backup job; treat the host directory as the only copy and back it up out of band.
`mp0` on CT 201 is now `/mnt/hdd/agents` (the earlier `hermes-agent`/`sftpgo`/`Documents`
mounts were dropped when the container came back into service on 2026-11-28). Recreate the
mounts before an import:
they are part of the config, so a mismatched or absent `mpX` surfaces as drift or a start
failure.

## In-guest service notes

These do not belong in OpenTofu state and are not recreated by an import. They are captured
here so a rebuild has the missing pieces.

### CT 202: `llama-server`

- Debian container serving a llama.cpp embedding model.
- Layout: one direct systemd unit, `/etc/systemd/system/llama-server-embedding.service`.
  The operator edits it directly. There are no drop-in `.conf` files and no apply-config scripts.
- Unit: `Description=llama.cpp Qwen3-Embedding-0.6B Server`, runs as
  `llama-server:llama-server`, `WantedBy=multi-user.target`, `Restart=on-failure`.
- `ExecStart=/home/llama-server/.local/bin/llama serve` with
  `--model /home/llama-server/models/Qwen3-Embedding-0.6B-Q8_0.gguf`, `--host 0.0.0.0`,
  `--port 10802`, `--ctx-size 4096`, `--gpu-layers 99`, `--embedding`, `--pooling last`,
  `--sleep-idle-seconds 120`, `--parallel 1`.
- `Environment=HOME=/home/llama-server`, `Nice=10`, `LimitNOFILE=65536`.
- Verified running on 2026-11-10 with the listener on `:10802`.

### CT 203: `navidrome`

- Docker containers: `navidrome` (`deluan/navidrome:latest`) on `:4533`, and `explo`
  (`ghcr.io/lumepart/explo:latest`) on `:7288`.
- Library: `/mnt/hdd/syncthing/Music` inside the container as `/mnt/hdd/syncthing/Music`.

### CT 207: `docker-gpu` and CT 208: `suwayomi`

- CT 207's hostname is `docker-gpu` and its community-script provenance stays unknown.
  On 2026-11-10 it ran four containers:

  | Container | Image | Port |
  | --- | --- | --- |
  | `immich_machine_learning` | `ghcr.io/immich-app/immich-machine-learning:release-cuda` | `:3003` |
  | `snapotter-SnapOtter-1` | `snapotter/snapotter:latest` | `:1349` |
  | `snapotter-postgres-1` | `postgres:17-alpine` | `5432/tcp`, not published |
  | `snapotter-redis-1` | `redis:8-alpine` | `6379/tcp`, not published |

  CT 207's `immich_machine_learning` stays running (operator, 2026-11-10); only the X99A
  container is being stopped.
- Both are Docker-on-LXC: Docker Engine inside the container, application defined by a
  Compose file.
- Compose file path and project directory: TODO. Confirm whether it is
  `/opt/<app>/docker-compose.yml` or `/root/<app>/compose.yaml` (or another path). Do not
  assume.
- Conventions to record per app: image and pinned tag, published host port, bind-mount
  paths, `.env` keys (names only, no values), restart policy.
- Capture commands (human, in the container):
  `docker compose ls`, `docker compose -f <path> config` (redact secret values before
  committing anything), and `docker ps --format '{{.Names}}\t{{.Ports}}'`.
- Published ports are `:3003` and `:1349`; PostgreSQL and Redis stay internal.

## Host-side changes this repo does not manage

Storage definitions, bridges, and datastore content lists are edited on the host (or via the
API) and only documented here. If `F4DCA-PG15` is rebuilt, re-add them before running
`tofu plan`: a missing storage makes the plan report drift that is really host setup.

| storage | type | backing | content |
|---|---|---|---|
| `local` | `dir` | `/var/lib/vz` | `vztmpl,iso,backup,import` |
| `local-lvm` | `lvmthin` | `pve/data` | `rootdir,images` |
| `local-hdd` | `dir` | `/mnt/hdd` | `images,rootdir` |
| `x99a-pbs` | `pbs` | `192.0.2.21`, datastore `pg15` | `backup` |
| `dv6-pbs` | `pbs` | `100.64.1.11`, datastore `pg15` | `backup` |

The PBS server on host `x99a` is exposed as the `x99a-pbs` storage. There are no SDN vnets or
zones (`/cluster/sdn/vnets` and `/cluster/sdn/zones` are both empty), so `vmbr0` is a plain
Linux bridge, `192.0.2.10/24`, gateway `192.0.2.1`, single port `nic0`
active; `nic1` and `wlo1` exist but are not bridge ports. Bridge and storage setup is host
configuration, not OpenTofu state. See `docs/network.md` for the host firewall and
NPM conventions.
