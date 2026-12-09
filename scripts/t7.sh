#!/usr/bin/env bash
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "${HERE}/../env.sh"
source "${HERE}/lib.sh"
export PATH="${LAB_DIR}/.tools:${PATH}"
RAW="${RESULTS}/raw/t7"
mkdir -p "$RAW"

log "=== T7: memory-backed emptyDir resize ==="
UNAME=$(ssh_node w1 'uname -r')
echo "uname -r: $UNAME" | tee "${RAW}/uname.txt"
python3 - <<PY | tee "${RAW}/kernel-range.txt"
import re
u = "${UNAME}"
# parse major.minor.patch
m = re.match(r'(\d+)\.(\d+)(?:\.(\d+))?', u)
if not m:
    print("range=unknown parse_failed")
else:
    maj, minor, patch = int(m.group(1)), int(m.group(2)), int(m.group(3) or 0)
    # inside 6.4 to 6.12.59?
    def ge(a,b): return a>=b
    ver = (maj, minor, patch)
    lo = (6, 4, 0)
    hi = (6, 12, 59)
    inside = lo <= ver <= hi
    print(f"parsed={maj}.{minor}.{patch} range={'inside' if inside else 'outside'} 6.4..6.12.59")
PY

kubectl delete pod t7 --ignore-not-found --wait=false || true
kubectl apply -f - <<'EOF'
apiVersion: v1
kind: Pod
metadata: { name: t7, labels: { lab: t7 } }
spec:
  nodeSelector: { kubernetes.io/hostname: w1 }
  resources:
    requests: { memory: "256Mi" }
    limits:   { memory: "512Mi" }
  containers:
  - name: app
    image: busybox:1.37
    command: ["sleep", "infinity"]
    volumeMounts:
    - name: cache
      mountPath: /cache
  volumes:
  - name: cache
    emptyDir:
      medium: Memory
EOF
wait_pod_ready t7 120
kubectl exec t7 -- df -h /cache | tee "${RAW}/df-before.txt"
nodecat t7 memory.max | tee "${RAW}/mem-before.txt"

kubectl patch pod t7 --subresource resize --type merge -p \
  '{"spec":{"resources":{"requests":{"memory":"512Mi"},"limits":{"memory":"1Gi"}}}}'
sleep 10
kubectl exec t7 -- df -h /cache | tee "${RAW}/df-after.txt"
nodecat t7 memory.max | tee "${RAW}/mem-after.txt"
kubectl get events --field-selector involvedObject.name=t7 --sort-by=.lastTimestamp | tail -20 | tee "${RAW}/events.txt"

# metrics if available
ssh_node w1 'sudo curl -sk --cert /var/lib/kubelet/pki/kubelet-client-current.pem --key /var/lib/kubelet/pki/kubelet-client-current.pem https://127.0.0.1:10250/metrics 2>/dev/null | grep kubelet_volume_requested_resizes_total | head' \
  | tee "${RAW}/volume-resize-metric.txt" || true

kubectl delete pod t7 --ignore-not-found --wait=false || true

python3 - <<'PY'
import os
from pathlib import Path
import re
results = Path(os.environ["LAB_DIR"], "results/RESULTS.md")
raw = Path(os.environ["LAB_DIR"], "results/raw/t7")
parts = [f"#### {p.name}\n```\n{p.read_text()}\n```\n" for p in sorted(raw.glob("*.txt"))]
body = "\n".join(parts)
text = results.read_text()
pat = r"(## T7\. Resizing memory-backed emptyDir.*?### Actual\n\n)_\(filled after run\)_\n\n(### Gap)"
new, n = re.subn(pat, r"\1"+body+"\n"+r"\2", text, count=1, flags=re.S)
results.write_text(new if n==1 else text+"\n\n## T7 Actual (append)\n\n"+body+"\n")
print("T7 results written, n=", n)
PY

log "T7 done"
