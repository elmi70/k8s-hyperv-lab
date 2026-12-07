# Getting the box

The lab deploys from a Vagrant box named `ubuntu2604-hyperv` (Ubuntu 26.04.1 LTS, Hyper-V generation 2). Boxes are **not built in this repository**: they live in the separate [hyperv-packer-images](https://github.com/elmi70/hyperv-packer-images) repository (private), which holds the Packer templates, the build and troubleshooting docs, and the script that publishes boxes to an Azure Storage account. Use whichever of the two options below suits you.

We build our own box instead of pulling one from a public registry because HashiCorp is retiring HCP Vagrant (end of operations 2026-12-31); the reasoning is in that repository's `docs/image-build.md`.

## Option 1: download the published box

The box is about 2.6 GiB, over GitHub Releases' 2 GiB per-file limit, so it is hosted in an Azure Storage account. Get the URL and the SHA-256 from whoever published the box (the `SHA256SUMS` file sits next to it in the storage container), then register it:

```powershell
vagrant box add ubuntu2604-hyperv "<box URL>" --checksum <sha256> --checksum-type sha256
vagrant box list
```

If the container is private, the URL is a time-limited SAS link; keep the quotes (it contains `&`) and do not commit it.

## Option 2: build it yourself

Clone the image repository (outside OneDrive, in a path without spaces), then follow its README. In short, from an elevated PowerShell 7 window (needs `packer` and `oscdimg`):

```powershell
cd hyperv-packer-images\images\ubuntu-26.04
packer init .
packer build -force .
vagrant box add ubuntu2604-hyperv .\output\ubuntu-26.04.1-hyperv.box
```

A build takes roughly 7 to 8 minutes once the ISO is cached.

## Using a different box name

Set `K8S_LAB_BOX` (read by the Vagrantfile) and skip the name check:

```powershell
$env:K8S_LAB_BOX = 'my-box-name'
.\powershell\Deploy-K8sLab.ps1 -SkipBoxCheck
```

## What the lab relies on in the box

The lab assumes the details in the image repository's [image contract](https://github.com/elmi70/hyperv-packer-images/blob/main/docs/image-contract.md). The important ones:

- The `vagrant` user with Vagrant's insecure keys (the Vagrantfile sets `insert_key = false`), and passwordless sudo.
- The Hyper-V KVP daemon, so Vagrant can learn each VM's IP from Hyper-V.
- A catch-all DHCP netplan rule with id `all-en`. The lab's static-address file therefore uses the id `a0-k8slab` so it sorts first; see [Networking](networking.md).
- No Kubernetes software: the provisioning scripts install everything after the VMs exist.

If you change any of these in the image, update the lab as well, and note the box version you tested with.

## Troubleshooting

| Symptom | Likely cause |
|---|---|
| `vagrant box add` fails with `bad URI(is not URI?)` | The path to a local `.box` contains spaces (for example `OneDrive - Company`). Use a path without spaces. |
| `vagrant box add` says `Couldn't open file ...` | The `.box` is not at that path; the build did not finish or the repository was moved (the git-ignored `output\` folder does not move with it). |
| `Deploy-K8sLab.ps1` says the box is missing | The box is not registered under that name; check `vagrant box list`. |

Build-side problems (`oscdimg`, `Waiting for SSH`, elevation) are covered in the image repository's [build docs](https://github.com/elmi70/hyperv-packer-images/blob/main/docs/image-build.md).
