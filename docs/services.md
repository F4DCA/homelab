# Services and timers outside OpenTofu

This file lists the units and application containers installed by hand on the hosts. The baseline capture was 2026-11-10 with [`scripts/collect-services.sh`](../scripts/collect-services.sh); X99A, dv6 and the PG15 host units were re-read on 2026-11-28 with `scripts/host-layout.sh` and `scripts/x99a-layout.sh`. The deeper read-only pass, [`scripts/audit-lab-host.sh`](../scripts/audit-lab-host.sh), adds hardware, storage, network, firewall, packages, config files and services. Copied unit, interface and script files are under [`configs/verbatim/`](../configs/verbatim/). Only units under `/etc/systemd/system` and `/usr/local/lib/systemd/system` are listed; Debian, Arch, Proxmox and Incus defaults are left out. Software inside PG15 guests is in [community-scripts.md](community-scripts.md), and dv6 services are in [offsite-dv6.md](offsite-dv6.md#2-services).

The 2026-11-10 audit ran as root on PG15, X99A and dv6, so SMART, `dmidecode`, `snapraid status` and firewall rules are included. Listening sockets are in [ports.md](ports.md).

## Notifications

`ntfy` is the alert sink for the lab. It runs in CT 106 on `F4DCA-PG15` at `192.0.2.38:80`, and CT 101 NPM publishes it as `ntfy.example.net` with a forward to that address. `/v1/health` is healthy, and `/v1/config` reports `enable_login=false` and `require_login=false`, so the topic name is the only access control. Messages expire after 12 hours: SnapRAID messages captured on 2026-11-12 carry `expires = time + 43200`. `GET /<topic>/json` returns NDJSON, one object per line.

| Source | Host | Trigger | ntfy topic |
| --- | --- | --- | --- |
| `smartd` | PG15 | SMART warning or failure | `smartd-pg15` |
| `smartd` | X99A | SMART warning or failure | `smartd-x99a` |
| `smartd` | dv6 | SMART warning or failure | `smartd-dv6` |
| SnapRAID AIO script | X99A | `snapraid-aio.timer`, daily 04:00 | `snapraid-x99a` |

Each host reports to its own topic. The three `smartd-*` topics held no messages at the 2026-11-12 check, which is normal when no disk has crossed a threshold. `snapraid-x99a` held the 04:00 start and 05:39 completion messages from 2026-11-12, titled `SnapRAID on F4DCA-X99A`.

The `smartd` hook itself lives in each host's `/etc/smartd.conf` and is captured under `configs/verbatim/`. The captured hook does not record which per-disk directives are in use. That matters for counters that move slowly: `-a` tracks attribute changes by normalized value, so a raw reallocated count going from 5 to 6 can stay under the reporting step and produce no notification. `-R 5! -R 187! -R 197! -R 198!` reports every raw increment as `LOG_CRIT`. Whether all three hosts carry those lines was `TODO: operator to confirm` when the baseline was written; the applied blocks below now show they do on all three. The pending-sector directives `-C 197` and `-U 198`, both part of `-a`, report on their own. All three hosts point `-M exec` at `/usr/local/bin/smartd-ntfy.sh`, captured verbatim: X99A posts to `smartd-x99a`, PG15 to `smartd-pg15` and dv6 to `smartd-dv6`, with `urgent` priority for health failures and `high` otherwise.

The SnapRAID script is upstream v3.4, and its notification block is in `/opt/snapraid-aio-script/script-config.conf`. The captured messages carry Apprise's default info icon, and the start and completion text matches the AIO script's report format. The exact `APPRISE_URL` is `TODO: operator to confirm` because X99A was unreachable when this was written.

### smartd directives that catch a slow disk

`-a` reports attribute changes by normalized value, so a reallocated count creeping upward can stay under the reporting step and arrive as nothing. Raw-value tracking with `-R` is the fix, but it needs tracking enabled through `-t`, `-p` or `-u`, which in turn reports every attribute change at every poll. Two consequences follow:

- Tracked changes are logged at `LOG_INFO`, and `-m` does not fire for them. The push list is `-H`, `-l error`, `-l xerror`, `-l selftest`, `-f`, `-C`, `-U`, `-W`, plus anything marked critical by `-R ID!`. Missing `-I` exclusions cost journal entries, not notifications.
- `-R ID!` raises a raw change to `LOG_CRIT`, which reaches `-M exec` and therefore ntfy.

`-I` is hygiene rather than flood control. Which IDs need excluding depends on the drive, and the startup log is the way to know. Refusing to exclude a temperature attribute yields one line per degree in the journal. The temperature attribute is `194` on most disks and `190` on the dv6 Toshiba.

dv6, applied 2026-11-29, uses this directive block from [configs/verbatim/dv6/etc/smartd.conf](../configs/verbatim/dv6/etc/smartd.conf):

```ini
DEVICESCAN -a -o on -S on -n standby,q \
  -s (S/../.././02|L/../../6/03) \
  -W 2,0,55 -I 190 -I 194 -I 231 -I 9 \
  -R 5! -R 187! -R 196! -R 197! -R 198! -R 199! \
  -m root -M exec /usr/local/bin/smartd-ntfy.sh -M diminishing
```

`-d removable` was dropped from the stock line because dv6's root filesystem is an ORICO drive behind a USB bridge, and `removable` suppresses the warning when a device disappears. `-M diminishing` replaces the `-M once` default, so a persisting problem keeps reminding at doubling intervals.

The attribute set is uneven across those two disks, all of it visible in the startup log:

| | `/dev/sda` ORICO (root) | `/dev/sdb` MK1059GSM (data) |
| --- | --- | --- |
| `5` Reallocated | present | present |
| `187` Reported_Uncorrect | absent | present |
| `196` Realloc_Event | absent | present |
| `197` Pending | absent | present |
| `198` Offline_Uncorrectable | absent | absent |
| `199` UDMA_CRC | present | present |

The ORICO therefore gets health, error-log growth, temperature and CRC alerting only. `-a`'s `-C 197` and `-U 198` cannot work there, and smartd says so at startup. Neither disk can report offline uncorrectable sectors. The `ignoring -R …` lines in the startup log are expected on that host.

X99A and PG15 were updated on 2026-11-29 with these blocks, captured in [configs/verbatim/x99a](../configs/verbatim/x99a/etc/smartd.conf) and [configs/verbatim/pg15](../configs/verbatim/pg15/etc/smartd.conf). The two files hash identically once comments are stripped:

```ini
DEVICESCAN -a -o on -S on -n standby,q \
  -s (S/../.././02|L/../../6/03) \
  -W 0,0,60 -I 1 -I 7 -I 9 -I 190 -I 192 -I 193 -I 194 -I 225 -I 226 -I 231 -I 240 -I 241 -I 242 \
  -R 5! -R 187! -R 196! -R 197! -R 198! -R 199! \
  -m root -M exec /usr/local/bin/smartd-ntfy.sh -M diminishing
```

The exclusion set is wider because both hosts expose Seagates. X99A has the `ST1000NM0033` parity disk, a Toshiba `DT01ACA100`, two WDs (`WD5000AAKX`, `WD5000AZLX`) and two SATA SSDs. PG15 has one `ST1000LM049-2GH172`. Seagate attributes `1` and `7` and the LBA counters `241` and `242` move on their own, so without `-I` they turn the journal into a ticker. `-d removable` is gone for the same reason as on dv6, and `-R 199!` is added because six SATA devices across X99A's cables make UDMA CRC the most likely real signal.

Neither host's `/dev/nvme0` line takes any of this. `-t`, `-I` and `-R` are ATA-only directives and smartd ignores them for NVMe. X99A's is the PM9A1 (`MZVL2512HCJQ`, Elpis controller, 512 MB DRAM). PG15's is the PM9C1 (`MZVL8512HELU`, Piccolo controller, no DRAM, host memory buffer), so 82 °C on that drive points at M.2 slot airflow.

`-M exec` has to be on the line with an address from `-m`. `<nomailer>` is the right address because `smartd-ntfy.sh` reads only the `SMARTD_*` environment variables and never STDIN. All three hosts moved to the rewritten hook on 2026-11-29, and the copies differ only in `NTFY_URL`. The rewrite adds model and serial from `$SMARTD_DEVICEINFO`, strips the duplicated `Device: …` prefix from smartd's text, uses human wording per fail type and maps `CurrentPendingSector` and `OfflineUncorrectableSector` to `urgent`. `Temperature` is deliberately `default`, so it arrives without sound or vibration. The 2026-11-10 captures show the older version, which posted the raw smartd fail type with no device identity.

smartd also keeps attrlog history without any extra cron job. The default `-A` writes `/var/lib/smartmontools/attrlog.<MODEL>-<SERIAL>.ata.csv`, one `date;attribute-ID;normalized;raw;` line per attribute per check cycle. A count static for years and one that moved last week look identical in `smartctl -A` and completely different here:

```bash
awk -F';' '$2==5 {print $4}' /var/lib/smartmontools/attrlog.TOSHIBA_*.ata.csv | uniq -c
```

One line of output means the raw value never changed. Several mean it did, and `uniq -c` shows how many checks spent time at each value. Nothing needs adding to capture this.

With no login on ntfy, anyone who can reach NPM or CT 106 and knows a topic name can read or publish. Keep `ntfy.example.net` on the LAN and mesh, and keep it out of the Cloudflare tunnel.

## F4DCA-PG15 host

| Unit | Type | Trigger | Action | Paths and ports |
| --- | --- | --- | --- | --- |
| `nvidia-init.service` | oneshot | before `pve-guests.service` | `/usr/bin/nvidia-smi` | Initializes NVIDIA devices at boot |
| `pbs-binds.service` | oneshot | `pbs-binds.timer` | `/usr/local/bin/pbs-binds.sh` | Writes bind-mount archives to dv6 PBS |
| `pbs-binds.timer` | timer | daily 01:00, `Persistent=true` | activates `pbs-binds.service` | |
| `restic-binds.service` | oneshot | `restic-binds.timer` | `/usr/local/bin/restic-binds.sh` | Writes to the X99A restic repository |
| `restic-binds.timer` | timer | daily 03:00, `Persistent=true` | activates `restic-binds.service` | |

`restic-binds.sh` backs up the same bind mounts to `sftp:restic@192.0.2.20:/mnt/pool/restic-backups`, with a credential file outside the repo and `RESTIC_CACHE_DIR=/var/cache/restic`.

`pbs-binds.sh` backs up `syncthing`, `sftpgo`, `immich` and `suwayomi` to `root@pam@100.64.1.11:8007:pg15`, sourcing credentials from `/etc/pve-backup/.env`. The `hermes-agent` path was dropped in the 2026-11-28 revision because CT 201 now uses `/mnt/hdd/agents`.

A helper `/usr/local/bin/pve-remove-nag.sh` also exists as the fake-subscription unit's `ExecStart`. It is captured under `configs/verbatim/pg15/usr/local/bin/`.

Other host services that matter for rebuilds are `proxmox-firewall`, `pve-firewall`, `pve-cluster`, `pvedaemon`, `pveproxy`, `pvescheduler`, `pvestatd`, `qmeventd`, `spiceproxy`, `lxcfs`, `lxc-monitord`, `smartmontools`, `nut-monitor`, `postfix`, `rpcbind`, `nfs-blkmap`, `zfs-zed` and `chrony`. `smartd` publishes to `smartd-pg15`.

Enabled timers include `pbs-binds.timer`, `restic-binds.timer`, `pve-daily-update.timer`, `pve-fake-subscription.timer`, `apt-daily.timer`, `apt-daily-upgrade.timer` and `fstrim.timer`.

Listeners: `:22`, `:8006` for the Proxmox API, `:3128` for the SPICE proxy, `:111` for rpcbind, `127.0.0.1:85` for pvedaemon and `127.0.0.1:25` for Postfix. No Docker, Podman or Incus containers run on the host.

## F4DCA-X99A host

The GPU is an AMD Radeon RX 6700 XT 12 GB (`gfx1031`) on ROCm/HIP. Strata uses it through the `hip-rx6000` engine; no GPU device is exposed to the Incus `compute` guest. GPU temperature stayed 58 to 60 C during tuning, with no thermal interrupts. Earlier silent engine restarts came from system RAM OOM kills, so check the kernel log before changing the VRAM budget.

### Disabled llama.cpp units

Three units live in `/etc/systemd/system`, run as `llama-server:llama-server` from `/home/llama-server` and restart on failure. All are disabled. Strata serves the current LLM, so none of these is in use. `llama-server.service` and `llama-server-cpu.service` declare `Conflicts=` against each other, and the embedding unit conflicts with the CPU unit.

| Unit | Device | Model | Port | Key arguments |
| --- | --- | --- | --- | --- |
| `llama-server.service` | `ROCm0` | `/home/llama-server/models/Ornith-1.5-35B-Q6_K.gguf` | `8080` | `--mmproj mmproj-F16.gguf`, draft `Qwen3.6-35B-A3B-MTP-q8_0.gguf`, `--threads 22`, `--cpu-moe`, `--ctx-size 262144`, `--cache-type-k/v q8_0`, `--jinja`, `--reasoning-format deepseek`, `--load-mode mlock` |
| `llama-server-cpu.service` | none | same Ornith model and draft | `8080` | `--device none`, `--threads 22`, `--ctx-size 262144`, `--batch-size 4096`, `--ubatch-size 4096`, `--spec-draft-n-max 3` |
| `llama-server-embedding.service` | `ROCm0` | `/home/llama-server/models/Qwen3-Embedding-4B-Q8_0.gguf` | `8081` | `--embedding`, `--pooling last`, `--embd-normalize 2`, `-c 32768`, `-np 4`, `-ctk/-ctv q8_0` |

The three units were absent from the running-services list. The `:8080` listener belongs to Strata, and the embedding unit's `:8081` did not appear in the listener list.

### Strata, the current LLM

- User unit: `/home/llama-server/.config/systemd/user/strata.service`.
- Live config: `q6-512k.json` with the Atomic AD-Q6_K custom pack, engine `0.1.84-linux-x86_64-hip-rx6000/strata`, Strata `0.2.34` / Control `0.1.84`.
- Effective flags: `--kv int8`, `--max-context 524288`, `--prompt-cache 0`, `--pool-workers 22`, `--kv-resident 16384`, `--vram-reserve-mib 512`, `--prefill auto`, `--spec 4 --spec-min-p 0.5`, images on.
- Model id served: `qwen4-35b-a3b-uncensored-q6_k`. The 2026-12-18 report checked 8k, 200k and 500k depths at 524288 context and kept the engine update without a config change.
- Speed with one request at a time, in tokens/s: 8k prefill 1237.7 and decode 34.2; about 200k prefill 1177.6 and decode 35.4; 500k prefill 1081.0 and decode 34.8. The 8k and 200k baselines were measured at 262144 context, so only the 500k row is a strict engine-to-engine comparison.
- The service runs as `llama-server` and listens on `0.0.0.0:8080` with an API key. Endpoint details and the benchmark record are in `x99a-llm-serving.md` (private) and `workspace/llm-bench` on the authoring host.
- UFW allows `:8080` from `192.0.2.10` and from anywhere on `wt0`, not from the whole LAN.

### Other units

| Unit | Type | Trigger | Action | Paths and ports |
| --- | --- | --- | --- | --- |
| `netbird.service` | service | always | `/usr/bin/netbird service run --log-level info --daemon-addr unix:///var/run/netbird.sock --log-file /var/log/netbird/client.log` | Logs in `/var/log/netbird/`; reads `EnvironmentFile=-/etc/sysconfig/netbird` |
| `snapraid-aio.service` | oneshot | `snapraid-aio.timer` | `/opt/snapraid-aio-script/snapraid-aio-script.sh` | `TimeoutStartSec=infinity`, `Nice=10`, idle I/O |
| `snapraid-aio.timer` | timer | daily 04:00, `Persistent=true` | activates `snapraid-aio.service` | |

### Helper scripts in `/usr/local/bin`

Captured verbatim in `configs/verbatim/x99a/usr/local/bin/` on 2026-11-28.

| Script | What it does |
| --- | --- |
| `ha-dispatch` | Forced-command entry point for the `homeassistant` account. It accepts `shutdown`, `strata-start`, `strata-stop`, `strata-status`, `lock`, `unlock` and `lock-status`; anything else prints `denied` and exits 1. The `strata-*` actions run `systemctl --user` as `llama-server` with `XDG_RUNTIME_DIR=/run/user/957`. |
| `ha-unlock` | Restarts `sddm`, waits up to 45 s for a new `seat0` session owned by `operator` plus a running `kscreenlocker_greet`, then calls `loginctl unlock-sessions`. It exits 1 if that never appears. |
| `smartd-ntfy.sh` | The `-M exec` hook from `/etc/smartd.conf`, rewritten 2026-11-29 on all three hosts. The copies differ only in `NTFY_URL`. Under `configs/verbatim/{dv6,pg15,x99a}/usr/local/bin/`. |

### Desktop

`sunshine` is a user unit at `/home/operator/.config/systemd/user/app-dev.lizardbyte.app.Sunshine.service`, with `ExecStart=/usr/bin/sunshine` and `Alias=sunshine.service`. It listens on `:47984`, `:47989`, `:47990` and `:48010`.

The same user directory holds `autolock.service` and a `plasma-kwin_wayland.service.d/override.conf` setting `KWIN_DRM_DEVICES=/dev/dri/card1:/dev/dri/card0`. Other running desktop and app services are `sddm`, `waydroid-container`, `cups`, `bluetooth`, `power-profiles-daemon` and `rtkit-daemon`.

### Docker and Incus

No Docker containers run as of 2026-11-28 (`docker ps -a` is empty). Images remain: `ghcr.io/immich-app/immich-machine-learning:release-rocm` at 31.3 GB, `itzg/minecraft-server:java17`, `itzg/mc-backup:latest` and `ghcr.io/playit-cloud/playit-agent` at `latest` and `0.17`. The `portainer_data` volume exists. Compose files moved with the pool to `/mnt/pool/docker/compose/` (`immich-machine-learning`, `minecraft-server/beyond-depth`, `playit`), which resolves to `/mnt/d1/docker/compose/…`.

Incus 7.7 runs three guests on the single `ssd` pool: `compute` at `192.0.2.22` (16 cores, 16 GiB, 16 GiB root), `pbs` at `192.0.2.21` (4 cores, 4 GiB, 12 GiB root plus the raw `sdg1` disk holding datastore `pg15`) and `win10` at `192.0.2.29` (8 cores, 8 GiB, 80 GiB root). The old `hdd` (`dir`) and `incus-x99a` (`btrfs`) pools were deleted in the 2026-11-28 rework.

Every guest attaches to the unmanaged bridge `br0` with `nictype: bridged` and `parent: br0`. The managed `incusbr0` bridge exists but is down and unused.

### SnapRAID

`snapraid-aio.timer` runs daily at 04:00 through `/opt/snapraid-aio-script/snapraid-aio-script.sh`, the upstream SnapRAID AIO Script v3.4 configured from `/opt/snapraid-aio-script/script-config.conf`. SnapRAID is v15.1. `/etc/snapraid.conf` sets parity to `/mnt/parity/snapraid.parity` on its own 1 TB disk, keeps a content copy on `/var/snapraid` plus one on each data disk, and names `d1 /mnt/d1/` (1 TB `DT01ACA100`), `d2 /mnt/d2/` (`WD5000AAKX`) and `d3 /mnt/d3/` (`WD5000AZLX`). `/Games/` is excluded. The verbatim config is `configs/verbatim/x99a/etc/snapraid.conf`.

The parity file is sized to the used data on the largest member rather than its capacity, so a bigger member does not force a bigger parity disk until its data grows past the file. The parity filesystem was created with `mkfs.ext4 -m 0 -T largefile4`, the manual's recommendation for a disk holding only a parity file. The PBS datastore disk sits outside the array.

`snapraid smart` uses Backblaze-correlated SMART attribute data rather than an age model, so the trend in raw counts is the signal and the percentage is background. [limitations.md](limitations.md#the-x99a-array-has-one-parity-disk-and-no-spare) explains the arithmetic. The script publishes to `snapraid-x99a`, with start and completion messages from 2026-11-12 as examples.

### Other listeners and services

Syncthing listens on `:22000` and `:21027`, with its GUI on `127.0.0.1:8384` as `syncthing@operator.service`. Other services are `docker` with no containers, `incus`, `smartd` publishing to `smartd-x99a`, `netbird` and `nut-server`, although `upsd` did not appear in the 2026-11-28 listeners.

Other listeners: `:22` for SSH, `:631` for CUPS on loopback, Sunshine on `:47984`, `:47989`, `:47990` and `:48010`, KDE Connect on `:1716`, `go-hass-agent` on `127.0.0.1:8223`, DNS on `100.64.0.13:53` through NetBird and `10.42.0.1:53` through dnsmasq on `incusbr0`.

UFW uses `INPUT policy drop`, accepts `wt0` and keeps Docker's `DOCKER-USER` and `DOCKER-FORWARD` chains on the forward path. `/etc/exports` still declares `/mnt/pool/pve-backups` for `192.0.2.10`, but `nfs-server.service` is inactive and disabled as of 2026-11-28. `TODO: re-enable or remove the export.`

## F4DCA-dv6

Verified on 2026-11-28: Proxmox Backup Server 4.2.9 and its proxy with datastore `pg15` on `/mnt/hdd/pbs` (`gc` Sat 18:15, verify daily 04:00, prune 7 daily / 4 weekly / 12 monthly / 2 yearly); Pi-hole FTL v6 on `:80`, `:443`, `:53` and `:123`; unbound on `127.0.0.1:5335`; Incus 6.0.4 with five containers; Syncthing on `:8384`, `:22000` and `:21027`; NetBird 0.82.0; `wpa_supplicant`; `smartd` publishing to `smartd-dv6`; and `restic-containers.timer` at 00:30.

Two custom units remain unexplained in this repo: `cpu-thermal-clamp` for fan and thermal control on the ageing laptop and `tailscale-gro` with its purpose as `TODO`. Podman 5.4.2 is installed with no containers or quadlets. The full table is in [offsite-dv6.md](offsite-dv6.md#2-services). Both disks report SMART PASSED.
