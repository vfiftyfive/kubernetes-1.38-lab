#!/usr/bin/env bash
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "${HERE}/../env.sh"
source "${HERE}/lib.sh"
export PATH="${LAB_DIR}/.tools:${PATH}"
RAW="${RESULTS}/raw/t5b"
mkdir -p "$RAW"

log "=== T5b: WorkloadControlledSwap ==="
# Enable gate on apiserver, scheduler, w2 kubelet
set_static_pod_gates kube-apiserver "WorkloadControlledSwap=true"
set_static_pod_gates kube-scheduler "WorkloadControlledSwap=true"
sleep 20  # static pods restart
set_kubelet_gates w2 "WorkloadControlledSwap=true"

# Keep LimitedSwap + failSwapOn false (restored from baseline which has them)
ssh_node w2 'sudo grep -A2 memorySwap /var/lib/kubelet/config.yaml; sudo grep failSwapOn /var/lib/kubelet/config.yaml' | tee "${RAW}/w2-swap-cfg.txt"

kubectl delete pod t5b-swap s2 s3 s4 s5 --ignore-not-found --wait=false 2>/dev/null || true
sleep 2

kubectl apply -f - <<'EOF'
apiVersion: v1
kind: Pod
metadata: { name: t5b-swap, labels: { lab: t5b } }
spec:
  nodeSelector: { kubernetes.io/hostname: w2 }
  containers:
  - name: app
    image: polinux/stress-ng
    command: ["sleep", "infinity"]
    resources:
      requests: { memory: "256Mi" }
      limits:
        memory: "512Mi"
        swap: "512Mi"
EOF
wait_pod_ready t5b-swap 180 || kubectl describe pod t5b-swap | tee "${RAW}/t5b-describe.txt"
nodecat t5b-swap memory.swap.max | tee "${RAW}/swap-512.txt"
nodecat_containers t5b-swap memory.swap.max | tee -a "${RAW}/swap-512.txt"

# Resize limits.swap to 1Gi
kubectl patch pod t5b-swap --subresource resize --type merge -p \
  '{"spec":{"containers":[{"name":"app","resources":{"requests":{"memory":"256Mi"},"limits":{"memory":"512Mi","swap":"1Gi"}}}]}}' \
  | tee "${RAW}/resize-patch.txt" || true
sleep 10
nodecat t5b-swap memory.swap.max | tee "${RAW}/swap-1gi.txt"

# Metrics
ssh_node w2 'curl -s localhost:10255/metrics 2>/dev/null | grep -i swap || curl -sk https://localhost:10250/metrics --cert /var/lib/kubelet/pki/kubelet-client-current.pem --key /var/lib/kubelet/pki/kubelet-client-current.pem 2>/dev/null | grep kubelet_node_swap || echo "metrics scrape inconclusive"' \
  | tee "${RAW}/swap-metrics.txt" || true
# Try from cp with the kubelet client cert via SSH
ssh_node w2 'sudo curl -sk --cert /var/lib/kubelet/pki/kubelet-client-current.pem --key /var/lib/kubelet/pki/kubelet-client-current.pem https://127.0.0.1:10250/metrics 2>/dev/null | grep -i kubelet_node_swap | head' \
  | tee -a "${RAW}/swap-metrics.txt" || true

# Recreate s2-s5 shapes WITHOUT limits.swap — expect 0 under opt-in default
kubectl apply -f - <<'EOF'
apiVersion: v1
kind: Pod
metadata: { name: s2, labels: { lab: t5b } }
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
metadata: { name: s3, labels: { lab: t5b } }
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
metadata: { name: s4, labels: { lab: t5b } }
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
metadata: { name: s5, labels: { lab: t5b } }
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

for p in s2 s3 s4 s5; do
  wait_pod_ready "$p" 180 || true
done

: >"${RAW}/s2-s5-under-gate.txt"
for p in s2 s3 s4 s5; do
  echo "=== $p ===" | tee -a "${RAW}/s2-s5-under-gate.txt"
  nodecat "$p" memory.swap.max 2>&1 | tee -a "${RAW}/s2-s5-under-gate.txt" || true
done

kubectl delete pod t5b-swap s2 s3 s4 s5 --ignore-not-found --wait=false || true
restore_and_verify "$CP"
restore_and_verify w2

python3 - <<'PY'
import os
from pathlib import Path
import re
results = Path(os.environ["LAB_DIR"], "results/RESULTS.md")
raw = Path(os.environ["LAB_DIR"], "results/raw/t5b")
parts = [f"#### {p.name}\n```\n{p.read_text()}\n```\n" for p in sorted(raw.glob("*.txt"))]
body = "\n".join(parts)
text = results.read_text()
pat = r"(## T5b\. Swap as a resource.*?### Actual\n\n)_\(filled after run\)_\n\n(### Gap)"
new, n = re.subn(pat, r"\1"+body+"\n"+r"\2", text, count=1, flags=re.S)
results.write_text(new if n==1 else text+"\n\n## T5b Actual (append)\n\n"+body+"\n")
print("T5b results written, n=", n)
PY

log "T5b done"
