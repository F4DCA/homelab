# Offsite node dv6

`F4DCA-dv6` holds the offsite copy of the lab. It terminates the NetBird tunnel, accepts Proxmox backups from `F4DCA-PG15` through the `dv6-pbs` storage, runs its own resolver and Incus guests, and hosts the `agents` authoring container. OpenTofu does not manage this machine.

dv6 runs continuously and is not rebuilt during normal operation (operator, 2026-11-15). The state rule is about a single writer rather than host availability: run `tofu plan` and `tofu apply` in whichever clone holds `terraform.tfstate`, normally the authoring clone in the `agents-dv6` guest or the copy in `~/f4-infra` on dv6 itself. Move state only through the SOPS-encrypted snapshot described in `AGENTS.md`.

Sections 1 through 4 were read on 2026-11-07, checked in the root audit on 2026-11-10 and re-read on 2026-11-28 with `scripts/host-layout.sh` as root. That pass covers the kernel, disks, both Incus pools, five guests, PBS 4.2.9 with its datastore and jobs, the restic script and the network. Anything unreadable without root is marked `TODO: operator to confirm` and is not stated as fact.

## 1. Identity and access

| Item | Value |
| --- | --- |
| Hostname | `F4DCA-dv6` |
| OS | Debian GNU/Linux 13 (trixie) |
| Kernel | `6.12.107+deb13-amd64` at the first audit, `6.12.115+deb13.1-amd64` at the 2026-11-28 capture |
| CPU | Intel Core i7-2720QM, 4 cores / 8 threads (`nproc` reports 8) |
| RAM | 16 GB |
| NetBird | `100.64.1.11/16` on `wt0`, FQDN `operator-dv6.example.net` |
| Advertised networks | `0.0.0.0/0` and `::/0` for exit-node capability; selected route `192.0.2.0/24` through `61-Subnets` |
| LAN | `198.51.100.10/24` on `eno1` |
| NetBird version | `0.82.0` through `netbird.service` |
| Hardware | HP Pavilion dv6 Notebook PC, serial `5CH1281Z50`, BIOS F.13 (2011-04-25) |
| Root filesystem | LVM `/dev/mapper/F4DCA--dv6--vg-root`, ext4, 110G total, 37G used, 68G free, on an ORICO 119.2G `/dev/sda` |
| Boot / swap | `/dev/sda1` ext4 943M at `/boot`; `F4DCA-dv6-vg-swap_1` 6G |
| Data disk | `/dev/sdb1` ext4, Toshiba `MK1059GSM` 931.5G, mounted `/mnt/hdd` with 540G used and 330G free |
| Incus pool images | `loop0` 40G btrfs at `/var/lib/incus/storage-pools/btrfs-ssd`, 24G used; `loop1` 256G btrfs at `/mnt/hdd/incus/btrfs-pool`, 20G used, backed by `/mnt/hdd/incus/incus-btrfs.img` |

SSH goes through the jump host, never directly:

```bash
ssh dv6     # HostName 100.64.1.11, User hermes
```

The 2026-11-10 audit ran as root and included SMART and firewall rules. Both disks report SMART PASSED. The `dv6` entry in `~/.ssh/config` is the contract, and every command in this repo uses the alias. The old `netbird-jump` account on CT 100 was used by CT 201 before the authoring work moved to dv6 and is no longer used.

## 2. Services

| Service | Unit / listener | Verified state |
|---|---|---|
| Proxmox Backup Server | `proxmox-backup.service` and `proxmox-backup-proxy.service`, `:8007` | PBS 4.2.9, both running; consumed by `F4DCA-PG15` as storage `dv6-pbs` |
| PBS datastore | `datastore: pg15`, path `/mnt/hdd/pbs`, `gc-schedule sat 18:15`, `notification-mode notification-system` | read from `/etc/proxmox-backup/datastore.cfg` on 2026-11-28 |
| PBS jobs | verify `v-355e8a1a-41ba` daily 04:00 with `ignore-verified 1` and `outdated-after 30`; prune `default-pg15-…` daily with `keep-daily 7 keep-weekly 4 keep-monthly 12 keep-yearly 2` | this is the datastore's real retention. `keep-all=1` in `storage.cfg` only stops PVE from pruning |
| Pi-hole FTL | `pihole-FTL.service` v6, web `:80` and `:443`, DNS `:53` | running; offsite resolver with unbound |
| unbound | `unbound.service`, `127.0.0.1:5335` | running; DoT upstream, `example.net` local zone |
| Incus | `incus.service`, version 6.0.4 | running; five containers: `agents`, `karakeep`, `mcp`, `overleaf`, `routefinder` |
| Incus storage | `btrfs-ssd` (40G loop image, 24G used, hosts `agents`) and `btrfs-hdd` (256G loop image on `/mnt/hdd`, 20G used, hosts the other four) | both btrfs; the older `default` and `ssd` pool names are gone |
| Thermal / Tailscale helpers | `cpu-thermal-clamp.service`, `tailscale-gro.service` | custom units in `/etc/systemd/system`, present on 2026-11-28; `tailscale-gro` purpose `TODO` |
| Syncthing | `syncthing@operator.service`, GUI `:8384` | running; `/mnt/hdd/syncthing` exists, owned by `operator:operator` |
| restic | `restic-containers.timer`, daily 00:30 | enabled; the service runs `/usr/local/bin/restic-containers.sh` |
| NetBird | `netbird.service`, 0.82.0 | running; management and signal connected, relays 4/4, peers 5/10, networks `0.0.0.0/0`, `198.51.100.0/24` and `::/0` |
| wpa_supplicant | `wpa_supplicant.service` | running; the host has a Wi-Fi interface |
| Podman | version 5.4.2 | installed with no containers and no quadlets |
| smartd | `smartd.service` | running; publishes to ntfy topic `smartd-dv6` |

Read-only check:

```bash
ssh dv6 'hostnamectl; df -h / /mnt/hdd; ss -tln | grep -E ":(8007|8384) ";
         systemctl is-active proxmox-backup.service proxmox-backup-proxy.service \
           syncthing@operator.service netbird.service;
         podman ps -a'
```

### Pi-hole and unbound

Pi-hole FTL and unbound are the offsite resolver pair. Pi-hole resolves the whole `198.51.100.0/24` LAN, and unbound listens on `127.0.0.1:5335`, resolves `example.net` locally and forwards over DoT. The Pi-hole web UI is on `:80` and `:443`.

A query from `agents-dv6` is not an external offsite-client test. That container runs on the same host and reaches the resolver over the Incus bridge.

### Incus guests

Five containers on dv6 carry work that used to live on PG15. All were running at the 2026-11-28 capture.

| Guest | Address | Pool | Memory at capture | Role |
| --- | --- | --- | --- | --- |
| `agents` (`agents-dv6`) | `198.51.100.11`, NetBird `100.64.1.12` | `btrfs-ssd` | 7.76 GiB | Authoring container, SSH 22, one snapshot. This checkout is at `/mnt/hdd/agents/workspace/f4-infra`. |
| `karakeep` | `198.51.100.15` | `btrfs-hdd` | 1.16 GiB | Bookmark manager; archives on the 931.5G data disk |
| `mcp` | `198.51.100.14` | `btrfs-hdd` | 243 MiB | Firecrawl MCP server |
| `overleaf` | `198.51.100.13`, Docker `172.17.0.1` and `172.18.0.1` | `btrfs-hdd` | 2.18 GiB | Overleaf on `:7777`, public through the Cloudflare tunnel |
| `routefinder` | `198.51.100.12` | `btrfs-hdd` | 593 MiB | Route search for Jabodetabek public transport on `:8000`. SSH answered; no other web listener was found |

Addresses on this LAN come from the host's Incus DHCP and move. They were unchanged on 2026-11-28 and differed from the four-guest record of 2026-11-15, which had `agents` at `.25` and `karakeep` at `.34`. Reverse lookups for the whole `/24` answer from the host's Pi-hole, the quick way to recheck the mapping.

`/dev/sdb1` is mounted at `/mnt/hdd` and also holds the 256G loop image at `/mnt/hdd/incus/incus-btrfs.img`, mounted as `btrfs-hdd` at `/mnt/hdd/incus/btrfs-pool`. Guest disks and the PBS datastore therefore share one physical disk. `agents` binds `/mnt/hdd/agents` for its workspace, and `df` inside the container still reports the parent device totals.

| Pool | Backing | Size | Used | Hosts |
| --- | --- | --- | --- | --- |
| `btrfs-ssd` | `loop0`, `/var/lib/incus/storage-pools/btrfs-ssd` | 40G | 24G | `agents` |
| `btrfs-hdd` | `loop1` from `/mnt/hdd/incus/incus-btrfs.img`, mounted at `/mnt/hdd/incus/btrfs-pool` | 256G | 20G | `karakeep`, `mcp`, `overleaf`, `routefinder` |

The fstab entry for the loop mount is:

```
/mnt/hdd/incus/incus-btrfs.img /mnt/hdd/incus/btrfs-pool btrfs loop,compress=zstd,noatime,nofail,x-systemd.requires-mounts-for=/mnt/hdd
```

### Karakeep

`karakeep` at `198.51.100.15` runs Debian 13 with 2 vCPU, 4 GiB and its rootfs on `btrfs-hdd`. It is a self-hosted bookmark manager with full-text search, page archiving and LLM tagging. Installation used the community-scripts Incus backend, the same `ct/` scripts as Proxmox VE, with no Docker inside the guest.

| Path | Contents |
| --- | --- |
| `/opt/karakeep` | application, three `pnpm build` outputs and `node_modules` at 3.2 GB |
| `/opt/karakeep_data` | `db.db` (SQLite with WAL) and `queue.db` |
| `/etc/karakeep/karakeep.env` | configuration, mode 600, holds the secrets |
| `/mnt/hdd/karakeep` | archives, screenshots, PDFs and the OCR cache: a disk device on `/dev/sdb1[/karakeep]`, idmapped with `shift=true`, so container root writes as an unprivileged host uid |

`karakeep-web` listens on `:3000` on all interfaces, `karakeep-workers` runs alongside it, `karakeep-browser` has Chromium on `:9222` on loopback and `meilisearch` listens on `:7700` on loopback. All four units are enabled and run as root. Chromium uses `--no-sandbox`, so the container is the security boundary rather than a user account. The update path in `ct/karakeep.sh` rebuilds as root and runs `pnpm migrate` against `DATA_DIR` as root, which is why a dedicated user would need a `chown -R` after every update.

The container's default gateway is `198.51.100.1`, which knows nothing about the mesh. Two static routes through the dv6 host fix that, persisted in `/etc/systemd/network/eth0.network.d/10-lab-routes.conf` with networkd, since ifupdown is not installed:

```ini
[Route]
Destination=192.0.2.0/24
Gateway=198.51.100.10

[Route]
Destination=100.64.0.0/16
Gateway=198.51.100.10
```

Tagging and image tagging use X99A's Strata endpoint at `http://100.64.0.13:8080/v1`, currently the Atomic AD-Q6_K model with 524288-token context and an API key. Semantic search uses the embedding server in PG15's CT 202 at `http://192.0.2.26:10802/v1` with `Qwen3-Embedding-0.6B-Q8_0` and 1024 dimensions. Signups are disabled and the instance has one account.

`https://karakeep.example.net` forwards through an NPM proxy host on CT 101 to `http://198.51.100.15:3000` over the mesh, using the existing `*.example.net` certificate from Let's Encrypt through the Cloudflare DNS challenge. The DNS record is DNS-only, pointing at `192.0.2.23`, so the service is not in the Cloudflare tunnel and is not on the public internet. `NEXTAUTH_URL` uses the HTTPS name, which makes the session cookie secure only; logging in over plain HTTP at `198.51.100.15:3000` no longer works by design.

### Firecrawl MCP server

`mcp` at `198.51.100.14` runs Debian 13, SSH 22 and one service with no web UI: `firecrawl-fastmcp` 3.41.0 on `:3000`, backed by Firecrawl Local. An `initialize` request to `http://198.51.100.14:3000/mcp` reports `serverInfo {"name":"firecrawl-fastmcp","version":"3.41.0"}` and lists 34 tools, including scrape, map, search, crawl, monitors, structured research and the `alexandria_*` library tools.

Two transports are mounted: streamable HTTP at `/mcp`, where `GET` answers 405 so it is POST only, and SSE at `/sse`, which opens a session and returns a `/messages?sessionId=…` endpoint. Health probes are `/health` returning `ok`, `/ready` returning `{"ok":true}` and `/ping` returning `pong`. Every other path returns 404.

The authoring container registers it as the MCP server `firecrawl`. A 2026-11-19 note recorded it as unauthenticated and reachable only from that container, then at `198.51.100.16`; the restriction named the container's old address, which is now `.36`.

### restic

`restic-containers.timer` runs daily at 00:30 and drives `/usr/local/bin/restic-containers.sh`. The script was rewritten after the 2026-11-10 capture, and the 2026-11-28 capture shows the new version. It exits early unless `/mnt/hdd/incus/btrfs-pool` is mounted, walks `incus list`, and for each container deletes any leftover `restic` snapshot, creates a fresh one, backs it up with `restic backup … --tag incus`, then removes the snapshot under a `trap`. After that it backs up `/mnt/hdd/agents` and `/mnt/hdd/karakeep` and prunes with `--keep-daily 7 --keep-weekly 4 --keep-monthly 12`. No container is stopped during the job now.

The destination is SFTPGo on PG15 rather than X99A:

```
RESTIC_REPOSITORY=sftp://restic@192.0.2.24:2022//
RESTIC_PASSWORD_FILE=/etc/restic-password
RESTIC_CACHE_DIR=/var/cache/restic
```

dv6 therefore writes into the same SFTPGo tree as the PG15 bind backup over `:2022`. The paths differ from PG15's `restic-binds.sh` repository at `sftp:restic@192.0.2.20:/mnt/pool/restic-backups`. The verbatim copy under `configs/verbatim/dv6/` still shows the older 2026-11-10 script and needs refreshing from this capture. `restic-agents.timer` remains in `not-found` state after the rename.

### PBS

dv6 runs Proxmox Backup Server on `:8007` and exposes datastore `pg15`. `F4DCA-PG15` mounts it as PBS storage `dv6-pbs` with type `pbs`, content `backup`, `shared=1`, `root@pam`, `prune-backups: keep-all=1` and `server=100.64.1.11`, and sends guest backups over the mesh. On 2026-11-28 the datastore held 330G free of 916G, ran `gc` Saturday at 18:15 and used the PBS-side prune job for real retention: daily with 7 daily, 4 weekly, 12 monthly and 2 yearly keeps. `keep-all=1` on PG15 only stops PVE from pruning.

The fingerprint pinned by PG15 is:

```
<mac>:<mac>:<mac>:<mac>:<mac>:c4:0a
```

It differs from `x99a-pbs`, which pins `7f:b7:55:b4:…`. On-disk path, retention beyond `keep-all`, verification schedule and key material are defined on dv6 and are not visible to the `hermes` account:

`TODO: operator to confirm` with root access on dv6:

```bash
proxmox-backup-manager datastore list
cat /etc/proxmox-backup/datastore.cfg
proxmox-backup-manager cert info
```

### Syncthing

`syncthing@operator.service` runs Syncthing as the `operator` system user with its GUI on `:8384`. A `/mnt/hdd/syncthing` directory owned by `operator:operator` exists; whether it is the configured data folder is `TODO`.

`TODO: operator to confirm`: folder list, devices and whether the GUI is reachable from the LAN, the mesh or both:

```bash
sudo systemctl cat syncthing@operator.service
sudo -u operator syncthing --paths
sudo -u operator ls -la /mnt/hdd/syncthing
```

### Podman

Podman 5.4.2 is present and unused as of 2026-11-10. `podman ps -a` is empty, `/etc/containers/systemd/users/` is empty and there is no per-user quadlet directory for `hermes`.

`TODO: operator to confirm`: the intended rootless quadlets for Uptime-Kuma, Gotify and Navidrome are not installed. Do not assume their ports, volumes or unit names. Record the unit files and paths when they are added.

## 3. OpenTofu runner layout

| Item | Value |
|---|---|
| Repo checkout | `~/f4-infra` at `/home/hermes/f4-infra`, target of `git push dv6 main` |
| Toolchain | pinned in `mise.toml`, installed by `./scripts/bootstrap.sh`; shims for `tofu`, `sops`, `age`, `tflint` and `terraform-docs` under `~/.local/share/mise/shims`, `mise` at `~/.local/bin/mise` |
| State | `terraform.tfstate` on local disk, gitignored and never committed |
| Portable snapshot | `secrets/terraform.tfstate.sops.json`, SOPS-encrypted and committed |
| SOPS identity | path configured by `SOPS_AGE_KEY_FILE` in `mise.toml`; the private key never enters git |
| API credentials | decrypted from `secrets/proxmox.sops.env` only while a command runs |

Provision a fresh machine:

```bash
ssh dv6 'cd ~/f4-infra && ./scripts/bootstrap.sh'
```

Run stateful commands on dv6 while it is reachable, with the mise shims on `PATH`. During maintenance, run the same commands in the clone that holds `terraform.tfstate`, normally the `agents-dv6` guest. The commands are identical; only the host changes.

```bash
# format / validate / lint
ssh dv6 'export PATH="$HOME/.local/share/mise/shims:$HOME/.local/bin:$PATH"; cd ~/f4-infra && tofu fmt -check -recursive && tofu validate && tflint'

# plan, then review it before applying
ssh dv6 'export PATH="$HOME/.local/share/mise/shims:$HOME/.local/bin:$PATH"; cd ~/f4-infra && sops exec-env secrets/proxmox.sops.env "tofu plan -out=tfplan"'

# apply the reviewed plan only
ssh dv6 'export PATH="$HOME/.local/share/mise/shims:$HOME/.local/bin:$PATH"; cd ~/f4-infra && sops exec-env secrets/proxmox.sops.env "tofu apply tfplan"'

# snapshot state into the committed ciphertext, refresh generated docs
ssh dv6 'export PATH="$HOME/.local/share/mise/shims:$HOME/.local/bin:$PATH"; cd ~/f4-infra && sops --encrypt --input-type json --output-type json terraform.tfstate > secrets/terraform.tfstate.sops.json'
ssh dv6 'export PATH="$HOME/.local/share/mise/shims:$HOME/.local/bin:$PATH"; cd ~/f4-infra && terraform-docs markdown table . > docs/terraform.md'
```

The rules from `AGENTS.md` apply here as well: `tofu apply` only with the reviewed `tfplan`, no bare apply, no plaintext state or plan in git, and a working tree synced before planning (`git pull` on dv6 or `git push dv6 main` from the authoring clone). Otherwise the plan describes the wrong code.

## 4. Reachability and routing

- dv6 reaches the lab over NetBird on `wt0` at `100.64.1.0/16` and reaches `192.0.2.0/24` through the selected `61-Subnets` route.
- `routefinder` at `198.51.100.12` accepts inbound traffic because dv6 advertises `198.51.100.0/24`, but it cannot start traffic beyond that LAN. `overleaf` at `198.51.100.13` is public through the Cloudflare tunnel.
- NetBird reports `0.0.0.0/0` and `::/0` on this peer, so dv6 has exit-node capability. IPv4 forwarding is enabled (`net.ipv4.ip_forward = 1`) along with IPv6 forwarding (`net.ipv6.conf.all.forwarding = 1`). `TODO: operator to confirm` whether any peer selects dv6 as its exit node.
- PG15 reaches `:8007` through the tunnel for backups. No WAN port is published.

## 5. TODO: operator to confirm

- [x] PBS datastore path `/mnt/hdd/pbs`, retention from the prune job at 7/4/12/2, verify daily 04:00 with `outdated-after 30`, and `gc` Saturday 18:15. Datastore name is `pg15`.
- [ ] PBS encryption key material is still not recorded.
- [x] PBS fingerprint for `dv6-pbs` is recorded in section 2.
- [ ] Syncthing folders and sharing policy.
- [ ] Rootless Podman quadlets for Uptime-Kuma, Gotify and Navidrome are not installed. Record units, ports and volumes when they are added.
- [ ] Whether any peer uses dv6 as its NetBird exit node.
- [ ] `routefinder` at `198.51.100.12`: the web interface, if any, and how route data reaches it. Overleaf is on `:7777`. Tracked in [machines.md](machines.md#open-items).
- [x] Firewall policy on dv6: the 2026-11-10 root audit captured the NetBird nftables chains. There is no separate UFW or firewalld ruleset.
- [x] Pi-hole serves the offsite LAN. A query from `agents-dv6` is not a valid external-client test because that container runs on the same host.
- [ ] Swap, monitoring and log retention beyond the defaults, including the 6G swap LV in the root volume group.
