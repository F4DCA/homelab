# OpenTofu workflow

OpenTofu records the 18 guest definitions on `F4DCA-PG15`. It does not manage the host, software inside the guests, X99A, dv6 or the B860H. This file covers the operator workflow for that one layer: what is in state, where state lives, how to plan and apply, and how to rebuild the guests after a host failure. The rest of the lab is in the other `docs/` files, linked from the README.

## Scope

| Layer | In OpenTofu | Recorded in |
| --- | --- | --- |
| PG15 guest definitions | yes, 18 resources | `guests.tf`, `imports.tf` |
| PG15 storage, bridge, firewall, token | no | [network.md](network.md), `api-token-setup.md` (private) |
| Software inside PG15 guests | no | [community-scripts.md](community-scripts.md) |
| X99A host, Incus guests, bulk storage | no | [machines.md](machines.md) |
| dv6 host, Incus guests, PBS, Syncthing | no | [offsite-dv6.md](offsite-dv6.md) |
| B860H Pi-hole and unbound | no | [machines.md](machines.md) |

A plan checks the first row. A guest created by hand outside `guests.tf` is invisible to it, as is anything on X99A or dv6.

## Day-to-day changes

Read-only API calls with the dedicated token are fine and often quicker than looking a fact up on a host. Two limits apply: nothing runs on `F4DCA-PG15` itself, and no root credentials are used. Host-side steps are written down in `docs/` and run by a person. The working agreement is in `AGENTS.md`.

To change something, produce a plan and read all of it:

```bash
sops exec-env secrets/proxmox.sops.env 'tofu plan -out=tfplan'
```

Call out every destroy or replace before anything else happens. After approval, apply that saved file:

```bash
sops exec-env secrets/proxmox.sops.env 'tofu apply tfplan'
```

A bare `tofu apply` and an unread plan are both out of bounds. Stateful commands run wherever `terraform.tfstate` lives, covered in [Running from dv6](#running-from-dv6).

An `import` block reads an existing guest into state. To add one that already exists, pilot it with `tofu plan -generate-config-out=generated_<vmid>.tf`, move the generated HCL into `guests.tf`, and re-plan until that guest shows no changes. Creating a guest that does not exist is a separate decision.

CT 201 and CT 205 stay in `guests.tf`. CT 201 runs on PG15 as the `compute-alt` build container, and CT 205 runs on PG15 as `web-extract`. Removing either resource from the configuration makes a plan destroy a running guest.

## Getting a working clone

The requirements are `bash`, `curl` and `git`. There is no sudo and no system package install.

```bash
git clone git@github.com:F4DCA/f4-infra.git
cd f4-infra
mkdir -p ~/.config/sops/age && chmod 700 ~/.config/sops/age
cp /path/to/keys.txt ~/.config/sops/age/keys.txt
chmod 600 ~/.config/sops/age/keys.txt
./scripts/bootstrap.sh
```

`keys.txt` is the age private key that opens `secrets/*.sops.*` and never enters git. A clone without it still gets a working toolchain, but cannot read the Proxmox credentials or restore the state snapshot.

`scripts/bootstrap.sh` is safe to rerun. In order it:

1. Installs `mise` into `~/.local/bin` when it is missing.
2. Installs the tools pinned in `mise.toml`: OpenTofu, sops, age, tflint and terraform-docs.
3. Adds `PATH` and `SOPS_AGE_KEY_FILE` to `~/.bashrc` and `~/.profile`, once, between marker comments.
4. Restores `terraform.tfstate` from `secrets/terraform.tfstate.sops.json` when the key and snapshot exist and no local state is present.
5. Runs `tofu init -backend=false`, `tofu fmt -check -recursive`, `tofu validate`, `tflint --init` and `tflint`.

`--init-age` writes a new keypair instead of copying one, and a new identity only opens files whose `.sops.yaml` entry lists its public key. `--skip-checks` stops after the toolchain and secrets.

`mise.toml` sources `scripts/sops-env.sh`, which exports `PROXMOX_VE_ENDPOINT` and `PROXMOX_VE_API_TOKEN` from the ciphertext. Without `sops`, the ciphertext or the key, the script does nothing and the shell still works. Outside a `mise` shell, use the explicit `sops exec-env` forms above.

## Secrets

`secrets/proxmox.sops.env` holds `PROXMOX_VE_ENDPOINT` and `PROXMOX_VE_API_TOKEN`, encrypted to the age key in `.sops.yaml`. The token identity is `terraform@pve!provider`; the `pve` suffix is the realm and has nothing to do with the node name. A person creates it on `F4DCA-PG15` with the commands in `api-token-setup.md` (private), starting with `TerraformReadOnly`. There is no `PVEAdmin` token and no root password in this repository or the workflow around it.

Plaintext `terraform.tfstate`, `tfplan`, `*.tfvars`, `keys.txt` and the age key are ignored by git. Only `secrets/*.sops.*` ciphertext is committed, along with `.terraform.lock.hcl`.

Edit ciphertext in place with `sops secrets/proxmox.sops.env`. Do not decrypt it to a file, and do not put a token, password or key into a `.tf` file, a command line or a commit.

## Running from dv6

The designated runner is dv6 at `100.64.1.11`, reached with `ssh dv6`. Stateful commands run in `~/f4-infra` there, where `terraform.tfstate` sits on local disk. Authoring happens in any clone, usually the `agents-dv6` Incus guest on dv6 at `/mnt/hdd/agents/workspace/f4-infra`, and changes travel with git or rsync:

```bash
rsync -az --exclude='.git/' --exclude='.terraform/' --exclude='terraform.tfstate*' --exclude='tfplan' ./ dv6:~/f4-infra/
```

Plaintext state is never synced. The portable copy is `secrets/terraform.tfstate.sops.json`, which `bootstrap.sh` restores. When dv6 is down, run the plan in whichever clone holds the state, and move state between machines only through the encrypted snapshot. Node setup, PBS, Syncthing and the Podman services are covered in [offsite-dv6.md](offsite-dv6.md).

## Rebuilding the PG15 guests

Suggested order:

1. Bring up DNS and the Cloudflare zone: the B860H resolver, then the dv6 Pi-hole and unbound pair if dv6 is already available.
2. Bring up X99A: the PBS datastore, the mergerfs and SnapRAID pool, and the `compute` Incus container.
3. Bring up dv6: PBS, NetBird, Syncthing and the `agents` authoring container.
4. Install PG15 and recreate the storages, `vmbr0` and the API token. Keep the read-only tier for plans and discovery.
5. Restore state and run a plan. Grant a write role only when that exact change is approved and applied.
6. Restore the core guests first, CT 100 through CT 106, then CT 200 through CT 204, then CT 205 through CT 210.
7. The replacement PG15 needs the NVIDIA GPU and passthrough before CT 202, CT 204 and CT 207 can work.

`local` and `local-lvm` come back from PBS guest snapshots, not from a partition-level backup. Bind mounts under `/mnt/hdd` come from `pbs-binds` and `restic`.

The procedure below brings back the 18 guests and their configuration. Data inside the guests is a separate recovery.

1. Install Proxmox VE on the replacement host with node name `F4DCA-PG15`, management address `192.0.2.10` and API on `:8006`. The node name is the default of `var.proxmox_node_name` and the prefix of every import ID.

2. Recreate the storages the guest definitions reference:

   | Storage | Type | Location | Content |
   | --- | --- | --- | --- |
   | `local` | dir | `/var/lib/vz` | `vztmpl`, `iso`, `backup`, `import` |
   | `local-lvm` | lvmthin | node disk | `rootdir`, `images` |
   | `local-hdd` | dir | `/mnt/hdd` | `images`, `rootdir` |
   | `x99a-pbs` | PBS | `192.0.2.21`, datastore `pg15` | `backup` |
   | `dv6-pbs` | PBS | `100.64.1.11`, datastore `pg15` | `backup` |

   The two PBS entries are optional for creating guests and required for restoring them. Every LXC rootfs lives on `local-lvm`, and subdirectories of `/mnt/hdd` back every bind mount.

3. Rebuild host networking as recorded in [network.md](network.md): `vmbr0` at `192.0.2.10/24`, gateway `192.0.2.1`, `nic0` as the active port, no SDN vnets or zones. OpenTofu does not manage the host, so this comes first.

4. Create the API token with the `pveum` commands in `api-token-setup.md` (private) and store it without letting it reach shell history:

   ```bash
   sops --set '["PROXMOX_VE_API_TOKEN"] "terraform@pve!provider=..."' secrets/proxmox.sops.env
   ```

5. Clone the repository, place the age key and run the bootstrap. The commands are in [Getting a working clone](#getting-a-working-clone). The bootstrap restores `terraform.tfstate` from the encrypted snapshot. That state keeps `imports.tf` inert because all 18 guests already have addresses in it.

6. If the snapshot or key was missing, decrypt the state by hand:

   ```bash
   sops --decrypt --input-type json --output-type json \
     secrets/terraform.tfstate.sops.json > terraform.tfstate
   chmod 600 terraform.tfstate
   ```

   Planning without a state file does not work while `imports.tf` is present. The import blocks fail against guests that do not exist yet. Remove or comment that file first, or restore the snapshot.

7. Plan against the empty host, read the whole output, then apply that file once it is approved:

   ```bash
   sops exec-env secrets/proxmox.sops.env 'tofu plan -out=tfplan'
   sops exec-env secrets/proxmox.sops.env 'tofu apply tfplan'
   ```

8. Re-run the community-script steps in [community-scripts.md](community-scripts.md) for everything a guest definition does not carry: the Compose stacks on CT 207 and CT 208, the `llama-server` unit on CT 202 and any other in-guest setup recorded per guest.

Three things this repository cannot bring back:

- Data written inside a guest: application data, Docker volumes and Home Assistant configuration. It lives in PBS backups on `dv6-pbs` or `x99a-pbs`.
- The PBS archives themselves. They sit on dv6 and X99A, outside this repository. If both are lost, the guest data is gone.
- Manual host edits that were never written into `docs/`. Anything unwritten has to be rediscovered from the live API or host configuration.

## Repository layout

| Path | Contents |
| --- | --- |
| `guests.tf` | The 18 resources. The `locals` block above them is the inventory of hostname, address, size, tags and service note. |
| `imports.tf` | 18 import blocks, `F4DCA-PG15/<vmid>`, used when rebuilding state from a live host. |
| `variables.tf` | `proxmox_node_name`, default `F4DCA-PG15`, and the optional `guest_descriptions` map. |
| `outputs.tf` | `proxmox_node` and `guest_inventory`. |
| `providers.tf` | No arguments. Endpoint and token come from the environment. `insecure = true` because the host's certificate comes from the Proxmox-managed CA. No `ssh {}` block. |
| `versions.tf` | OpenTofu `>= 1.8.0`, provider pinned at `0.120.0`. |
| `.terraform.lock.hcl` | Provider version and registry hashes. |
| `mise.toml` | Five pinned tools and the SOPS environment. |
| `.sops.yaml` | One encryption rule for `secrets/*.sops.{env,yaml,json}`, one age recipient. |
| `scripts/` | `bootstrap.sh`, `sops-env.sh`, `collect-services.sh`, `audit-lab-host.sh`, `x99a-layout.sh` and `host-layout.sh`. |
| `configs/pve/` | `pg15-nftables.conf`, an unapplied proposal. |
| `configs/verbatim/` | Copied interfaces, units, scripts and compose files, with credential paths redacted. |
| `docs/` | Host and service records, linked from the README. |

## Checks before a commit

```bash
tofu fmt -check -recursive
tofu validate
tflint
```

All three exit `0`. `tflint` needs `tflint --init` once on a fresh clone to download the pinned ruleset, and the bootstrap runs both. A normal plan shows `0 to destroy` and `0 to replace`. A destroy or replace is a finding to report. After touching inputs, outputs or resources, regenerate the reference:

```bash
terraform-docs markdown table . > docs/terraform.md
```

When a plan needs the Proxmox API, run these commands in `~/f4-infra` on dv6 or wherever the state lives.
