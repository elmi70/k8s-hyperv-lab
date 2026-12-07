# Script runbook: what to run, and in what order

Run everything from the repository root in an **elevated PowerShell 7** session (except where noted).

![Animated script order: Test-K8sLabReady, get the box, Deploy-K8sLab and the steps it runs, then kubectl](images/script-order.svg)

## First-time setup

| Step | Script | What it does |
|---|---|---|
| 1 | `.\powershell\Test-K8sLabReady.ps1` | Host preflight: `vmms` running and required tools installed (`git`, `vagrant`). Exits 1 if any fail. A missing `kube-lab-net` switch or an unregistered box only produces a warning (`Deploy-K8sLab.ps1` creates the switch). It does not check the cluster. |
| 2 | `vagrant box add ubuntu2604-hyperv "<box URL>" --checksum <sha256> --checksum-type sha256` | Register the Ubuntu 26.04.1 box, downloaded from Azure Storage or built in the hyperv-packer-images repository (see [Getting the box](image-build.md)). |
| 3 | `.\powershell\Deploy-K8sLab.ps1` | Does everything else in order (below). Add `-StopBeforeInit` to stop before `kubeadm init`. |
| 4 | `kubectl get nodes -o wide` | Confirm all three nodes are `Ready` (without `kubectl` on Windows: `cd vagrant; vagrant ssh control1`, then run it there). Full checks: [Post-deployment validation](post-deployment-validation.md). |

### What `Deploy-K8sLab.ps1` runs for you

You do not run these yourself, but this is the order they execute in:

1. `New-K8sLabNetwork.ps1`: creates the `kube-lab-net` switch and NAT (with a subnet-collision preflight).
2. `vagrant up --provider=hyperv`: creates the three VMs on the Default Switch.
3. `Add-K8sLabNic.ps1`: adds the second NIC on `kube-lab-net`.
4. `vagrant provision --provision-with lab-net`: assigns the static `192.168.77.x` addresses (idempotent; retried up to three times).
5. A node identity check: hostnames, product UUIDs and primary MACs must be unique.
6. The `prepare-node` provisioner on every node: cgroup v2 check, swap off, kernel modules and sysctl, containerd, kubeadm/kubelet/kubectl (held), crictl, and etcdctl/etcdutl on `control1`. `-StopBeforeInit` ends here.
7. `bootstrap-control-plane` on `control1` (`kubeadm init`), then `join-worker` on each worker with a fresh token.
8. `install-addons` on `control1`: Calico, MetalLB, Metrics Server, local-path storage, Gateway API CRDs and Traefik (the lab manifests are uploaded first).
9. `validate-cluster` on `control1`, then the kubeconfig is copied to `~/.kube/config`.

The provisioners are the scripts in `vagrant/scripts/`, with versions from `lab.env`. Re-run one by hand with `cd vagrant; vagrant provision <node> --provision-with <name>`.

## Day to day

| Task | Script |
|---|---|
| Shut the lab down | `.\powershell\Stop-K8sLab.ps1` |
| Start it again | `.\powershell\Start-K8sLab.ps1` |
| See VM state, CPU, memory, uptime | `.\powershell\Get-K8sLabStatus.ps1` |
| Take a checkpoint of all three VMs | `.\powershell\Save-K8sSnapshot.ps1 -Name post-deploy` |
| List checkpoints | `.\powershell\Get-K8sSnapshot.ps1` |
| Roll all three VMs back | `.\powershell\Restore-K8sSnapshot.ps1 -Name post-deploy` |
| Delete a checkpoint | `.\powershell\Remove-K8sSnapshot.ps1 -Name post-deploy` |
| Fix a missing lab NIC or switch | `.\powershell\Repair-K8sLabNetwork.ps1` (then `cd vagrant; vagrant provision --provision-with lab-net`) |
| Destroy the VMs | `.\powershell\Remove-K8sLab.ps1` |
| Rebuild from scratch | `Remove-K8sLab.ps1`, then `Deploy-K8sLab.ps1` |

Good checkpoints to keep: `pre-cluster` (taken after `Deploy-K8sLab.ps1 -StopBeforeInit`) and `post-deploy` (taken after a full deploy). `Save-K8sSnapshot.ps1` requires exactly three lab VMs.

## Which scripts need elevation

All scripts in `powershell\` need an elevated session.
