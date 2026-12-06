# Offsite node `dv6`

`F4DCA-dv6` is the offsite half of the lab: it terminates the NetBird tunnel and accepts
Proxmox backups from `F4DCA-PG15` over the `dv6-pbs` storage. It is the **preferred** place
where `tofu plan` / `tofu apply` run against real state, and the host of the `agents`
authoring container. It is not managed by OpenTofu.

`dv6` is a 24/7 node and is not rebuilt as part of normal operation (operator, 2026-11-15).
The state rule is about a single writer, not about the host disappearing: run `tofu plan` /
`tofu apply` in whichever clone currently holds `terraform.tfstate`, normally the authoring
clone in the `agents-dv6` Incus guest on dv6 itself or the copy in `~/f4-infra` on the host.
Move state only through the SOPS-encrypted snapshot (see `AGENTS.md` → *Offsite execution
node*).

§1 to §4 were read on 2026-11-07, rechecked in the root audit on 2026-11-10, and re-read on
2026-11-28 with `scripts/host-layout.sh` run as root on dv6 — that pass covers the kernel, the
disks, both Incus pools, the five guests, PBS 4.2.9 with its datastore and jobs, the restic
script and the network. Anything that could not be read without root is listed as
`TODO: operator to confirm` and is not stated as fact.

## 1. Identity and access

| Item | Value |
|---|---|
| Hostname | `F4DCA-dv6` |
| OS | Debian GNU/Linux 13 (trixie) |
| Kernel | `6.12.107+deb13-amd64` |
| CPU | Intel Core i7-2720QM, 4 cores / 8 threads (`nproc` reports 8) |
| RAM | 16 GB |
| NetBird address | `100.64.1.11/16` on `wt0` |
| NetBird FQDN | `operator-dv6.example.net` |
| LAN address | `198.51.100.10/24` on `eno1` |
| NetBird version | `0.82.0` (`netbird.service`) |
| Advertised networks | `0.0.0.0/0`, `::/0` (exit-node capability); selected route `192.0.2.0/24` via `61-Subnets` |
| Hardware | HP Pavilion dv6 Notebook PC, serial `5CH1281Z50`, BIOS F.13 (2011-04-25) |
| Kernel | `6.12.115+deb13.1-amd64` |
| Root filesystem | LVM `/dev/mapper/F4DCA--dv6--vg-root`, ext4, 110G total, 37G used, **68G free**, on an ORICO 119.2G `/dev/sda` (`MQ24A82904173`) |
| Boot / swap | `/dev/sda1` ext4 943M at `/boot`; `F4DCA-dv6-vg-swap_1` 6G |
| Data disk | `/dev/sdb1` ext4, Toshiba `MK1059GSM` 931.5G (`<serial>`), mounted `/mnt/hdd` (540G used, 330G free, 63%) |
| Incus pool images | `loop0` 40G btrfs at `/var/lib/incus/storage-pools/btrfs-ssd` (24G used); `loop1` 256G btrfs at `/mnt/hdd/incus/btrfs-pool` (20G used), from `/mnt/hdd/incus/incus-btrfs.img` |

SSH access goes through the jump host, never directly:

```bash
ssh dv6     # HostName 100.64.1.11, User hermes
```

The 2026-11-10 audit ran as root, so SMART and the firewall ruleset are included. Both disks report SMART PASSED.

The `dv6` entry in `~/.ssh/config` is the contract; every command in this repo uses the
alias. The old `netbird-jump` account lived on CT 100 (`192.0.2.2`) and was used by
CT 201 before that work moved to dv6. It is not used now. See
[architecture.md](architecture.md) and [network.md](network.md).

## 2. Services

| Service | Unit / listener | Verified state |
|---|---|---|
| Proxmox Backup Server | `proxmox-backup.service` + `proxmox-backup-proxy.service`, listening `:8007` | PBS 4.2.9, both `active (running)`; consumed by `F4DCA-PG15` as storage `dv6-pbs` |
| PBS datastore | `datastore: pg15`, `path /mnt/hdd/pbs`, `gc-schedule sat 18:15`, `notification-mode notification-system` | verified from `/etc/proxmox-backup/datastore.cfg` on 2026-11-28 |
| PBS jobs | verify `v-355e8a1a-41ba` daily 04:00 (`ignore-verified 1`, `outdated-after 30`); prune `default-pg15-…` daily with `keep-daily 7 keep-weekly 4 keep-monthly 12 keep-yearly 2` | this is the real retention on the dv6 datastore; `keep-all=1` in `storage.cfg` only stops PVE from pruning |
| Pi-hole FTL | `pihole-FTL.service`, v6; web `:80`/`:443`, DNS `:53` | `active (running)`; offsite resolver pair with unbound; see [Pi-hole and unbound](#pi-hole-and-unbound) |
| unbound | `unbound.service`, `127.0.0.1:5335` | `active (running)`; DoT upstream, `example.net` local zone |
| Incus | `incus.service` | Incus 6.0.4, `active (running)`; five containers: `agents`, `karakeep`, `mcp`, `overleaf`, `routefinder` |
| Incus storage | pools `btrfs-ssd` (40G loop image, 24G used, hosts `agents`) and `btrfs-hdd` (256G loop image on `/mnt/hdd`, 20G used, hosts `karakeep`, `mcp`, `overleaf`, `routefinder`) | both `btrfs`; the older `default`/`ssd` pool names are gone |
| Thermal / Tailscale helpers | `cpu-thermal-clamp.service`, `tailscale-gro.service` | custom units in `/etc/systemd/system`, present on 2026-11-28 |
| Syncthing | `syncthing@operator.service`, GUI `:8384` | `active (running)`; `/mnt/hdd/syncthing` exists (owner `operator:operator`) |
| restic | `restic-containers.timer`, daily 00:30 | enabled; `restic-containers.service` runs `/usr/local/bin/restic-containers.sh` |
| NetBird | `netbird.service` | `active (running)`, 0.82.0, management + signal connected, relays 4/4, peers 5/10; networks `0.0.0.0/0`, `198.51.100.0/24`, `::/0` |
| wpa_supplicant | `wpa_supplicant.service` | `active (running)`; the host has a Wi-Fi interface |
| Podman | `podman version 5.4.2` | installed; no containers, no quadlets installed |
| smartd | `smartd.service` | `active (running)`; publishes to ntfy topic `smartd-dv6` (see [services.md](services.md#notifications)) |

Read-only check:

```bash
ssh dv6 'hostnamectl; df -h / /mnt/hdd; ss -tln | grep -E ":(8007|8384) ";
         systemctl is-active proxmox-backup.service proxmox-backup-proxy.service \
           syncthing@operator.service netbird.service;
         podman ps -a'
```

### Pi-hole and unbound

Pi-hole FTL and unbound are the offsite resolver pair. Pi-hole is the resolver for the
whole offsite LAN (`198.51.100.0/24`). unbound listens on `127.0.0.1:5335`, resolves
`example.net` locally and forwards over DoT. The Pi-hole web UI is on `:80` and `:443`.

The `agents-dv6` container is an Incus guest on the same host, so a DNS query from it is
not an external offsite-client test: it reaches the host over the Incus bridge rather than
the physical offsite LAN.

### Incus guests

`dv6` runs Incus, and five containers on its LAN carry work that used to live on PG15:

| Guest (Incus name) | Address | Pool | Mem (2026-11-28) | Role |
| --- | --- | --- | --- | --- |
| `agents` (docs call it `agents-dv6`) | `198.51.100.11`, NetBird `100.64.1.12` | `btrfs-ssd` | 7.76 GiB | Authoring container, SSH 22, 1 snapshot. This repository is checked out at `/mnt/hdd/agents/workspace/f4-infra`. |
| `karakeep` | `198.51.100.15` | `btrfs-hdd` | 1.16 GiB | Bookmark manager, see [Karakeep](#karakeep). Assets on the 931.5G data disk. |
| `mcp` | `198.51.100.14` | `btrfs-hdd` | 243 MiB | Firecrawl MCP server, see [Firecrawl MCP server](#firecrawl-mcp-server). |
| `overleaf` | `198.51.100.13`, Docker `172.17.0.1` and `172.18.0.1` | `btrfs-hdd` | 2.18 GiB | Overleaf, replaced CT 205 when PG15 ran short of memory, listening on `:7777`; public through the Cloudflare tunnel. |
| `routefinder` | `198.51.100.12` | `btrfs-hdd` | 593 MiB | Route search for Jabodetabek public transport, on `:8000`. SSH answered; no other web listener was found. |

All five were running at the 2026-11-28 capture. Addresses on this LAN come from the host's Incus DHCP and they move: confirmed unchanged on 2026-11-28, and different from the four-guest record of 2026-11-15 (`agents` `.25`, `karakeep` `.34`). Reverse lookups for the whole `/24` answer from the host's Pi-hole, which is the quickest way to re-check the mapping.

`/dev/sdb1` is mounted at `/mnt/hdd` and also carries the 256G loop image `/mnt/hdd/incus/incus-btrfs.img`, which is mounted as `btrfs-hdd` at `/mnt/hdd/incus/btrfs-pool`. The guests' disks and the PBS datastore therefore share one physical disk. `agents` binds `/mnt/hdd/agents` for its workspace; `df` inside the container still reports the parent device totals.

Incus has two pools, both btrfs, both on loop images:

| Pool | Backing | Size | Used | Hosts |
| --- | --- | --- | --- | --- |
| `btrfs-ssd` | `loop0`, `/var/lib/incus/storage-pools/btrfs-ssd` | 40G | 24G | `agents` |
| `btrfs-hdd` | `loop1` = `/mnt/hdd/incus/incus-btrfs.img`, mounted `/mnt/hdd/incus/btrfs-pool` | 256G | 20G | `karakeep`, `mcp`, `overleaf`, `routefinder` |

The earlier `default`/`ssd` pool names are gone; the fstab entry for the loop mount is
`/mnt/hdd/incus/incus-btrfs.img /mnt/hdd/incus/btrfs-pool btrfs loop,compress=zstd,noatime,nofail,x-systemd.requires-mounts-for=/mnt/hdd`.

### Karakeep

`karakeep` (`198.51.100.15`, Debian 13, 2 vCPU, 4 GiB, rootfs on the `btrfs-hdd` pool) is a
self-hosted bookmark manager with full-text search, page archiving and LLM tagging. Installed
natively with the community-scripts Incus backend (`community-scripts/Incus`, same `ct/`
scripts as Proxmox VE); no Docker on this guest.

| Path | Contents |
| --- | --- |
| `/opt/karakeep` | application, three `pnpm build` outputs, `node_modules` (3.2 GB) |
| `/opt/karakeep_data` | `db.db` (SQLite, WAL on) and `queue.db` |
| `/etc/karakeep/karakeep.env` | configuration, mode 600, holds the secrets |
| `/mnt/hdd/karakeep` | archives, screenshots, PDFs and the OCR cache: a disk device on `/dev/sdb1[/karakeep]`, idmapped (`shift=true`), so container root writes as an unprivileged host uid |

Services and ports: `karakeep-web` (`:3000` on all interfaces), `karakeep-workers`,
`karakeep-browser` (Chromium `:9222` loopback), `meilisearch` (`:7700` loopback). All four are
enabled and run as root; Chromium runs with `--no-sandbox`, so the container is the security
boundary rather than the user account. The update path in `ct/karakeep.sh` rebuilds as root and
runs `pnpm migrate` against `DATA_DIR` as root, which is why the units are left as root: a
dedicated user would need a `chown -R` after every update.

Routing: the container's default gateway is the LAN router `192.0.2.254`, which knows nothing
about the mesh, so the lab is unreachable by default. Two static routes via the `dv6` host fix
it, persisted in `/etc/systemd/network/eth0.network.d/10-lab-routes.conf` (networkd, not
`ifupdown`, which is not installed):

```ini
[Route]
Destination=192.0.2.0/24
Gateway=198.51.100.10

[Route]
Destination=100.64.0.0/16
Gateway=198.51.100.10
```

AI wiring: tagging and image tagging use Strata on X99A over the mesh
(`http://100.64.0.13:8080/v1`, model `qwen4-35b-a3b-ud-q6_k_xl`, text and image input, API key required);
semantic search uses the embedding server in CT 202 (`http://192.0.2.26:10802/v1`,
`Qwen3-Embedding-0.6B-Q8_0`, 1024 dimensions). Signups are disabled; the instance has one
account.

Published at `https://karakeep.example.net`: an NPM proxy host on CT 101 forwards to
`http://198.51.100.15:3000` over the mesh, with the existing `*.example.net` certificate
(Let's Encrypt via Cloudflare DNS challenge). The DNS record is a DNS-only A record pointing at
`192.0.2.23`, so the service is not in the Cloudflare tunnel and is not on the public
internet. `NEXTAUTH_URL` is the HTTPS name, which makes the session cookie secure-only: logging
in over the plain `http://198.51.100.15:3000` no longer works, by design.

### Firecrawl MCP server

`mcp` (`198.51.100.14`, Debian 13, SSH 22) runs one service and no web UI: the Firecrawl MCP
server `firecrawl-fastmcp` 3.41.0 on `:3000`, backed by Firecrawl Local. An `initialize`
request against `http://198.51.100.14:3000/mcp` reports
`serverInfo {"name":"firecrawl-fastmcp","version":"3.41.0"}` and lists 34 tools — scrape, map,
search, crawl, monitors, structured research and the `alexandria_*` library tools.

Two transports are mounted: streamable HTTP at `/mcp` (`GET` answers 405, so it is POST-only)
and SSE at `/sse`, which opens a session and answers with a `/messages?sessionId=…` endpoint.
Health probes are `/health` → `ok`, `/ready` → `{"ok":true}` and `/ping` → `pong`; every other
path 404s.

Client side: the authoring container registers it as the MCP server `firecrawl`. The
2026-11-19 note records it as unauthenticated and reachable only from that container, then
`192.0.2.254` — the restriction names the container's address, which is now `.36`.

### restic

`restic-containers.timer` runs daily at 00:30 and drives `/usr/local/bin/restic-containers.sh`.
The script was rewritten after the 2026-11-10 capture, and the 2026-11-28 capture shows the new
version: it exits early unless `/mnt/hdd/incus/btrfs-pool` is mounted, walks `incus list`, and for
each container deletes any leftover `restic` snapshot, creates a fresh one, backs up the
snapshot directory through `restic backup … --tag incus`, then removes the snapshot again under a
`trap`. After the loop it backs up `/mnt/hdd/agents` and `/mnt/hdd/karakeep`, then prunes with
`--keep-daily 7 --keep-weekly 4 --keep-monthly 12`. No container is stopped any more, so the
backup no longer needs the restart dance.

The destination is the SFTPGo on PG15, not X99A directly:

```
RESTIC_REPOSITORY=sftp://restic@192.0.2.24:2022//
RESTIC_PASSWORD_FILE=/etc/restic-password
RESTIC_CACHE_DIR=/var/cache/restic
```

So dv6 writes into the same SFTPGo tree that the PG15 bind backup uses, over `:2022`, and the
two repositories are no longer the same path that PG15's `restic-binds.sh` uses
(`sftp:restic@192.0.2.20:/mnt/pool/restic-backups`). The verbatim copy under
`configs/verbatim/dv6/` still shows the 2026-11-10 script and needs refreshing from this capture.
`restic-agents.timer` remains in `not-found` state, a leftover from the rename.

### PBS

`dv6` runs Proxmox Backup Server on `:8007` and exposes the datastore **`pg15`**. `F4DCA-PG15`
mounts it as the Proxmox storage `dv6-pbs` (type `pbs`, content `backup`, `shared=1`,
`root@pam`, `prune-backups: keep-all=1`, `server=100.64.1.11`) and sends guest backups to it
over the NetBird tunnel. On 2026-11-28 the datastore held **330G free of 916G** (58.9% used), it
runs `gc` on Saturday at 18:15, and its real retention comes from the PBS-side prune job:
daily, `keep-daily 7`, `keep-weekly 4`, `keep-monthly 12`, `keep-yearly 2`. The `keep-all=1` in
`F4DCA-PG15`'s `storage.cfg` only stops PVE from pruning; it does not override the PBS job.

The fingerprint `F4DCA-PG15` pins for this storage is
`<mac>:<mac>:<mac>:<mac>:<mac>:c4:0a`
(distinct from `x99a-pbs`, which pins `7f:b7:55:b4:…`). On-disk path, retention beyond
`keep-all`, verification schedule and encryption key material are defined on `dv6` and are
not visible to the `hermes` account:

`TODO: operator to confirm` (run as root on `dv6`):

```bash
proxmox-backup-manager datastore list
cat /etc/proxmox-backup/datastore.cfg
proxmox-backup-manager cert info
```

### Syncthing

`syncthing@operator.service` runs Syncthing as the `operator` system user with the GUI on
`:8384`. A `/mnt/hdd/syncthing` directory owned by `operator:operator` exists; whether it is
the configured data folder is `TODO`.

`TODO: operator to confirm`: folder list, devices, and whether the GUI is reachable from
LAN, NetBird, or both:

```bash
sudo systemctl cat syncthing@operator.service
sudo -u operator syncthing --paths
sudo -u operator ls -la /mnt/hdd/syncthing
```

### Podman

Podman 5.4.2 is present and unused as of 2026-11-10: `podman ps -a` is empty,
`/etc/containers/systemd/users/` is empty, and there is no per-user quadlet directory
for `hermes`.

`TODO: operator to confirm`: the intended rootless quadlet services (Uptime-Kuma,
Gotify, Navidrome) are **not installed**. Do not assume they exist, their ports, their
volumes, or their unit names. When they are added, record the unit files and their
paths here.

## 3. OpenTofu runner layout

| Item | Value |
|---|---|
| Repo checkout | `~/f4-infra` (`/home/hermes/f4-infra`), target of `git push dv6 main` |
| Toolchain | pinned in `mise.toml`, installed by `./scripts/bootstrap.sh`; verified shims for `tofu`, `sops`, `age`, `tflint`, `terraform-docs` under `~/.local/share/mise/shims`, `mise` at `~/.local/bin/mise` |
| State | `terraform.tfstate` on local disk, gitignored; never committed, never copied into the repo |
| Portable snapshot | `secrets/terraform.tfstate.sops.json` (SOPS-encrypted, committed) |
| SOPS identity | path configured by `SOPS_AGE_KEY_FILE` in `mise.toml`; the private key never enters git |
| API credentials | decrypted from `secrets/proxmox.sops.env` at command time only |

Provision a fresh machine:

```bash
ssh dv6 'cd ~/f4-infra && ./scripts/bootstrap.sh'
```

Run every stateful command on `dv6` while it is reachable, with the mise shims on `PATH`.
When `dv6` is in maintenance, run the same commands in the clone that holds
`terraform.tfstate`, normally the `agents-dv6` guest on the host. The commands are identical,
only the host changes.

```bash
# format / validate / lint
ssh dv6 'export PATH="$HOME/.local/share/mise/shims:$HOME/.local/bin:$PATH"; cd ~/f4-infra && tofu fmt -check -recursive && tofu validate && tflint'

# plan (writes tfplan; the plan must be reviewed before apply)
ssh dv6 'export PATH="$HOME/.local/share/mise/shims:$HOME/.local/bin:$PATH"; cd ~/f4-infra && sops exec-env secrets/proxmox.sops.env "tofu plan -out=tfplan"'

# apply the reviewed plan only
ssh dv6 'export PATH="$HOME/.local/share/mise/shims:$HOME/.local/bin:$PATH"; cd ~/f4-infra && sops exec-env secrets/proxmox.sops.env "tofu apply tfplan"'

# snapshot state into the committed ciphertext, refresh generated docs
ssh dv6 'export PATH="$HOME/.local/share/mise/shims:$HOME/.local/bin:$PATH"; cd ~/f4-infra && sops --encrypt --input-type json --output-type json terraform.tfstate > secrets/terraform.tfstate.sops.json'
ssh dv6 'export PATH="$HOME/.local/share/mise/shims:$HOME/.local/bin:$PATH"; cd ~/f4-infra && terraform-docs markdown table . > docs/terraform.md'
```

Rules that apply on this node exactly as in `AGENTS.md`:

- `tofu apply` only with the reviewed `tfplan`; never a bare `tofu apply`.
- `terraform.tfstate` and the plan file stay on this disk. Only the SOPS ciphertext is
  committed.
- Sync the working tree before planning (`git pull` on `dv6`, or `git push dv6 main` from
  the authoring clone), otherwise the plan describes the wrong code.

## 4. Reachability and routing

- `dv6` reaches the lab over the NetBird mesh (`wt0`, `100.64.1.0/16`) and reaches
  `192.0.2.0/24` through the selected `61-Subnets` route.
- `routefinder` (`198.51.100.12`) is reachable inbound because `dv6` advertises
  `198.51.100.0/24`, but it cannot initiate traffic beyond that LAN. `overleaf`
  (`198.51.100.13`) is public through the Cloudflare tunnel.
- NetBird reports this peer's networks as `0.0.0.0/0` and `::/0`, so it has exit-node
  capability. IPv4 forwarding is enabled (`net.ipv4.ip_forward = 1`) and IPv6 forwarding
  is enabled (`net.ipv6.conf.all.forwarding = 1`).
  `TODO: operator to confirm` whether any peer actually selects `dv6` as its exit node
  (NetBird dashboard, or `netbird status -d` on the peers).
- `F4DCA-PG15` reaches `:8007` over the tunnel for backups; no published WAN port is required.

## 5. TODO: operator to confirm

- [x] PBS datastore path (`/mnt/hdd/pbs`), retention (prune job 7/4/12/2), verification
      schedule (daily 04:00, `outdated-after 30`) and `gc` (Sat 18:15). Datastore is `pg15` (§2).
- [ ] PBS encryption key material: still not recorded.
- [x] PBS fingerprint for `dv6-pbs`: `fd:35:52:30:…:b0:26:c4:0a` (§2).
- [ ] Syncthing folders and sharing policy (§2).
- [ ] Rootless Podman quadlets for Uptime-Kuma, Gotify and Navidrome: not installed;
      record units, ports, volumes when added (§2).
- [ ] Whether `dv6` is used as a NetBird exit node by any peer (§4).
- [ ] `routefinder` (`198.51.100.12`): the web interface, if any, and how it is fed route data. Overleaf is on `:7777`. Tracked in [machines.md](machines.md#open-items).
- [x] Firewall policy on `dv6`: the 2026-11-10 root audit captured the NetBird nftables
      chains. There is no separate UFW or firewalld ruleset.
- [x] Pi-hole serves the offsite LAN. A query from `agents-dv6` is not a valid
      external-client test because that container runs on the same host.
- [ ] Swap / monitoring / log retention specifics beyond the defaults (`6G` swap LV in
      the root volume group).
