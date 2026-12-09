#!/usr/bin/env bash
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "${HERE}/../env.sh"
source "${HERE}/lib.sh"
export PATH="${LAB_DIR}/.tools:${PATH}"
RAW="${RESULTS}/raw/t5"
mkdir -p "$RAW"

log "=== T5: LimitedSwap from pod budget ==="

# Capture free -b BEFORE creating pods
ssh_node "$W2" 'free -b; swapon --show --bytes; cat /proc/meminfo | head -5' | tee "${RAW}/free-b.txt"

python3 - <<'PY'
import os
from pathlib import Path
import re
raw = Path(os.environ["LAB_DIR"], "results/raw/t5/free-b.txt").read_text()
# Mem: total from free -b
m = re.search(r'^Mem:\s+(\d+)', raw, re.M)
swap = re.search(r'^Swap:\s+(\d+)\s+(\d+)\s+(\d+)', raw, re.M)
node_total = int(m.group(1)) if m else 0
# TotalPodsSwapAvailable ≈ Swap total (all available to pods under LimitedSwap)
swap_total = int(swap.group(1)) if swap else 0
gi = 1024**3
mi = 1024**2
def formula(req):
    if node_total == 0: return "err"
    return int(req / node_total * swap_total)

f1gi = formula(gi)
f256 = formula(256*mi)
out = Path(os.environ["LAB_DIR"], "results/raw/t5/formula.txt")
out.write_text(f"NodeTotalMemory={node_total}\nTotalPodsSwapAvailable={swap_total}\nformula(1Gi)={f1gi}\nformula(256Mi)={f256}\n")
print(out.read_text())

# Fill numeric cells in RESULTS.md predictions table WITHOUT editing the prediction logic —
# only replace the _pending_ placeholders in the numeric formula cells section.
results = Path(os.environ["LAB_DIR"], "results/RESULTS.md")
text = results.read_text()
text = text.replace("| NodeTotalMemory (bytes) | _pending free -b_ |", f"| NodeTotalMemory (bytes) | {node_total} |")
text = text.replace("| TotalPodsSwapAvailable (bytes) | _pending free -b_ |", f"| TotalPodsSwapAvailable (bytes) | {swap_total} |")
text = text.replace("| formula(1Gi) | _pending_ |", f"| formula(1Gi) | {f1gi} |")
text = text.replace("| formula(256Mi) | _pending_ |", f"| formula(256Mi) | {f256} |")
# Also fill predicted cells that say formula(...)
# Keep formula(1Gi) text but add numeric in Actual; predictions stay as formula refs per guide.
results.write_text(text)
print("formula cells filled")
PY

# Create s1-s5
kubectl delete pod s1 s2 s3 s4 s5 --ignore-not-found --wait=false 2>/dev/null || true
sleep 2

kubectl apply -f - <<'EOF'
apiVersion: v1
kind: Pod
metadata: { name: s1, labels: { lab: t5 } }
spec:
  nodeSelector: { kubernetes.io/hostname: w2 }
  resources:
    requests: { memory: "1Gi" }
    limits:   { memory: "1Gi" }
  containers:
  - name: app
    image: polinux/stress-ng
    command: ["sleep", "infinity"]
    resources:
      requests: { memory: "256Mi" }
      limits:   { memory: "1Gi" }
---
apiVersion: v1
kind: Pod
metadata: { name: s2, labels: { lab: t5 } }
spec:
  nodeSelector: { kubernetes.io/hostname: w2 }
  resources:
    requests: { memory: "1Gi" }
    limits:   { memory: "2Gi" }
  containers:
  - name: app
    image: polinux/stress-ng
    command: ["sleep", "infinity"]
---
apiVersion: v1
kind: Pod
metadata: { name: s3, labels: { lab: t5 } }
spec:
  nodeSelector: { kubernetes.io/hostname: w2 }
  resources:
    requests: { memory: "1Gi" }
    limits:   { memory: "2Gi" }
  containers:
  - name: app
    image: polinux/stress-ng
    command: ["sleep", "infinity"]
    resources:
      requests: { memory: "256Mi" }
      limits:   { memory: "1Gi" }
---
apiVersion: v1
kind: Pod
metadata: { name: s4, labels: { lab: t5 } }
spec:
  nodeSelector: { kubernetes.io/hostname: w2 }
  resources:
    requests: { memory: "1Gi" }
    limits:   { memory: "2Gi" }
  containers:
  - name: app
    image: polinux/stress-ng
    command: ["sleep", "infinity"]
    resources:
      requests: { memory: "512Mi" }
      limits:   { memory: "512Mi" }
---
apiVersion: v1
kind: Pod
metadata: { name: s5, labels: { lab: t5 } }
spec:
  nodeSelector: { kubernetes.io/hostname: w2 }
  containers:
  - name: app
    image: polinux/stress-ng
    command: ["sleep", "infinity"]
    resources:
      requests: { memory: "1Gi" }
      limits:   { memory: "2Gi" }
EOF

for p in s1 s2 s3 s4 s5; do
  wait_pod_ready "$p" 180 || kubectl describe pod "$p" | tee "${RAW}/${p}-describe.txt"
done

: >"${RAW}/swap-max.txt"
for p in s1 s2 s3 s4 s5; do
  echo "=== $p pod ===" | tee -a "${RAW}/swap-max.txt"
  nodecat "$p" memory.swap.max memory.max 2>&1 | tee -a "${RAW}/swap-max.txt"
  echo "=== $p containers ===" | tee -a "${RAW}/swap-max.txt"
  nodecat_containers "$p" memory.swap.max 2>&1 | tee -a "${RAW}/swap-max.txt"
done

# Pressure: push past memory request
: >"${RAW}/pressure.txt"
pressure() {
  local pod=$1 bytes=$2
  echo "=== pressure $pod vm-bytes=$bytes ===" | tee -a "${RAW}/pressure.txt"
  kubectl exec "$pod" -c app -- stress-ng --vm 1 --vm-bytes "$bytes" --vm-keep -t 60s || true
  sleep 2
  nodecat "$pod" memory.swap.current memory.current memory.events 2>&1 | tee -a "${RAW}/pressure.txt"
  kubectl get pod "$pod" -o jsonpath='{range .status.containerStatuses[*]}{.name} restart={.restartCount}{"\n"}{end}' | tee -a "${RAW}/pressure.txt"
}

# req+300M roughly
pressure s1 1300M   # 1Gi request shape but Guaranteed at pod → expect 0 swap; may OOM
pressure s2 1300M
pressure s3 1300M
pressure s4 800M
pressure s5 1300M

python3 - <<'PY'
import os
from pathlib import Path
import re
results = Path(os.environ["LAB_DIR"], "results/RESULTS.md")
raw = Path(os.environ["LAB_DIR"], "results/raw/t5")
parts = []
for name in ["formula.txt","swap-max.txt","pressure.txt"]:
    p = raw/name
    if p.exists(): parts.append(f"#### {name}\n```\n{p.read_text()}\n```\n")
body = "\n".join(parts)
text = results.read_text()
pat = r"(## T5\. LimitedSwap is now computed.*?### Actual\n\n)_\(filled after run\)_\n\n(### Gap)"
new, n = re.subn(pat, r"\1"+body+"\n"+r"\2", text, count=1, flags=re.S)
results.write_text(new if n==1 else text+"\n\n## T5 Actual (append)\n\n"+body+"\n")
print("T5 results written, n=", n)
PY

# Leave s1-s5 deleted so later tests have capacity; T5 table is finalized in RESULTS
kubectl delete pod s1 s2 s3 s4 s5 --ignore-not-found --wait=false || true
log "T5 done — table finalized before any later w2 test"
