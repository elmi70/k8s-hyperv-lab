#!/usr/bin/env bash
# Prepare a node for kubeadm: swap, kernel modules, sysctl, containerd, kubeadm/kubelet/kubectl,
# crictl and (control plane only) the etcd clients. Idempotent; safe to re-run.
# Environment (from lab.env and the Vagrantfile): KUBERNETES_VERSION CRICTL_VERSION
# ETCD_TOOLS_VERSION NODE_IP NODE_ROLE (control-plane|worker)
set -euo pipefail
# The Vagrantfile prepends lib.sh to the script it uploads; when run from a checkout, source it.
# shellcheck source=lib.sh source-path=SCRIPTDIR
[ -f "$(dirname "$0")/lib.sh" ] && source "$(dirname "$0")/lib.sh"
require_env KUBERNETES_VERSION CRICTL_VERSION ETCD_TOOLS_VERSION NODE_IP NODE_ROLE

K8S_MINOR="v$(echo "$KUBERNETES_VERSION" | cut -d. -f1,2)"

log ">>> Preflight"
cgroup_fs="$(stat -fc %T /sys/fs/cgroup)"
if [ "$cgroup_fs" != "cgroup2fs" ]; then
  echo "Kubernetes $KUBERNETES_VERSION requires cgroup v2; detected $cgroup_fs" >&2
  exit 1
fi
if [ ! -s /sys/class/dmi/id/product_uuid ]; then
  echo "Empty product_uuid: Kubernetes needs a unique identity per node" >&2
  exit 1
fi

log ">>> Disable swap"
swapoff -a
# Comment out swap entries (idempotent: lines already starting with # are skipped).
sed -i -E '/[[:space:]]swap[[:space:]]/ s/^([^#])/# \1/' /etc/fstab

log ">>> Kernel modules and sysctl"
printf 'overlay\nbr_netfilter\n' > /etc/modules-load.d/k8s.conf
modprobe overlay
modprobe br_netfilter
cat > /etc/sysctl.d/99-kubernetes-cri.conf <<'EOF'
net.bridge.bridge-nf-call-iptables = 1
net.bridge.bridge-nf-call-ip6tables = 1
net.ipv4.ip_forward = 1
EOF
sysctl --system > /dev/null

log ">>> containerd and base packages"
retry apt-get -o DPkg::Lock::Timeout=120 update
retry apt-get -o DPkg::Lock::Timeout=120 install -y containerd ca-certificates curl gpg
mkdir -p /etc/containerd
[ -f /etc/containerd/config.toml ] || containerd config default > /etc/containerd/config.toml
sed -i 's/SystemdCgroup = false/SystemdCgroup = true/' /etc/containerd/config.toml
systemctl enable containerd
systemctl restart containerd
containerd_cfg="$(containerd config dump)"
grep -q 'SystemdCgroup = true' <<< "$containerd_cfg" \
  || { echo "containerd is not configured with SystemdCgroup = true" >&2; exit 1; }

log ">>> kubelet node IP ($NODE_IP)"
echo "KUBELET_EXTRA_ARGS=--node-ip=$NODE_IP" > /etc/default/kubelet

log ">>> Kubernetes $KUBERNETES_VERSION packages"
mkdir -p /etc/apt/keyrings
fetch_key() {
  rm -f /etc/apt/keyrings/kubernetes-apt-keyring.gpg
  curl --retry 3 --retry-delay 3 --retry-connrefused -fsSL \
    "https://pkgs.k8s.io/core:/stable:/${K8S_MINOR}/deb/Release.key" \
    | gpg --dearmor -o /etc/apt/keyrings/kubernetes-apt-keyring.gpg
  test -s /etc/apt/keyrings/kubernetes-apt-keyring.gpg
}
[ -s /etc/apt/keyrings/kubernetes-apt-keyring.gpg ] || retry fetch_key
echo "deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] https://pkgs.k8s.io/core:/stable:/${K8S_MINOR}/deb/ /" \
  > /etc/apt/sources.list.d/kubernetes.list
retry apt-get -o DPkg::Lock::Timeout=120 update
deb_version="$(apt-cache madison kubeadm | awk -v v="${KUBERNETES_VERSION}-" 'index($3, v) == 1 { print $3; exit }')"
if [ -z "$deb_version" ]; then
  echo "No kubeadm package found for Kubernetes $KUBERNETES_VERSION" >&2
  exit 1
fi
apt-mark unhold kubelet kubeadm kubectl > /dev/null 2>&1 || true
retry apt-get -o DPkg::Lock::Timeout=120 install -y --allow-downgrades \
  "kubeadm=$deb_version" "kubelet=$deb_version" "kubectl=$deb_version"
apt-mark hold kubelet kubeadm kubectl > /dev/null
systemctl enable --now kubelet

log ">>> crictl $CRICTL_VERSION"
crictl_installed="$(crictl --version 2>/dev/null || true)"
if [[ "$crictl_installed" != *"${CRICTL_VERSION#v}"* ]]; then
  archive="crictl-${CRICTL_VERSION}-linux-amd64.tar.gz"
  base="https://github.com/kubernetes-sigs/cri-tools/releases/download/${CRICTL_VERSION}"
  cd /tmp
  retry curl -fsSLO "$base/$archive"
  retry curl -fsSLO "$base/$archive.sha256"
  # The .sha256 file holds only the hash, which `sha256sum -c` cannot read on its own,
  # so pair the hash with the archive name first.
  printf '%s  %s\n' "$(awk '{print $1}' "$archive.sha256")" "$archive" | sha256sum -c -
  tar -xzf "$archive" -C /usr/local/bin crictl
fi
cat > /etc/crictl.yaml <<'EOF'
runtime-endpoint: unix:///run/containerd/containerd.sock
image-endpoint: unix:///run/containerd/containerd.sock
timeout: 10
debug: false
EOF
crictl version > /dev/null

if [ "$NODE_ROLE" = "control-plane" ]; then
  log ">>> etcd clients $ETCD_TOOLS_VERSION"
  etcdctl_installed="$(etcdctl version 2>/dev/null || true)"
  if [[ "$etcdctl_installed" != *"${ETCD_TOOLS_VERSION#v}"* ]]; then
    archive="etcd-${ETCD_TOOLS_VERSION}-linux-amd64.tar.gz"
    cd /tmp
    retry curl -fsSLO "https://github.com/etcd-io/etcd/releases/download/${ETCD_TOOLS_VERSION}/$archive"
    tar -xzf "$archive" -C /tmp
    install -m 0755 "/tmp/etcd-${ETCD_TOOLS_VERSION}-linux-amd64/etcdctl" /usr/local/bin/etcdctl
    install -m 0755 "/tmp/etcd-${ETCD_TOOLS_VERSION}-linux-amd64/etcdutl" /usr/local/bin/etcdutl
  fi
  etcdctl version > /dev/null
  etcdutl version > /dev/null
fi

log "[OK] $(hostname) prepared (Kubernetes $deb_version, node IP $NODE_IP)"
