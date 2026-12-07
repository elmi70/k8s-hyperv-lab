#Requires -RunAsAdministrator
[CmdletBinding()]
param()
$checks = @()
$checks += [pscustomobject]@{ Check = 'vmms'; Pass = ((Get-Service vmms -ErrorAction SilentlyContinue).Status -eq 'Running') }
foreach ($cmd in 'git', 'vagrant', 'kubectl', 'wsl') {
  $checks += [pscustomobject]@{ Check = $cmd; Pass = [bool](Get-Command $cmd -ErrorAction SilentlyContinue) }
}
$checks | Format-Table -AutoSize

# Optional items: reported, but they do not fail the preflight.
# The lab switch is created by Deploy-K8sLab.ps1; the box comes from the hyperv-packer-images repo or Azure.
$notes = @()
if (-not (Get-VMSwitch -Name 'kube-lab-net' -ErrorAction SilentlyContinue)) {
  $notes += "Switch 'kube-lab-net' not found: Deploy-K8sLab.ps1 creates it."
}
$boxName = if ($env:K8S_LAB_BOX) { $env:K8S_LAB_BOX } else { 'ubuntu2604-hyperv' }
if (Get-Command vagrant -ErrorAction SilentlyContinue) {
  $boxes = (vagrant box list) -join "`n"
  if ($boxes -notmatch "(?m)^$([regex]::Escape($boxName))\s") {
    $notes += "Vagrant box '$boxName' is not registered: see docs/image-build.md for how to get it."
  }
}
foreach ($n in $notes) { Write-Warning $n }

if ($checks.Pass -contains $false) { exit 1 }
