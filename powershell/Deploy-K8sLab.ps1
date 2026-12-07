#Requires -RunAsAdministrator
[CmdletBinding()]
param(
  [switch]$SkipBoxCheck,
  # Prepare the nodes (OS, containerd, kubeadm/kubelet/kubectl, crictl, etcd tools) and stop
  # before kubeadm init, so you can snapshot a clean baseline and bootstrap the cluster yourself.
  [switch]$StopBeforeInit
)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$nodes = @('control1', 'worker1', 'worker2')
$workers = @('worker1', 'worker2')

function Assert-Command([string]$Name) {
  if (-not (Get-Command $Name -ErrorAction SilentlyContinue)) { throw "Required command missing: $Name" }
}

# Run a named provisioner (see vagrant/Vagrantfile) on one node and fail loudly if it fails.
# Several names are run in the order the Vagrantfile defines them.
function Invoke-Provisioner([string]$Node, [string[]]$Name) {
  Write-Host "`n>>> $Node : $($Name -join ', ')" -ForegroundColor Cyan
  vagrant provision $Node --provision-with ($Name -join ',')
  if ($LASTEXITCODE -ne 0) { throw "Provisioner '$($Name -join ',')' failed on $Node (exit code $LASTEXITCODE)" }
}

# Run a shell command on a node and return its output lines (no Vagrant banner lines).
function Invoke-NodeCommand([string]$Node, [string]$Command) {
  $out = vagrant ssh $Node -c $Command 2>$null
  if ($LASTEXITCODE -ne 0) { throw "Command failed on ${Node}: $Command" }
  return @($out | ForEach-Object { "$_".TrimEnd() } | Where-Object { $_ })
}

Assert-Command vagrant
if ((Get-Service vmms -ErrorAction Stop).Status -ne 'Running') { throw 'Hyper-V vmms service is not running.' }
$boxName = if ($env:K8S_LAB_BOX) { $env:K8S_LAB_BOX } else { 'ubuntu2604-hyperv' }
if (-not $SkipBoxCheck) {
  $boxes = (vagrant box list) -join "`n"
  if ($boxes -notmatch "(?m)^$([regex]::Escape($boxName))\s") {
    throw "Vagrant box $boxName is missing. Register it first (see docs/image-build.md)."
  }
}

& "$PSScriptRoot\New-K8sLabNetwork.ps1"
Push-Location "$root\vagrant"
try {
  vagrant up --provider=hyperv
  if ($LASTEXITCODE -ne 0) { throw "vagrant up failed with exit code $LASTEXITCODE" }
  & "$PSScriptRoot\Add-K8sLabNic.ps1"
  # `netplan apply` can drop the SSH session mid-run even though the config is applied. The
  # provisioner is idempotent, so retry a few times before giving up.
  foreach ($attempt in 1..3) {
    vagrant provision --provision-with lab-net
    if ($LASTEXITCODE -eq 0) { break }
    if ($attempt -eq 3) { throw "Static lab NIC provisioning failed with exit code $LASTEXITCODE" }
    Write-Warning "Static lab NIC provisioning failed (attempt $attempt of 3); retrying in 10 seconds."
    Start-Sleep -Seconds 10
  }

  # Kubernetes needs a unique hostname, product UUID and primary MAC on every node.
  $identity = foreach ($n in $nodes) {
    # Three lines: hostname, product UUID, MAC of the default-route NIC.
    $lines = @(Invoke-NodeCommand $n 'hostname; sudo cat /sys/class/dmi/id/product_uuid; cat /sys/class/net/$(ip -4 route show default | awk ''{print $5; exit}'')/address' | Select-Object -Last 3)
    if ($lines.Count -ne 3) { throw "Could not read the node identity of $n." }
    [pscustomobject]@{ Node = $n; Hostname = $lines[0].ToLowerInvariant(); Uuid = $lines[1].ToLowerInvariant(); Mac = $lines[2].ToLowerInvariant() }
  }
  foreach ($field in 'Hostname', 'Uuid', 'Mac') {
    $values = @($identity | ForEach-Object { $_.$field })
    if (($values | Where-Object { $_ }).Count -ne $nodes.Count -or ($values | Select-Object -Unique).Count -ne $nodes.Count) {
      $identity | Format-Table -AutoSize | Out-String | Write-Host
      throw "Kubernetes requires unique node identities, but $field is empty or duplicated."
    }
  }
  Write-Host 'Node identity check passed: hostnames, product UUIDs and MAC addresses are unique.' -ForegroundColor Green

  foreach ($n in $nodes) { Invoke-Provisioner $n 'prepare-node' }
  if ($StopBeforeInit) {
    Write-Host "Nodes prepared; stopped before kubeadm init. Snapshot with .\powershell\Save-K8sSnapshot.ps1, then run 'sudo kubeadm init' on control1 (vagrant ssh control1)." -ForegroundColor Green
    return
  }

  Invoke-Provisioner 'control1' 'bootstrap-control-plane'

  # Workers join with a fresh token created on the control plane. It is passed to the join
  # provisioner through an environment variable that only lives for this session.
  $joinCommand = Invoke-NodeCommand 'control1' 'sudo kubeadm token create --print-join-command' |
    Where-Object { $_ -match '^kubeadm join ' } | Select-Object -Last 1
  if (-not $joinCommand) { throw 'Could not read the kubeadm join command from control1.' }
  $env:K8S_LAB_JOIN_COMMAND = $joinCommand
  try {
    foreach ($n in $workers) { Invoke-Provisioner $n 'join-worker' }
  } finally {
    Remove-Item Env:\K8S_LAB_JOIN_COMMAND -ErrorAction SilentlyContinue
  }

  Invoke-Provisioner 'control1' @('manifests-calico', 'manifests-metallb', 'manifests-traefik', 'install-addons')
  Invoke-Provisioner 'control1' 'validate-cluster'

  # Copy the admin kubeconfig to the host (the VMs are reachable from Windows on kube-lab-net).
  $kubeconfig = (Invoke-NodeCommand 'control1' 'sudo cat /etc/kubernetes/admin.conf') -join "`n"
  if ($kubeconfig -notmatch '(?m)^apiVersion:') { throw 'Did not receive a kubeconfig from control1.' }
} finally { Pop-Location }

$target = Join-Path $HOME '.kube\config'
New-Item -ItemType Directory -Force -Path (Split-Path $target) | Out-Null
# Do not silently destroy an existing kubeconfig (contexts for other clusters): back it up first.
if ((Test-Path $target) -and ((Get-Content $target -Raw).Trim() -ne $kubeconfig.Trim())) {
  $backup = "$target.bak-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
  Copy-Item $target $backup
  Write-Host "Existing kubeconfig backed up to $backup" -ForegroundColor Yellow
}
[System.IO.File]::WriteAllText($target, $kubeconfig + "`n", [System.Text.UTF8Encoding]::new($false))

if (Get-Command kubectl -ErrorAction SilentlyContinue) {
  kubectl --kubeconfig $target get nodes -o wide
  kubectl --kubeconfig $target get svc -A
} else {
  Write-Host 'kubectl is not installed on Windows; use: cd vagrant; vagrant ssh control1 (kubectl is ready there).' -ForegroundColor Yellow
}
Write-Host "Kubernetes lab ready: Calico + MetalLB + Metrics Server + local-path storage + Traefik Gateway API. Kubeconfig: $target" -ForegroundColor Green
