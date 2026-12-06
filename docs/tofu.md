# OpenTofu workflow

OpenTofu manages the PG15 guest definitions and nothing else. This is the operator
workflow: what it covers, how to run it, where state lives, the rebuild procedure, and the
checks before a commit. The unrelated host and service records stay in the other `docs/`
files, linked from the README.

## What OpenTofu covers

| Layer | Managed by OpenTofu | Where it is recorded |
| --- | --- | --- |
| PG15 guest definitions | yes, 18 resources | `guests.tf`, `imports.tf` |
| PG15 storage, bridge, firewall, token | no | `docs/network.md`, `docs/api-token-setup.md` |
| Software inside PG15 guests | no | `docs/community-scripts.md` |
| X99A host, Incus guests, bulk storage | no | `docs/machines.md` |
| dv6 host, Incus guests, PBS, Syncthing | no | `docs/offsite-dv6.md` |
| B860H Pi-hole and unbound | no | `docs/machines.md` |

The plan is the drift check for the table's first row and nothing else. A guest created by
hand outside `guests.tf` is invisible to it, and a guest on X99A or dv6 is never part of it.

## Day to day

Read-only API calls with the dedicated token are fine, and often quicker than looking a
fact up by hand. Two limits hold: nothing runs on `F4DCA-PG15` itself, and no root
credentials are used anywhere. Host-side steps are written down in `docs/` and run by a
person. The working agreement is in `AGENTS.md`.

To change something:

```bash
sops exec-env secrets/proxmox.sops.env 'tofu plan -out=tfplan'
```

Read the whole plan. Every destroy or replace is explained before anything else happens.
Once the plan is approved, apply that file and nothing else:

```bash
sops exec-env secrets/proxmox.sops.env 'tofu apply tfplan'
```

A bare `tofu apply` is never the right call, and neither is a plan nobody read. Stateful
commands run where `terraform.tfstate` lives, covered under [Running from dv6](#running-from-dv6).

An `import` block only reads an existing guest into state. Adding a guest that already
exists means piloting it with `tofu plan -generate-config-out=generated_<vmid>.tf`, moving
the generated HCL into `guests.tf`, and re-planning until that guest shows no changes.
Adding a guest that does not exist yet is a separate decision, made on purpose.

CT 201 and CT 205 stay in `guests.tf`. CT 201 is running again as a build container; CT 205 now runs `web-extract` instead of Overleaf. Removing either from the
configuration would make a plan destroy them, and that is not wanted yet.

## Getting a working clone

The requirements are `bash`, `curl`, and `git`. No sudo, no system packages.

```bash
git clone git@github.com:F4DCA/f4-infra.git
cd f4-infra
mkdir -p ~/.config/sops/age && chmod 700 ~/.config/sops/age
cp /path/to/keys.txt ~/.config/sops/age/keys.txt
chmod 600 ~/.config/sops/age/keys.txt
./scripts/bootstrap.sh
```

`keys.txt` is the age private key that opens `secrets/*.sops.*`. It never enters git. A
clone without it still gets a working toolchain, but cannot read the Proxmox credentials or
restore the state snapshot.

`scripts/bootstrap.sh` is safe to rerun. In order it:

1. Installs `mise` into `~/.local/bin` when it is missing.
2. Installs the tools pinned in `mise.toml`: OpenTofu, sops, age, tflint, terraform-docs.
3. Adds `PATH` and `SOPS_AGE_KEY_FILE` to `~/.bashrc` and `~/.profile`, once, between marker comments.
4. Restores `terraform.tfstate` from `secrets/terraform.tfstate.sops.json` when the key and the snapshot exist and there is no local state.
5. Runs `tofu init -backend=false`, `tofu fmt -check -recursive`, `tofu validate`, `tflint --init`, and `tflint`.

Two flags change that. `--init-age` writes a new keypair instead of copying one, and a new
identity only opens files whose `.sops.yaml` entry lists its public key. `--skip-checks`
stops after the toolchain and secrets.

`mise.toml` also sources `scripts/sops-env.sh`, which exports `PROXMOX_VE_ENDPOINT` and
`PROXMOX_VE_API_TOKEN` from the ciphertext. On a machine without `sops`, the ciphertext, or
the key, the script does nothing and the shell still works. Outside a `mise` shell, use the
explicit `sops exec-env` forms above.

## Secrets

`secrets/proxmox.sops.env` holds `PROXMOX_VE_ENDPOINT` and `PROXMOX_VE_API_TOKEN`, encrypted
to the age key in `.sops.yaml`. The token identity is `terraform@pve!provider`; the `pve`
suffix is the realm, which has nothing to do with the node name. A person creates it on
`F4DCA-PG15` with the commands in `docs/api-token-setup.md`, starting from the read-only
role `TerraformReadOnly`. There is no `PVEAdmin` token and no root password anywhere in
this repository or in the workflow around it.

Plaintext `terraform.tfstate`, `tfplan`, `*.tfvars`, `keys.txt`, and the age key are ignored
by git. Only `secrets/*.sops.*` ciphertext is committed, plus `.terraform.lock.hcl`.

Edit ciphertext in place with `sops secrets/proxmox.sops.env`. Do not decrypt to a file, and
do not put a token, a password, or a key into a `.tf` file, a command line, or a commit.

## Running from dv6

The designated runner is the offsite node `dv6` at `100.64.1.11`, reached with `ssh dv6`.
Stateful commands run in `~/f4-infra` there, where
`terraform.tfstate` sits on local disk. Authoring happens in any clone, now usually the
`agents-dv6` Incus guest on dv6 (`/mnt/hdd/agents/workspace/f4-infra`), and changes travel
with git or rsync:

```bash
rsync -az --exclude='.git/' --exclude='.terraform/' --exclude='terraform.tfstate*' --exclude='tfplan' ./ dv6:~/f4-infra/
```

Plaintext state is never synced. The portable copy is
`secrets/terraform.tfstate.sops.json`, and `bootstrap.sh` restores from it. When dv6 is
down, run the plan from whichever clone holds the state, and move state between machines
only through that encrypted snapshot. Node setup, PBS, Syncthing, and the Podman services
are covered in `docs/offsite-dv6.md`.

## Rebuilding after a host failure

Suggested order:

1. Bring up DNS and the Cloudflare zone: B860H resolver, then the dv6 Pi-hole/unbound pair if dv6 is already available.
2. Bring up X99A: the PBS datastore, the mergerfs/SnapRAID pool, and the Incus `agents` compute guest.
3. Bring up dv6: PBS, NetBird, Syncthing, and the `agents` authoring container.
4. Install PG15 and recreate the storages, `vmbr0`, and the API token. Keep the read-only tier for plan and discovery.
5. Restore state and run a plan. Grant the config or lifecycle role only when that exact change is approved and applied.
6. Restore the core guests first: CT 100-106. Then CT 200-204, including HAOS, llama-server, Navidrome and Immich. Then CT 205-210.
7. The replacement PG15 needs the NVIDIA GPU and passthrough before CT 202, CT 204 and CT 207 can work.

`local` and `local-lvm` come back from PBS guest snapshots, not from a partition-level
backup. The bind mounts under `/mnt/hdd` come from `pbs-binds` and `restic`.

This brings back the 18 guests on PG15 and their configuration. Data inside the guests is a
separate recovery, covered at the end.

1. Install Proxmox VE on the replacement host with node name `F4DCA-PG15`, management
   address `192.0.2.10`, API on `:8006`. The node name is the default of
   `var.proxmox_node_name` and the prefix of every import ID.

2. Recreate the storages the guest definitions reference:

   | Storage | Type | Location | Content |
   | --- | --- | --- | --- |
   | `local` | dir | `/var/lib/vz` | `vztmpl`, `iso`, `backup`, `import` |
   | `local-lvm` | lvmthin | node disk | `rootdir`, `images` |
   | `local-hdd` | dir | `/mnt/hdd` | `images`, `rootdir` |
   | `x99a-pbs` | PBS | `192.0.2.21`, datastore `pg15` | `backup` |
   | `dv6-pbs` | PBS | `100.64.1.11`, datastore `pg15` | `backup` |

   The two PBS entries are optional for recreating guests and required for restoring them
   from backup. Every LXC rootfs lives on `local-lvm`, and the subdirectories of `/mnt/hdd`
   back every container bind mount.

3. Rebuild host networking as recorded in `docs/network.md`: `vmbr0` with
   `192.0.2.10/24`, gateway `192.0.2.1`, `nic0` as the active port, no SDN vnets or
   zones. OpenTofu does not manage the host, so this comes first.

4. Load the firewall from this repository, then make it persistent and verify the
   `DOCKER-USER` policy as described in `docs/network.md`:

   ```bash
   nft -f configs/pve/pg15-nftables.conf
   ```

5. Create the API token with the `pveum` commands in `docs/api-token-setup.md` and store it
   without letting it touch shell history:

   ```bash
   sops --set '["PROXMOX_VE_API_TOKEN"] "terraform@pve!provider=..."' secrets/proxmox.sops.env
   ```

6. Clone the repository, place the age key, and run the bootstrap; the commands are in
   [Getting a working clone](#getting-a-working-clone). The bootstrap restores
   `terraform.tfstate` from the encrypted snapshot, and that restored state is what keeps
   `imports.tf` inert: all 18 guests are already addressed, so the plan creates them
   instead of importing them.

7. If the bootstrap could not restore the state because the snapshot or the key is missing,
   decrypt it by hand:

   ```bash
   sops --decrypt --input-type json --output-type json \
     secrets/terraform.tfstate.sops.json > terraform.tfstate
   chmod 600 terraform.tfstate
   ```

   Planning without a state file does not work while `imports.tf` is present: the import
   blocks fail against guests that do not exist yet. Remove or comment that file first, or
   restore the snapshot.

8. Plan against the empty host, read the whole output, then apply that file once it is
   approved. The plan creates the 18 guests. In-guest software is not part of it.

   ```bash
   sops exec-env secrets/proxmox.sops.env 'tofu plan -out=tfplan'
   sops exec-env secrets/proxmox.sops.env 'tofu apply tfplan'
   ```

9. Re-run the community-script steps in `docs/community-scripts.md` for everything the
   guest definition does not carry: the Compose stacks on CT 207 and CT 208, the
   `llama-server` units on CT 202, and any other in-guest setup recorded per guest.
   OpenTofu recreates the container, not the software inside it.

Three things this repository cannot bring back:

- Data written inside a guest: application data, Docker volumes, Home Assistant
  configuration. It lives in Proxmox Backup Server backups on `dv6-pbs` (dv6, port `:8007`)
  or on the LAN-side `x99a-pbs` at `192.0.2.21`. See `docs/offsite-dv6.md`.
- The PBS archives themselves. They sit on `dv6` and `X99A`, outside this repository. If
  both are lost, the guest data is gone.
- Manual host edits that never made it into `docs/`. Anything unwritten has to be
  rediscovered from the live API or the host configuration.

Guests that moved off PG15 (CT 201, CT 205) come back from this procedure as empty
containers. Their current homes are the Incus guests on dv6, which this repository does not
rebuild.

## Repository layout

| Path | Contents |
| --- | --- |
| `guests.tf` | The 18 resources; the `locals` block above them is the inventory (hostname, address, size, tags, service note). |
| `imports.tf` | 18 `import` blocks, `F4DCA-PG15/<vmid>`, kept for rebuilding state from a live host. |
| `variables.tf` | `proxmox_node_name` (default `F4DCA-PG15`) and the optional `guest_descriptions` map. |
| `outputs.tf` | `proxmox_node` and `guest_inventory`. |
| `providers.tf` | No arguments; endpoint and token come from the environment. `insecure = true`, because the host's certificate comes from the Proxmox-managed CA. No `ssh {}` block. |
| `versions.tf` | OpenTofu `>= 1.8.0`, provider pinned at `0.120.0`. |
| `.terraform.lock.hcl` | Provider version and registry hashes. |
| `mise.toml` | Five pinned tools and the SOPS environment. |
| `.sops.yaml` | One encryption rule for `secrets/*.sops.{env,yaml,json}`, one age recipient. |
| `scripts/` | `bootstrap.sh`, `sops-env.sh`, `collect-services.sh`, `audit-lab-host.sh`, `x99a-layout.sh` (read-only layout capture for X99A), and `host-layout.sh` (the same for PG15 and dv6). |
| `configs/pve/` | `pg15-nftables.conf`, the unapplied firewall proposal. |
| `configs/verbatim/` | Copied interfaces, units, scripts and compose files, with credential paths redacted. |
| `docs/` | Host and service records, linked from the README. |

## Checks before you commit

```bash
tofu fmt -check -recursive
tofu validate
tflint
```

All three exit `0`. `tflint` needs `tflint --init` once on a fresh clone to download the
pinned ruleset; the bootstrap runs both. A normal plan shows `0 to destroy` and `0 to
replace`; a destroy or replace is a finding to report, never something to wave through.
After touching inputs, outputs, or resources, regenerate the reference and commit it:

```bash
terraform-docs markdown table . > docs/terraform.md
```

When the plan needs the Proxmox API, run these in `~/f4-infra` on dv6, or wherever the state
lives.
