# Listening ports

Captured with `ss -tulpn`. The X99A and dv6 rows and the PG15 host row are from the 2026-11-28
captures; the per-guest PG15 rows are still the 2026-11-10 audit. `loopback` means the socket
is bound to `127.0.0.1` or `::1` and is not reachable from the LAN. All 18 PG15 guests were
running on 2026-11-28, including CT 205, which now runs `web-extract`.

## Hosts

| Host | Service | Port(s) | Bind |
| --- | --- | --- | --- |
| PG15 | SSH | 22/tcp | all |
| PG15 | Proxmox API | 8006/tcp | all |
| PG15 | SPICE proxy | 3128/tcp | all |
| PG15 | rpcbind | 111/tcp, 111/udp | all |
| PG15 | pvedaemon | 85/tcp | loopback |
| PG15 | Postfix | 25/tcp | loopback |
| PG15 | NUT `upsd` | 3493/tcp | all |
| PG15 | chrony | 323/udp | loopback |
| X99A | SSH | 22/tcp | all |
| X99A | Strata | 8080/tcp | all |
| X99A | Immich ML | 3003/tcp | image only; no container running on 2026-11-28 |
| X99A | dnsmasq DNS | 53/tcp, 53/udp | `10.42.0.1` (incusbr0, currently down) |
| X99A | NetBird DNS | 53/tcp, 53/udp | `100.64.0.13` |
| X99A | CUPS | 631/tcp | loopback |
| X99A | go-hass-agent | 8223/tcp | loopback |
| X99A | Syncthing GUI | 8384/tcp | loopback |
| X99A | KDE Connect | 1716/tcp+udp | all |
| X99A | Syncthing | 22000/tcp+udp, 21027/udp | all |
| X99A | Sunshine | 47984, 47989, 47990, 48010/tcp | all |
| X99A | containerd | 42169/tcp | loopback |
| dv6 | SSH | 22/tcp | all |
| dv6 | Pi-hole web | 80/tcp, 443/tcp | all |
| dv6 | Pi-hole DNS | 53/tcp+udp | `198.51.100.10`, `127.0.0.1` and link-local IPv6; serves the offsite LAN |
| dv6 | dnsmasq DNS | 53/tcp+udp | `10.10.10.1` |
| dv6 | NetBird DNS | 53/tcp+udp | `100.64.1.11` |
| dv6 | Pi-hole NTP | 123/udp | all |
| dv6 | Proxmox Backup Server | 8007/tcp | all |
| dv6 | PBS local API | 82/tcp | loopback |
| dv6 | unbound | 5335/tcp+udp | loopback |
| dv6 | Syncthing GUI | 8384/tcp | all |
| dv6 | Syncthing | 22000/tcp+udp, 21027/udp | all |
| dv6 | Postfix | 25/tcp | loopback |

## PG15 guests

| Guest | Service | Port(s) |
| --- | --- | --- |
| 100 `netbird` | SSH | 22/tcp |
| 100 `netbird` | NetBird DNS | 53/tcp+udp on `100.64.0.11` |
| 100 `netbird` | WireGuard | 51820/udp |
| 101 `nginxproxymanager` | HTTP / HTTPS | 80/tcp, 443/tcp |
| 101 `nginxproxymanager` | Admin UI | 81/tcp |
| 101 `nginxproxymanager` | Internal `bun` listener | 3000/tcp |
| 102 `cloudflared` | Metrics | 20241/tcp loopback |
| 102 `cloudflared` | SSH | 22/tcp |
| 103 `syncthing` | Sync | 22000/tcp+udp |
| 103 `syncthing` | Discovery | 21027/udp |
| 103 `syncthing` | GUI | 8384/tcp |
| 103 `syncthing` | SSH | 22/tcp |
| 104 `sftpgo` | SFTP | 2022/tcp |
| 104 `sftpgo` | Web UI | 8080/tcp |
| 104 `sftpgo` | WebDAV | 8090/tcp |
| 104 `sftpgo` | SSH | 22/tcp |
| 105 `baikal` | HTTP | 80/tcp |
| 105 `baikal` | PostgreSQL | 5432/tcp loopback |
| 105 `baikal` | SSH | 22/tcp |
| 106 `ntfy` | HTTP | 80/tcp |
| 106 `ntfy` | SSH | 22/tcp |
| 200 `haos` | Home Assistant | 8123/tcp |
| 200 `haos` | Observer | 4357/tcp |
| 200 `haos` | go2rtc | 18554/tcp loopback, 18555/tcp |
| 200 `haos` | mDNS / SSDP / LLMNR | 5353/udp, 1900/udp, 5355/tcp+udp |
| 201 `agents` | SSH | 22/tcp |
| 202 `llama-server` | Embedding API | 10802/tcp |
| 202 `llama-server` | SSH | 22/tcp |
| 203 `navidrome` | Navidrome | 4533/tcp |
| 203 `navidrome` | Explo | 7288/tcp |
| 203 `navidrome` | SSH | 22/tcp |
| 204 `immich` | Immich API / web | 2283/tcp |
| 204 `immich` | Machine learning | 3003/tcp |
| 204 `immich` | Internal Immich listener | 43657/tcp |
| 204 `immich` | PostgreSQL | 5432/tcp loopback |
| 204 `immich` | Redis | 6379/tcp loopback |
| 204 `immich` | SSH | 22/tcp |
| 206 `convertx` | Web UI | 3000/tcp |
| 206 `convertx` | SSH | 22/tcp |
| 207 `docker-gpu` | SnapOtter | 1349/tcp |
| 207 `docker-gpu` | Immich ML | 3003/tcp |
| 207 `docker-gpu` | SSH | 22/tcp |
| 208 `suwayomi` | Web UI | 4567/tcp |
| 208 `suwayomi` | SSH | 22/tcp |
| 209 `searxng` | SearXNG | 8888/tcp |
| 209 `searxng` | Redis | 6379/tcp loopback |
| 209 `searxng` | SSH | 22/tcp |
| 210 `trilium` | Web UI | 8080/tcp |
| 210 `trilium` | SSH | 22/tcp |

PostgreSQL and Redis inside CT 207 are container-internal and do not publish host ports.
CT 205 now runs `web-extract`, not `overleaf`, and it was running on 2026-11-28.

## X99A guests

| Guest | Service | Port(s) |
| --- | --- | --- |
| `pbs` (`x99a-pbs`) | PBS | 8007/tcp |
| `compute` | SSH | 22/tcp |
| `win10` | SSH | 22/tcp (RDP is disabled) |

## dv6 guests

| Guest | Service | Port(s) |
| --- | --- | --- |
| `agents` (`agents-dv6`) | SSH | 22/tcp |
| `routefinder` | Route search | 8000/tcp |
| `overleaf` | Overleaf | 7777/tcp |
| `mcp` | Firecrawl MCP server (streamable HTTP `/mcp`, SSE `/sse`) | 3000/tcp |
| `karakeep` | Karakeep web | 3000/tcp |
