# Services and timers outside OpenTofu

The units and app containers installed by hand on the hosts are listed below. The baseline
capture was 2026-11-10 with [`scripts/collect-services.sh`](../scripts/collect-services.sh);
X99A, dv6 and the PG15 host units were re-read on 2026-11-28 with `scripts/host-layout.sh` and
`scripts/x99a-layout.sh`. The deeper read-only pass,
[`scripts/audit-lab-host.sh`](../scripts/audit-lab-host.sh), adds hardware, storage, network,
firewall, packages, config files and the running guests. The copied unit, interface and
script files are under [`configs/verbatim/`](../configs/verbatim/). Only units under
`/etc/systemd/system` and `/usr/local/lib/systemd/system` are listed; Debian, Arch, Proxmox
and Incus defaults are left out. Software inside the PG15 guests is in
[community-scripts.md](community-scripts.md); the dv6 services are in
[offsite-dv6.md](offsite-dv6.md#2-services).

The 2026-11-10 audit ran as root on PG15, X99A and dv6, so SMART, `dmidecode`,
`snapraid status` and firewall rules are included. Listening sockets are in
[ports.md](ports.md).

## Notifications

`ntfy` is the alert sink for the lab. It runs in CT 106 on `F4DCA-PG15` at
`192.0.2.254:80`; CT 101 NPM publishes it as `ntfy.example.net` and forwards to that
address. The API is healthy at `/v1/health`, and `/v1/config` reports
`enable_login=false` and `require_login=false`, so the topic name is the only access
control. Messages expire after 12 hours: the SnapRAID messages captured on 2026-11-12 have
`expires = time + 43200`. `GET /<topic>/json` returns NDJSON, one object per line, not a
JSON array.

| Source | Host | Trigger | ntfy topic |
| --- | --- | --- | --- |
| `smartd` | PG15 | SMART warning or failure | `smartd-pg15` |
| `smartd` | X99A | SMART warning or failure | `smartd-x99a` |
| `smartd` | dv6 | SMART warning or failure | `smartd-dv6` |
| SnapRAID AIO script | X99A | `snapraid-aio.timer`, daily 04:00 | `snapraid-x99a` |

Each host reports SMART to its own topic; there is no shared SMART topic. The three
`smartd-*` topics held no messages at the 2026-11-12 check, which is the normal state when
no disk has crossed a threshold. `snapraid-x99a` held the 2026-11-12 04:00 start and 05:39
completion messages, titled `SnapRAID on F4DCA-X99A`.

The `smartd` hook itself is not captured in this repo; it lives in each host's smartd
configuration (`/etc/smartd.conf`), and the captured hook does not record which per-disk
directives are in use. This matters for the counters that move slowly: `-a` includes `-t`, which
tracks attribute changes by **normalized** value, so a raw reallocated count going from 5 to 6 can
stay under the reporting step and arrive as no notification at all. `-R 5! -R 187! -R 197! -R 198!`
reports every raw increment as `LOG_CRIT` and therefore to ntfy. Whether the three hosts already
carry those lines is **TODO: operator to confirm**; the pending-sector directives (`-C 197`,
`-U 198`, both part of `-a`) do report on their own. All three hosts point `-M exec` at
`/usr/local/bin/smartd-ntfy.sh`, captured verbatim under `configs/verbatim/`: X99A posts to
`smartd-x99a`, PG15 to `smartd-pg15`, dv6 to `smartd-dv6`, with priority `urgent` for health
failures and `high` otherwise. The SnapRAID script is upstream v3.4 and its
notification block is in `/opt/snapraid-aio-script/script-config.conf`. The captured
messages carry Apprise's default info icon, and the start/completion text matches the AIO
script's report format. The exact `APPRISE_URL` is **TODO: operator to confirm** because
X99A was unreachable when this was written.

### smartd directives that catch a slow disk

`-a` reports attribute changes by *normalized* value, so a reallocated count creeping upward can stay
under the reporting step and arrive as nothing at all. Raw-value tracking (`-R`) is the fix, but it
only works with tracking enabled (`-t`, `-p` or `-u`), which in turn reports *every* attribute
change at every poll. Two different consequences follow, and they are worth keeping apart:

- tracked changes are logged at `LOG_INFO`, and `-m` does **not** fire for them — the push list is
  `-H`, `-l error`, `-l xerror`, `-l selftest`, `-f`, `-C`, `-U`, `-W`, plus anything `-R ID!` marks
  critical. So missing `-I` exclusions cost journal entries, not notifications.
- `-R ID!` raises a raw change to `LOG_CRIT`, and that does reach `-M exec` and therefore ntfy.

`-I` is therefore hygiene, not flood control. Which IDs need excluding depends on the drive, and the
only way to know is to read the startup log: refusing to exclude a temperature attribute yields one
line per degree in the journal, and the attribute holding temperature is `194` on most disks but
`190` on the dv6 Toshiba.

**dv6, applied 2026-11-29** (directive block in
[configs/verbatim/dv6/etc/smartd.conf](../configs/verbatim/dv6/etc/smartd.conf)):

```ini
DEVICESCAN -a -o on -S on -n standby,q \
  -s (S/../.././02|L/../../6/03) \
  -W 2,0,55 -I 190 -I 194 -I 231 -I 9 \
  -R 5! -R 187! -R 196! -R 197! -R 198! -R 199! \
  -m root -M exec /usr/local/bin/smartd-ntfy.sh -M diminishing
```

`-d removable` was dropped from the stock line: dv6's root filesystem is on an ORICO drive behind a
USB bridge, and `removable` suppresses the warning when a device disappears. `-M diminishing`
replaces the `-M once` default, so a persisting problem keeps reminding at doubling intervals.

That host also demonstrated how uneven the attribute set can be, all of it visible in the startup
log rather than guessable:

| | `/dev/sda` ORICO (root) | `/dev/sdb` MK1059GSM (data) |
| --- | --- | --- |
| `5` Reallocated | present | present |
| `187` Reported_Uncorrect | absent | present |
| `196` Realloc_Event | absent | present |
| `197` Pending | absent | present |
| `198` Offline_Uncorrectable | absent | absent |
| `199` UDMA_CRC | present | present |

So the ORICO gets health, error-log growth, temperature and CRC alerting only — `-a`'s `-C 197` and
`-U 198` cannot work there, and smartd says so at startup. Neither disk can report offline
uncorrectable sectors at all. The `ignoring -R …` lines in the startup log are therefore expected on
that host and are not a sign of a wrong config.

**X99A and PG15, applied 2026-11-29** (directive blocks in
[configs/verbatim/x99a](../configs/verbatim/x99a/etc/smartd.conf) and
[configs/verbatim/pg15](../configs/verbatim/pg15/etc/smartd.conf), which hash identically once
comments are stripped):

```ini
DEVICESCAN -a -o on -S on -n standby,q \
  -s (S/../.././02|L/../../6/03) \
  -W 0,0,60 -I 1 -I 7 -I 9 -I 190 -I 192 -I 193 -I 194 -I 225 -I 226 -I 231 -I 240 -I 241 -I 242 \
  -R 5! -R 187! -R 196! -R 197! -R 198! -R 199! \
  -m root -M exec /usr/local/bin/smartd-ntfy.sh -M diminishing
```

The exclusion set is wider than dv6's because both hosts expose Seagates: X99A runs one
(`ST1000NM0033`, the parity disk) plus a Toshiba `DT01ACA100`, two WDs (`WD5000AAKX`,
`WD5000AZLX`) and two SATA SSDs, and PG15 runs one `ST1000LM049-2GH172`. Seagate's `1`/`7` and the LBA counters `241`/`242` move on their own, so
without `-I` they turn the journal into a ticker. `-d removable` is gone for the same reason as on
dv6, and `-R 199!` is added because six SATA devices across X99A's cables make UDMA CRC the most
likely real signal to appear first.

Neither host's `/dev/nvme0` line takes any of this: `-t`, `-I` and `-R` are ATA-only directives and
smartd ignores them for NVMe. X99A's is the PM9A1 (`MZVL2512HCJQ`, Elpis controller, 512 MB DRAM);
PG15's is the PM9C1 (`MZVL8512HELU`, Piccolo controller, **no DRAM — Host Memory Buffer**), which
reads its FTL map out of host RAM, so 82 °C on that drive points at M.2 slot airflow rather than at
the drive.

`-M exec` must already be on the line with an address given by `-m`; `<nomailer>` is the right
address because `smartd-ntfy.sh` reads only the `SMARTD_*` environment variables and never STDIN.
All three hosts were moved to the rewritten hook on 2026-11-29; the files differ only in
`NTFY_URL`. The rewrite adds the model and serial from `$SMARTD_DEVICEINFO`, strips the duplicated
`Device: …` prefix from smartd's text so the body reads as two lines — which disk, then what changed
— human wording per fail type, and `CurrentPendingSector`/`OfflineUncorrectableSector` mapped to
`urgent`; `Temperature` is deliberately `default`, so it arrives without sound or vibration.
`/dev/sdb` moves between reboots and disk swaps; the serial does not. The prior version, still what
the 2026-11-10 captures show, posted the raw smartd fail type with no device identity.

smartd also keeps the history that makes a trend visible without any extra cron job: the default
`-A` writes `/var/lib/smartmontools/attrlog.<MODEL>-<SERIAL>.ata.csv`, one line per check cycle,
`date;attribute-ID;normalized;raw;` triplets for every attribute. A reallocated count that has been
static for years and one that moved last week look identical in `smartctl -A` and completely
different here:

```bash
awk -F';' '$2==5 {print $4}' /var/lib/smartmontools/attrlog.TOSHIBA_*.ata.csv | uniq -c
```

One line of output means the raw value never changed; several mean it did, and `uniq -c` gives the
number of checks spent at each value. Nothing has to be added to capture this — it is already being
written on both hosts.

Because there is no login, anyone who can reach NPM or CT 106 and knows a topic name can
read or publish. Keep `ntfy.example.net` on the LAN and mesh; do not add it to the Cloudflare
tunnel.

## F4DCA-PG15 host

| Unit | Type | Trigger | `ExecStart` / action | Paths and ports |
| --- | --- | --- | --- | --- |
| `nvidia-init.service` | oneshot | before `pve-guests.service` | `/usr/bin/nvidia-smi` | Initializes NVIDIA devices at boot |
| `pbs-binds.service` | oneshot | `pbs-binds.timer` | `/usr/local/bin/pbs-binds.sh` | Writes bind-mount archives to dv6 PBS |
| `pbs-binds.timer` | timer | daily 01:00, `Persistent=true` | activates `pbs-binds.service` | |
| `restic-binds.service` | oneshot | `restic-binds.timer` | `/usr/local/bin/restic-binds.sh` | Writes to the X99A restic repository |
| `restic-binds.timer` | timer | daily 03:00, `Persistent=true` | activates `restic-binds.service` | |

`restic-binds.sh` backs up the same bind mounts to
`sftp:restic@192.0.2.20:/mnt/pool/restic-backups`, using a credential file outside the
repo and `RESTIC_CACHE_DIR=/var/cache/restic`.

`pbs-binds.sh` backs up `syncthing`, `sftpgo`, `immich` and `suwayomi` to
`root@pam@100.64.1.11:8007:pg15`, sourcing credentials from `/etc/pve-backup/.env`. The
`hermes-agent` path was dropped in the 2026-11-28 revision (`hermes-agent` is no longer a bind
mount; CT 201 uses `/mnt/hdd/agents`).

A helper script `/usr/local/bin/pve-remove-nag.sh` also exists (the fake-subscription unit's
`ExecStart`); it is captured verbatim under `configs/verbatim/pg15/usr/local/bin/`.

Other host services that matter for rebuilds: `proxmox-firewall`, `pve-firewall`,
`pve-cluster`, `pvedaemon`, `pveproxy`, `pvescheduler`, `pvestatd`, `qmeventd`,
`spiceproxy`, `lxcfs`, `lxc-monitord`, `smartmontools`, `nut-monitor`, `postfix`,
`rpcbind`, `nfs-blkmap`, `zfs-zed`, and `chrony`. `smartd` publishes to `smartd-pg15`; see
[Notifications](#notifications).

Notable enabled timers: `pbs-binds.timer`, `restic-binds.timer`, `pve-daily-update.timer`,
`pve-fake-subscription.timer`, `apt-daily.timer`, `apt-daily-upgrade.timer`, and
`fstrim.timer`.

Listeners: `:22`, `:8006` (Proxmox API), `:3128` (SPICE proxy), `:111` (rpcbind),
`127.0.0.1:85` (pvedaemon), and `127.0.0.1:25` (Postfix). No Docker, Podman or Incus
containers run on the host.

## F4DCA-X99A host

### Disabled llama.cpp units

All three units live in `/etc/systemd/system`, run as `llama-server:llama-server` from
`/home/llama-server`, and restart on failure. They are **disabled**: the operator confirms
the host now serves Strata with Qwen4-35B-A3B, so none of these is the current LLM.
`llama-server.service` and `llama-server-cpu.service` declare `Conflicts=` against each
other; the embedding unit declares a conflict with the CPU unit.

| Unit | Device | Model | Port | Key arguments |
| --- | --- | --- | --- | --- |
| `llama-server.service` | `ROCm0` | `/home/llama-server/models/Ornith-1.5-35B-Q6_K.gguf` | `8080` | `--mmproj mmproj-F16.gguf`, draft `Qwen3.6-35B-A3B-MTP-q8_0.gguf`, `--threads 22`, `--cpu-moe`, `--ctx-size 262144`, `--cache-type-k/v q8_0`, `--jinja`, `--reasoning-format deepseek`, `--load-mode mlock` |
| `llama-server-cpu.service` | none | same Ornith model and draft | `8080` | `--device none`, `--threads 22`, `--ctx-size 262144`, `--batch-size 4096`, `--ubatch-size 4096`, `--spec-draft-n-max 3` |
| `llama-server-embedding.service` | `ROCm0` | `/home/llama-server/models/Qwen3-Embedding-4B-Q8_0.gguf` | `8081` | `--embedding`, `--pooling last`, `--embd-normalize 2`, `-c 32768`, `-np 4`, `-ctk/-ctv q8_0` |

The three units were absent from the running-services list. The `:8080` listener is not one
of them; it is Strata. The embedding unit's `:8081` did not appear in the listener list.

### Strata (current LLM)

- User unit: `/home/llama-server/.config/systemd/user/strata.service`.
- `ExecStart` runs `strata launch` with `--family qwen4 --model ud-q6_k_xl --vision on
  --parallel 1 --mtp on --access lan --port 8080 --context 256k --drafting mtp --no-tui`;
  `ExecStop=... --stop`. TODO: re-read the unit with `systemctl --user cat` on X99A, because
  this line was rebuilt from the served model rather than read from the host.
- Model id as served: `qwen4-35b-a3b-ud-q6_k_xl`, `owned_by: strata`, 262144-token context,
  text plus image input (checked against `/v1/models` on 2026-12-06).
- Runtime components are Strata `0.1.58`, with the HIP/RX6000 engine. The serving process
  runs as `llama-server` and listens `0.0.0.0:8080`; the vision helper reads
  `mmproj-F16.gguf`.
- UFW allows `:8080` from `192.0.2.10` and from anywhere on `wt0`, not from the whole
  LAN.

### Other units

| Unit | Type | Trigger | `ExecStart` / action | Paths and ports |
| --- | --- | --- | --- | --- |
| `netbird.service` | service | always | `/usr/bin/netbird service run --log-level info --daemon-addr unix:///var/run/netbird.sock --log-file /var/log/netbird/client.log` | Logs in `/var/log/netbird/`; reads `EnvironmentFile=-/etc/sysconfig/netbird` |
| `snapraid-aio.service` | oneshot | `snapraid-aio.timer` | `/opt/snapraid-aio-script/snapraid-aio-script.sh` | `TimeoutStartSec=infinity`, `Nice=10`, idle I/O |
| `snapraid-aio.timer` | timer | daily 04:00, `Persistent=true` | activates `snapraid-aio.service` | |

### Helper scripts in `/usr/local/bin`

Captured verbatim in `configs/verbatim/x99a/usr/local/bin/` on 2026-11-28.

| Script | What it does |
| --- | --- |
| `ha-dispatch` | Forced-command entry point for the `homeassistant` account, so VM 200 (Home Assistant) can drive the host without a shell. Accepts exactly `shutdown`, `strata-start`, `strata-stop`, `strata-status`, `lock`, `unlock`, `lock-status`; anything else prints `denied` and exits 1. `strata-*` run `systemctl --user` as `llama-server` with `XDG_RUNTIME_DIR=/run/user/957`. |
| `ha-unlock` | Restarts `sddm`, waits up to 45 s for a new `seat0` session owned by `operator` plus a running `kscreenlocker_greet`, then `loginctl unlock-sessions`; exits 1 if it never appears. |
| `smartd-ntfy.sh` | The `-M exec` hook from `/etc/smartd.conf`. Rewritten 2026-11-29 on all three hosts, differing only in `NTFY_URL`: the title names the fault in words, the body carries model and serial then what changed, `Temperature` is `default` priority against `urgent` for health and unreadable sectors. Copies under `configs/verbatim/{dv6,pg15,x99a}/usr/local/bin/`. |

### Desktop

- `sunshine` is a user unit at
  `/home/operator/.config/systemd/user/app-dev.lizardbyte.app.Sunshine.service`, with
  `ExecStart=/usr/bin/sunshine` and `Alias=sunshine.service`. It listens on `:47984`,
  `:47989`, `:47990`, and `:48010`.
- The same user directory holds `autolock.service` and a
  `plasma-kwin_wayland.service.d/override.conf` that sets
  `KWIN_DRM_DEVICES=/dev/dri/card1:/dev/dri/card0`.
- Other running desktop and app services: `sddm`, `waydroid-container`, `cups`,
  `bluetooth`, `power-profiles-daemon`, and `rtkit-daemon`.

### Docker and Incus

- **No Docker containers are running** as of 2026-11-28 (`docker ps -a` is empty). Images
  remain: `ghcr.io/immich-app/immich-machine-learning:release-rocm` (31.3 GB),
  `itzg/minecraft-server:java17`, `itzg/mc-backup:latest`, and
  `ghcr.io/playit-cloud/playit-agent` (`latest` and `0.17`). The volume `portainer_data`
  exists. The compose files moved with the pool to `/mnt/pool/docker/compose/`
  (`immich-machine-learning`, `minecraft-server/beyond-depth`, `playit`), which resolves to
  `/mnt/d1/docker/compose/…`.
- Incus 7.7 runs three guests on the single pool `ssd`: the `compute` container at
  `192.0.2.22` (16 cores / 16 GiB, 16 GiB root), the `pbs` VM at `192.0.2.21`
  (4 cores / 4 GiB, 12 GiB root plus the raw `sdg1` disk holding datastore `pg15`), and the
  `win10` VM at
  `192.0.2.29` (8 cores / 8 GiB, 80 GiB root). The old `hdd` (`dir`) and `incus-x99a`
  (`btrfs`) pools were deleted in the 2026-11-28 rework.
- Every guest attaches to the unmanaged bridge `br0` (`nictype: bridged`, `parent: br0`);
  the managed `incusbr0` bridge exists but is down and unused.

### SnapRAID

- `snapraid-aio.timer` runs daily at 04:00 through
  `/opt/snapraid-aio-script/snapraid-aio-script.sh`. The script is the upstream SnapRAID AIO
  Script v3.4; its configuration is `/opt/snapraid-aio-script/script-config.conf`.
- SnapRAID is v15.1. `/etc/snapraid.conf` sets parity `/mnt/parity/snapraid.parity` on its own
  1 TB disk, a content copy on `/var/snapraid` plus one on each data disk, and three data disks:
  `d1 /mnt/d1/` (1 TB `DT01ACA100`), `d2 /mnt/d2/` (`WD5000AAKX`) and `d3 /mnt/d3/`
  (`WD5000AZLX`). `/Games/` is excluded from the array. The PBS datastore disk is outside it, and
  the verbatim config is `configs/verbatim/x99a/etc/snapraid.conf`.
- Parity is a file sized to the used data on the largest member rather than to that member's
  capacity, so a bigger member does not force a bigger parity disk until its data grows past the
  current file. The parity filesystem was made with `mkfs.ext4 -m 0 -T largefile4`, the manual's
  recommendation for a disk that holds only a parity file.
- `snapraid smart`'s one-year estimate is Backblaze-correlated SMART attribute data, not an age
  model, so treat the trend of the raw counts as the signal and the percentage as background; see
  [limitations.md](limitations.md#the-x99a-array-has-one-parity-disk-and-no-spare).
- The script publishes to ntfy topic `snapraid-x99a`; the 2026-11-12 messages are its start
  and completion reports. See [Notifications](#notifications).

### Other listeners and services

- Syncthing listens on `:22000` and `:21027`, with its GUI on `127.0.0.1:8384` as
  `syncthing@operator.service`.
- Other services: `docker` (no containers), `incus`, `smartd` (publishes to
  `smartd-x99a` through `/usr/local/bin/smartd-ntfy.sh`), and `netbird`. `nut-server` is
  installed but `upsd` did not appear in the 2026-11-28 listeners.
- Other listeners: `:22` (SSH), `:631` (CUPS, loopback), Sunshine on `:47984`, `:47989`,
  `:47990`, `:48010`, KDE Connect on `:1716`, `go-hass-agent` on `127.0.0.1:8223`, and DNS
  on `100.64.0.13:53` (NetBird) and `10.42.0.1:53` (dnsmasq on `incusbr0`).
- The firewall is UFW: `INPUT policy drop` with `wt0` accepted, and Docker's
  `DOCKER-USER`/`DOCKER-FORWARD` chains on the forward path.
- NFS: `/etc/exports` still declares `/mnt/pool/pve-backups` for `192.0.2.10`, but
  `nfs-server.service` is `inactive/disabled` as of 2026-11-28, so no export is served.
  `TODO: re-enable or remove the export.`

## F4DCA-dv6

Verified on 2026-11-28: Proxmox Backup Server 4.2.9 and its proxy (datastore `pg15` on
`/mnt/hdd/pbs`, `gc` Sat 18:15, verify daily 04:00, prune 7 daily / 4 weekly / 12 monthly /
2 yearly), Pi-hole FTL (v6, `:80`/`:443`/`:53`/`:123`), unbound on `127.0.0.1:5335`, Incus 6.0.4
with five containers, Syncthing (`:8384`, `:22000`, `:21027`), NetBird 0.82.0, `wpa_supplicant`,
`smartd` publishing to `smartd-dv6`, and `restic-containers.timer` at 00:30.

Two host-specific custom units are present that the repo does not explain: `cpu-thermal-clamp`
(fan/thermal control for the ageing laptop) and `tailscale-gro` (`TODO: what it does`). Podman
5.4.2 is installed with no containers or quadlets. The full table is in
[offsite-dv6.md](offsite-dv6.md#2-services). SMART reports PASSED on both disks.
