#!/usr/bin/env bash
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "${HERE}/../env.sh"
source "${HERE}/lib.sh"
export PATH="${LAB_DIR}/.tools:${PATH}"
RAW="${RESULTS}/raw/t2"
mkdir -p "$RAW"

log "=== T2: in-place resize of pod-level resources ==="
kubectl delete pod t1-shared --ignore-not-found --wait=true --timeout=60s || true
kubectl apply -f "${MANIFESTS}/t1-shared.yaml"
wait_pod_ready t1-shared

# Measure polling floor once
FLOOR=$(ssh_node "$CP" 'T0=$(date +%s%3N); kubectl get pod t1-shared -o jsonpath="{.metadata.uid}" >/dev/null; echo $(( $(date +%s%3N) - T0 ))')
echo "polling_floor_ms=$FLOOR" | tee "${RAW}/polling-floor.txt"

# --- Iter grow: 3 runs, median ---
grow_once() {
  local run=$1
  kubectl delete pod t1-shared --ignore-not-found --wait=true --timeout=60s || true
  kubectl apply -f "${MANIFESTS}/t1-shared.yaml"
  wait_pod_ready t1-shared
  local out
  out=$(ssh_node "$CP" "bash -s" <<'EOS'
set -e
T0=$(date +%s%3N)
kubectl patch pod t1-shared --subresource resize --type merge -p \
  '{"spec":{"resources":{"requests":{"cpu":"1","memory":"512Mi"},"limits":{"cpu":"2","memory":"1Gi"}}}}'
# Wait for resources to reflect 1Gi memory limit
for i in $(seq 1 200); do
  mem=$(kubectl get pod t1-shared -o jsonpath='{.status.resources.limits.memory}' 2>/dev/null || true)
  # also check conditions / events
  if [[ "$mem" == "1Gi" || "$mem" == "1073741824" ]]; then
    echo "done_ms=$(( $(date +%s%3N) - T0 )) mem=$mem"
    exit 0
  fi
  # ResizeCompleted event
  if kubectl get events --field-selector involvedObject.name=t1-shared --sort-by=.lastTimestamp 2>/dev/null | tail -5 | grep -qi ResizeCompleted; then
    echo "done_ms=$(( $(date +%s%3N) - T0 )) via=event mem=$mem"
    exit 0
  fi
  sleep 0.2
done
echo "timeout_ms=$(( $(date +%s%3N) - T0 )) mem=$mem"
EOS
)
  echo "run=$run $out" | tee -a "${RAW}/grow-runs.txt"
  kubectl get pod t1-shared -o jsonpath='{.status.resources}{"\n"}{.status.allocatedResources}{"\n"}' | tee -a "${RAW}/grow-status.txt"
  nodecat t1-shared memory.max cpu.max | tee -a "${RAW}/grow-cgroup.txt"
  kubectl get pod t1-shared -o jsonpath='{range .status.containerStatuses[*]}{.name} restart={.restartCount}{"\n"}{end}' | tee -a "${RAW}/grow-restarts.txt"
}

: >"${RAW}/grow-runs.txt"
for r in 1 2 3; do grow_once "$r"; done

# --- Shrink memory below usage ---
log "T2: shrink memory while agent holds 300Mi"
kubectl delete pod t1-shared --ignore-not-found --wait=true --timeout=60s || true
kubectl apply -f "${MANIFESTS}/t1-shared.yaml"
wait_pod_ready t1-shared
# First grow to 1Gi so we have headroom to allocate 300Mi then shrink to 256Mi
kubectl patch pod t1-shared --subresource resize --type merge -p \
  '{"spec":{"resources":{"requests":{"cpu":"1","memory":"512Mi"},"limits":{"cpu":"2","memory":"1Gi"}}}}'
sleep 5
kubectl exec t1-shared -c agent -- stress-ng --vm 1 --vm-bytes 300M --vm-keep -t 300s &
sleep 8
kubectl patch pod t1-shared --subresource resize --type merge -p \
  '{"spec":{"resources":{"requests":{"cpu":"500m","memory":"256Mi"},"limits":{"cpu":"1","memory":"256Mi"}}}}' \
  | tee "${RAW}/shrink-mem-patch.txt" || true
sleep 10
{
  echo "### Shrink memory conditions"
  echo '```'
  kubectl get pod t1-shared -o jsonpath='{range .status.conditions[*]}{.type}={.status} reason={.reason} msg={.message}{"\n"}{end}'
  kubectl get events --field-selector involvedObject.name=t1-shared --sort-by=.lastTimestamp | tail -15
  echo '```'
} | tee "${RAW}/shrink-mem.txt"

# kill stress
kubectl exec t1-shared -c agent -- pkill stress-ng 2>/dev/null || true

# --- Shrink CPU only ---
log "T2: shrink CPU only"
kubectl patch pod t1-shared --subresource resize --type merge -p \
  '{"spec":{"resources":{"requests":{"cpu":"500m","memory":"512Mi"},"limits":{"cpu":"1","memory":"1Gi"}}}}' \
  | tee "${RAW}/shrink-cpu-patch.txt" || true
sleep 5
{
  echo "### Shrink CPU"
  echo '```'
  nodecat t1-shared cpu.max
  kubectl get pod t1-shared -o jsonpath='{range .status.containerStatuses[*]}{.name} restart={.restartCount}{"\n"}{end}'
  kubectl get pod t1-shared -o jsonpath='{.status.resources}{"\n"}'
  echo '```'
} | tee "${RAW}/shrink-cpu.txt"

# --- Add pod-level resources to a pod created without them ---
log "T2: add pod-level resources to container-only pod"
kubectl delete pod t2-container-only --ignore-not-found --wait=false || true
kubectl apply -f - <<'EOF'
apiVersion: v1
kind: Pod
metadata:
  name: t2-container-only
  labels: { lab: t2 }
spec:
  nodeSelector: { kubernetes.io/hostname: w1 }
  containers:
  - name: app
    image: nginx:1.29
    resources:
      requests: { cpu: "100m", memory: "64Mi" }
      limits:   { cpu: "200m", memory: "128Mi" }
EOF
wait_pod_ready t2-container-only
set +e
kubectl patch pod t2-container-only --subresource resize --type merge -p \
  '{"spec":{"resources":{"requests":{"cpu":"250m","memory":"128Mi"},"limits":{"cpu":"500m","memory":"256Mi"}}}}' \
  >"${RAW}/add-podlevel-patch.txt" 2>&1
ADD_RC=$?
set -e
{
  echo "### Add pod-level to container-only pod (rc=$ADD_RC)"
  echo '```'
  cat "${RAW}/add-podlevel-patch.txt"
  kubectl get pod t2-container-only -o jsonpath='{.status.resources}{"\n"}{.status.conditions}{"\n"}' 2>/dev/null || true
  nodecat t2-container-only memory.max cpu.max 2>/dev/null || true
  kubectl get events --field-selector involvedObject.name=t2-container-only --sort-by=.lastTimestamp | tail -10
  echo '```'
} | tee "${RAW}/add-podlevel.txt"

# Collect into RESULTS
python3 - <<'PY'
import os
from pathlib import Path
import re
results = Path(os.environ["LAB_DIR"], "results/RESULTS.md")
raw = Path(os.environ["LAB_DIR"], "results/raw/t2")
parts = []
for name in ["polling-floor.txt","grow-runs.txt","grow-status.txt","grow-cgroup.txt","grow-restarts.txt","shrink-mem.txt","shrink-cpu.txt","add-podlevel.txt"]:
    p = raw/name
    if p.exists(): parts.append(f"#### {name}\n```\n{p.read_text()}\n```\n")
body = "\n".join(parts)
text = results.read_text()
pat = r"(## T2\. Resizing the pod budget.*?### Actual\n\n)_\(filled after run\)_\n\n(### Gap)"
new, n = re.subn(pat, r"\1"+body+"\n"+r"\2", text, count=1, flags=re.S)
results.write_text(new if n==1 else text+"\n\n## T2 Actual (append)\n\n"+body+"\n")
print("T2 results written, n=", n)
PY

kubectl delete pod t1-shared t2-container-only --ignore-not-found --wait=false || true
log "T2 done"
