#!/usr/bin/env bash
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "${HERE}/../env.sh"
source "${HERE}/lib.sh"
export PATH="${LAB_DIR}/.tools:${PATH}"
RAW="${RESULTS}/raw/t1"
mkdir -p "$RAW"

log "=== T1: pod-level resources ==="
cleanup_lab_pods
kubectl delete pod t1-shared t1-shared-capped --ignore-not-found --wait=false 2>/dev/null || true
sleep 2

kubectl apply -f "${MANIFESTS}/t1-shared.yaml"
wait_pod_ready t1-shared

{
  echo "## T1 Actual"
  echo
  echo "### QoS"
  echo '```'
  kubectl get pod t1-shared -o jsonpath='{.status.qosClass}{"\n"}'
  echo '```'
  echo
  echo "### Pod cgroup"
  echo '```'
  nodecat t1-shared memory.max cpu.max memory.current
  echo '```'
  echo
  echo "### Container cgroups (memory.max)"
  echo '```'
  nodecat_containers t1-shared memory.max
  echo '```'
} | tee "${RAW}/cgroups.txt"

# Scheduler view before stress
kubectl describe node w1 | tee "${RAW}/node-w1-before.txt" >/dev/null
ALLOC_BEFORE=$(kubectl describe node w1 | sed -n '/Allocated resources/,/Events/p')
echo "$ALLOC_BEFORE" >"${RAW}/allocated-before.txt"

# Iteration 1: 300 MiB
log "T1 iter1: agent 300Mi"
kubectl exec t1-shared -c agent -- stress-ng --vm 1 --vm-bytes 300M --vm-keep -t 60s &
STRESS_PID=$!
sleep 10
{
  echo "### Iter1 (300Mi) memory.current"
  echo '```'
  nodecat t1-shared memory.current
  kubectl get pod t1-shared -o jsonpath='{range .status.containerStatuses[*]}{.name} restart={.restartCount} state={.state}{"\n"}{end}'
  echo '```'
} | tee "${RAW}/iter1.txt"
wait $STRESS_PID || true

# Iteration 2: 600 MiB (expect OOM)
log "T1 iter2: agent 600Mi (expect OOM)"
kubectl exec t1-shared -c agent -- stress-ng --vm 1 --vm-bytes 600M --vm-keep -t 30s || true
sleep 5
{
  echo "### Iter2 (600Mi) OOM"
  echo '```'
  kubectl get pod t1-shared -o jsonpath='{range .status.containerStatuses[*]}{.name} restart={.restartCount} lastState={.lastState}{"\n"}{end}'
  echo
  nodecat t1-shared memory.events memory.current
  echo
  nodecat_containers t1-shared memory.events
  echo '```'
  echo
  echo "### Events"
  echo '```'
  kubectl get events --field-selector involvedObject.name=t1-shared --sort-by=.lastTimestamp | tail -20
  echo '```'
} | tee "${RAW}/iter2.txt"

# Iteration 3: agent capped at 128Mi
log "T1 iter3: agent limits.memory=128Mi"
kubectl delete pod t1-shared --wait=true --timeout=60s || true
kubectl apply -f "${MANIFESTS}/t1-shared-agent-capped.yaml"
wait_pod_ready t1-shared-capped
kubectl exec t1-shared-capped -c agent -- stress-ng --vm 1 --vm-bytes 600M --vm-keep -t 30s || true
sleep 5
{
  echo "### Iter3 (agent capped 128Mi, try 600Mi)"
  echo '```'
  nodecat t1-shared-capped memory.max
  nodecat_containers t1-shared-capped memory.max
  kubectl get pod t1-shared-capped -o jsonpath='{range .status.containerStatuses[*]}{.name} restart={.restartCount}{"\n"}{end}'
  nodecat t1-shared-capped memory.events
  nodecat_containers t1-shared-capped memory.events
  echo '```'
} | tee "${RAW}/iter3.txt"

# Scheduler: requests counted once
{
  echo "### Allocated resources on w1 (with t1-shared-capped)"
  echo '```'
  kubectl describe node w1 | sed -n '/Allocated resources/,/Events/p'
  echo '```'
} | tee "${RAW}/allocated-after.txt"

# Append actuals to RESULTS.md (do not touch Predict)
python3 - <<'PY'
import os
from pathlib import Path
results = Path(os.environ["LAB_DIR"], "results/RESULTS.md")
raw = Path(os.environ["LAB_DIR"], "results/raw/t1")
parts = []
for name in ["cgroups.txt","iter1.txt","iter2.txt","iter3.txt","allocated-after.txt"]:
    p = raw/name
    if p.exists():
        parts.append(p.read_text())
body = "\n".join(parts)
text = results.read_text()
# Replace the T1 Actual placeholder only
old = "## T1. Pod-level resources are GA: one budget, two containers (KEP-2837)\n\n### Predict (frozen)\n"
# Find Actual under T1 and replace until Gap
import re
pat = r"(## T1\. Pod-level resources.*?### Actual\n\n)_\(filled after run\)_\n\n(### Gap)"
repl = r"\1" + body + "\n\n" + r"\2"
new, n = re.subn(pat, repl, text, count=1, flags=re.S)
if n != 1:
    # fallback append
    results.write_text(text + "\n\n## T1 Actual (append)\n\n" + body + "\n")
else:
    results.write_text(new)
print("T1 results written")
PY

kubectl delete pod t1-shared t1-shared-capped --ignore-not-found --wait=false || true
log "T1 done"
