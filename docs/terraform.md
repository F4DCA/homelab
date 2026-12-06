## Requirements

| Name | Version |
| ---- | ------- |
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.8.0 |
| <a name="requirement_proxmox"></a> [proxmox](#requirement\_proxmox) | 0.120.0 |

## Providers

| Name | Version |
| ---- | ------- |
| <a name="provider_proxmox"></a> [proxmox](#provider\_proxmox) | 0.120.0 |

## Modules

No modules.

## Resources

| Name | Type |
| ---- | ---- |
| [proxmox_virtual_environment_container.ct_100_netbird](https://registry.terraform.io/providers/bpg/proxmox/0.120.0/docs/resources/virtual_environment_container) | resource |
| [proxmox_virtual_environment_container.ct_101_nginxproxymanager](https://registry.terraform.io/providers/bpg/proxmox/0.120.0/docs/resources/virtual_environment_container) | resource |
| [proxmox_virtual_environment_container.ct_102_cloudflared](https://registry.terraform.io/providers/bpg/proxmox/0.120.0/docs/resources/virtual_environment_container) | resource |
| [proxmox_virtual_environment_container.ct_103_syncthing](https://registry.terraform.io/providers/bpg/proxmox/0.120.0/docs/resources/virtual_environment_container) | resource |
| [proxmox_virtual_environment_container.ct_104_sftpgo](https://registry.terraform.io/providers/bpg/proxmox/0.120.0/docs/resources/virtual_environment_container) | resource |
| [proxmox_virtual_environment_container.ct_105_baikal](https://registry.terraform.io/providers/bpg/proxmox/0.120.0/docs/resources/virtual_environment_container) | resource |
| [proxmox_virtual_environment_container.ct_106_ntfy](https://registry.terraform.io/providers/bpg/proxmox/0.120.0/docs/resources/virtual_environment_container) | resource |
| [proxmox_virtual_environment_container.ct_201_agents](https://registry.terraform.io/providers/bpg/proxmox/0.120.0/docs/resources/virtual_environment_container) | resource |
| [proxmox_virtual_environment_container.ct_202_llama_server](https://registry.terraform.io/providers/bpg/proxmox/0.120.0/docs/resources/virtual_environment_container) | resource |
| [proxmox_virtual_environment_container.ct_203_navidrome](https://registry.terraform.io/providers/bpg/proxmox/0.120.0/docs/resources/virtual_environment_container) | resource |
| [proxmox_virtual_environment_container.ct_204_immich](https://registry.terraform.io/providers/bpg/proxmox/0.120.0/docs/resources/virtual_environment_container) | resource |
| [proxmox_virtual_environment_container.ct_205_overleaf](https://registry.terraform.io/providers/bpg/proxmox/0.120.0/docs/resources/virtual_environment_container) | resource |
| [proxmox_virtual_environment_container.ct_206_convertx](https://registry.terraform.io/providers/bpg/proxmox/0.120.0/docs/resources/virtual_environment_container) | resource |
| [proxmox_virtual_environment_container.ct_207_docker_gpu](https://registry.terraform.io/providers/bpg/proxmox/0.120.0/docs/resources/virtual_environment_container) | resource |
| [proxmox_virtual_environment_container.ct_208_suwayomi](https://registry.terraform.io/providers/bpg/proxmox/0.120.0/docs/resources/virtual_environment_container) | resource |
| [proxmox_virtual_environment_container.ct_209_searxng](https://registry.terraform.io/providers/bpg/proxmox/0.120.0/docs/resources/virtual_environment_container) | resource |
| [proxmox_virtual_environment_container.ct_210_trilium](https://registry.terraform.io/providers/bpg/proxmox/0.120.0/docs/resources/virtual_environment_container) | resource |
| [proxmox_virtual_environment_vm.vm_200_haos](https://registry.terraform.io/providers/bpg/proxmox/0.120.0/docs/resources/virtual_environment_vm) | resource |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| <a name="input_guest_descriptions"></a> [guest\_descriptions](#input\_guest\_descriptions) | Optional one-line description per guest, keyed by VMID as a string ("100" ... "210"). Used only by the guest\_inventory output; the imported resources keep the live Proxmox description verbatim, because changing it is a write that the read-only token tier cannot perform. | `map(string)` | `{}` | no |
| <a name="input_proxmox_node_name"></a> [proxmox\_node\_name](#input\_proxmox\_node\_name) | Name of the single Proxmox VE node that hosts every guest (F4DCA-PG15, https://192.0.2.10:8006/). Import IDs are built as "<node>/<vmid>". | `string` | `"F4DCA-PG15"` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| <a name="output_guest_inventory"></a> [guest\_inventory](#output\_guest\_inventory) | Existing guests keyed by VMID, each with hostname, kind, service line, resolved tags and the one-line description to put on the resource. |
| <a name="output_proxmox_node"></a> [proxmox\_node](#output\_proxmox\_node) | Proxmox VE node targeted by every resource. Matches the single node name used in import IDs ("<node>/<vmid>"). |
