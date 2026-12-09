#!/usr/bin/env bash
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "${HERE}/../env.sh"
source "${HERE}/lib.sh"
export PATH="${LAB_DIR}/.tools:${PATH}"
RAW="${RESULTS}/raw/t4"
mkdir -p "$RAW"

log "=== T4: Infeasible resize retries when allocatable grows ==="
assert_allocatable_baseline w1

kubectl get node w1 -o jsonpath='{.status.allocatable.cpu}{"\n"}{.status.capacity.cpu}{"\n"}' | tee "${RAW}/allocatable-before.txt"
BASE_ALLOC=$(kubectl get node w1 -o jsonpath='{.status.allocatable.cpu}')

# Set kubeReserved cpu: 1500m to shrink allocatable
log "set kubeReserved cpu 1500m"
ssh_node w1 'sudo python3 - <<"PY"
import yaml
p="/var/lib/kubelet/config.yaml"
with open(p) as f: cfg=yaml.safe_load(f)
cfg["kubeReserved"]=dict(cfg.get("kubeReserved") or {})
cfg["kubeReserved"]["cpu"]="1500m"
with open(p,"w") as f: yaml.dump(cfg,f,default_flow_style=False)
print(cfg.get("kubeReserved"))
PY'
ssh_node w1 'sudo systemctl restart kubelet'
wait_node_ready w1 180
kubectl get node w1 -o jsonpath='{.status.allocatable.cpu}{"\n"}' | tee "${RAW}/allocatable-after-1500.txt"
ALLOC_NOW=$(kubectl get node w1 -o jsonpath='{.status.allocatable.cpu}')

# Create a small pod, then resize beyond allocatable
kubectl delete pod big --ignore-not-found --wait=false || true
kubectl apply -f - <<'EOF'
apiVersion: v1
kind: Pod
metadata: { name: big, labels: { lab: t4 } }
spec:
  nodeSelector: { kubernetes.io/hostname: w1 }
  containers:
  - name: app
    image: registry.k8s.io/pause:3.10
    resources:
      requests: { cpu: "500m", memory: "64Mi" }
      limits:   { cpu: "500m", memory: "64Mi" }
EOF
wait_pod_ready big 120

# Resize to allocatable + 500m
python3 - <<PY >"${RAW}/target-cpu.txt"
alloc="${ALLOC_NOW}"
if alloc.endswith("m"):
    m = int(alloc[:-1]) + 500
else:
    m = int(float(alloc)*1000) + 500
print(f"{m}m")
PY
TARGET=$(cat "${RAW}/target-cpu.txt")
log "resize big to $TARGET (beyond allocatable $ALLOC_NOW)"
kubectl patch pod big --subresource resize --type merge -p \
  "{\"spec\":{\"containers\":[{\"name\":\"app\",\"resources\":{\"requests\":{\"cpu\":\"${TARGET}\",\"memory\":\"64Mi\"},\"limits\":{\"cpu\":\"${TARGET}\",\"memory\":\"64Mi\"}}}]}}"
sleep 15
{
  echo "### After oversized resize"
  echo '```'
  kubectl get pod big -o jsonpath='{range .status.conditions[*]}{.type}={.status} reason={.reason} msg={.message}{"\n"}{end}'
  echo '```'
} | tee "${RAW}/infeasible.txt"

# Lower kubeReserved to 200m + enable InPlaceNodeResourceResize
log "kubeReserved 200m + InPlaceNodeResourceResize=true"
ssh_node w1 'sudo python3 - <<"PY"
import yaml
p="/var/lib/kubelet/config.yaml"
with open(p) as f: cfg=yaml.safe_load(f)
cfg["kubeReserved"]=dict(cfg.get("kubeReserved") or {})
cfg["kubeReserved"]["cpu"]="200m"
with open(p,"w") as f: yaml.dump(cfg,f,default_flow_style=False)
print(cfg.get("kubeReserved"))
PY'
set_kubelet_gates w1 "InPlaceNodeResourceResize=true"
T_READY=$(date +%s)
kubectl get node w1 -o jsonpath='{.status.allocatable.cpu}{"\n"}' | tee "${RAW}/allocatable-after-200.txt"

# Watch for resize completion
ssh_node "$CP" "bash -s" <<EOS | tee "${RAW}/retry-watch.txt"
T0=${T_READY}000
# rough; use date on cp
T0=\$(date +%s)
for i in \$(seq 1 120); do
  cpu=\$(kubectl get pod big -o jsonpath='{.status.resources.requests.cpu}' 2>/dev/null || true)
  reason=\$(kubectl get pod big -o jsonpath='{.status.conditions[?(@.type=="PodResizePending")].reason}' 2>/dev/null || true)
  echo "t=\$(( \$(date +%s) - T0 ))s cpu=\$cpu pending_reason=\$reason"
  if [[ "\$cpu" == "${TARGET}" || "\$cpu" == "\$(echo ${TARGET} | tr -d m)" ]]; then
    echo "COMPLETED seconds=\$(( \$(date +%s) - T0 ))"
    break
  fi
  # also success if pending cleared and allocated matches
  alloc=\$(kubectl get pod big -o jsonpath='{.status.allocatedResources.cpu}' 2>/dev/null || true)
  if [[ "\$alloc" == "${TARGET}" ]]; then
    echo "COMPLETED_ALLOC seconds=\$(( \$(date +%s) - T0 ))"
    break
  fi
  sleep 2
done
kubectl get pod big -o jsonpath='{range .status.conditions[*]}{.type}={.status} reason={.reason} msg={.message}{"\n"}{end}'
EOS

# Gate-off iteration: restore, recreate scenario without gate
log "T4 gate-off iteration"
kubectl delete pod big --ignore-not-found --wait=true --timeout=60s || true
restore_and_verify w1

# Re-apply high kubeReserved, oversized resize, then lower reserved WITHOUT the gate
ssh_node w1 'sudo python3 - <<"PY"
import yaml
p="/var/lib/kubelet/config.yaml"
with open(p) as f: cfg=yaml.safe_load(f)
cfg["kubeReserved"]=dict(cfg.get("kubeReserved") or {})
cfg["kubeReserved"]["cpu"]="1500m"
with open(p,"w") as f: yaml.dump(cfg,f,default_flow_style=False)
PY'
ssh_node w1 'sudo systemctl restart kubelet'
wait_node_ready w1 180
ALLOC2=$(kubectl get node w1 -o jsonpath='{.status.allocatable.cpu}')
kubectl apply -f - <<'EOF'
apiVersion: v1
kind: Pod
metadata: { name: big, labels: { lab: t4 } }
spec:
  nodeSelector: { kubernetes.io/hostname: w1 }
  containers:
  - name: app
    image: registry.k8s.io/pause:3.10
    resources:
      requests: { cpu: "500m", memory: "64Mi" }
      limits:   { cpu: "500m", memory: "64Mi" }
EOF
wait_pod_ready big 120
python3 - <<PY >"${RAW}/target-cpu-gateoff.txt"
alloc="${ALLOC2}"
if alloc.endswith("m"):
    m = int(alloc[:-1]) + 500
else:
    m = int(float(alloc)*1000) + 500
print(f"{m}m")
PY
TARGET2=$(cat "${RAW}/target-cpu-gateoff.txt")
kubectl patch pod big --subresource resize --type merge -p \
  "{\"spec\":{\"containers\":[{\"name\":\"app\",\"resources\":{\"requests\":{\"cpu\":\"${TARGET2}\",\"memory\":\"64Mi\"},\"limits\":{\"cpu\":\"${TARGET2}\",\"memory\":\"64Mi\"}}}]}}"
sleep 10
kubectl get pod big -o jsonpath='{range .status.conditions[*]}{.type}={.status} reason={.reason} msg={.message}{"\n"}{end}' | tee "${RAW}/gateoff-infeasible.txt"
ssh_node w1 'sudo python3 - <<"PY"
import yaml
p="/var/lib/kubelet/config.yaml"
with open(p) as f: cfg=yaml.safe_load(f)
cfg["kubeReserved"]=dict(cfg.get("kubeReserved") or {})
cfg["kubeReserved"]["cpu"]="200m"
with open(p,"w") as f: yaml.dump(cfg,f,default_flow_style=False)
PY'
ssh_node w1 'sudo systemctl restart kubelet'
wait_node_ready w1 180
sleep 60
{
  echo "### Gate off after allocatable grew"
  echo '```'
  kubectl get pod big -o jsonpath='{range .status.conditions[*]}{.type}={.status} reason={.reason} msg={.message}{"\n"}{end}'
  kubectl get pod big -o jsonpath='{.status.resources}{"\n"}{.status.allocatedResources}{"\n"}'
  echo '```'
} | tee "${RAW}/gateoff-retry.txt"

echo "GCE live machine-type change is stop/start; not tested as in-place node resize." | tee "${RAW}/gce-note.txt"

kubectl delete pod big --ignore-not-found --wait=false || true
restore_and_verify w1

python3 - <<'PY'
import os
from pathlib import Path
import re
results = Path(os.environ["LAB_DIR"], "results/RESULTS.md")
raw = Path(os.environ["LAB_DIR"], "results/raw/t4")
parts = []
for name in sorted(raw.glob("*.txt")):
    parts.append(f"#### {name.name}\n```\n{name.read_text()}\n```\n")
body = "\n".join(parts)
text = results.read_text()
pat = r"(## T4\. Infeasible resizes.*?### Actual\n\n)_\(filled after run\)_\n\n(### Gap)"
new, n = re.subn(pat, r"\1"+body+"\n"+r"\2", text, count=1, flags=re.S)
results.write_text(new if n==1 else text+"\n\n## T4 Actual (append)\n\n"+body+"\n")
print("T4 results written, n=", n)
PY

log "T4 done"
