# Architecture
```mermaid
flowchart TB
 PS[PowerShell] --> HV[Hyper-V]
 PK[Packer in hyperv-packer-images] --> BOX[Ubuntu 26.04.1 box] --> VG[Vagrant] --> HV
 HV --> CP[control1]
 HV --> W1[worker1]
 HV --> W2[worker2]
 CP --> K[Kubernetes 1.37.1]
 W1 --> K
 W2 --> K
 K --> C[Calico]
 C --> M[MetalLB]
 M --> T[Traefik Gateway API]
 K --> MS[Metrics Server]
 K --> ST[local-path storage]
```

Component versions are defined once in `lab.env`. See [Networking](networking.md) for the two-NIC network layout.
