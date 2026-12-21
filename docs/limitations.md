# Limitations

This repository records what hosts are running, shows when a guest on PG15 drifts from its recorded shape and keeps a written path back after a failure. It does not provision the lab or recover data. The gaps below are the ones that matter in practice.

## State lives in one file with no locking

There is no backend block, so state is a local `terraform.tfstate`. Nothing serializes two runs. If a plan runs on `agents` and another on dv6, each has its own file and neither knows about the other.

Portability comes from `secrets/terraform.tfstate.sops.json`, which `bootstrap.sh` restores when the file is missing. Refresh the snapshot by hand:

```bash
sops --encrypt --filename-override secrets/terraform.tfstate.sops.json \
  --input-type json --output-type json terraform.tfstate > secrets/terraform.tfstate.sops.json
```

Run that after every apply, or a new clone starts from old state and reports changes that already happened. Nothing automates it.

## The read-only token can plan but not write

The baseline token holds `TerraformReadOnly`, enough for discovery, import and a plan. Correcting drift, resizing a disk or rebuilding a guest needs one of the write roles in `api-token-setup.md` (private). Until then, an apply that would change a guest fails with a 403 naming the missing privilege. That is intentional, and it means the repo can report drift it cannot fix.

## Some attributes are deliberately unmanaged

Every resource carries `ignore_changes = [description, timeout_start]`.

The guest description is the installer's HTML banner. The provider strips the banner's leading newline when it builds a plan, so a config that matched the live value still showed a one-character diff on import, and that diff would have been a write. Ignoring the attribute was the only way to import 18 guests without one.

The cost is that an edit to a description in the Proxmox GUI produces no drift. One-line service notes live in `guests.tf` and the inventory output instead. `timeout_start` is ignored because the provider deprecated it in favour of `timeout_create` and `timeout_clone`.

## Containers do not record their OS template

`operating_system.template_file_id` is write-only for the provider. The import left it empty on all 17 containers, and the API cannot supply it.

A container can be recreated with its cores, memory, disk size, network, tags and bind mounts, but not with a known root filesystem. The rebuild steps run a community script for that, recorded in [community-scripts.md](community-scripts.md). Everything inside the guest is a separate matter.

Bind mounts have a related gap. The `mount_point` blocks recreate definitions on `/mnt/hdd`, and nothing recreates the directories or files in them.

## Values are literals, not variables

VMIDs, MAC addresses, static addresses, hostnames, storage IDs and disk paths are literals in `guests.tf`. That is what an import produces. `variables.tf` only carries the node name and an optional description map, and `.gitignore` excludes `*.tfvars`, so there is no tracked variable file.

Changing an address means editing HCL. Two literals deserve care: `mac_address` on each network interface and `vm_id` on each resource. Both come from the host and both are fixed once a guest exists.

## Everything host-side is manual

OpenTofu manages guests, not hosts. The following are recorded in `docs/` and run by a person:

- the `vmbr0` bridge and its addressing, in [network.md](network.md)
- the five storages, including both PBS targets
- `pveum` users, roles and tokens
- backup jobs, retention and verification on the PBS side
- community-script installs and every in-guest service
- mesh wiring on CT 100: its `netbird` package, enrolment, dashboard route and the `post-up ip route` lines on PG15, CT 101 and CT 102

[architecture.md](architecture.md) and [community-scripts.md](community-scripts.md) are the fallback when one of these has to be redone. Nothing verifies that they still match the host. There is no host Docker on PG15, and the committed nftables proposal is not applied.

## Guests added outside the repo are invisible

A plan covers the 18 imported guests. A container created in the GUI or restored from backup under a new VMID appears in neither the drift report nor the inventory output. No loop lists what exists on the host and compares it with what the repo knows.

## No CI, no tests, no hooks

`tofu fmt`, `tofu validate` and `tflint` run by hand. There is no workflow, no pre-commit hook and no test suite. [terraform.md](terraform.md) is regenerated manually after a change to inputs, outputs or resources. The only automatic check is the plan, which needs the API token, the age key and network access.

## Destroy is guarded by policy, not by code

No resource sets `prevent_destroy`. Containers use `purge_on_destroy = true`, and the VM uses `delete_unreferenced_disks_on_destroy = true`, so an approved plan that removes a guest also removes its disks and its backup-job entries.

What stops that is the rule in `AGENTS.md`: read the full plan, call out every destroy or replace, and apply the saved plan after approval. The configuration does not stop it by itself.

## Two guests changed purpose, and other machines are outside state

CT 201 and CT 205 stay in `guests.tf` and both still run on PG15. CT 201 is the `compute-alt` fallback node for X99A's `compute`: address `192.0.2.25`, 6 cores, 6 GB, `/mnt/hdd/agents`, GPU devices passed through, user `compute` and SSH alias `compute-alt`. CT 205 keeps its VMID and address but runs `web-extract` with 4 GB instead of Overleaf. Overleaf itself runs as an Incus guest on dv6 at `198.51.100.13`, which nothing here manages, so a plan cannot report on it. Removing either resource from `guests.tf` would turn a running guest into a destroy.

The same gap applies to X99A, the B860H and dv6. Bulk storage, the LAN-side PBS, compute guests, offsite backups and DNS resolvers are recorded in [machines.md](machines.md) and [offsite-dv6.md](offsite-dv6.md). A change on those machines produces no drift here.

## One node, one name, one writer

`var.proxmox_node_name` is a variable, and every import ID bakes its value in: `F4DCA-PG15/100` and so on. Renaming the node or moving these guests into a cluster breaks the import IDs and state addresses. There is no pool, no multi-node module and no per-node addressing. A second Proxmox host would need its own root module or a refactor into modules.

## TLS verification is disabled

`providers.tf` sets `insecure = true`. The host serves a certificate from the Proxmox-managed CA, and provider `0.120.0` has no option to trust a custom CA. The alternative was trusting the OS store on every machine that runs a plan. API traffic relies on the LAN and the NetBird tunnel, not on the certificate.

## The alert sink is unauthenticated

ntfy runs with `enable_login=false` and `require_login=false`, so anyone who can reach CT 106 or its NPM proxy and knows a topic name can read or publish. Topic names are documented here rather than treated as secrets. Keep `ntfy.example.net` on the LAN and mesh, and do not publish it through the Cloudflare tunnel. Messages expire after 12 hours, so an unread alert is gone.

## The provider is 0.x and its schema moves

`bpg/proxmox` is pinned to `0.120.0`, and the lock file is committed for linux and darwin on amd64 and arm64. Minor releases have broken compatibility before, so upgrades are a deliberate change with a plan review.

`tofu validate` also prints a deprecation warning for `network_device.enabled` on the VM. The attribute is required in this version and deprecated at the same time, so the warning cannot be silenced without removing the network device.

## Secrets and state depend on one age key

`.sops.yaml` lists a single age recipient. That key decrypts the API token and the state snapshot. Lose it and the repo can still describe the guests, but the token is unreadable and state has to be rebuilt by importing all 18 guests again.

Rotating the token means creating it on the host and then using `sops --set` on the env file. Rotating the key means re-encrypting every `secrets/*.sops.*` file and updating `.sops.yaml`.

## A clone is portable only within these limits

`bootstrap.sh` needs network access to install mise and the tools, plus the age key for decryption. Without the key it still produces a working toolchain but no credentials and no state. The committed lock file covers linux and darwin on amd64 and arm64. A clone on another platform fails lock verification until the provider is re-locked for it. Tool binaries come from mise shims, so a shell that skips mise activation answers `No version is set for shim: tofu` outside the repo directory.

## Two restic jobs, two different destinations

They are often described as one backup chain, but they are not.

PG15's `restic-binds.timer` writes to `sftp:restic@192.0.2.20:/mnt/pool/restic-backups`. That is the mergerfs pool on X99A, protected by SnapRAID but on the same machine and disks, so it is not a second copy. The PBS copies on dv6 are the offsite copy.

dv6's `restic-containers.timer` writes somewhere else: SFTPGo on PG15, CT 104, over SSH at `sftp://restic@192.0.2.24:2022//`. That lands on PG15's own HDD through the `mp0` bind at `/mnt/hdd/sftpgo`. An X99A loss takes the PG15 bind snapshots but leaves the Incus container snapshots, and a PG15 loss does the reverse. Accounts on that SFTPGo are rooted separately, so the repository is not exposed to the others: `restic` sees `/restic/`, `agents` sees `/agents/`, and only `operator`, the X99A `/mnt/pg15` sshfs mount, sees the whole tree.

Both jobs keep 7 daily, 4 weekly and 12 monthly snapshots. Neither is a second copy of the thing it backs up, so the PBS datastores on dv6 and X99A remain the independent copies.

## The X99A PBS datastore has no parity

The PBS VM at `192.0.2.21` keeps its datastore on `/dev/sdg1`, a 320 GB disk on a USB bridge passed through as a raw device. The bus is part of the risk: the same capture shows 20 UDMA CRC errors on it, so a cable or port fault drops the datastore mid-write rather than merely slowing it. That filesystem is outside SnapRAID, so a bad block there cannot be recovered from parity. Its protection is the independent copy on `dv6-pbs` plus PBS `verify`. The trade was made on 2026-11-28 because keeping a mutable VM disk inside the array forced a full re-read of the image on every sync. If `dv6-pbs` ever holds the only remaining copy of a snapshot, that snapshot has one copy.

## The X99A array has one parity disk and no spare

SnapRAID on X99A has one 1 TB parity disk, `sdd1` with an `ST1000NM0033`, so exactly one data-disk failure is survivable and only after a rebuild that re-reads every byte of the surviving members. There is no spare on the shelf. The 2009 Seagate `ST3500418AS` was retired in December 2026 and kept cold, but at 465.8 GiB it can only stand in for a 500 GB member, not for parity or the 1 TB `d1`.

`snapraid smart` reports a one-year failure probability derived by correlating SMART attributes with the Backblaze data. It is not an age model, so the figure moves when an attribute moves. The 2026-11-28 capture showed `d2` at 938 on-days and 4% while `d1` sat at 876 on-days and 75%, because `d1` carried five reallocated sectors. An earlier revision of this document called the figure on-days-driven and dismissed it as a birthday. That was wrong, and the capture in `configs/audits/` disproves it.

The signal is the rate of change. A reallocated count that stays still for years describes a head that stopped finding bad blocks; one climbing month over month describes a head that is going. Read the attrlog trend rather than a single reading. The same applies to the dv6 disk at 32 reallocations.

At the 2026-12-05 capture all three members reported zero reallocated sectors, and the parity disk was the least-worn spinner at 589 on-days against 690 for `d1` and 945 to 975 for the two 500 GB members. Treat those hours as a dated snapshot that moves daily.

Adding members does not change the arithmetic. Single parity covers one loss no matter how many data disks the array holds, so more members buy capacity, not safety. Splitting parity across two disks buys nothing either. It is the same 1 TB of parity in two files, except that one failure then removes the whole level.

## The Home Assistant VM is a black box

For VM 200 the repo records the machine type, firmware, disks, network device, serial socket and agent flag. Everything that makes it Home Assistant lives inside the guest: configuration, add-ons and its own backups. Recreating the VM gives an empty HAOS install. The actual instance comes back from its internal backup or from PBS.
