#!/usr/bin/env bash
# Provision cp, w1, w2 and bootstrap Kubernetes v1.38.0-rc.0 with kubeadm.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=../env.sh
source "${HERE}/../env.sh"

log() { printf '[%s] %s\n' "$(date -u +%H:%M:%S)" "$*"; }

ensure_local_kubectl() {
  local dest="${LAB_DIR}/.tools/kubectl"
  if [[ -x "$dest" ]]; then
    local ver
    ver=$("$dest" version --client -o json 2>/dev/null | jq -r '.clientVersion.gitVersion // empty' || true)
    if [[ "$ver" == "$K8S_VERSION" ]]; then
      log "local kubectl $ver already present"
      return
    fi
  fi
  log "downloading kubectl ${K8S_VERSION} (darwin/arm64)"
  mkdir -p "${LAB_DIR}/.tools"
  curl -fsSLo "$dest" "https://dl.k8s.io/release/${K8S_VERSION}/bin/darwin/arm64/kubectl"
  chmod +x "$dest"
}

create_vm() {
  local name=$1 mt=$2
  if gcloud compute instances describe "$name" --project="$PROJECT_ID" --zone="$ZONE" >/dev/null 2>&1; then
    log "VM $name exists"
    return
  fi
  log "creating VM $name ($mt)"
  gcloud compute instances create "$name" \
    --project="$PROJECT_ID" --zone="$ZONE" \
    --machine-type="$mt" \
    --image-family=ubuntu-2404-lts-amd64 --image-project=ubuntu-os-cloud \
    --boot-disk-size=50GB --boot-disk-type=pd-balanced \
    --scopes=cloud-platform \
    --labels=purpose=k8s138-lab,owner=nic \
    --metadata=enable-oslogin=FALSE \
    --quiet
}

wait_ssh() {
  local name=$1
  # First boot on a fresh Ubuntu image can take >5 min before guest-agent/SSH is up.
  for i in $(seq 1 120); do
    if "${GCP_SSH[@]}" "$name" --command='true' >/dev/null 2>&1; then
      log "$name SSH ready (attempt $i)"
      return 0
    fi
    sleep 5
  done
  log "ERROR: $name SSH never became ready"
  return 1
}

bootstrap_node() {
  local name=$1 role=$2
  log "bootstrapping $name (role=$role)"
  "${GCP_SCP[@]}" "${HERE}/node-bootstrap.sh" "${name}:/tmp/node-bootstrap.sh"
  "${GCP_SSH[@]}" "$name" --command="sudo K8S_VERSION=${K8S_VERSION} CONTAINERD_VERSION=${CONTAINERD_VERSION} ROLE=${role} NODE_NAME=${name} bash /tmp/node-bootstrap.sh"
}

# --- main ---
ensure_local_kubectl
export PATH="${LAB_DIR}/.tools:${PATH}"

create_vm "$CP" e2-standard-4
create_vm "$W1" e2-standard-8
create_vm "$W2" e2-standard-8

wait_ssh "$CP"
wait_ssh "$W1"
wait_ssh "$W2"

bootstrap_node "$CP" cp &
bootstrap_node "$W1" worker &
bootstrap_node "$W2" worker &
wait

log "all nodes bootstrapped"
echo "ok" >"${STATE}/vms-ready"
