# Limitations

The repo reports what the host is running, shows when a guest drifts from its recorded
shape, and keeps a written path back after a failure. It does not provision the homelab or
recover data. The gaps below are the ones that matter in practice.

## State lives in one file, with no locking

There is no backend block, so state is a local `terraform.tfstate`. Nothing serializes two runs. If a plan runs on `agents` and another on `dv6`, each has its own file and neither knows about the other.

Portability comes from `secrets/terraform.tfstate.sops.json`, which `bootstrap.sh` restores when the file is missing. That snapshot is refreshed by hand:

```bash
sops --encrypt --filename-override secrets/terraform.tfstate.sops.json \
  --input-type json --output-type json terraform.tfstate > secrets/terraform.tfstate.sops.json
```

Run that after every apply, or the next clone starts from an old state and reports changes that already happened. Nothing automates the refresh today.

## The read-only token can plan but not write

The baseline token holds `TerraformReadOnly`, which is enough for discovery, import, and any plan. Correcting drift, resizing a disk, or rebuilding a guest needs one of the write roles in `docs/api-token-setup.md`. Until then, an apply that would change a guest fails with a 403 naming the missing privilege. That is the design, but it means the repo can report drift it cannot fix.

## Some attributes are deliberately unmanaged

Every resource carries `ignore_changes = [description, timeout_start]`.

The description on each guest is the installer's HTML banner. The provider strips the banner's leading newline when it builds the plan, so a config that matched the live value exactly still showed a one-character change on import, and that change would have been a write. Ignoring the attribute was the only way to import 18 guests without one.

The practical cost: editing a description in the Proxmox GUI produces no drift, and the one-line service notes live in `guests.tf` and the inventory output rather than on the guests. `timeout_start` is ignored because the provider deprecated it in favour of `timeout_create` and `timeout_clone`.

## Containers do not record their OS template

`operating_system.template_file_id` is write-only for the provider. The import left it empty on all 17 containers, and the API cannot supply it.

So a container can be recreated with its cores, memory, disk size, network, tags, and bind mounts, but not with a known root filesystem. The rebuild steps in the README run the community script for that, and `docs/community-scripts.md` records which one. The same applies to everything inside the guest.

Bind mounts have a related gap. The 12 `mount_point` blocks recreate the mount definitions on `/mnt/hdd`, and nothing recreates the directories or the files in them.

## Values are literals, not variables

VMIDs, MAC addresses, static addresses, hostnames, storage IDs, and disk paths are written into `guests.tf` as literals. That is what an import produces. `variables.tf` only carries the node name and an optional description map, and `.gitignore` excludes `*.tfvars`, so there is no tracked variable file.

Changing an address means editing HCL rather than setting a value. Two literals deserve care: `mac_address` on each network interface and `vm_id` on each resource. Both come from the host and both are fixed once a guest exists.

## Everything host-side is manual

The repo manages guests, not the host. The following are recorded in `docs/` and run by a person:

- the `vmbr0` bridge and its addressing, in `docs/network.md`
- the five storages, including both PBS targets
- the `pg15fw` ruleset proposal, in `configs/pve/pg15-nftables.conf`; it is not in the live
  ruleset as of 2026-11-10, and there is no host Docker
- `pveum` users, roles, and tokens
- backup jobs, retention, and verification on the PBS side
- community-script installs and every in-guest service
- the mesh wiring on CT 100: its `netbird` package, enrolment, dashboard route, and the `post-up ip route` lines in `/etc/network/interfaces` on `pve`, CT 101 and CT 102

`docs/architecture.md` and `docs/community-scripts.md` are the fallback when one of these has to be redone. Nothing verifies that they still match the host.

## Guests added outside the repo are invisible

The plan only covers the 18 imported guests. A container created in the GUI, or one restored from backup under a new VMID, does not appear as drift and does not appear in the inventory output. There is no reconciliation loop that lists what exists on the host and compares it with what the repo knows.

## No CI, no tests, no hooks

`tofu fmt`, `tofu validate`, and `tflint` run by hand. There is no workflow, no pre-commit hook, and no test suite. `docs/terraform.md` is regenerated manually after a change to inputs, outputs, or resources.

The only automatic check is the plan itself, and it needs the API token, the age key, and network access.

## Destroy is guarded by policy, not by code

No resource sets `prevent_destroy`. Containers have `purge_on_destroy = true` and the VM has `delete_unreferenced_disks_on_destroy = true`, so an approved plan that removes a guest also removes its disks and its entries in backup jobs.

What stops that is the rule in `AGENTS.md`: read the full plan, call out every destroy or replace, and apply only the saved plan after approval. The configuration does not stop it for you.

## Two guests changed purpose and the rest of the fleet is outside state

CT 201 `agents` and CT 205 stay in `guests.tf`, but neither still does what this repository's
history recorded. CT 201 is now the `compute-alt` fallback node for X99A's `compute`: running at
`192.0.2.25` (6 cores, 6 GB, `/mnt/hdd/agents`, GPU devices passed through), user `compute`,
SSH alias `compute-alt`. CT 205 keeps
its VMID and IP but now runs `web-extract` at 4 GB, not Overleaf. The Overleaf work it used to
host runs as the Incus guest `overleaf` on `dv6` (`198.51.100.13`), which nothing here manages,
so a plan cannot report on it. Removing either resource from `guests.tf` would turn a running
guest into a destroy, so they stay until the operator decides otherwise.

The same gap applies to X99A and the B860H: the bulk storage, the LAN-side PBS, the compute
guest, and the DNS resolvers are recorded in `docs/machines.md` and nowhere else. A change on
those machines produces no drift here.

## One node, one name, one writer

`var.proxmox_node_name` is a variable, and every import ID bakes its value in: `F4DCA-PG15/100` and so on. Renaming the node, or moving these guests into a cluster, breaks both the import IDs and the state addresses.

There is no pool, no multi-node module, and no per-node addressing. A second Proxmox host would need its own root module or a refactor into modules.

## TLS verification is disabled

`providers.tf` sets `insecure = true`. The host serves a certificate from the Proxmox-managed CA, the provider at `0.120.0` has no option to trust a custom CA, and the alternative was trusting the OS store on every machine that runs a plan. API traffic is protected by the LAN and the NetBird tunnel, not by the certificate.

## The alert sink is unauthenticated

ntfy runs with `enable_login=false` and `require_login=false`, so anyone who can reach CT 106 or its NPM proxy and knows a topic name can read or publish. The topic names are documented here, not treated as secrets. Keep `ntfy.example.net` on the LAN and mesh and do not publish it through the Cloudflare tunnel. Messages expire after 12 hours, so an alert that is not read is gone.

## The provider is 0.x and its schema moves

`bpg/proxmox` is pinned to exactly `0.120.0` and the lock file is committed for linux and darwin on amd64 and arm64. Minor releases have broken compatibility before, so upgrades are a deliberate change with a plan review.

`tofu validate` also prints a deprecation warning for `network_device.enabled` on the VM: the attribute is required in this version and deprecated at the same time, so the warning cannot be silenced without removing the network device.

## Secrets and state depend on one age key

`.sops.yaml` lists a single age recipient. That key decrypts the API token and the state snapshot. Lose it and the repo can still describe the guests, but the token is unreadable and the state has to be rebuilt by importing all 18 guests again.

Rotating the token means creating it on the host, then `sops --set` into the env file. Rotating the key means re-encrypting every `secrets/*.sops.*` file and updating `.sops.yaml`.

## A clone is portable only within these limits

`bootstrap.sh` needs network access to install mise and the tools, and the age key to decrypt anything. Without the key it still produces a working toolchain, but no credentials and no state.

The committed lock file covers linux and darwin on amd64 and arm64. A clone on another platform fails lock verification until the provider is re-locked for it. Tool binaries come from mise shims, so a shell that skips mise activation answers `No version is set for shim: tofu` outside the repo directory.

## Two restic jobs, two different destinations

They are often described as one backup chain. They are not.

PG15's `restic-binds.timer` writes to `sftp:restic@192.0.2.20:/mnt/pool/restic-backups`.
`/mnt/pool` is the mergerfs pool on X99A, protected by SnapRAID but on the same machine and
the same disks, so it is not a second copy. Keep the PBS copies on dv6 as the offsite copy.

dv6's `restic-containers.timer` writes somewhere else: SFTPGo on PG15, CT 104, over SSH
`sftp://restic@192.0.2.24:2022//`, which lands on PG15's own HDD through the `mp0`
bind at `/mnt/hdd/sftpgo`. So an X99A loss takes the PG15 bind snapshots but leaves the Incus
container snapshots intact, and a PG15 loss does the reverse. The accounts on that SFTPGo are rooted
separately, so the repository is not exposed to the others: `restic` sees `/restic/`, `agents`
sees `/agents/`, and only `operator` — X99A's `/mnt/pg15` sshfs mount — sees the whole tree.

Both jobs keep 7 daily / 4 weekly / 12 monthly. Neither is a second copy of the thing it
backs up, so the PBS datastores on dv6 and X99A remain the independent copies.

## The X99A PBS datastore has no parity

The PBS VM (`pbs`, `192.0.2.21`) keeps its datastore on `/dev/sdg1`, a 320 GB disk on a USB
bridge passed to it as a raw device. That the bus is USB rather than SATA is itself a risk: the
same capture shows 20 UDMA CRC errors on it, so a cable or port fault drops the datastore mid-write
rather than merely slowing it. That filesystem is deliberately outside the SnapRAID array, so a bad
block there is not recoverable from parity: the datastore's protection is the independent copy
on `dv6-pbs` plus PBS's own `verify` job. The trade was made on 2026-11-28 because keeping a
mutable VM disk inside the array forced a full re-read of the image on every sync. Consequence
to remember: if `dv6-pbs` is ever the only remaining copy of a snapshot, that snapshot has one
copy, not two.

## The X99A array has one parity disk and no spare

SnapRAID on X99A has a single 1 TB parity disk (`sdd1`, the `ST1000NM0033`), so exactly one
data-disk failure is survivable, and only after a rebuild that re-reads every byte of the
surviving members. There is no spare on the shelf: the 2009 Seagate `ST3500418AS` was retired in
December 2026 and kept cold, but at 465.8 GiB it can only stand in for a 500 GB member, not for
the parity disk or the 1 TB `d1`.

`snapraid smart`'s one-year failure probability is **not** an age model. The manual describes it
as an estimate "obtained by correlating the SMART attributes of the disks with the Backblaze
data", so it moves when an attribute moves. The 2026-11-28 capture shows it directly: `d2` sat at
938 on-days and 4% while `d1` sat at 876 on-days and 75%, because `d1` carried five reallocated
sectors. An earlier revision of this document called the figure on-days-driven and dismissed it
as a birthday; that was wrong, and the capture in `configs/audits/` disproves it.

The number that carries information is still the **rate of change**: a reallocated count that
sits still for years describes a head that stopped finding bad blocks, while one climbing month
over month describes a head that is going. Read the attrlog trend, not the single reading. The
same caveat applies to the dv6 disk at 32 reallocations: a static lifetime counter is normal, a
climbing one is not.

At the 2026-12-05 capture all three members reported zero reallocated sectors, and the parity
disk was the least-worn spinner in the machine (589 on-days against 690 for `d1` and 945-975 for
the two 500 GB members). Treat the hour counts as a dated snapshot that moves daily; the point is
the ordering, not the digits.

Adding members does not change the arithmetic. Single parity covers one loss regardless of how
many data disks the array holds, so more members buy capacity, not safety. Splitting the parity
level across two disks buys nothing either: it is the same 1 TB of parity in two files, except
that one failure then removes the whole level and the array is left with no protection at all.

## The Home Assistant VM is a black box

For VM 200 the repo records the machine type, firmware, disks, network device, serial socket, and agent flag. Everything that makes it Home Assistant lives inside the guest: its configuration, add-ons, and its own backups.

Recreating the VM gives you an empty HAOS install. Only a restore from its internal backup, or from PBS, brings the actual instance back.
