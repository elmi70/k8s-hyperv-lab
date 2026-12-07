#!/usr/bin/env bash
# Join this node to the cluster. Idempotent: does nothing if the node already joined.
# Environment: JOIN_COMMAND (the `kubeadm join ...` line printed by the control plane;
# Deploy-K8sLab.ps1 creates a fresh one and passes it in).
set -euo pipefail
# The Vagrantfile prepends lib.sh to the script it uploads; when run from a checkout, source it.
# shellcheck source=lib.sh source-path=SCRIPTDIR
[ -f "$(dirname "$0")/lib.sh" ] && source "$(dirname "$0")/lib.sh"
require_env JOIN_COMMAND

if [ -f /etc/kubernetes/kubelet.conf ]; then
  log "$(hostname) already joined (/etc/kubernetes/kubelet.conf exists); nothing to do."
  exit 0
fi

log ">>> kubeadm join"
# JOIN_COMMAND is a trusted, single `kubeadm join` line produced by `kubeadm token create`.
# shellcheck disable=SC2086
$JOIN_COMMAND --cri-socket unix:///run/containerd/containerd.sock
log "[OK] $(hostname) joined the cluster"
