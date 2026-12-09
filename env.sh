# Source this file: `source env.sh`.
LAB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export LAB_DIR

export PROJECT_ID="${PROJECT_ID:-your-gcp-project}"
export REGION=europe-west1
export ZONE=europe-west1-b
export K8S_VERSION="${K8S_VERSION:-v1.38.0-rc.0}"
export CONTAINERD_VERSION="${CONTAINERD_VERSION:-2.1.9}"
export FLANNEL_VERSION="${FLANNEL_VERSION:-v0.28.11}"
export DRA_DRIVER_VERSION="${DRA_DRIVER_VERSION:-v0.5.0}"
export POD_NETWORK_CIDR=10.244.0.0/16

export CP=cp
export W1=w1
export W2=w2
export NODES=("$CP" "$W1" "$W2")

export KUBECONFIG="${LAB_DIR}/.kube/config"
export RESULTS="${LAB_DIR}/results"
export STATE="${LAB_DIR}/state"
export MANIFESTS="${LAB_DIR}/manifests"
export SCRIPTS="${LAB_DIR}/scripts"
mkdir -p "${LAB_DIR}/.kube" "${RESULTS}/raw" "${STATE}"

# Lab-local kubectl (rc.0) preferred over system kubectl (too old).
if [[ -x "${LAB_DIR}/.tools/kubectl" ]]; then
  export PATH="${LAB_DIR}/.tools:${PATH}"
fi

export GCP_SSH=(gcloud compute ssh --project="${PROJECT_ID}" --zone="${ZONE}")
export GCP_SCP=(gcloud compute scp --project="${PROJECT_ID}" --zone="${ZONE}")

log() { printf '[%s] %s\n' "$(date -u +%H:%M:%S)" "$*"; }
