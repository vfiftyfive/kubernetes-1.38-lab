#!/usr/bin/env bash
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "${HERE}/../env.sh"
source "${HERE}/lib.sh"
export PATH="${LAB_DIR}/.tools:${PATH}"
RAW="${RESULTS}/raw/t6"
mkdir -p "$RAW"

log "=== T6: PerPodPIDLimit ==="
set_static_pod_gates kube-apiserver "PerPodPIDLimit=true"
sleep 15
set_kubelet_gates w1 "PerPodPIDLimit=true"

kubectl delete pod t6 --ignore-not-found --wait=false || true
kubectl apply -f - <<'EOF'
apiVersion: v1
kind: Pod
metadata: { name: t6, labels: { lab: t6 } }
spec:
  nodeSelector: { kubernetes.io/hostname: w1 }
  resources:
    limits:
      pids: "128"
  containers:
  - name: app
    image: busybox:1.37
    command: ["sleep", "infinity"]
  - name: bomb
    image: busybox:1.37
    command: ["sleep", "infinity"]
EOF
wait_pod_ready t6 180 || kubectl describe pod t6 | tee "${RAW}/describe.txt"

nodecat t6 pids.max pids.current | tee "${RAW}/pids-before.txt"
kubectl exec t6 -c bomb -- sh -c 'for i in $(seq 1 500); do sleep 300 & done; echo done' || true
sleep 2
nodecat t6 pids.current pids.events | tee "${RAW}/pids-after-bomb.txt"
nodecat_containers t6 pids.current | tee -a "${RAW}/pids-after-bomb.txt"

# Iter1: podPidsLimit 64 vs limits.pids 128
log "T6 iter1: podPidsLimit=64"
ssh_node w1 'sudo python3 - <<"PY"
import yaml
p="/var/lib/kubelet/config.yaml"
with open(p) as f: cfg=yaml.safe_load(f)
cfg["podPidsLimit"]=64
with open(p,"w") as f: yaml.dump(cfg,f,default_flow_style=False)
print("podPidsLimit", cfg["podPidsLimit"])
PY'
ssh_node w1 'sudo systemctl restart kubelet'
wait_node_ready w1 180
kubectl delete pod t6 --ignore-not-found --wait=true --timeout=60s || true
kubectl apply -f - <<'EOF'
apiVersion: v1
kind: Pod
metadata: { name: t6, labels: { lab: t6 } }
spec:
  nodeSelector: { kubernetes.io/hostname: w1 }
  resources:
    limits:
      pids: "128"
  containers:
  - name: app
    image: busybox:1.37
    command: ["sleep", "infinity"]
EOF
wait_pod_ready t6 180 || true
nodecat t6 pids.max | tee "${RAW}/pids-with-kubelet-64.txt"

# Iter2: requests.pids rejected
log "T6 iter2: requests.pids"
set +e
kubectl apply -f - <<'EOF' >"${RAW}/requests-pids.txt" 2>&1
apiVersion: v1
kind: Pod
metadata: { name: t6-req, labels: { lab: t6 } }
spec:
  nodeSelector: { kubernetes.io/hostname: w1 }
  resources:
    requests:
      pids: "64"
  containers:
  - name: app
    image: busybox:1.37
    command: ["sleep", "infinity"]
EOF
echo "rc=$?" >>"${RAW}/requests-pids.txt"
set -e
cat "${RAW}/requests-pids.txt"

# Iter3: gate off
log "T6 iter3: gate off"
kubectl delete pod t6 t6-req --ignore-not-found --wait=false || true
restore_and_verify "$CP"
restore_and_verify w1
set +e
kubectl apply -f - <<'EOF' >"${RAW}/gate-off.txt" 2>&1
apiVersion: v1
kind: Pod
metadata: { name: t6-off, labels: { lab: t6 } }
spec:
  nodeSelector: { kubernetes.io/hostname: w1 }
  resources:
    limits:
      pids: "128"
  containers:
  - name: app
    image: busybox:1.37
    command: ["sleep", "infinity"]
EOF
echo "rc=$?" >>"${RAW}/gate-off.txt"
set -e
cat "${RAW}/gate-off.txt"
kubectl get pod t6-off -o yaml 2>/dev/null | grep -i pids | tee -a "${RAW}/gate-off.txt" || true
kubectl delete pod t6-off --ignore-not-found --wait=false || true

python3 - <<'PY'
import os
from pathlib import Path
import re
results = Path(os.environ["LAB_DIR"], "results/RESULTS.md")
raw = Path(os.environ["LAB_DIR"], "results/raw/t6")
parts = [f"#### {p.name}\n```\n{p.read_text()}\n```\n" for p in sorted(raw.glob("*.txt"))]
body = "\n".join(parts)
text = results.read_text()
pat = r"(## T6\. Per-pod PID limit.*?### Actual\n\n)_\(filled after run\)_\n\n(### Gap)"
new, n = re.subn(pat, r"\1"+body+"\n"+r"\2", text, count=1, flags=re.S)
results.write_text(new if n==1 else text+"\n\n## T6 Actual (append)\n\n"+body+"\n")
print("T6 results written, n=", n)
PY

log "T6 done"
