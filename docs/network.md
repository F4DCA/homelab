# Host and network: what OpenTofu does not manage

The Proxmox VE node is `F4DCA-PG15` (`https://192.0.2.10:8006/`), the machine the
operator calls `pve`. It is an existing host, not something this repo builds. OpenTofu
declares the guests that already exist on it; node networking, the host firewall,
host-side Docker, Nginx Proxy Manager on CT 101, DNS and certificates stay outside the
code.

This file is the record for `AGENTS.md` Rule 8: **the agent never runs commands on
`F4DCA-PG15` and never uses root credentials.** The operator runs the commands below and
pastes the output back. `TODO: confirm on F4DCA-PG15` marks every claim that has no
evidence in the source material. Do not treat those as facts.

The firewall proposal labels this host `pg15` (table `pg15fw`, file `pg15-nftables.conf`);
`pg15`, `pve` and `F4DCA-PG15` all name the same machine.

## 1. Identity and addresses

| Item | Value | Evidence |
|---|---|---|
| Proxmox node name | `F4DCA-PG15` | root audit 2026-11-10 |
| PVE version | `pve-manager/9.2.21` | root audit 2026-11-10 |
| Kernel | `7.0.14-24-pve` | root audit 2026-11-10 |
| CPU / cores | Intel i5-9300H, 8 cores | root audit 2026-11-10 |
| RAM | 16 GB (15 GiB reported by the API) | root audit 2026-11-10 |
| Disks | 476.9 GB NVMe (Samsung `MZVL8512HELU-00BTW`) holding VG `pve` for `local` and `local-lvm`; 931.5 GB HDD (Seagate `ST1000LM049-2GH172`) for `local-hdd` | root capture 2026-11-28 |
| Uptime at capture | 19 days | root audit 2026-11-10 |
| REST API | `https://192.0.2.10:8006/` | root audit 2026-11-10 |
| LAN address | `192.0.2.10/24` on `vmbr0` | root audit 2026-11-10 |
| LAN gateway | `192.0.2.1` | root audit 2026-11-10 |
| LAN subnet | `192.0.2.0/24` | root audit 2026-11-10 |
| Bridge `vmbr0` | Linux bridge, cidr `192.0.2.10/24`, gw `192.0.2.1`, port `nic0` active | root audit 2026-11-10 |
| Other NICs | `nic1` and `wlo1` present but inactive; neither is a bridge port | root audit 2026-11-10 |
| SDN | no vnets, no zones | root audit 2026-11-10 |
| Host IPv6 | `vmbr0` auto with `accept_ra 2`, `autoconf 1` | operator file, 2026-11-10 |
| Bridge MTU / VLAN filter | unknown | `TODO: confirm on F4DCA-PG15` (`ip -d link show vmbr0`) |
| Guest count | 17 LXC + 1 QEMU = 18 guests (`100`-`106`, `200`, `201`-`210`); no stopped guests on 2026-11-28 (`201` back in service, `205` repurposed as `web-extract`) | root capture 2026-11-28 |
| NetBird overlay route | `100.64.0.0/16 via 192.0.2.2` on `vmbr0` | `/etc/network/interfaces`, 2026-11-10 |
| NetBird CGNAT range | `100.64.0.0/10` | recon 2026-09-08 |
| NetBird WireGuard port | UDP `51820` | recon 2026-09-08 |
| IPv4 forwarding | `1`; the host forwards, but has no `wt0` and is not a NetBird peer. CT 100 is the peer and subnet router | audit 2026-11-10 |

The node has no SDN objects: `/cluster/sdn/vnets` and `/cluster/sdn/zones` are both empty.
Every guest therefore attaches to the plain Linux bridge `vmbr0` directly. There is no
SDN vnet to name in a guest's network device.

### Recorded `/etc/network/interfaces`

Captured on 2026-11-10. The host, CT 100, CT 101 and CT 102 are recorded here. CT 102
`cloudflared` is the only other guest with a `post-up` route: the default static config plus
`ip route add 198.51.100.0/24 via 192.0.2.2`. The other 14 containers use the default
configuration and carry no extra routes.

`F4DCA-PG15` host:

```ini
auto lo
iface lo inet loopback

iface nic0 inet manual

auto vmbr0
iface vmbr0 inet static
        address 192.0.2.10/24
        gateway 192.0.2.1
        bridge-ports nic0
        bridge-stp off
        bridge-fd 0
        post-up ip route replace 100.64.0.0/16 via 192.0.2.2
        post-up iptables -t nat -A POSTROUTING -d 192.0.2.20 -j MASQUERADE
        post-down iptables -t nat -D POSTROUTING -d 192.0.2.20 -j MASQUERADE

iface vmbr0 inet6 auto
        accept_ra 2
        autoconf 1

iface nic1 inet manual

source /etc/network/interfaces.d/*
```

CT 100 `netbird`:

```ini
auto lo
iface lo inet loopback

auto eth0
iface eth0 inet static
        address 192.0.2.2/24
        gateway 192.0.2.1

iface eth0 inet6 dhcp
```

CT 101 `nginxproxymanager`:

```ini
auto lo
iface lo inet loopback

auto eth0
iface eth0 inet static
        address 192.0.2.23/24
        gateway 192.0.2.1
        post-up ip route add 100.64.0.0/16 via 192.0.2.2
        post-up ip route add 198.51.100.0/24 via 192.0.2.2

iface eth0 inet6 dhcp
```

CT 100 carries no overlay route in this file: the NetBird daemon writes its policy routing
and `wt0` routes itself (see §10). CT 101 needs both `post-up` routes because it is a plain
LAN host that must reach the overlay and the dv6 LAN.

CT 102 `cloudflared` uses the default static config plus one route to the dv6 LAN (excerpt):

```ini
iface eth0 inet static
        address 192.0.2.254/24
        gateway 192.0.2.1
        post-up ip route add 198.51.100.0/24 via 192.0.2.2
```

### Storages

Five storages are defined. The IDs and roles are current; free/total figures are the
2026-11-07 baseline except `local-hdd`, which was rechecked on 2026-11-10. There is no
`x99a-hdd`; the `x99a` backup target is the PBS server `x99a-pbs`.

| Storage | Type / location | Content | Free / total | Role |
|---|---|---|---|---|
| `local` | dir, `/var/lib/vz` | `vztmpl`, `iso`, `backup`, `import` | 81G / 94G | templates, ISOs, local backups, imports |
| `local-lvm` | lvmthin | `rootdir`, `images` | 159G / 349G | container rootfs and VM disks; every LXC disk lives here |
| `local-hdd` | dir, `/mnt/hdd` | `images`, `rootdir` | 580G / 916G | HDD pool; its subdirectories back every bind mount (`/mnt/hdd/agents`, `/mnt/hdd/syncthing`, ...) |
| `x99a-pbs` | PBS server `192.0.2.21`, datastore `pg15` | `backup` | 264G / 292G (28G used) | LAN-side PBS target |
| `dv6-pbs` | PBS server `100.64.1.11`, datastore `pg15` | `backup` | 330G / 916G (58.9% used) | offsite PBS target over NetBird |

`local-hdd` is the HDD mounted at `/mnt/hdd`; the bind-mount paths in the guest inventory
are subdirectories of it, so that one mount backs every container `mp*` entry.

Two consequences applied when the proposal was written:

1. **FORWARD stays permissive.** CT 100 advertises the LAN subnet and reports default
   routes, but no peer selects it as an exit node. The live host `FORWARD` policy is
   `ACCEPT`.
2. **Host `INPUT` did not gate published container ports.** This applied while Docker ran
   on the host. There is no host Docker on 2026-11-10; the `DOCKER-USER` material in §3 is
   historical.

## 2. Host firewall: live Proxmox chains and the `pg15fw` proposal

> **Live state 2026-11-28:** `nft list ruleset` is empty (no nftables tables at all), so the
> host firewall is entirely the Proxmox `PVEFW-*` iptables chains; `pve-firewall status`
> reports `enabled/running`. There is no `pg15fw` table and no Docker on this host. The `pg15fw` material below is the committed proposal, not the live
> policy. Sections 3 to 5 describe the retired host-Docker setup and are historical.

Committed in [`configs/pve/pg15-nftables.conf`](../configs/pve/pg15-nftables.conf)
(sha256 `5586bf43607e4150adbfd2741f104fd353c8c68c8e608b1a50d8679ddf6f4ae7`); it was not
present in the live ruleset on 2026-11-10.

Design constraints, all visible in the file:

- **No `flush ruleset`, anywhere.** A flush would wipe Docker's `ip`/`ip6`/`nat` tables
  and NetBird's runtime rules.
- **Table name `inet pg15fw` is unique to this firewall.** Apply means
  `delete table inet pg15fw` + re-add; nothing else is touched.
- **Only the `input` hook is bound**, `policy drop`. `forward` and `output` are never
  bound, so Docker networking and NetBird exit-node routing are unaffected.
- **Table-scoped reload** (`nft -f` on just this file) is safe to run while Docker and
  NetBird are live.

Allow list in `chain input`, in order:

| Rule | Why |
|---|---|
| `iifname "lo" accept` | local services, resolved, dbus, local web UI |
| `ct state established,related accept` | replies to host-initiated traffic (NetBird control plane, apt, NTP, image pulls) |
| `iifname "wt0" accept` | all NetBird peers may reach all host services (intended posture) |
| `ip saddr 100.64.0.0/10 accept` | NetBird CGNAT space, belt and braces |
| `ip saddr 192.0.2.0/24 accept` | LAN; the host's own address sits on `vmbr0`/`nic0`, `wlo1` is unused |
| `ip saddr 172.16.0.0/12 accept` | containers reaching host services (RFC1918, not routable from LAN) |
| `ip6 saddr fe80::/10 accept` | NDP, DHCPv6, mDNS v6 |
| `udp dport 51820 accept` | NetBird WireGuard endpoint / NAT traversal |
| `udp dport 68 accept` | DHCP client replies (router `.1` is already covered by the LAN rule) |
| `ip daddr 224.0.0.251 udp dport 5353 accept` / `ip6 daddr ff02::fb udp dport 5353 accept` | mDNS |
| `ip saddr 192.0.2.0/24 ip protocol icmp accept` | ping/traceroute from LAN only; WAN ICMP dropped |

### Live state vs. this file

Neither the 2026-11-10 audit nor the 2026-11-28 capture found a `pg15fw` table. The live
policy is the Proxmox `PVEFW-*` chains alone — by 2026-11-28 `nft list ruleset` was empty and
there is no `DOCKER-USER` chain either. The committed file is an unapplied proposal. Read it
before applying anything.

If a future apply produces a different ruleset, the live output wins. Update this section
and `configs/pve/pg15-nftables.conf` together.

### Apply

The repo has no checkout on `F4DCA-PG15`. Copy `configs/pve/pg15-nftables.conf` to the host
first (however you administer it; the agent does not), then run these as root with
`pg15-nftables.conf` in the working directory:

```bash
# 0. read-only pre-check
sudo nft list tables
sudo nft list table inet pg15fw 2>/dev/null || echo "pg15fw not loaded"

# 1. back up the live kernel ruleset and the boot config
ts=$(date +%Y%m%d-%H%M%S)
sudo nft list ruleset > "/root/nftables-backup-${ts}.ruleset"
sudo cp -a /etc/nftables.conf "/etc/nftables.conf.bak-${ts}"

# 2. parse-check without binding any hook: the hook line also carries
#    "policy drop;", so deleting it yields an unbound chain with no traffic effect
sed -e 's/^table inet pg15fw {/table inet pg15fw_scratch {/' \
    -e '/^[[:space:]]*type filter hook/d' \
    pg15-nftables.conf > /tmp/pg15fw-scratch.nft
sudo nft -f /tmp/pg15fw-scratch.nft
sudo nft delete table inet pg15fw_scratch

# 3. load ONLY our table (never "flush ruleset")
sudo nft delete table inet pg15fw 2>/dev/null || true
sudo nft -f pg15-nftables.conf

# 4. install for boot: nftables.service reads /etc/nftables.conf at boot
sudo cp -a pg15-nftables.conf /etc/nftables.conf
```

### Verify

```bash
sudo nft list table inet pg15fw            # policy drop + the rules above
ip -br addr show wt0                       # tunnel interface exists
netbird status | grep 'Management: Connected'
ss -tln | grep -E ':22 |:80 |:2049 |:8787|:8899'
systemctl is-active nftables docker
sudo iptables -S DOCKER-USER                 # §3 still applied
```

Published-port smoke test (the apply script compares HTTP codes before/after, so a
code change is a failure). Run it once before step 3 and once after:

```bash
for h in 127.0.0.1 192.0.2.10; do
  for p in 80 443 8123 8787 8899; do
    printf '%s:%s %s\n' "$h" "$p" \
      "$(curl -s -o /dev/null --max-time 4 -w '%{http_code}' "http://${h}:${p}/")"
  done
done
```

### Restore

The original apply procedure had a hard rollback contract: if **any** check failed, it
deleted `inet pg15fw` and restored the backed-up `/etc/nftables.conf` instead of leaving a
half-applied policy. Keep that behavior if you script this: verify first, then keep or roll
back, never "fix forward" on a live firewall.

Surgical rollback: removes only `inet pg15fw`, restores the newest boot config, never
flushes the kernel ruleset.

```bash
sudo nft delete table inet pg15fw
sudo cp -a "$(ls -1t /etc/nftables.conf.bak-* | head -1)" /etc/nftables.conf
sudo nft list tables
```

Emergency full-open (last resort: it wipes Docker's and NetBird's runtime tables, and
Docker needs a restart afterwards to recreate its chains):

```bash
sudo nft flush ruleset
```

## 3. Host Docker: none (historical proposal)

No Docker packages, service, containers or `DOCKER-USER` chain exist on PG15 as of
2026-11-10. The material below is the retired host-Docker restriction design, kept only as
history. Docker workloads now run inside guests.

Docker's `FORWARD` path jumps to `DOCKER-USER` **before** `DOCKER-ISOLATION-STAGE-1/2` and
`DOCKER`, so rules there gate every container-bound forwarded packet. Docker empties
`DOCKER-USER` on daemon restart, so the rules are re-applied by a oneshot unit that is
`PartOf=docker.service`.

IPv4 rules, exact order (`DROP` last):

| # | Rule | Why |
|---|---|---|
| 1 | `-m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT` | never kill replies |
| 2 | `-i lo -j ACCEPT` | host to its own published port |
| 3 | `-i wt0 -j ACCEPT` | any NetBird peer, independent of peer IP |
| 4 | `-s 100.64.0.0/10 -j ACCEPT` | NetBird CGNAT, belt and braces |
| 5 | `-s 192.0.2.0/24 -j ACCEPT` | LAN; removed by the strict revision (§2) |
| 6 | `-s 172.16.0.0/12 -j ACCEPT` | container bridges to published ports and container egress |
| 7 | `-j DROP` | everything else: WAN-sourced and rogue subnets |

IPv6 rules: conntrack, `lo`, `wt0`, `fe80::/10` (LAN link-local), `fd00::/8` (NetBird
IPv6 ULA **and** Docker bridge ULA), then `DROP`.

Installed script `/usr/local/sbin/docker-published-restrict.sh` (`apply|remove|status`,
idempotent):

```bash
#!/usr/bin/env bash
set -euo pipefail
export PATH="/usr/sbin:/usr/bin:/sbin:/bin:$PATH"

ACTION="${1:-apply}"
NB_IF="${NB_IF:-wt0}"
LAN_V4="${LAN_V4:-192.0.2.0/24}"
NB_V4="${NB_V4:-100.64.0.0/10}"
DOCKER_V4="${DOCKER_V4:-172.16.0.0/12}"

apply_v4() {
  iptables -F DOCKER-USER
  iptables -A DOCKER-USER -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
  iptables -A DOCKER-USER -i lo -j ACCEPT
  iptables -A DOCKER-USER -i "$NB_IF" -j ACCEPT
  iptables -A DOCKER-USER -s "$NB_V4" -j ACCEPT
  iptables -A DOCKER-USER -s "$LAN_V4" -j ACCEPT
  iptables -A DOCKER-USER -s "$DOCKER_V4" -j ACCEPT
  iptables -A DOCKER-USER -j DROP
}
apply_v6() {
  ip6tables -F DOCKER-USER
  ip6tables -A DOCKER-USER -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
  ip6tables -A DOCKER-USER -i lo -j ACCEPT
  ip6tables -A DOCKER-USER -i "$NB_IF" -j ACCEPT
  ip6tables -A DOCKER-USER -s fe80::/10 -j ACCEPT
  ip6tables -A DOCKER-USER -s fd00::/8 -j ACCEPT
  ip6tables -A DOCKER-USER -j DROP
}

case "$ACTION" in
  apply)
    iptables -L DOCKER-USER >/dev/null 2>&1 || { echo "ERROR: DOCKER-USER missing (is docker running?)"; exit 1; }
    apply_v4
    if ip6tables -L DOCKER-USER >/dev/null 2>&1; then apply_v6; else echo "note: no ip6 DOCKER-USER chain"; fi
    echo "OK: DOCKER-USER (v4+v6) restricted; default DROP."
    ;;
  remove)
    iptables -F DOCKER-USER
    ip6tables -F DOCKER-USER 2>/dev/null || true
    echo "OK: DOCKER-USER flushed (docker-default empty state)."
    ;;
  status)
    echo "--- v4 ---"; iptables -S DOCKER-USER 2>/dev/null || echo missing
    echo "--- v6 ---"; ip6tables -S DOCKER-USER 2>/dev/null || echo missing
    ;;
  *) echo "usage: $0 {apply|remove|status}"; exit 1;;
esac
```

Unit `/etc/systemd/system/docker-published-restrict.service`:

```ini
[Unit]
Description=Restrict Docker published ports to LAN+NetBird (DOCKER-USER chain)
After=docker.service
Requires=docker.service
PartOf=docker.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/sbin/docker-published-restrict.sh apply
ExecStop=/usr/local/sbin/docker-published-restrict.sh remove

[Install]
WantedBy=docker.service
```

Install, enable and verify (root on `F4DCA-PG15`):

```bash
sudo install -m 0755 docker-published-restrict.sh /usr/local/sbin/docker-published-restrict.sh
sudo install -m 0644 docker-published-restrict.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now docker-published-restrict.service
sudo systemctl status --no-pager docker-published-restrict.service
sudo iptables -S DOCKER-USER
sudo ip6tables -S DOCKER-USER
sudo iptables -L DOCKER-USER -v -n -x     # DROP counter should stay near 0
```

Re-apply after any Docker restart (the unit does it automatically; this is the manual
equivalent):

```bash
sudo systemctl restart docker-published-restrict.service
```

Restore (surgical, leaves `FORWARD`/NAT and `inet pg15fw` untouched):

```bash
sudo systemctl disable --now docker-published-restrict.service
sudo iptables -F DOCKER-USER
sudo ip6tables -F DOCKER-USER
sudo rm -f /etc/systemd/system/docker-published-restrict.service \
           /usr/local/sbin/docker-published-restrict.sh
sudo systemctl daemon-reload
```

Note: on Docker 29.8 (the 2026-09 material), published TCP ports are also served by the
userland `docker-proxy`, whose connections follow host `INPUT` (gated by `pg15fw`). Both
surfaces are covered.

### Status of the strict revision

`TODO: confirm on F4DCA-PG15`. The committed rules include the LAN accept. The proposed strict
revision removes the `-s 192.0.2.0/24` line, which makes every published port
NetBird-only. `sudo iptables -S DOCKER-USER` is the authoritative answer.

## 4. Published ports observed in the 2026-09 recon

Historical host-Docker list, kept because it is what the firewall rules were written
against. Guest inventory is authoritative in
[architecture.md](architecture.md#guest-inventory); most of these services may now listen
inside their own guest instead of on the host. `TODO: confirm on F4DCA-PG15`
(`sudo ss -ltnp`, `sudo docker ps --format '{{.Names}}\t{{.Ports}}'`).

| Service | Port(s) |
|---|---|
| Nginx Proxy Manager | 80, 81 (admin), 82, 443, 444 |
| Home Assistant | 8123 |
| MQTT | 1883 |
| Immich | 2283 |
| Syncthing | 22000/tcp + 22000/udp, 21027/udp discovery, 8384 GUI |
| NFS | 2049 (+ rpcbind 111, dynamic mountd/statd) |
| Hermes WebUI | 8787, 8899 |
| Wyoming (piper / whisper) | 10200 / 10300 |

## 5. Removing host publishes: shared `npm_shared` network (historical)

Documented design (2026-09-12) for host-side compose stacks, so apps have **no host
socket** and are reachable only through the proxy:

1. `sudo docker network create npm_shared`
2. Each app joins `npm_shared`; its `ports:` block is deleted.
3. Nginx Proxy Manager joins `npm_shared` too and keeps its own published ports.
4. NPM proxy hosts are re-pointed from `192.0.2.10:<port>` to the container name and
   internal port (for example `http://authentik-server:9000`).
5. `sudo docker compose up -d` per stack.

The migration was prepared as a dry-run script against copies of the compose files, so
**nothing in this repo can assert it was applied**. `TODO: confirm on F4DCA-PG15`:

```bash
sudo docker network ls | grep npm_shared
sudo docker ps --format '{{.Names}}\t{{.Ports}}'
```

Exclusions by design: Syncthing (22000), MQTT 1883, and the ESPHome/Matter host-network
stack keep their host sockets because LAN devices need them directly.

NPM-side enforcement for anything still proxied: one Access List `NetBird only` with
CIDR `100.64.0.0/10` (stable across NetBird IP reassignment), applied to every internal
proxy host and to the NPM admin UI. Public hosts keep the default list.

## 6. Nginx Proxy Manager (CT 101, `192.0.2.23`)

All HTTP(S) entry points terminate on CT 101. From NPM, a backend that is still published
on the host is **always** reached as `192.0.2.10:<port>`, never by hostname and never
by the host's NetBird address.

Add a proxy host:

1. Open the admin UI on CT 101 at port `81` from a NetBird peer
   (`TODO: confirm on F4DCA-PG15`: port, scheme, and whether it is restricted to NetBird;
   `81` is what the 2026-09 recon lists as the NPM admin port).
2. **Hosts → Proxy Hosts → Add Proxy Host**.
3. *Details*:
   - Domain Names: `<service>.example.net`
   - Scheme: `http`
   - Forward Hostname / IP: `192.0.2.10`
   - Forward Port: the service's published port (table in §4)
   - Websockets Support: on for apps that need it (`TODO: confirm per app`)
   - Block Common Exploits: on
4. *SSL*: select or request the certificate, enable Force SSL
   (issuance method: `TODO: confirm in NPM → SSL Certificates`).
5. *Access List*: `NetBird only` (`100.64.0.0/10`) for internal services.
6. Save, then verify from a NetBird peer and from a LAN client (LAN must fail for
   NetBird-only hosts).

Backends that listen on their own guest IP rather than a host-published port are an
exception: record the actual forward target per proxy host during discovery. The NPM
database is authoritative: `TODO: confirm on F4DCA-PG15`
(`pct exec 101 -- sqlite3 <db path> 'select * from proxy_host'`; exact DB path `TODO`).

## 7. DNS, TLS and public access

| Name | Target | Status |
|---|---|---|
| `netbird-jump.example.net` | `192.0.2.2` (CT 100) | historical; used by CT 201 before the move to dv6 |
| `*.example.net` service records | `192.0.2.23` (NPM) | Cloudflare zone; `example.net` is registered and resolved at Cloudflare |
| NPM admin | `192.0.2.23:<admin port>` (recon: 81) | `TODO: confirm` |
| Cloudflare Tunnel connector (`cloudflared`) | outbound only; no inbound WAN port is opened for proxied sites | CT 102 |
| Direct/public records | DNS-only, resolving to the host's NetBird address (`100.64.0.11` in the 2026-09 recon) | reachable only from NetBird peers; `TODO: confirm current zone state` |

TLS: NPM terminates HTTPS and issues certificates with the Cloudflare DNS challenge for
`*.example.net`. The domain and public records live in Cloudflare.

## 8. Host-side manual steps still to record (Rule 8 queue)

Each item is operator work on `F4DCA-PG15`; capture the exact commands and output here.

- [ ] SSH access for the `hermes` user (keys, `authorized_keys`, sudo policy, whether
      password login is disabled). `TODO: confirm on F4DCA-PG15`.
- [x] Host package set: captured in the 2026-11-10 audit. No Docker packages or service;
      Proxmox, nftables, NFS, ZFS tooling and the other host packages are in the package list.
- [x] Storage layout: the five storages are recorded in §1; the 2026-11-10 audit
      captured `pvs`, `vgs`, `lvs` and the mounts.
- [ ] Network config: the bridge, NICs, interface files and routes are recorded in §1;
      the MTU/VLAN flags are still unrecorded (`ip -d link show vmbr0`).
- [x] NetBird setup: enrolment, route advertisement, forwarding and the LAN static
      route are recorded in §10. The guest routes are recorded in §1; NPM access lists are
      still open.
- [ ] Proxmox API identity: token `terraform@pve!provider` creation and privileges:
      see [community-scripts.md](community-scripts.md).
- [ ] Community-script provenance: one block per guest, exact script and parameters:
      see [community-scripts.md](community-scripts.md).
- [ ] NPM data: proxy host list, certificates, access lists. `TODO`.
- [x] Docker/compose inventory: no Docker runs on the host as of 2026-11-10. Docker
      workloads are inside CT 203, CT 207 and CT 208.
- [x] Guest network configuration: the host, CT 100, CT 101 and CT 102 files are in §1;
      CT 102 has the dv6-LAN route only. The other 14 containers use the default config.
- [x] Host systemd units: recorded in [services.md](services.md).

## 9. Read-only evidence capture

Run on `F4DCA-PG15` as root and paste the output back; this closes most `TODO`s above without
changing anything.

```bash
hostname; ip -d link show vmbr0
ip -br addr; ip route
cat /etc/network/interfaces
ss -ltnp
nft list tables; nft list table inet pg15fw
iptables -S DOCKER-USER; ip6tables -S DOCKER-USER
cat /etc/pve/storage.cfg
pvs; vgs; lvs; zpool status 2>/dev/null
netbird status -d
docker version --format '{{.Server.Version}}'; docker ps --format '{{.Names}}\t{{.Ports}}'
```

For X99A specifically, `scripts/x99a-layout.sh` does the same job in one read-only pass and
prints to stdout; it is also copied to the sftpgo share under `homelab/audits/`.

## 10. Mesh wiring: NetBird on CT 100

The `61-Subnets` route for `192.0.2.0/24` lists two routing peers: `F4DCA-PG15` (CT 100,
`192.0.2.2`) and `F4DCA-B860H`. CT 100 routes between the overlay and the LAN and
masquerades mesh traffic; the B860H is a second path into the same subnet. X99A runs the
NetBird client but advertises no subnet. Nothing here lives in OpenTofu; the pieces are the container's own config, the
NetBird dashboard, and one static route on each host that needs layer-3 access into the
mesh.

### Who is what

| Machine | Role | Evidence |
| --- | --- | --- |
| CT 100 `192.0.2.2` | NetBird peer and subnet router for `192.0.2.0/24`; also reports `0.0.0.0/0` and `::/0` | `netbird status` Networks line, `netbird 0.81.4` |
| `dv6` `100.64.1.11` | NetBird peer | `ip route show table 7120` on dv6 contains `192.0.2.0/24 dev wt0` |
| `F4DCA-PG15` (host) | plain LAN host with a static route into the overlay | `post-up ip route replace 100.64.0.0/16 via 192.0.2.2` |
| CT 101 `192.0.2.23` | plain LAN host with static routes into the overlay and the dv6 LAN | two `post-up` lines for `100.64.0.0/16` and `198.51.100.0/24`, both via `192.0.2.2` |
| CT 102 `192.0.2.254` | plain LAN host with a route to the dv6 LAN only | `post-up ip route add 198.51.100.0/24 via 192.0.2.2` |
| `compute` `.159` and `compute-alt` `.201` (PG15 CT 201) | plain LAN hosts, no overlay route | `ip route get 100.64.1.11` resolves `via 192.0.2.1`, so the packet dies at the gateway |

Three peers are configured as exit nodes: `F4DCA-PG15`, `F4DCA-dv6` and `F4DCA-B860H`. None is selected by default; the operator picks one in the client. CT 100 also reports the default routes in its Networks line.

### The two directions

Mesh to LAN. Every peer installs `192.0.2.0/24 dev wt0 table 7120` because CT 100 advertises that subnet, and NetBird's policy rule (`not from all fwmark 0x1bd00 lookup 7120`) sends LAN destinations there. CT 100 forwards the packet from `wt0` to `eth0` and masquerades it, so the LAN host sees `192.0.2.2` as the source. A listener on CT 201 and on `compute` recorded `peer=192.0.2.2`; CT 201 has since been stopped and moved to dv6.

LAN to mesh. Works only on hosts that carry a static route for the overlay. Without it the packet follows the default route to `192.0.2.1`, which has no path into the mesh, and it is dropped. With it, the packet goes to CT 100, which holds `100.64.0.0/16` on `wt0` and forwards. Return traffic comes back over the advertised `/24`, so no NAT is needed in this direction when the peer can route to `192.0.2.0/24`.

Forwarding prerequisite, present on CT 100:

```bash
cat /etc/sysctl.d/99-ip-forwarding.conf
net.ipv4.ip_forward=1
```

systemd applies it at boot, so no `sysctl` binary is needed in the container (it is in fact not installed). IPv6 forwarding and `accept_ra=2` were tried during setup and removed afterwards; the current file has the single line above.

The policy routing on CT 100 is written by the NetBird daemon, not by hand: `ip rule` 105 (`main suppress_prefixlength 0`) and 110 (`not from all fwmark 0x1bd00 lookup 7120`), with table `7120` holding the routes it consumes (`198.51.100.0/24 dev wt0`). Do not add manual routes there; they will fight the daemon.

### NAT, and which rules are real

| Rule | Where | Effect | Needed? |
| --- | --- | --- | --- |
| masquerade for advertised subnets | NetBird, on CT 100 | LAN hosts see peers as `192.0.2.2` | yes, and it is automatic |
| `iptables -t nat -A POSTROUTING -d 192.0.2.20 -j MASQUERADE` | host `/etc/network/interfaces` `post-up` | anything sent to `x99a` arrives with `192.0.2.10` as source, so the NAS replies there | operator's choice for x99a |
| `iptables -t nat -A POSTROUTING -o wt0 -j MASQUERADE` | one-off in the original CT 100 setup | LAN-initiated traffic would appear to peers as `100.64.0.11` | no. Nothing persists it and the advertised `/24` makes the return path work without it |

### Replicating it from a fresh container

1. Container shape, as recorded in `guests.tf`: unprivileged, `features` `nesting=1` and `keyctl=1`, 1 core, 128 MB, 2 GB disk on `local-lvm`, `eth0` static `192.0.2.2/24` with gateway `192.0.2.1`, IPv6 automatic, tag `network;vpn`.
2. Install NetBird from its own repository. The `.sources` file on the working box reads:

   ```
   Types: deb
   URIs: https://pkgs.netbird.io/debian
   Suites: stable
   Components: main
   Signed-By: /etc/apt/keyrings/netbird.gpg
   ```

   ```bash
   install -d -m 0755 /etc/apt/keyrings
   curl -fsSL https://pkgs.netbird.io/debian/public.key \
     | gpg --dearmor -o /etc/apt/keyrings/netbird.gpg
   cat > /etc/apt/sources.list.d/netbird.sources <<'EOF'
   Types: deb
   URIs: https://pkgs.netbird.io/debian
   Suites: stable
   Components: main
   Signed-By: /etc/apt/keyrings/netbird.gpg
   EOF
   apt update && apt install -y netbird
   ```

   The key URL is the vendor's documented one; the box itself only proves the resulting `.sources` file and keyring path.
3. Enable forwarding:

   ```bash
   printf 'net.ipv4.ip_forward=1\n' > /etc/sysctl.d/99-ip-forwarding.conf
   sysctl --system     # or reboot; systemd-sysctl applies the file
   ```

4. Enrol as root. The exact original invocation is not recoverable (`/var/lib/netbird` is root-only, and the shell history does not contain it), so create a fresh setup key:

   ```bash
   netbird up --setup-key <one-time key from the dashboard>
   # or, for SSO:
   netbird login
   ```

5. Configure routes in the NetBird dashboard, not on the box. In 0.81.4 there is no `--advertise-routes` flag and the string is absent from the binary; `netbird status` Networks reflects what the dashboard assigns. Create the network route `192.0.2.0/24`, assign this peer, enable exit node if wanted, then select the route on each peer that needs LAN access. Route approval is cloud-side and cannot be done from the container.
6. Add the overlay route on every host that needs layer-3 access. Both today's files carry
   only the `post-up` half; the matching `post-down` keeps a re-run symmetric:

   ```
   post-up ip route replace 100.64.0.0/16 via 192.0.2.2
   post-down ip route del 100.64.0.0/16 via 192.0.2.2
   ```

   `replace` rather than `add`, so re-running `ifup` does not fail with "File exists". Hosts without this line, including `compute` and the stopped CT 201, only get the SSH jump and cannot reach `100.64.x` addresses.
7. Host-only extra, the x99a masquerade pair, kept alongside the route in the host interfaces file:

   ```
   post-up iptables -t nat -A POSTROUTING -d 192.0.2.20 -j MASQUERADE
   post-down iptables -t nat -D POSTROUTING -d 192.0.2.20 -j MASQUERADE
   ```

8. Recreate the SSH jump account only if you still need the old `agents` workflow. The
   container is `netbird`; `netbird-jump` was a separate normal user used by CT 201 before
   it moved to dv6. Current machines do not use it.

### Verifying a rebuild

```bash
# on CT 100
netbird status | grep -E 'Networks|NetBird IP'
cat /proc/sys/net/ipv4/ip_forward          # 1
nft list ruleset | grep -c masq            # NetBird's own NAT, needs root

# on a mesh peer
ip route get 192.0.2.10                # dev wt0 table 7120
ip route show table 7120 | grep 192.0.2.0/24

# on a LAN host that should have access
ip route get 100.64.1.11                   # via 192.0.2.2

# end to end, from a mesh peer to a LAN listener:
# the listener must record 192.0.2.2, not the peer's 100.x address
```

### Still open

- Guest interface routes are recorded for `pve`, CT 100, CT 101 and CT 102 in §1. CT 102 has the dv6-LAN route only; the other 14 containers use the default configuration with no extra `post-up` routes.
- NPM access lists. Mesh traffic reaches LAN services as `192.0.2.2`, so an access list that allows only `100.64.0.0/10` cannot match it. Confirm what NPM actually enforces before relying on that list.
- Whether the exit-node offer on CT 100 is intentional. Nothing selects it.
