#!/usr/bin/env bash
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "${HERE}/../env.sh"
source "${HERE}/lib.sh"
export PATH="${LAB_DIR}/.tools:${PATH}"
RAW="${RESULTS}/raw/t3"
mkdir -p "$RAW"

log "=== T3: deferred resize preemption ==="
kubectl apply -f "${MANIFESTS}/priority-classes.yaml"

# Compute filler CPU = allocatable - system - 1.5
ALLOC_CPU=$(kubectl get node w1 -o jsonpath='{.status.allocatable.cpu}')
# allocatable may be like "7820m" or "7"
python3 - <<PY >"${RAW}/filler-size.txt"
alloc = "${ALLOC_CPU}"
if alloc.endswith("m"):
    millicores = int(alloc[:-1])
else:
    millicores = int(float(alloc) * 1000)
# reserve ~1.5 CPU for hi pod + headroom for system
filler = millicores - 1500 - 500  # leave 1.5 for hi + 0.5 slack
filler = max(filler, 1000)
print(f"alloc={alloc} filler_m={filler}")
open("${RAW}/filler-m.txt","w").write(str(filler))
PY
FILLER_M=$(cat "${RAW}/filler-m.txt")
log "filler CPU: ${FILLER_M}m"

cleanup_t3() {
  kubectl delete pod hi filler filler-pdb hi-never hi-a hi-b --ignore-not-found --wait=false 2>/dev/null || true
  kubectl delete pdb filler-pdb --ignore-not-found 2>/dev/null || true
}

run_default_once() {
  local run=$1
  cleanup_t3
  sleep 3
  kubectl apply -f - <<EOF
apiVersion: v1
kind: Pod
metadata:
  name: filler
  labels: { lab: t3, role: filler }
spec:
  nodeSelector: { kubernetes.io/hostname: w1 }
  priorityClassName: lab-low
  containers:
  - name: pause
    image: registry.k8s.io/pause:3.10
    resources:
      requests: { cpu: "${FILLER_M}m", memory: "256Mi" }
      limits:   { cpu: "${FILLER_M}m", memory: "256Mi" }
---
apiVersion: v1
kind: Pod
metadata:
  name: hi
  labels: { lab: t3, role: hi }
spec:
  nodeSelector: { kubernetes.io/hostname: w1 }
  priorityClassName: lab-high
  containers:
  - name: app
    image: registry.k8s.io/pause:3.10
    resources:
      requests: { cpu: "1", memory: "128Mi" }
      limits:   { cpu: "1", memory: "128Mi" }
EOF
  wait_pod_ready filler 180
  wait_pod_ready hi 180

  local out
  out=$(ssh_node "$CP" "bash -s" <<'EOS'
set -e
T0=$(date +%s%3N)
kubectl patch pod hi --subresource resize --type merge -p \
  '{"spec":{"containers":[{"name":"app","resources":{"requests":{"cpu":"3","memory":"128Mi"},"limits":{"cpu":"3","memory":"128Mi"}}}]}}'
VICTIM_MS=""
DONE_MS=""
for i in $(seq 1 300); do
  # victim terminating?
  phase=$(kubectl get pod filler -o jsonpath='{.metadata.deletionTimestamp}' 2>/dev/null || true)
  if [[ -n "$phase" && -z "$VICTIM_MS" ]]; then
    VICTIM_MS=$(( $(date +%s%3N) - T0 ))
  fi
  # resize completed?
  cpu=$(kubectl get pod hi -o jsonpath='{.status.resources.requests.cpu}' 2>/dev/null || true)
  if [[ "$cpu" == "3" || "$cpu" == "3000m" ]]; then
    DONE_MS=$(( $(date +%s%3N) - T0 ))
    echo "victim_ms=${VICTIM_MS:-na} done_ms=$DONE_MS cpu=$cpu"
    exit 0
  fi
  sleep 0.5
done
echo "timeout victim_ms=${VICTIM_MS:-na} done_ms=timeout"
EOS
)
  echo "run=$run $out" | tee -a "${RAW}/default-runs.txt"
  kubectl get pod hi -o jsonpath='{range .status.conditions[*]}{.type}={.status} reason={.reason}{"\n"}{end}' | tee -a "${RAW}/default-conditions.txt"
  kubectl get events -A --sort-by=.lastTimestamp | grep -iE "preempt|resize|filler|hi" | tail -30 | tee -a "${RAW}/default-events.txt"
}

: >"${RAW}/default-runs.txt"
: >"${RAW}/default-conditions.txt"
: >"${RAW}/default-events.txt"
for r in 1 2 3; do
  log "T3 default run $r"
  run_default_once "$r"
done

# --- Iter: preemptionPolicy Never ---
log "T3: preemptionPolicy Never"
cleanup_t3
sleep 3
kubectl apply -f - <<EOF
apiVersion: v1
kind: Pod
metadata:
  name: filler
  labels: { lab: t3, role: filler }
spec:
  nodeSelector: { kubernetes.io/hostname: w1 }
  priorityClassName: lab-low
  containers:
  - name: pause
    image: registry.k8s.io/pause:3.10
    resources:
      requests: { cpu: "${FILLER_M}m", memory: "256Mi" }
      limits:   { cpu: "${FILLER_M}m", memory: "256Mi" }
---
apiVersion: v1
kind: Pod
metadata:
  name: hi-never
  labels: { lab: t3 }
spec:
  nodeSelector: { kubernetes.io/hostname: w1 }
  priorityClassName: lab-high-never
  containers:
  - name: app
    image: registry.k8s.io/pause:3.10
    resources:
      requests: { cpu: "1", memory: "128Mi" }
      limits:   { cpu: "1", memory: "128Mi" }
EOF
wait_pod_ready filler 180
wait_pod_ready hi-never 180
kubectl patch pod hi-never --subresource resize --type merge -p \
  '{"spec":{"containers":[{"name":"app","resources":{"requests":{"cpu":"3","memory":"128Mi"},"limits":{"cpu":"3","memory":"128Mi"}}}]}}'
log "waiting 5 minutes for Never policy..."
sleep 300
{
  echo "### Never policy after 5 min"
  echo '```'
  kubectl get pod hi-never -o jsonpath='{range .status.conditions[*]}{.type}={.status} reason={.reason} msg={.message}{"\n"}{end}'
  kubectl get pod filler hi-never -o wide
  echo '```'
} | tee "${RAW}/never.txt"

# --- Iter: two pending resizes, PreemptLowerPriority vs Never ---
log "T3: mixed policies"
cleanup_t3
sleep 3
# Smaller fillers so both hi pods fit initially
HALF=$(( FILLER_M / 2 ))
kubectl apply -f - <<EOF
apiVersion: v1
kind: Pod
metadata:
  name: filler
  labels: { lab: t3, role: filler }
spec:
  nodeSelector: { kubernetes.io/hostname: w1 }
  priorityClassName: lab-low
  containers:
  - name: pause
    image: registry.k8s.io/pause:3.10
    resources:
      requests: { cpu: "${FILLER_M}m", memory: "256Mi" }
      limits:   { cpu: "${FILLER_M}m", memory: "256Mi" }
---
apiVersion: v1
kind: Pod
metadata:
  name: hi-a
  labels: { lab: t3 }
spec:
  nodeSelector: { kubernetes.io/hostname: w1 }
  priorityClassName: lab-high
  containers:
  - name: app
    image: registry.k8s.io/pause:3.10
    resources:
      requests: { cpu: "500m", memory: "64Mi" }
      limits:   { cpu: "500m", memory: "64Mi" }
---
apiVersion: v1
kind: Pod
metadata:
  name: hi-b
  labels: { lab: t3 }
spec:
  nodeSelector: { kubernetes.io/hostname: w1 }
  priorityClassName: lab-high-never
  containers:
  - name: app
    image: registry.k8s.io/pause:3.10
    resources:
      requests: { cpu: "500m", memory: "64Mi" }
      limits:   { cpu: "500m", memory: "64Mi" }
EOF
wait_pod_ready filler 180 || true
wait_pod_ready hi-a 180 || true
wait_pod_ready hi-b 180 || true
# Patch both to need more CPU than free
kubectl patch pod hi-a --subresource resize --type merge -p \
  '{"spec":{"containers":[{"name":"app","resources":{"requests":{"cpu":"3","memory":"64Mi"},"limits":{"cpu":"3","memory":"64Mi"}}}]}}' &
kubectl patch pod hi-b --subresource resize --type merge -p \
  '{"spec":{"containers":[{"name":"app","resources":{"requests":{"cpu":"3","memory":"64Mi"},"limits":{"cpu":"3","memory":"64Mi"}}}]}}' &
wait
sleep 60
{
  echo "### Mixed policies after 60s"
  echo '```'
  for p in hi-a hi-b filler; do
    echo "== $p"
    kubectl get pod "$p" -o jsonpath='{.status.phase} del={.metadata.deletionTimestamp}{"\n"}' 2>/dev/null || echo gone
    kubectl get pod "$p" -o jsonpath='{range .status.conditions[*]}{.type}={.status} reason={.reason}{"\n"}{end}' 2>/dev/null || true
  done
  kubectl get events -A --sort-by=.lastTimestamp | grep -iE "preempt|resize|hi-a|hi-b|filler" | tail -40
  echo '```'
} | tee "${RAW}/mixed.txt"

# --- Iter: PDB ---
log "T3: PDB minAvailable 1"
cleanup_t3
sleep 3
kubectl apply -f - <<EOF
apiVersion: v1
kind: Pod
metadata:
  name: filler
  labels: { lab: t3, role: filler, app: filler-pdb }
spec:
  nodeSelector: { kubernetes.io/hostname: w1 }
  priorityClassName: lab-low
  containers:
  - name: pause
    image: registry.k8s.io/pause:3.10
    resources:
      requests: { cpu: "${FILLER_M}m", memory: "256Mi" }
      limits:   { cpu: "${FILLER_M}m", memory: "256Mi" }
---
apiVersion: policy/v1
kind: PodDisruptionBudget
metadata:
  name: filler-pdb
spec:
  minAvailable: 1
  selector:
    matchLabels:
      app: filler-pdb
---
apiVersion: v1
kind: Pod
metadata:
  name: hi
  labels: { lab: t3 }
spec:
  nodeSelector: { kubernetes.io/hostname: w1 }
  priorityClassName: lab-high
  containers:
  - name: app
    image: registry.k8s.io/pause:3.10
    resources:
      requests: { cpu: "1", memory: "128Mi" }
      limits:   { cpu: "1", memory: "128Mi" }
EOF
wait_pod_ready filler 180
wait_pod_ready hi 180
kubectl patch pod hi --subresource resize --type merge -p \
  '{"spec":{"containers":[{"name":"app","resources":{"requests":{"cpu":"3","memory":"128Mi"},"limits":{"cpu":"3","memory":"128Mi"}}}]}}'
sleep 90
{
  echo "### PDB outcome after 90s"
  echo '```'
  kubectl get pod filler hi -o wide 2>/dev/null || true
  kubectl get pdb filler-pdb -o yaml | head -40
  kubectl get pod hi -o jsonpath='{range .status.conditions[*]}{.type}={.status} reason={.reason} msg={.message}{"\n"}{end}'
  kubectl get events -A --sort-by=.lastTimestamp | grep -iE "preempt|pdb|disruption|filler|hi " | tail -30
  echo '```'
} | tee "${RAW}/pdb.txt"

cleanup_t3

python3 - <<'PY'
import os
from pathlib import Path
import re
results = Path(os.environ["LAB_DIR"], "results/RESULTS.md")
raw = Path(os.environ["LAB_DIR"], "results/raw/t3")
parts = []
for name in ["filler-size.txt","default-runs.txt","default-conditions.txt","never.txt","mixed.txt","pdb.txt"]:
    p = raw/name
    if p.exists(): parts.append(f"#### {name}\n```\n{p.read_text()}\n```\n")
body = "\n".join(parts)
text = results.read_text()
pat = r"(## T3\. A deferred resize.*?### Actual\n\n)_\(filled after run\)_\n\n(### Gap)"
new, n = re.subn(pat, r"\1"+body+"\n"+r"\2", text, count=1, flags=re.S)
results.write_text(new if n==1 else text+"\n\n## T3 Actual (append)\n\n"+body+"\n")
print("T3 results written, n=", n)
PY

log "T3 done"
