# Prerequisites

## Where to clone the repository

Clone to a plain local path such as `C:\labs\k8s-hyperv-lab` or `C:\src\k8s-hyperv-lab`, **not** into OneDrive or another synced folder. Vagrant keeps state in `vagrant\.vagrant` and the VM disks are large; cloud sync can slow or interfere with both.

**Avoid spaces in the path.** A path such as `C:\Users\you\OneDrive - Company\Desktop\k8s-hyperv-lab` makes `vagrant box add` fail with `bad URI(is not URI?)`, and spaces also cause quoting problems in the scripts. A registered box lives in your user profile (`%UserProfile%\.vagrant.d`), so moving the repository does not affect it.

## PowerShell 7 and script execution

Run every script from an **elevated PowerShell 7** window (`pwsh`, run as administrator; the prompt shows `PowerShell 7.x`; check with `$PSVersionTable.PSVersion`). Windows PowerShell 5.1 (`powershell.exe`) has a stricter execution policy and fails with `... is not digitally signed`.

If PowerShell 7 shows a "Security warning: Run only scripts that you trust" prompt, the files carry a download mark. Clear it once after cloning or copying the repository:

```powershell
Get-ChildItem -Recurse -Filter *.ps1 | Unblock-File
```

## Resources

- **RAM:** the three VMs use 16 GiB by default (see the sizing table in the README). If your free memory is lower, shrink them with `K8S_LAB_CONTROL_MEMORY_MB` and `K8S_LAB_WORKER_MEMORY_MB`; see "Low-memory laptops" in the README. Check free memory with `systeminfo | Select-String "Memory"`.
- **Disk:** each VM disk is 32 GiB, and the VMs and checkpoints add more. Leave well over 100 GB free (this is a rough estimate, not a measured figure).

## Hyper-V

From elevated PowerShell:

```powershell
DISM.exe /Online /Enable-Feature /FeatureName:Microsoft-Hyper-V-All /All
```

Restart Windows, then verify:

```powershell
DISM.exe /Online /Get-FeatureInfo /FeatureName:Microsoft-Hyper-V-All
Get-Service vmms
Get-VMHost
Get-VMSwitch
systeminfo | Select-String "hypervisor"
```

### PowerShell 7: `Class not registered`

Some systems may return this from `Get-WindowsOptionalFeature` in PowerShell 7:

```text
Get-WindowsOptionalFeature: Class not registered
```

Do not treat that result alone as a Hyper-V failure. Use `DISM.exe` as shown above. Windows PowerShell 5.1 can also be used to query the optional feature:

```powershell
powershell.exe
Get-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All
```

## Windows tools

```powershell
$tools = @("git", "vagrant", "kubectl")
foreach ($tool in $tools) {
  Write-Host "`n=== $tool ===" -ForegroundColor Cyan
  Get-Command $tool -ErrorAction SilentlyContinue | Select-Object Name, Source
}
```

Install commonly missing tools:

```powershell
winget install --id Hashicorp.Vagrant -e
winget install --id Kubernetes.kubectl -e   # optional
```

Packer and `oscdimg` are only needed if you build the box yourself, which happens in the separate [hyperv-packer-images](https://github.com/elmi70/hyperv-packer-images) repository (see [Getting the box](image-build.md)). Open a new terminal after installing so PATH updates.

Verify:

```powershell
git --version
vagrant --version
kubectl version --client
```

