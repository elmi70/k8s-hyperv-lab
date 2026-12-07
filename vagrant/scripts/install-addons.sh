#!/usr/bin/env bash
# Install the cluster add-ons on the control plane: Calico, MetalLB, Metrics Server,
# local-path storage and Gateway API + Traefik. Idempotent (apply / upgrade --install).
# Expects the lab manifests uploaded by the Vagrantfile to /tmp/lab-*.yaml.
# Environment: POD_CIDR LAB_CIDR CALICO_VERSION METALLB_VERSION METRICS_SERVER_VERSION
# LOCAL_PATH_PROVISIONER_VERSION GATEWAY_API_VERSION TRAEFIK_CHART_VERSION HELM_VERSION HELM_SHA256
set -euo pipefail
# The Vagrantfile prepends lib.sh to the script it uploads; when run from a checkout, source it.
# shellcheck source=lib.sh source-path=SCRIPTDIR
[ -f "$(dirname "$0")/lib.sh" ] && source "$(dirname "$0")/lib.sh"
require_env POD_CIDR LAB_CIDR CALICO_VERSION METALLB_VERSION METRICS_SERVER_VERSION \
  LOCAL_PATH_PROVISIONER_VERSION GATEWAY_API_VERSION TRAEFIK_CHART_VERSION HELM_VERSION HELM_SHA256

CALICO_YAML=/tmp/lab-calico-installation.yaml
METALLB_YAML=/tmp/lab-metallb-address-pool.yaml
TRAEFIK_VALUES=/tmp/lab-traefik-values.yaml

log ">>> Calico $CALICO_VERSION"
# The Calico settings must match the kubeadm pod CIDR and the lab network.
grep -q "cidr: ${POD_CIDR}" "$CALICO_YAML" \
  || { echo "kubernetes/calico/installation.yaml must use cidr: $POD_CIDR (POD_CIDR in lab.env)" >&2; exit 1; }
grep -q -- "- ${LAB_CIDR}" "$CALICO_YAML" \
  || { echo "kubernetes/calico/installation.yaml must use $LAB_CIDR under nodeAddressAutodetectionV4 (LAB_CIDR in lab.env)" >&2; exit 1; }
# Server-side apply: the Calico CRDs are too large for the client-side last-applied annotation.
calico_base="https://raw.githubusercontent.com/projectcalico/calico/${CALICO_VERSION}/manifests"
retry kubectl apply --server-side --force-conflicts -f "$calico_base/v3_projectcalico_org.yaml"
retry kubectl apply --server-side --force-conflicts -f "$calico_base/tigera-operator.yaml"
kubectl apply -f "$CALICO_YAML"
kubectl wait --for=condition=Ready nodes --all --timeout=10m

log ">>> MetalLB $METALLB_VERSION"
retry kubectl apply -f "https://raw.githubusercontent.com/metallb/metallb/${METALLB_VERSION}/config/manifests/metallb-native.yaml"
kubectl -n metallb-system rollout status deployment/controller --timeout=5m
kubectl -n metallb-system rollout status daemonset/speaker --timeout=5m
# The MetalLB admission webhook can lag behind the controller rollout, so retry.
retry kubectl apply -f "$METALLB_YAML"

log ">>> Metrics Server $METRICS_SERVER_VERSION"
retry kubectl apply -f "https://github.com/kubernetes-sigs/metrics-server/releases/download/${METRICS_SERVER_VERSION}/components.yaml"
# Lab kubelet certificates are self-signed. Add the flags only once so reruns stay clean.
metrics_args="$(kubectl -n kube-system get deployment metrics-server -o jsonpath='{.spec.template.spec.containers[0].args}')"
if ! grep -q -- '--kubelet-insecure-tls' <<< "$metrics_args"; then
  kubectl -n kube-system patch deployment metrics-server --type=json -p='[{"op":"add","path":"/spec/template/spec/containers/0/args/-","value":"--kubelet-insecure-tls"},{"op":"add","path":"/spec/template/spec/containers/0/args/-","value":"--kubelet-preferred-address-types=InternalIP,Hostname"}]'
fi
kubectl -n kube-system rollout status deployment/metrics-server --timeout=5m

log ">>> local-path-provisioner $LOCAL_PATH_PROVISIONER_VERSION"
retry kubectl apply -f "https://raw.githubusercontent.com/rancher/local-path-provisioner/${LOCAL_PATH_PROVISIONER_VERSION}/deploy/local-path-storage.yaml"
kubectl -n local-path-storage rollout status deployment/local-path-provisioner --timeout=5m
kubectl patch storageclass local-path -p '{"metadata":{"annotations":{"storageclass.kubernetes.io/is-default-class":"true"}}}'

log ">>> Gateway API $GATEWAY_API_VERSION"
retry kubectl apply --server-side --force-conflicts -f "https://github.com/kubernetes-sigs/gateway-api/releases/download/${GATEWAY_API_VERSION}/standard-install.yaml"

log ">>> Helm $HELM_VERSION"
helm_installed="$(helm version --short 2>/dev/null || true)"
if [[ "$helm_installed" != "${HELM_VERSION}"* ]]; then
  archive="/tmp/helm-${HELM_VERSION}.tar.gz"
  retry curl -fsSL -o "$archive" "https://get.helm.sh/helm-${HELM_VERSION}-linux-amd64.tar.gz"
  echo "${HELM_SHA256}  ${archive}" | sha256sum -c -
  tar -xzf "$archive" -C /tmp
  install -m 0755 /tmp/linux-amd64/helm /usr/local/bin/helm
fi

log ">>> Traefik chart $TRAEFIK_CHART_VERSION"
retry helm repo add traefik https://traefik.github.io/charts --force-update
retry helm repo update
helm upgrade --install traefik traefik/traefik \
  --version "$TRAEFIK_CHART_VERSION" \
  --namespace traefik --create-namespace \
  --values "$TRAEFIK_VALUES" \
  --wait --timeout 10m

log "[OK] add-ons installed"
