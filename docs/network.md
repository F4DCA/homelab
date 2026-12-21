# PG15 host and network

`F4DCA-PG15` is the Proxmox VE node at `https://192.0.2.10:8006/`. The operator calls it `pve`, and the nftables proposal used the label `pg15`; all three names refer to this one machine. This file records the host configuration, the interfaces that carry mesh routes, both PBS targets, the proxy on CT 101 and DNS. OpenTofu declares guests on this node, so the host setup has to exist before a plan makes sense.

`AGENTS.md` Rule 8 applies here: the agent never runs commands on `F4DCA-PG15` and never uses root credentials. The operator runs the commands below and pastes the output back. A `TODO: confirm on F4DCA-PG15` marks a claim with no evidence in the captured material.

## Host

| Item | Value | Evidence |
| --- | --- | --- |
| Node name | `F4DCA-PG15` | root audit 2026-11-10 |
| PVE version | `pve-manager/9.2.21` | root audit 2026-11-10 |
| Kernel | `7.0.14-24-pve` | root audit 2026-11-10 |
| CPU | Intel i5-9300H, 8 cores | root audit 2026-11-10 |
| RAM | 16 GB, 15 GiB reported through the API; 8 GiB swap | root audit 2026-11-10 |
| Disks | 476.9 GB NVMe (`MZVL8512HELU-00BTW`) holding VG `pve` for `local` and `local-lvm`; 931.5 GB HDD (`ST1000LM049-2GH172`) for `local-hdd` on `/mnt/hdd` | root capture 2026-11-28 |
| Uptime at capture | 19 days | root audit 2026-11-10 |
| REST API | `https://192.0.2.10:8006/` | root audit 2026-11-10 |
| LAN | `192.0.2.10/24` on `vmbr0`, gateway `192.0.2.1` | root audit 2026-11-10 |
| Bridge `vmbr0` | Linux bridge, port `nic0`, STP off | root audit 2026-11-10 |
| Other NICs | `nic1` and `wlo1` present, inactive, not bridge ports | root audit 2026-11-10 |
| SDN | no vnets and no zones | root audit 2026-11-10 |
| Host IPv6 | `vmbr0` auto, `accept_ra 2`, `autoconf 1` | operator file, 2026-11-10 |
| Bridge MTU / VLAN filter | unknown | `TODO: confirm on F4DCA-PG15` with `ip -d link show vmbr0` |
| Guests | 17 LXC plus one QEMU, IDs `100`-`106`, `200`, `201`-`210`; none stopped at the 2026-11-28 capture | root capture 2026-11-28 |
| Overlay route | `100.64.0.0/16 via 192.0.2.2` on `vmbr0` | `/etc/network/interfaces`, 2026-11-10 |
| NetBird CGNAT range | `100.64.0.0/10` | recon 2026-09-08 |
| NetBird WireGuard port | UDP `51820` | recon 2026-09-08 |
| IPv4 forwarding | `1` on the host. There is no `wt0` here; CT 100 is the peer and subnet router | audit 2026-11-10 |

`/cluster/sdn/vnets` and `/cluster/sdn/zones` are both empty, so every guest attaches to the plain Linux bridge `vmbr0`. There is no SDN vnet to name in a guest's network device.

The host firewall at the 2026-11-28 capture was the Proxmox `PVEFW-*` iptables chains with `pve-firewall` enabled and running. `nft list ruleset` was empty. There is no host Docker and no `DOCKER-USER` chain. The committed `configs/pve/pg15-nftables.conf` proposal is not applied.

## Recorded interfaces

Captured on 2026-11-10. CT 100, CT 101 and CT 102 are the only guests with extra routes in their interface files. The other 14 containers use the default static configuration.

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

CT 102 `cloudflared` uses the default static configuration plus one route to the dv6 LAN:

```ini
iface eth0 inet static
        address 192.0.2.41/24
        gateway 192.0.2.1
        post-up ip route add 198.51.100.0/24 via 192.0.2.2
```

CT 100 carries no overlay route in its interface file. The NetBird daemon writes its own policy routing and `wt0` routes, covered in [Mesh wiring](#mesh-wiring-netbird-on-ct-100). CT 101 needs both `post-up` routes because it is a plain LAN host that must reach the overlay and the dv6 LAN. CT 102 only needs the dv6 route.

## Storages

Five storages are defined. IDs and roles are current; free-space figures are the 2026-11-07 baseline except `local-hdd`, rechecked on 2026-11-10. There is no `x99a-hdd`; the backup target on X99A is the PBS server `x99a-pbs`.

| Storage | Type / location | Content | Free / total | Role |
| --- | --- | --- | --- | --- |
| `local` | dir, `/var/lib/vz` | `vztmpl`, `iso`, `backup`, `import` | 81G / 94G | templates, ISOs, local backups, imports |
| `local-lvm` | lvmthin | `rootdir`, `images` | 159G / 349G | container rootfs and VM disks |
| `local-hdd` | dir, `/mnt/hdd` | `images`, `rootdir` | 580G / 916G | HDD pool; its subdirectories back every container bind mount |
| `x99a-pbs` | PBS server `192.0.2.21`, datastore `pg15` | `backup` | 264G / 292G, 28G used | LAN-side PBS target |
| `dv6-pbs` | PBS server `100.64.1.11`, datastore `pg15` | `backup` | 330G / 916G, 58.9% used | offsite PBS target over NetBird |

`local-hdd` is the HDD mounted at `/mnt/hdd`. Every guest `mp*` entry points into a subdirectory of it, so that one mount backs all the bind mounts. Two vzdump jobs write everything to PBS: `backup-6d050660-1114` daily at 00:00 to `dv6-pbs`, and `backup-3ee823cd-1aaf` daily at 02:00 to `x99a-pbs` with `compress zstd`. Both run `all 1`, `mode snapshot` and `notification-system`.

Both PBS storages are shared, use `root@pam` and keep all backups through `prune-backups: keep-all=1`. Pinned fingerprints are `7f:b7:55:b4:…:4d:0d:4d:d3` for `x99a-pbs` and `fd:35:52:30:…:b0:26:c4:0a` for `dv6-pbs`. The free-space figures are a dated baseline, not a live guarantee.

## Nginx Proxy Manager on CT 101

CT 101 at `192.0.2.23` terminates HTTP and HTTPS for lab services. Published names resolve in the Cloudflare zone, and NPM forwards to each backend over plain HTTP. `overleaf.example.net` is the exception: it resolves to the public Cloudflare address and uses the tunnel through CT 102. Immich is reachable as `photos.example.net` through CT 101 but is not in the tunnel.

Operator capture from the NPM proxy-host list, 2026-12-12. This is a capture of the UI, not an independent source of truth:

| Domain | Forward target | Notes |
|---|---|---|
| `baikal.example.net` | `http://192.0.2.39:80` | CalDAV/CardDAV |
| `cx.example.net` | `http://192.0.2.34:3000` | ConvertX |
| `dash.example.net` | `http://198.51.100.17:13813` | Homer dashboard LXC |
| `daybook.example.net` | `http://198.51.100.11:8092` | agents-dv6 service |
| `dv6.example.net` | `https://100.64.1.11:8007` | offsite PBS |
| `fp.example.net` | `http://192.0.2.35:1349` | SnapOtter |
| `ha.example.net` | `http://192.0.2.31:8123` | Home Assistant |
| `hermes.example.net` | `http://100.64.1.12:9119` | Hermes WebUI on agents-dv6 |
| `karakeep.example.net` | `http://198.51.100.15:3000` | Karakeep |
| `llm.example.net` | `http://100.64.0.13:8080` | X99A Strata LLM endpoint |
| `manga.example.net` | `http://192.0.2.36:4567` | Suwayomi |
| `music.example.net` | `http://192.0.2.32:4533` | Navidrome |
| `notes.example.net` | `http://192.0.2.37:8080` | Trilium |
| `npm.example.net` | `http://192.0.2.23:81` | NPM admin UI |
| `ntfy.example.net` | `http://192.0.2.38:80` | notification service |
| `opencode.example.net` | `http://100.64.1.12:4096` | OpenCode on agents-dv6 |
| `overleaf.example.net` | `http://198.51.100.13:7777` | Overleaf |
| `pg15.example.net` | `https://192.0.2.10:8006` | Proxmox VE |
| `photos.example.net` | `http://192.0.2.33:2283` | Immich |
| `pi.example.net` | `http://100.64.1.12:30141` | pi-web on agents-dv6 |
| `pihole.example.net` | `http://192.0.2.30:80` | B860H Pi-hole |
| `routes.example.net` | `http://198.51.100.12:8000` | Routfinder |
| `search.example.net` | `http://192.0.2.28:8888` | SearXNG |
| `webdav.example.net` | `http://192.0.2.24:8090` | SFTPGo WebDAV |

A probe from the authoring host on 2026-12-12 used `curl -k -L --max-time 6 https://<name>.example.net/`. Every captured name returned 200 on `/`, often after a redirect to a login page, apart from `webdav.example.net`, which returned 401 as expected for WebDAV. `overleaf.example.net` resolves to the public Cloudflare address rather than CT 101. `fp.example.net` had no DNS answer from the authoring host at that moment, but the operator confirmed it works from their end. The dashboard LXC resolves `dash.example.net` to CT 101 and cannot reach CT 101 through `*.example.net` from inside that LXC, so that probe says nothing about the proxy host itself.

The NPM database is the authority for the current forward targets. `TODO: confirm on F4DCA-PG15` (`pct exec 101 -- sqlite3 <db path> 'select * from proxy_host'`; exact database path `TODO`).

## DNS, TLS and public access

| Name | Target | Status |
|---|---|---|
| `netbird-jump.example.net` | `192.0.2.2` (CT 100) | historical; used by CT 201 before the authoring work moved to dv6 |
| `*.example.net` service records | `192.0.2.23` (NPM) | Cloudflare zone; `example.net` is registered and resolved at Cloudflare |
| NPM admin | `192.0.2.23:<admin port>` (recon: 81) | `TODO: confirm` |
| Cloudflare Tunnel connector (`cloudflared`) | outbound only; no inbound WAN port is opened for proxied sites | CT 102 |
| Direct/public records | DNS-only, resolving to the host's NetBird address (`100.64.0.11` in the 2026-09 recon) | reachable only from NetBird peers; `TODO: confirm current zone state` |

NPM terminates HTTPS and issues certificates with the Cloudflare DNS challenge for `*.example.net`. Both resolvers, the B860H for the main LAN and dv6 for the offsite LAN, answer `example.net` locally with Pi-hole and unbound.

## Manual steps still to record

Each item is operator work on `F4DCA-PG15`. Capture the exact commands and output here.

- [ ] SSH access for the `hermes` user: keys, `authorized_keys`, sudo policy and whether password login is disabled. `TODO: confirm on F4DCA-PG15`.
- [x] Host package set: captured in the 2026-11-10 audit. No Docker packages or service; Proxmox, nftables, NFS, ZFS tooling and the other host packages are in the package list.
- [x] Storage layout: the five storages are recorded above; the audit captured `pvs`, `vgs`, `lvs` and the mounts.
- [ ] Network config: bridge, NICs, interface files and routes are recorded above; MTU and VLAN flags are still unrecorded (`ip -d link show vmbr0`).
- [x] NetBird setup: enrolment, route advertisement, forwarding and the LAN static route are in [Mesh wiring](#mesh-wiring-netbird-on-ct-100). Guest routes are above; NPM access lists are still open.
- [ ] Proxmox API identity: token `terraform@pve!provider` creation and privileges are in [community-scripts.md](community-scripts.md).
- [ ] Community-script provenance: one block per guest, exact script and parameters, in [community-scripts.md](community-scripts.md).
- [ ] NPM data: certificates and access lists. Proxy-host forward targets were captured on 2026-12-12. `TODO`.
- [x] Docker inventory: no Docker runs on the host as of 2026-11-10. Docker workloads are inside CT 203, CT 207 and CT 208.
- [x] Guest network configuration: host, CT 100, CT 101 and CT 102 interface files are above; CT 102 has the dv6-LAN route only. The other 14 containers use the default configuration.
- [x] Host systemd units: recorded in [services.md](services.md).

## Read-only evidence capture

Run on `F4DCA-PG15` as root and paste the output back. This closes most `TODO` items without changing anything.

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

For X99A, `scripts/x99a-layout.sh` does the same job in one read-only pass and prints to stdout. It is also copied to the sftpgo share under `homelab/audits/`.

## Mesh wiring: NetBird on CT 100

The `61-Subnets` route for `192.0.2.0/24` lists two routing peers: `F4DCA-PG15` through CT 100 at `192.0.2.2` and `F4DCA-B860H`. CT 100 routes between the overlay and the LAN and masquerades mesh traffic. The B860H is a second path into the same subnet. X99A runs the NetBird client but advertises no subnet. All of this lives in the container configuration, the NetBird dashboard and one static route on each host that needs layer-3 access into the mesh.

### Who is what

| Machine | Role | Evidence |
| --- | --- | --- |
| CT 100 `192.0.2.2` | NetBird peer and subnet router for `192.0.2.0/24`; also reports `0.0.0.0/0` and `::/0` | `netbird status` Networks line, `netbird 0.81.4` |
| `dv6` `100.64.1.11` | NetBird peer | `ip route show table 7120` on dv6 contains `192.0.2.0/24 dev wt0` |
| `F4DCA-PG15` host | plain LAN host with a static route into the overlay | `post-up ip route replace 100.64.0.0/16 via 192.0.2.2` |
| CT 101 `192.0.2.23` | plain LAN host with static routes into the overlay and the dv6 LAN | `post-up` lines for `100.64.0.0/16` and `198.51.100.0/24`, both via `192.0.2.2` |
| CT 102 `192.0.2.41` | plain LAN host with a route to the dv6 LAN only | `post-up ip route add 198.51.100.0/24 via 192.0.2.2` |
| `compute` `.159` and `compute-alt` `.201` (PG15 CT 201) | plain LAN hosts with no overlay route | `ip route get 100.64.1.11` resolves `via 192.0.2.1`, so the packet dies at the gateway |

Three peers are configured as exit nodes: `F4DCA-PG15`, `F4DCA-dv6` and `F4DCA-B860H`. None is selected by default, and the operator picks one in the client. CT 100 also reports the default routes in its Networks line.

### The two directions

Mesh to LAN. Every peer installs `192.0.2.0/24 dev wt0 table 7120` because CT 100 advertises that subnet. NetBird's policy rule, `not from all fwmark 0x1bd00 lookup 7120`, sends LAN destinations there. CT 100 forwards the packet from `wt0` to `eth0` and masquerades it, so the LAN host sees `192.0.2.2` as the source. A listener on CT 201 and on `compute` recorded `peer=192.0.2.2`.

LAN to mesh. This works only on hosts that carry a static route for the overlay. Without it, the packet follows the default route to `192.0.2.1`, which has no path into the mesh. With it, the packet goes to CT 100, which holds `100.64.0.0/16` on `wt0` and forwards. Return traffic comes back over the advertised `/24`, so no NAT is needed in this direction when the peer can route to `192.0.2.0/24`.

Forwarding on CT 100:

```bash
cat /etc/sysctl.d/99-ip-forwarding.conf
net.ipv4.ip_forward=1
```

systemd applies the file at boot, so no `sysctl` binary is needed in the container. IPv6 forwarding and `accept_ra=2` were tried during setup and removed; the file now holds the single line above. The NetBird daemon writes the policy routing on CT 100: `ip rule` 105 (`main suppress_prefixlength 0`) and 110 (`not from all fwmark 0x1bd00 lookup 7120`), with table `7120` holding the routes it consumes (`198.51.100.0/24 dev wt0`). Do not add manual routes there.

### NAT rules

| Rule | Where | Effect | Needed? |
| --- | --- | --- | --- |
| masquerade for advertised subnets | NetBird, on CT 100 | LAN hosts see peers as `192.0.2.2` | yes, and it is automatic |
| `iptables -t nat -A POSTROUTING -d 192.0.2.20 -j MASQUERADE` | host `/etc/network/interfaces` `post-up` | traffic to X99A arrives with `192.0.2.10` as source, so the NAS replies there | operator's choice for X99A |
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

   The key URL is the vendor's documented one. The box itself only proves the resulting `.sources` file and keyring path.
3. Enable forwarding:

   ```bash
   printf 'net.ipv4.ip_forward=1\n' > /etc/sysctl.d/99-ip-forwarding.conf
   sysctl --system     # or reboot; systemd-sysctl applies the file
   ```

4. Enrol as root. The original command is not recoverable, so create a fresh setup key:

   ```bash
   netbird up --setup-key <one-time key from the dashboard>
   # or, for SSO:
   netbird login
   ```

5. Configure routes in the NetBird dashboard. Version 0.81.4 has no `--advertise-routes` flag. Create the network route `192.0.2.0/24`, assign this peer, enable the exit node if wanted, then select the route on each peer that needs LAN access. Route approval is cloud-side.
6. Add the overlay route on every host that needs layer-3 access. Both current interface files carry only the `post-up` half; the matching `post-down` keeps a re-run symmetric:

   ```
   post-up ip route replace 100.64.0.0/16 via 192.0.2.2
   post-down ip route del 100.64.0.0/16 via 192.0.2.2
   ```

   `replace` avoids a "File exists" failure when `ifup` runs again. Hosts without this line, including `compute` and CT 201, get the SSH jump but cannot reach `100.64.x` addresses.
7. Keep the X99A masquerade pair alongside the route in the host interfaces file:

   ```
   post-up iptables -t nat -A POSTROUTING -d 192.0.2.20 -j MASQUERADE
   post-down iptables -t nat -D POSTROUTING -d 192.0.2.20 -j MASQUERADE
   ```

8. Recreate the SSH jump account only if the old CT 201 workflow is still needed. The container is named `netbird`; `netbird-jump` was a separate user used before the authoring work moved to dv6.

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

# end to end: the listener must record 192.0.2.2, not the peer's 100.x address
```

### Still open

- Guest interface routes are recorded above for `pve`, CT 100, CT 101 and CT 102. CT 102 has the dv6-LAN route only; the other 14 containers use the default configuration.
- NPM access lists. Mesh traffic reaches LAN services as `192.0.2.2`, so a list allowing only `100.64.0.0/10` cannot match it. Confirm what NPM enforces before relying on that list.
- Whether the exit-node offer on CT 100 is intentional. No peer selects it.
