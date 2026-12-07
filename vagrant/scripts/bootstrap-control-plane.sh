#!/usr/bin/env bash
# Run kubeadm init on the control plane. Idempotent: does nothing if the cluster already exists.
# Environment: KUBERNETES_VERSION POD_CIDR SERVICE_CIDR NODE_IP
set -euo pipefail
# The Vagrantfile prepends lib.sh to the script it uploads; when run from a checkout, source it.
# shellcheck source=lib.sh source-path=SCRIPTDIR
[ -f "$(dirname "$0")/lib.sh" ] && source "$(dirname "$0")/lib.sh"
require_env KUBERNETES_VERSION POD_CIDR SERVICE_CIDR NODE_IP

if [ -f /etc/kubernetes/admin.conf ]; then
  log "Cluster already initialized (/etc/kubernetes/admin.conf exists); skipping kubeadm init."
else
  cat > /tmp/kubeadm-config.yaml <<EOF
apiVersion: kubeadm.k8s.io/v1beta4
kind: InitConfiguration
localAPIEndpoint:
  advertiseAddress: "${NODE_IP}"
  bindPort: 6443
nodeRegistration:
  criSocket: unix:///run/containerd/containerd.sock
  kubeletExtraArgs:
    - name: node-ip
      value: "${NODE_IP}"
---
apiVersion: kubeadm.k8s.io/v1beta4
kind: ClusterConfiguration
kubernetesVersion: "v${KUBERNETES_VERSION}"
controlPlaneEndpoint: "${NODE_IP}:6443"
networking:
  serviceSubnet: ${SERVICE_CIDR}
  podSubnet: ${POD_CIDR}
  dnsDomain: cluster.local
EOF
  chmod 600 /tmp/kubeadm-config.yaml
  log ">>> kubeadm init"
  kubeadm init --config /tmp/kubeadm-config.yaml --upload-certs
fi

# kubeconfig for the vagrant user, so `vagrant ssh control1` then `kubectl ...` works.
install -d -o vagrant -g vagrant -m 0700 /home/vagrant/.kube
install -o vagrant -g vagrant -m 0600 /etc/kubernetes/admin.conf /home/vagrant/.kube/config
if ! grep -q 'alias k=kubectl' /home/vagrant/.bashrc 2>/dev/null; then
  cat >> /home/vagrant/.bashrc <<'EOF'
alias k=kubectl
source <(kubectl completion bash)
complete -o default -F __start_kubectl k
EOF
fi

log "[OK] control plane initialized"
