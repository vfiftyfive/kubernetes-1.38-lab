#!/usr/bin/env bash
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "${HERE}/../env.sh"
source "${HERE}/lib.sh"
export PATH="${LAB_DIR}/.tools:${PATH}"
RAW="${RESULTS}/raw/t10"
mkdir -p "$RAW"

log "=== T10: DRA partitions + consumable capacity ==="

# Install dra-example-driver via helm
helm repo add dra-example-driver https://kubernetes-sigs.github.io/dra-example-driver/ 2>/dev/null || true
# Chart may need to be installed from the git release tarball if repo empty
set +e
helm upgrade --install dra-example-driver dra-example-driver/dra-example-driver \
  --version "${DRA_DRIVER_VERSION#v}" \
  --namespace dra-example --create-namespace \
  --set deviceProfile=gpu \
  --set gpuAllowMultipleAllocations=true \
  --set kubeletPlugin.numDevices=2 \
  --set kubeletPlugin.gpuPartitions=8 \
  --wait --timeout 180s 2>"${RAW}/helm-err.txt" | tee "${RAW}/helm-install.txt"
HELM_RC=$?
set -e

if [[ $HELM_RC -ne 0 ]]; then
  log "helm repo install failed; trying OCI/git chart from release"
  TMP=$(mktemp -d)
  curl -fsSL "https://github.com/kubernetes-sigs/dra-example-driver/archive/refs/tags/${DRA_DRIVER_VERSION}.tar.gz" \
    | tar xz -C "$TMP" --strip-components=1
  helm upgrade --install dra-example-driver \
    "$TMP/deployments/helm/dra-example-driver" \
    --namespace dra-example --create-namespace \
    --set deviceProfile=gpu \
    --set gpuAllowMultipleAllocations=true \
    --set kubeletPlugin.numDevices=2 \
    --set kubeletPlugin.gpuPartitions=8 \
    --wait --timeout 180s | tee "${RAW}/helm-install-git.txt"
fi

sleep 10
kubectl get pods -n dra-example -o wide | tee "${RAW}/driver-pods.txt"
kubectl get deviceclass,resourceclaim,resourceslice -A 2>/dev/null | tee "${RAW}/dra-objects-before.txt" || true
kubectl get resourceslice -A -o yaml 2>/dev/null | head -200 | tee "${RAW}/resourceslice-sample.yaml" || true

# Discover DeviceClass name
DC=$(kubectl get deviceclass -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || echo "gpu.example.com")
echo "deviceclass=$DC" | tee "${RAW}/deviceclass.txt"

# Create ResourceClaimTemplates / claims that fit vs overflow
# With gpuPartitions=8 and shared counters, craft claims requesting partitions
kubectl delete pod dra-fit-1 dra-fit-2 dra-fit-3 dra-overflow dra-capacity --ignore-not-found --wait=false 2>/dev/null || true
kubectl delete resourceclaim fit-1 fit-2 fit-3 overflow capacity-slice --ignore-not-found 2>/dev/null || true

# Inspect what attributes/counters the driver publishes
kubectl get resourceslice -A -o json | jq '
  .items[0].devices.devices[0] // .items[0].spec.devices[0] // .
' 2>/dev/null | head -80 | tee "${RAW}/device0.json" || true

# Generic claims using the DeviceClass — partition packing depends on driver DeviceClass selectors.
# Create 3 pods each requesting 1 device allocation that should share a partitionable GPU.
kubectl apply -f - <<EOF
apiVersion: resource.k8s.io/v1
kind: ResourceClaim
metadata:
  name: fit-1
spec:
  devices:
    requests:
    - name: gpu
      exactly:
        deviceClassName: ${DC}
        allocationMode: ExactCount
        count: 1
---
apiVersion: resource.k8s.io/v1
kind: ResourceClaim
metadata:
  name: fit-2
spec:
  devices:
    requests:
    - name: gpu
      exactly:
        deviceClassName: ${DC}
        allocationMode: ExactCount
        count: 1
---
apiVersion: resource.k8s.io/v1
kind: ResourceClaim
metadata:
  name: fit-3
spec:
  devices:
    requests:
    - name: gpu
      exactly:
        deviceClassName: ${DC}
        allocationMode: ExactCount
        count: 1
---
apiVersion: resource.k8s.io/v1
kind: ResourceClaim
metadata:
  name: overflow
spec:
  devices:
    requests:
    - name: gpu
      exactly:
        deviceClassName: ${DC}
        allocationMode: ExactCount
        count: 1
        capacity:
          requests:
            memory: 64Gi
---
apiVersion: v1
kind: Pod
metadata: { name: dra-fit-1, labels: { lab: t10 } }
spec:
  nodeSelector: { kubernetes.io/hostname: w1 }
  containers:
  - name: ctr
    image: registry.k8s.io/pause:3.10
  resourceClaims:
  - name: gpu
    resourceClaimName: fit-1
---
apiVersion: v1
kind: Pod
metadata: { name: dra-fit-2, labels: { lab: t10 } }
spec:
  nodeSelector: { kubernetes.io/hostname: w1 }
  containers:
  - name: ctr
    image: registry.k8s.io/pause:3.10
  resourceClaims:
  - name: gpu
    resourceClaimName: fit-2
---
apiVersion: v1
kind: Pod
metadata: { name: dra-fit-3, labels: { lab: t10 } }
spec:
  nodeSelector: { kubernetes.io/hostname: w1 }
  containers:
  - name: ctr
    image: registry.k8s.io/pause:3.10
  resourceClaims:
  - name: gpu
    resourceClaimName: fit-3
---
apiVersion: v1
kind: Pod
metadata: { name: dra-overflow, labels: { lab: t10 } }
spec:
  nodeSelector: { kubernetes.io/hostname: w1 }
  containers:
  - name: ctr
    image: registry.k8s.io/pause:3.10
  resourceClaims:
  - name: gpu
    resourceClaimName: overflow
EOF

sleep 30
{
  echo "### Claims status"
  echo '```'
  kubectl get resourceclaim -o wide
  for c in fit-1 fit-2 fit-3 overflow; do
    echo "== $c =="
    kubectl get resourceclaim "$c" -o jsonpath='{.status.allocation}{"\n"}' 2>/dev/null || true
    kubectl get resourceclaim "$c" -o json | jq '.status' 2>/dev/null | head -40
  done
  echo '```'
  echo "### Pods"
  echo '```'
  kubectl get pod -l lab=t10 -o wide
  kubectl describe pod dra-overflow 2>/dev/null | sed -n '/Events/,$p' | head -40
  echo '```'
} | tee "${RAW}/claims.txt"

# Capacity slice claim
kubectl apply -f - <<EOF
apiVersion: resource.k8s.io/v1
kind: ResourceClaim
metadata:
  name: capacity-slice
spec:
  devices:
    requests:
    - name: gpu
      exactly:
        deviceClassName: ${DC}
        allocationMode: ExactCount
        count: 1
        capacity:
          requests:
            memory: 1Gi
---
apiVersion: v1
kind: Pod
metadata: { name: dra-capacity, labels: { lab: t10 } }
spec:
  nodeSelector: { kubernetes.io/hostname: w1 }
  containers:
  - name: ctr
    image: registry.k8s.io/pause:3.10
  resourceClaims:
  - name: gpu
    resourceClaimName: capacity-slice
EOF
sleep 20
kubectl get resourceclaim capacity-slice -o json | jq '.status.allocation.devices.results' 2>/dev/null | tee "${RAW}/consumed-capacity.json"

echo "GPU iteration: not tested (no T4 node in this run)" | tee "${RAW}/gpu-note.txt"

# Cleanup DRA pods/claims but leave driver for now (teardown deletes nodes)
kubectl delete pod -l lab=t10 --ignore-not-found --wait=false || true
kubectl delete resourceclaim fit-1 fit-2 fit-3 overflow capacity-slice --ignore-not-found || true

python3 - <<'PY'
import os
from pathlib import Path
import re
results = Path(os.environ["LAB_DIR"], "results/RESULTS.md")
raw = Path(os.environ["LAB_DIR"], "results/raw/t10")
parts = []
for p in sorted(raw.iterdir()):
    if p.suffix in {".txt",".json",".yaml"}:
        parts.append(f"#### {p.name}\n```\n{p.read_text()[:8000]}\n```\n")
body = "\n".join(parts)
text = results.read_text()
pat = r"(## T10\. DRA: partitions and consumable capacity.*?### Actual\n\n)_\(filled after run\)_\n\n(### Gap)"
new, n = re.subn(pat, r"\1"+body+"\n"+r"\2", text, count=1, flags=re.S)
results.write_text(new if n==1 else text+"\n\n## T10 Actual (append)\n\n"+body+"\n")
print("T10 results written, n=", n)
PY

log "T10 done"
