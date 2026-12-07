#!/usr/bin/env bash
# Validate the finished lab from the control plane. Exits non-zero on the first failure.
# Environment: LAB_CIDR
set -euo pipefail
# The Vagrantfile prepends lib.sh to the script it uploads; when run from a checkout, source it.
# shellcheck source=lib.sh source-path=SCRIPTDIR
[ -f "$(dirname "$0")/lib.sh" ] && source "$(dirname "$0")/lib.sh"
require_env LAB_CIDR

log ">>> Nodes Ready"
kubectl wait --for=condition=Ready nodes --all --timeout=10m

log ">>> Metrics API"
kubectl get --raw /apis/metrics.k8s.io/ > /dev/null

log ">>> MetalLB pool"
kubectl -n metallb-system get ipaddresspools.metallb.io kube-lab-pool > /dev/null

log ">>> Traefik GatewayClass"
kubectl get gatewayclass

log ">>> Default StorageClass"
# Capture first: `grep -q` can close the pipe early and, with pipefail, fail the pipeline.
storage_classes="$(kubectl get storageclass)"
grep -q 'local-path (default)' <<< "$storage_classes" \
  || { echo "local-path is not the default StorageClass" >&2; exit 1; }

log ">>> Dynamic storage (test PVC and pod)"
cleanup() { kubectl -n default delete pod/lab-storage-test pvc/lab-storage-test --ignore-not-found --timeout=2m > /dev/null || true; }
trap cleanup EXIT
kubectl apply -f - <<'EOF'
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: lab-storage-test
  namespace: default
spec:
  accessModes: [ReadWriteOnce]
  resources:
    requests:
      storage: 64Mi
---
apiVersion: v1
kind: Pod
metadata:
  name: lab-storage-test
  namespace: default
spec:
  restartPolicy: Never
  containers:
    - name: writer
      image: docker.io/library/busybox:1.36
      command: ["sh", "-c", "echo ok > /data/test && sleep 600"]
      volumeMounts:
        - name: data
          mountPath: /data
  volumes:
    - name: data
      persistentVolumeClaim:
        claimName: lab-storage-test
EOF
kubectl -n default wait --for=condition=Ready pod/lab-storage-test --timeout=3m
phase="$(kubectl -n default get pvc lab-storage-test -o jsonpath='{.status.phase}')"
[ "$phase" = "Bound" ] || { echo "Test PVC is $phase, expected Bound" >&2; exit 1; }

log ">>> Traefik LoadBalancer address"
lb_ip=""
for _ in $(seq 1 12); do
  lb_ip="$(kubectl -n traefik get svc traefik -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null || true)"
  [ -n "$lb_ip" ] && break
  sleep 10
done
[ -n "$lb_ip" ] || { echo "Traefik has no LoadBalancer address" >&2; exit 1; }
prefix="${LAB_CIDR%.*}."
case "$lb_ip" in
  "$prefix"*) log "Traefik LoadBalancer address: $lb_ip" ;;
  *) echo "Traefik address $lb_ip is not on the lab network $LAB_CIDR" >&2; exit 1 ;;
esac

kubectl get nodes -o wide
log "[OK] lab validated"
