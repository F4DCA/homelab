# Community scripts and host-side steps

This file records what OpenTofu cannot express: the Proxmox API token, each guest's install provenance and the services inside guests.

Per `AGENTS.md` Rule 8, an agent does not run these commands on the Proxmox host and does not run community scripts. A person runs them in a root shell on `F4DCA-PG15`, and the results are recorded here.

Provenance was checked against the [`community-scripts/ProxmoxVE`](https://github.com/community-scripts/ProxmoxVE) catalog on 2026-11-07. Scripts are not pinned by this repo; the upstream default branch is what runs.

## Proxmox API token

`bpg/proxmox` authenticates as `terraform@pve!provider`, with privilege separation (`--privsep 1`) and a custom least-privilege role. No root credentials and no `PVEAdmin` are used.

The full runbook, including role definitions, every `pveum` command, the 403 escalation procedure and rotation or revocation, is in `api-token-setup.md` (private).

The baseline while the repo is import-only (reads and `tofu plan`) is:

```bash
pveum role add TerraformReadOnly --privs "Sys.Audit VM.Audit Datastore.Audit SDN.Audit"
```

Grant the role to both the user and the token. A separated token's effective rights are the intersection of the user's ACLs and the token's ACLs, so a token-only grant authorizes nothing.

```bash
pveum acl modify /nodes   --users  terraform@pve            --roles TerraformReadOnly
pveum acl modify /nodes   --tokens 'terraform@pve!provider' --roles TerraformReadOnly
## repeat for /vms, /storage and /sdn; see api-token-setup.md
```

The privilege model is least privilege. `TerraformReadOnly` comes first. `TerraformConfig` for drift writes, power state and bridge attachment, and `TerraformLifecycle` for create, clone and snapshot during a rebuild, are defined in the runbook and granted only when the repo does that work. Tier C can delete guests and is treated as break-glass.

`pveum user token add` prints the secret once. Put it into the encrypted env file and nowhere else:

```bash
sops secrets/proxmox.sops.env     # edit PROXMOX_VE_API_TOKEN=terraform@pve!provider=<secret>
sops -d secrets/proxmox.sops.env  # verify
```

Do not write the token into a `.tf` file, a `terraform.tfvars`, a README or a commit. The provider reads `PROXMOX_VE_ENDPOINT` and `PROXMOX_VE_API_TOKEN` from the environment, and `mise` exports them from the decrypted SOPS file. If the token is lost, remove it and recreate it with `pveum user token remove terraform@pve provider` followed by `pveum user token add …`.

## Guest provenance

The live `F4DCA-PG15` node runs Proxmox VE `pve-manager/9.2.21` at `192.0.2.10:8006` with 17 LXC containers and one QEMU VM. All were running on 2026-11-28. CT 201 is back in service as the `compute-alt` build container, and CT 205 keeps its VMID but runs `web-extract`; the Overleaf work it used to host lives in the Incus guest `overleaf` on dv6.

Every LXC was created with a community script. The upstream invocation form is:

```bash
bash -c "$(curl -fsSL https://raw.githubusercontent.com/community-scripts/ProxmoxVE/main/<path>)"
```

Three apps (202, 205 as `web-extract` and 208) have no matching script in the current upstream catalog. Their rows carry `TODO: confirm provenance` because they were built manually or from a removed or forked script.

The parameter columns come from the live guest configs on 2026-11-10 through `GET /api2/json/nodes/F4DCA-PG15/lxc/<vmid>/config` and `.../qemu/200/config`. These are the values an import must reproduce. Every LXC also has `unprivileged=1`, `features=nesting=1,keyctl=1`, `arch=amd64`, `ostype=debian`, `onboot=1`, its rootfs on `local-lvm` and a single `eth0` on `vmbr0` with a static IPv4 and `gw=192.0.2.1`.

| VMID | Guest | Community script | Cores | RAM (MB) | Swap (MB) | Rootfs | Bridge / IPv4 | Tags |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 100 | `netbird` | `ct/netbird.sh` | 1 | 128 | 128 | `local-lvm` 4G | `vmbr0` `192.0.2.2/24` | `network;vpn` |
| 101 | `nginxproxymanager` | `ct/nginxproxymanager.sh` | 2 | 256 | 256 | `local-lvm` 8G | `vmbr0` `192.0.2.23/24` | `proxy` |
| 102 | `cloudflared` | `ct/cloudflared.sh` | 1 | 128 | 128 | `local-lvm` 2G | `vmbr0` `192.0.2.41/24` | `network` |
| 103 | `syncthing` | `ct/syncthing.sh` | 2 | 256 | 256 | `local-lvm` 8G | `vmbr0` `192.0.2.40/24` | `sync` |
| 104 | `sftpgo` | `ct/sftpgo.sh` | 2 | 128 | 128 | `local-lvm` 4G | `vmbr0` `192.0.2.24/24` | `sftp;webdav` |
| 105 | `baikal` | `ct/baikal.sh` | 1 | 128 | 128 | `local-lvm` 4G | `vmbr0` `192.0.2.39/24` | `caldav;carddav` |
| 106 | `ntfy` | `ct/ntfy.sh` | 1 | 128 | 128 | `local-lvm` 2G | `vmbr0` `192.0.2.38/24` | `notification` |
| 200 | `haos` (VM) | `vm/haos-vm.sh` | 2 | 4096 | n/a | `local-lvm` 32G `scsi0` + 4M EFI | `vmbr0` DHCP, no static IPv4 | `automation;home` |
| 201 | `agents` (`compute-alt`) | `ct/hermesagent.sh` | 6 | 6144 | 2048 | `local-lvm` 16G | `vmbr0` `192.0.2.25/24` | `ai;automation` |
| 202 | `llama-server` | no `ct/llama-server.sh` in the current catalog | 4 | 2048 | 0 | `local-lvm` 16G | `vmbr0` `192.0.2.26/24` | `ai` |
| 203 | `navidrome` | `ct/navidrome.sh` | 2 | 256 | 256 | `local-lvm` 8G | `vmbr0` `192.0.2.32/24` | `music` |
| 204 | `immich` | `ct/immich.sh` | 4 | 6144 | 2048 | `local-lvm` 32G | `vmbr0` `192.0.2.33/24` | `ai;photos` |
| 205 | `web-extract`, formerly `overleaf` | no `ct/overleaf.sh` in the current catalog; current purpose `TODO` | 2 | 4096 | 512 | `local-lvm` 16G | `vmbr0` `192.0.2.27/24` | `ai` |
| 206 | `convertx` | `ct/convertx.sh` | 2 | 512 | 512 | `local-lvm` 12G | `vmbr0` `192.0.2.34/24` | `file-processing` |
| 207 | `docker-gpu` | `TODO: confirm provenance` | 6 | 6144 | 2048 | `local-lvm` 64G | `vmbr0` `192.0.2.35/24` | `ai;file-processing` |
| 208 | `suwayomi` | no `ct/suwayomi.sh` in the current catalog | 2 | 1024 | 1024 | `local-lvm` 12G | `vmbr0` `192.0.2.36/24` | `entertainment;manga` |
| 209 | `searxng` | `ct/searxng.sh` | 2 | 128 | 128 | `local-lvm` 8G | `vmbr0` `192.0.2.28/24` | `search` |
| 210 | `trilium` | `ct/trilium.sh` | 1 | 512 | 512 | `local-lvm` 4G | `vmbr0` `192.0.2.37/24` | `notes` |

The script version each guest was built from is not tracked upstream and cannot be recovered after the fact. `TODO: record the install date per guest if it matters for a rebuild.`

### VM 200 (`haos`)

QEMU guests carry fields that LXC does not, so an import needs all of these:

| Field | Live value |
| --- | --- |
| `machine` | `q35` |
| `bios` | `ovmf` |
| EFI disk | `efidisk0` on `local-lvm`, `efitype=4m`, 4M |
| System disk | `scsi0` on `local-lvm`, 32G, `discard=on,ssd=1`, `scsihw=virtio-scsi-pci` |
| NIC | `net0` virtio on `vmbr0`, DHCP with no `ip=` set |
| Console | `serial0=socket` |
| Guest agent | `agent=enabled=1` |
| Other | `ostype=l26`, `cpu=host`, `balloon=2048`, `onboot=1`, `usb0=host=0665:5161` |

### The description field is the installer's HTML banner

Every guest's Proxmox `description` is the community-scripts HTML banner, with logo, `<App> LXC` heading and donation and script links, written by the installer. An import has to keep it verbatim or every `tofu plan` reports drift. Replacing the banner with a one-line status comment is a write to the guest config, which needs `TerraformConfig` and is out of scope for the read-only import baseline.

### Read-only provenance capture

These commands are for a human on `F4DCA-PG15`. The agent uses the Proxmox REST API with the `terraform@pve!provider` token instead.

```bash
pct list
pct config <vmid>            # per guest: cores, memory, swap, rootfs, mpX, net0, features, tags
qm config <vmid>             # VM 200
cat /etc/pve/storage.cfg     # storage IDs, types, content lists, paths
cat /etc/pve/user.cfg        # token identity and ACL metadata, no secrets
```

The operator calls the host `pve`, but API paths use `/nodes/F4DCA-PG15/...`.

## Host directories and bind mounts

Bind mounts are host paths rather than storage volumes. A guest config records the path, and reinstalling a community script does not recreate it. A guest restored without its mount starts with an empty directory, and Docker or Compose stacks then write into it. Every path below lives under `/mnt/hdd`, the HDD exported as `local-hdd` with content `images,rootdir`. That HDD must be mounted before these guests start.

| Host path | Guest | Mount point in guest |
| --- | --- | --- |
| `/mnt/hdd/syncthing` | 103 `syncthing` | `/mnt/hdd/syncthing` |
| `/mnt/hdd/sftpgo` | 104 `sftpgo` | `/mnt/hdd/sftpgo` |
| `/mnt/hdd/agents` | 201 `agents` | `/mnt/hdd/agents` |
| `/mnt/hdd/syncthing/Music` | 203 `navidrome` | `/mnt/hdd/syncthing/Music` |
| `/mnt/hdd/immich/immich-lxc` | 204 `immich` | `/mnt/hdd/immich` |
| `/mnt/hdd/immich/external-libraries` | 204 `immich` | `/mnt/hdd/external-libraries` |
| `/mnt/hdd/syncthing/WhatsApp/Media/WhatsApp Images` | 204 `immich` | `/mnt/hdd/external-libraries/whatsapp/WhatsApp Images` |
| `/mnt/hdd/syncthing/WhatsApp/Media/WhatsApp Video` | 204 `immich` | `/mnt/hdd/external-libraries/whatsapp/WhatsApp Video` |
| `/mnt/hdd/suwayomi` | 208 `suwayomi` | `/mnt/hdd/suwayomi` |

The live entries use `mp0` through `mp3` with a plain host `path` and `mp=`, with no `size`, `ro` or `backup` flags. The guest config therefore does not include the mount contents in the backup job, so treat the host directory as the only copy and back it up out of band. CT 201's `mp0` is `/mnt/hdd/agents` since the container came back into service on 2026-11-28; the earlier `hermes-agent`, `sftpgo` and `Documents` mounts were dropped. Recreate the mounts before an import, since a mismatched or absent `mpX` produces drift or a start failure.

## In-guest service notes

These do not belong in OpenTofu state and an import does not recreate them. They are recorded here so a rebuild has the missing pieces.

### CT 202: `llama-server`

- Debian container serving a llama.cpp embedding model.
- One direct systemd unit, `/etc/systemd/system/llama-server-embedding.service`. The operator edits it directly; there are no drop-ins and no apply-config scripts.
- `Description=llama.cpp Qwen3-Embedding-0.6B Server`, runs as `llama-server:llama-server`, `WantedBy=multi-user.target`, `Restart=on-failure`.
- `ExecStart=/home/llama-server/.local/bin/llama serve` with `--model /home/llama-server/models/Qwen3-Embedding-0.6B-Q8_0.gguf`, `--host 0.0.0.0`, `--port 10802`, `--ctx-size 4096`, `--gpu-layers 99`, `--embedding`, `--pooling last`, `--sleep-idle-seconds 120`, `--parallel 1`.
- `Environment=HOME=/home/llama-server`, `Nice=10`, `LimitNOFILE=65536`.
- Verified running on 2026-11-10 with the listener on `:10802`.

### CT 203: `navidrome`

- Docker containers: `navidrome` from `deluan/navidrome:latest` on `:4533` and `explo` from `ghcr.io/lumepart/explo:latest` on `:7288`.
- Library: `/mnt/hdd/syncthing/Music` inside the container at the same path.

### CT 207 and CT 208

CT 207's hostname is `docker-gpu`, and its community-script provenance stays unknown. On 2026-11-10 it ran four containers:

| Container | Image | Port |
| --- | --- | --- |
| `immich_machine_learning` | `ghcr.io/immich-app/immich-machine-learning:release-cuda` | `:3003` |
| `snapotter-SnapOtter-1` | `snapotter/snapotter:latest` | `:1349` |
| `snapotter-postgres-1` | `postgres:17-alpine` | `5432/tcp`, not published |
| `snapotter-redis-1` | `redis:8-alpine` | `6379/tcp`, not published |

CT 207's `immich_machine_learning` remains running (operator, 2026-11-10); the X99A container was the one being stopped. Both guests run Docker Engine inside LXC with applications defined by Compose files. The Compose path and project directory are `TODO`: confirm whether it is `/opt/<app>/docker-compose.yml`, `/root/<app>/compose.yaml` or somewhere else. Record the image and pinned tag, published port, bind mounts, `.env` key names without values and restart policy per app.

Capture commands, run by a human inside the container:

```bash
docker compose ls
docker compose -f <path> config      # redact secret values before committing
docker ps --format '{{.Names}}\t{{.Ports}}'
```

Published ports are `:3003` and `:1349`. PostgreSQL and Redis stay internal.

## Host-side changes this repo does not manage

Storage definitions, bridges and datastore content lists are edited on the host or through the API, then documented here. If `F4DCA-PG15` is rebuilt, re-add them before `tofu plan`; a missing storage reports as drift that is really host setup.

| Storage | Type | Backing | Content |
| --- | --- | --- | --- |
| `local` | `dir` | `/var/lib/vz` | `vztmpl,iso,backup,import` |
| `local-lvm` | `lvmthin` | `pve/data` | `rootdir,images` |
| `local-hdd` | `dir` | `/mnt/hdd` | `images,rootdir` |
| `x99a-pbs` | `pbs` | `192.0.2.21`, datastore `pg15` | `backup` |
| `dv6-pbs` | `pbs` | `100.64.1.11`, datastore `pg15` | `backup` |

The PBS server is exposed as `x99a-pbs`. There are no SDN vnets or zones, so `vmbr0` is a plain Linux bridge at `192.0.2.10/24` with gateway `192.0.2.1`, `nic0` active and `nic1` plus `wlo1` unused. Bridge and storage setup is host configuration, not OpenTofu state. See [network.md](network.md) for the host and proxy records.
