#!/usr/bin/env bash
# Shared helpers, sourced by the other provisioning scripts. Not run on its own.

log() { echo "[$(date '+%H:%M:%S')] $*"; }

# retry <command...>: re-run with a growing delay. Transient network failures (pkgs.k8s.io,
# GitHub, a dpkg lock held by cloud-init) must not abort a whole provisioning run.
retry() {
  local max=6 attempt=1 delay=5
  until "$@"; do
    if [ "$attempt" -ge "$max" ]; then
      log "ERROR: '$*' failed after $max attempts"
      return 1
    fi
    log "attempt $attempt/$max failed: '$*'; retrying in ${delay}s"
    sleep "$delay"
    attempt=$((attempt + 1))
    delay=$((delay * 2))
  done
}

# require_env VAR...: fail early with a clear message if the Vagrantfile did not pass a variable.
require_env() {
  local v
  for v in "$@"; do
    if [ -z "${!v:-}" ]; then
      echo "Required environment variable $v is not set (see lab.env and vagrant/Vagrantfile)." >&2
      exit 1
    fi
  done
}

export DEBIAN_FRONTEND=noninteractive
export KUBECONFIG=/etc/kubernetes/admin.conf
