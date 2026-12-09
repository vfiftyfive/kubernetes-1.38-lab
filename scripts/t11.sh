#!/usr/bin/env bash
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "${HERE}/../env.sh"
source "${HERE}/lib.sh"
export PATH="${LAB_DIR}/.tools:${PATH}"
RAW="${RESULTS}/raw/t11"
mkdir -p "$RAW" "${RESULTS}/raw/t12"

log "=== T11: Dynamic Containers ==="
assert_allocatable_baseline w1

# Enable gates
set_static_pod_gates kube-apiserver "DynamicContainers=true,DynamicNodeLocalEphemeralVolumes=true"
set_static_pod_gates kube-scheduler "DynamicContainers=true,DynamicNodeLocalEphemeralVolumes=true"
sleep 25
set_kubelet_gates w1 "DynamicContainers=true,DynamicNodeLocalEphemeralVolumes=true"

# RBAC for pods/dynamic
kubectl delete clusterrolebinding pod-dynamic --ignore-not-found 2>/dev/null || true
kubectl delete clusterrole pod-dynamic --ignore-not-found 2>/dev/null || true
kubectl create clusterrole pod-dynamic --verb=update,patch --resource=pods/dynamic
# Use admin kubeconfig user — for tunnel kubeconfig the user is typically kubernetes-admin
USER_NAME=$(kubectl config view --minify -o jsonpath='{.contexts[0].context.user}')
kubectl create clusterrolebinding pod-dynamic --clusterrole=pod-dynamic --user="$USER_NAME"
# Also bind to system:masters via a second binding using the certificate CN
kubectl create clusterrolebinding pod-dynamic-admin --clusterrole=pod-dynamic --user=kubernetes-admin 2>/dev/null || true
echo "user=$USER_NAME" | tee "${RAW}/rbac-user.txt"

kubectl apply -f "${MANIFESTS}/priority-classes.yaml"

# Helper: add actor via kubectl patch or proxy
add_actor() {
  local pod=$1 actor=$2 cpu_req=${3:-500m} mem_req=${4:-512Mi} cpu_lim=${5:-1} mem_lim=${6:-1Gi}
  local patch
  patch=$(cat <<EOF
{"spec":{"containers":[{"name":"${actor}","image":"python:3.13-slim","command":["sleep","infinity"],"resources":{"requests":{"cpu":"${cpu_req}","memory":"${mem_req}"},"limits":{"cpu":"${cpu_lim}","memory":"${mem_lim}"}}}]}}
EOF
)
  set +e
  kubectl patch pod "$pod" --subresource dynamic --type merge -p "$patch" >"${RAW}/patch-${actor}.txt" 2>&1
  local rc=$?
  set -e
  if [[ $rc -ne 0 ]]; then
    echo "kubectl patch --subresource dynamic failed; trying proxy" | tee -a "${RAW}/patch-${actor}.txt"
    # Run proxy + curl on cp for locality
    ssh_node "$CP" "bash -s" <<EOS
pkill -f 'kubectl proxy' 2>/dev/null || true
kubectl proxy --port 8001 >/tmp/proxy.log 2>&1 &
sleep 1
curl -s -o /tmp/dyn-out.txt -w '%{http_code}' -X PATCH \
  -H 'Content-Type: application/strategic-merge-patch+json' \
  http://127.0.0.1:8001/api/v1/namespaces/default/pods/${pod}/dynamic \
  -d '${patch}'
echo
cat /tmp/dyn-out.txt
pkill -f 'kubectl proxy' 2>/dev/null || true
EOS
  fi
}

# Pre-pull python image on w1
kubectl delete pod pull-python --ignore-not-found --wait=false 2>/dev/null || true
kubectl apply -f - <<'EOF'
apiVersion: v1
kind: Pod
metadata: { name: pull-python, labels: { lab: t11 } }
spec:
  nodeSelector: { kubernetes.io/hostname: w1 }
  restartPolicy: Never
  containers:
  - name: p
    image: python:3.13-slim
    command: ["true"]
EOF
kubectl wait --for=jsonpath='{.status.phase}'=Succeeded pod/pull-python --timeout=300s || true
kubectl delete pod pull-python --ignore-not-found --wait=false || true

# --- Iter1: add actor vs fresh pod (3 runs each) ---
: >"${RAW}/iter1-add.txt"
: >"${RAW}/iter1-fresh.txt"
for r in 1 2 3; do
  log "T11 iter1 add run $r"
  kubectl delete pod worker --ignore-not-found --wait=true --timeout=60s || true
  kubectl apply -f - <<'EOF'
apiVersion: v1
kind: Pod
metadata: { name: worker, labels: { lab: t11 } }
spec:
  nodeSelector: { kubernetes.io/hostname: w1 }
  priorityClassName: lab-high
  containers:
  - name: runtime
    image: python:3.13-slim
    command: ["sleep", "infinity"]
    resources:
      requests: { cpu: "250m", memory: "256Mi" }
      limits:   { cpu: "500m", memory: "512Mi" }
EOF
  wait_pod_ready worker 180
  out=$(ssh_node "$CP" "bash -s" <<'EOS'
set -e
T0=$(date +%s%3N)
# try kubectl patch first
if kubectl patch pod worker --subresource dynamic --type merge -p \
  '{"spec":{"containers":[{"name":"actor-1","image":"python:3.13-slim","command":["sleep","infinity"],"resources":{"requests":{"cpu":"500m","memory":"512Mi"},"limits":{"cpu":"1","memory":"1Gi"}}}]}}' \
  >/tmp/dyn-patch.txt 2>&1; then
  :
else
  pkill -f 'kubectl proxy' 2>/dev/null || true
  kubectl proxy --port 8001 >/tmp/proxy.log 2>&1 &
  sleep 1
  curl -s -X PATCH -H 'Content-Type: application/strategic-merge-patch+json' \
    http://127.0.0.1:8001/api/v1/namespaces/default/pods/worker/dynamic \
    -d '{"spec":{"containers":[{"name":"actor-1","image":"python:3.13-slim","command":["sleep","infinity"],"resources":{"requests":{"cpu":"500m","memory":"512Mi"},"limits":{"cpu":"1","memory":"1Gi"}}}]}}' \
    >/tmp/dyn-patch.txt
  pkill -f 'kubectl proxy' 2>/dev/null || true
fi
until kubectl get pod worker -o jsonpath='{.status.containerStatuses[?(@.name=="actor-1")].state.running.startedAt}' 2>/dev/null | grep -q .; do
  sleep 0.2
  if (( $(date +%s%3N) - T0 > 120000 )); then echo "timeout"; exit 1; fi
done
echo "add_ms=$(( $(date +%s%3N) - T0 ))"
EOS
)
  echo "run=$r $out" | tee -a "${RAW}/iter1-add.txt"

  log "T11 iter1 fresh run $r"
  kubectl delete pod fresh-actor --ignore-not-found --wait=true --timeout=60s || true
  out=$(ssh_node "$CP" "bash -s" <<'EOS'
set -e
T0=$(date +%s%3N)
kubectl apply -f - <<'EOF'
apiVersion: v1
kind: Pod
metadata: { name: fresh-actor, labels: { lab: t11 } }
spec:
  nodeSelector: { kubernetes.io/hostname: w1 }
  containers:
  - name: actor-1
    image: python:3.13-slim
    command: ["sleep", "infinity"]
    resources:
      requests: { cpu: "500m", memory: "512Mi" }
      limits:   { cpu: "1", memory: "1Gi" }
EOF
until kubectl get pod fresh-actor -o jsonpath='{.status.containerStatuses[?(@.name=="actor-1")].state.running.startedAt}' 2>/dev/null | grep -q .; do
  sleep 0.2
  if (( $(date +%s%3N) - T0 > 180000 )); then echo "timeout"; exit 1; fi
done
echo "fresh_ms=$(( $(date +%s%3N) - T0 ))"
EOS
)
  echo "run=$r $out" | tee -a "${RAW}/iter1-fresh.txt"
  kubectl delete pod fresh-actor --ignore-not-found --wait=false || true
done

# Keep worker with actor-1 for T12 checkpoint later
kubectl get pod worker -o jsonpath='{range .status.containerStatuses[*]}{.name} restart={.restartCount}{"\n"}{end}' | tee "${RAW}/worker-status.txt"

# --- Iter2: fill node with actors + lab-low filler ---
log "T11 iter2: Deferred + preemption"
# Ensure filler present
ALLOC_CPU=$(kubectl get node w1 -o jsonpath='{.status.allocatable.cpu}')
python3 - <<PY
alloc="${ALLOC_CPU}"
m = int(alloc[:-1]) if alloc.endswith("m") else int(float(alloc)*1000)
# leave room for worker (~750m) + one actor attempt; fill the rest
filler = max(m - 2000, 1000)
open("${RAW}/iter2-filler-m.txt","w").write(str(filler))
print(filler)
PY
FILLER_M=$(cat "${RAW}/iter2-filler-m.txt")
kubectl delete pod filler --ignore-not-found --wait=false || true
kubectl apply -f - <<EOF
apiVersion: v1
kind: Pod
metadata: { name: filler, labels: { lab: t11, role: filler } }
spec:
  nodeSelector: { kubernetes.io/hostname: w1 }
  priorityClassName: lab-low
  containers:
  - name: pause
    image: registry.k8s.io/pause:3.10
    resources:
      requests: { cpu: "${FILLER_M}m", memory: "256Mi" }
      limits:   { cpu: "${FILLER_M}m", memory: "256Mi" }
EOF
wait_pod_ready filler 180 || true

# Add actors until deferred
for i in 2 3 4 5 6 7 8; do
  log "adding actor-$i"
  ssh_node "$CP" "kubectl patch pod worker --subresource dynamic --type merge -p '{\"spec\":{\"containers\":[{\"name\":\"actor-${i}\",\"image\":\"python:3.13-slim\",\"command\":[\"sleep\",\"infinity\"],\"resources\":{\"requests\":{\"cpu\":\"1\",\"memory\":\"512Mi\"},\"limits\":{\"cpu\":\"1\",\"memory\":\"512Mi\"}}}]}}'" \
    >"${RAW}/add-actor-${i}.txt" 2>&1 || \
  ssh_node "$CP" "bash -s" <<EOS
pkill -f 'kubectl proxy' 2>/dev/null || true
kubectl proxy --port 8001 >/tmp/proxy.log 2>&1 &
sleep 1
curl -s -X PATCH -H 'Content-Type: application/strategic-merge-patch+json' \
  http://127.0.0.1:8001/api/v1/namespaces/default/pods/worker/dynamic \
  -d '{"spec":{"containers":[{"name":"actor-${i}","image":"python:3.13-slim","command":["sleep","infinity"],"resources":{"requests":{"cpu":"1","memory":"512Mi"},"limits":{"cpu":"1","memory":"512Mi"}}}]}}'
pkill -f 'kubectl proxy' 2>/dev/null || true
EOS
  sleep 8
  kubectl get pod worker -o jsonpath='{range .status.conditions[*]}{.type}={.status} reason={.reason}{"\n"}{end}' | tee "${RAW}/iter2-cond-actor${i}.txt"
  if kubectl get pod worker -o jsonpath='{.status.conditions[?(@.reason=="Deferred")].type}' | grep -q .; then
    echo "deferred_at_actor=$i" | tee "${RAW}/iter2-deferred.txt"
    break
  fi
  # also stop if filler preempted
  if ! kubectl get pod filler >/dev/null 2>&1; then
    echo "filler_gone_at_actor=$i" | tee -a "${RAW}/iter2-deferred.txt"
    break
  fi
done
sleep 30
{
  echo "### Iter2 outcome"
  echo '```'
  kubectl get pod worker filler -o wide 2>/dev/null || true
  kubectl get pod worker -o jsonpath='{range .status.conditions[*]}{.type}={.status} reason={.reason} msg={.message}{"\n"}{end}'
  kubectl get events --sort-by=.lastTimestamp | grep -iE "preempt|resize|worker|filler|actor" | tail -30
  echo '```'
} | tee "${RAW}/iter2.txt"

# --- Iter3: remove an actor ---
log "T11 iter3: remove actor"
BEFORE_ALLOC=$(kubectl describe node w1 | sed -n '/Allocated resources/,/Events/p')
echo "$BEFORE_ALLOC" >"${RAW}/iter3-alloc-before.txt"
nodecat worker memory.max cpu.max 2>/dev/null | tee "${RAW}/iter3-cgroup-before.txt" || true
# Remove via dynamic patch with containers to keep (strategic merge may need JSON patch to remove)
# Use JSON patch remove if supported
set +e
ssh_node "$CP" "bash -s" <<'EOS' | tee "${RAW}/iter3-remove.txt"
pkill -f 'kubectl proxy' 2>/dev/null || true
kubectl proxy --port 8001 >/tmp/proxy.log 2>&1 &
sleep 1
# Get current containers and rebuild without actor-2 if present, else actor-1
NAMES=$(kubectl get pod worker -o jsonpath='{range .status.containerStatuses[*]}{.name}{"\n"}{end}')
echo "containers: $NAMES"
# Try removing actor-2 first
curl -s -X PATCH -H 'Content-Type: application/json-patch+json' \
  http://127.0.0.1:8001/api/v1/namespaces/default/pods/worker/dynamic \
  -d '[{"op":"remove","path":"/spec/containers/1"}]' || true
echo
sleep 2
kubectl get pod worker -o jsonpath='{range .status.containerStatuses[*]}{.name}{"\n"}{end}'
pkill -f 'kubectl proxy' 2>/dev/null || true
EOS
set -e
sleep 10
nodecat worker memory.max cpu.max 2>/dev/null | tee "${RAW}/iter3-cgroup-after.txt" || true
kubectl describe node w1 | sed -n '/Allocated resources/,/Events/p' | tee "${RAW}/iter3-alloc-after.txt"

# --- Iter4: emptyDir via dynamic ---
log "T11 iter4: dynamic emptyDir"
set +e
ssh_node "$CP" "bash -s" <<'EOS' | tee "${RAW}/iter4.txt"
pkill -f 'kubectl proxy' 2>/dev/null || true
kubectl proxy --port 8001 >/tmp/proxy.log 2>&1 &
sleep 1
curl -s -w '\nhttp=%{http_code}\n' -X PATCH -H 'Content-Type: application/strategic-merge-patch+json' \
  http://127.0.0.1:8001/api/v1/namespaces/default/pods/worker/dynamic \
  -d '{"spec":{"volumes":[{"name":"dyn-cache","emptyDir":{}}],"containers":[{"name":"actor-vol","image":"busybox:1.37","command":["sleep","infinity"],"volumeMounts":[{"name":"dyn-cache","mountPath":"/cache"}],"resources":{"requests":{"cpu":"100m","memory":"64Mi"},"limits":{"cpu":"100m","memory":"64Mi"}}}]}}'
pkill -f 'kubectl proxy' 2>/dev/null || true
sleep 5
kubectl get pod worker -o jsonpath='{range .status.containerStatuses[*]}{.name} state={.state}{"\n"}{end}'
kubectl get pod worker -o jsonpath='{.spec.volumes[*].name}{"\n"}'
EOS
set -e

# --- Iter5: swap node w2 ---
log "T11 iter5: add on w2 (swap)"
set_kubelet_gates w2 "DynamicContainers=true,DynamicNodeLocalEphemeralVolumes=true"
kubectl delete pod worker-w2 --ignore-not-found --wait=false || true
kubectl apply -f - <<'EOF'
apiVersion: v1
kind: Pod
metadata: { name: worker-w2, labels: { lab: t11 } }
spec:
  nodeSelector: { kubernetes.io/hostname: w2 }
  containers:
  - name: runtime
    image: python:3.13-slim
    command: ["sleep", "infinity"]
    resources:
      requests: { cpu: "250m", memory: "256Mi" }
      limits:   { cpu: "500m", memory: "512Mi" }
EOF
wait_pod_ready worker-w2 180 || true
set +e
ssh_node "$CP" "bash -s" <<'EOS' | tee "${RAW}/iter5-swap.txt"
kubectl patch pod worker-w2 --subresource dynamic --type merge -p \
  '{"spec":{"containers":[{"name":"actor-1","image":"python:3.13-slim","command":["sleep","infinity"],"resources":{"requests":{"cpu":"100m","memory":"64Mi"},"limits":{"cpu":"100m","memory":"64Mi"}}}]}}' 2>&1 \
|| {
  pkill -f 'kubectl proxy' 2>/dev/null || true
  kubectl proxy --port 8001 >/tmp/proxy.log 2>&1 &
  sleep 1
  curl -s -w '\nhttp=%{http_code}\n' -X PATCH -H 'Content-Type: application/strategic-merge-patch+json' \
    http://127.0.0.1:8001/api/v1/namespaces/default/pods/worker-w2/dynamic \
    -d '{"spec":{"containers":[{"name":"actor-1","image":"python:3.13-slim","command":["sleep","infinity"],"resources":{"requests":{"cpu":"100m","memory":"64Mi"},"limits":{"cpu":"100m","memory":"64Mi"}}}]}}'
  pkill -f 'kubectl proxy' 2>/dev/null || true
}
sleep 5
kubectl get pod worker-w2 -o jsonpath='{range .status.containerStatuses[*]}{.name}{"\n"}{end}'
kubectl get events --field-selector involvedObject.name=worker-w2 --sort-by=.lastTimestamp | tail -15
EOS
set -e

# --- Iter6: pod-level resources worker ---
log "T11 iter6: pod-level resources shape"
kubectl delete pod worker-plr filler --ignore-not-found --wait=false || true
kubectl apply -f - <<'EOF'
apiVersion: v1
kind: Pod
metadata: { name: worker-plr, labels: { lab: t11 } }
spec:
  nodeSelector: { kubernetes.io/hostname: w1 }
  resources:
    requests: { cpu: "500m", memory: "256Mi" }
    limits:   { cpu: "1", memory: "512Mi" }
  containers:
  - name: runtime
    image: python:3.13-slim
    command: ["sleep", "infinity"]
EOF
wait_pod_ready worker-plr 180
nodecat worker-plr memory.max cpu.max | tee "${RAW}/iter6-cgroup-before.txt"
set +e
ssh_node "$CP" "bash -s" <<'EOS' | tee "${RAW}/iter6.txt"
kubectl patch pod worker-plr --subresource dynamic --type merge -p \
  '{"spec":{"containers":[{"name":"actor-1","image":"python:3.13-slim","command":["sleep","infinity"],"resources":{"requests":{"cpu":"500m","memory":"256Mi"},"limits":{"cpu":"1","memory":"512Mi"}}}]}}' 2>&1 \
|| {
  pkill -f 'kubectl proxy' 2>/dev/null || true
  kubectl proxy --port 8001 >/tmp/proxy.log 2>&1 &
  sleep 1
  curl -s -w '\nhttp=%{http_code}\n' -X PATCH -H 'Content-Type: application/strategic-merge-patch+json' \
    http://127.0.0.1:8001/api/v1/namespaces/default/pods/worker-plr/dynamic \
    -d '{"spec":{"containers":[{"name":"actor-1","image":"python:3.13-slim","command":["sleep","infinity"],"resources":{"requests":{"cpu":"500m","memory":"256Mi"},"limits":{"cpu":"1","memory":"512Mi"}}}]}}'
  pkill -f 'kubectl proxy' 2>/dev/null || true
}
sleep 10
kubectl get pod worker-plr -o jsonpath='{.status.resources}{"\n"}{range .status.containerStatuses[*]}{.name}{"\n"}{end}'
kubectl get pod worker-plr -o jsonpath='{range .status.conditions[*]}{.type}={.status} reason={.reason} msg={.message}{"\n"}{end}'
EOS
set -e
nodecat worker-plr memory.max cpu.max 2>/dev/null | tee "${RAW}/iter6-cgroup-after.txt" || true

# --- T12 while actor exists on worker ---
log "=== T12: checkpoint + gate help-text ==="
ssh_node w1 "kubelet -h 2>&1 | grep -o 'PodLevelCheckpointRestore' || echo 'ABSENT_FROM_HELP'" \
  | tee "${RESULTS}/raw/t12/gate-help.txt"

# Checkpoint actor-1 on worker from cp (has apiserver-kubelet-client cert)
W1_IP=$(kubectl get node w1 -o jsonpath='{.status.addresses[?(@.type=="InternalIP")].address}')
echo "w1_ip=$W1_IP" | tee "${RESULTS}/raw/t12/w1-ip.txt"
# Ensure actor-1 still exists; if not, re-add
if ! kubectl get pod worker -o jsonpath='{.status.containerStatuses[?(@.name=="actor-1")].name}' | grep -q actor; then
  log "re-adding actor-1 for checkpoint"
  kubectl delete pod worker --ignore-not-found --wait=true --timeout=60s || true
  kubectl apply -f - <<'EOF'
apiVersion: v1
kind: Pod
metadata: { name: worker, labels: { lab: t11 } }
spec:
  nodeSelector: { kubernetes.io/hostname: w1 }
  containers:
  - name: runtime
    image: python:3.13-slim
    command: ["sleep", "infinity"]
    resources:
      requests: { cpu: "250m", memory: "256Mi" }
      limits:   { cpu: "500m", memory: "512Mi" }
EOF
  wait_pod_ready worker 180
  ssh_node "$CP" "kubectl patch pod worker --subresource dynamic --type merge -p '{\"spec\":{\"containers\":[{\"name\":\"actor-1\",\"image\":\"python:3.13-slim\",\"command\":[\"sleep\",\"infinity\"]}]}}'" || true
  sleep 15
fi

ssh_node "$CP" "bash -s" <<EOS | tee "${RESULTS}/raw/t12/checkpoint.txt"
set -e
T0=\$(date +%s%3N)
sudo curl -sk -o /tmp/ckpt-http.txt -w 'http=%{http_code}\n' -X POST \
  --cert /etc/kubernetes/pki/apiserver-kubelet-client.crt \
  --key /etc/kubernetes/pki/apiserver-kubelet-client.key \
  --cacert /etc/kubernetes/pki/ca.crt \
  https://${W1_IP}:10250/checkpoint/default/worker/actor-1 || true
echo "checkpoint_ms=\$(( \$(date +%s%3N) - T0 ))"
cat /tmp/ckpt-http.txt || true
EOS
# List checkpoints on w1
ssh_node w1 'sudo ls -la /var/lib/kubelet/checkpoints/ 2>/dev/null || echo no-checkpoints-dir' \
  | tee "${RESULTS}/raw/t12/checkpoint-ls.txt"

# Cleanup lab pods except we can delete all now
kubectl delete pod worker worker-w2 worker-plr filler fresh-actor --ignore-not-found --wait=false || true

# Restore all gates
restore_and_verify "$CP"
restore_and_verify w1
restore_and_verify w2

python3 - <<'PY'
import os
from pathlib import Path
import re
results = Path(os.environ["LAB_DIR"], "results/RESULTS.md")
raw = Path(os.environ["LAB_DIR"], "results/raw/t11")
parts = [f"#### {p.name}\n```\n{p.read_text()[:6000]}\n```\n" for p in sorted(raw.glob("*.txt"))]
body = "\n".join(parts)
text = results.read_text()
pat = r"(## T11\. Dynamic Containers.*?### Actual\n\n)_\(filled after run\)_\n\n(### Gap)"
new, n = re.subn(pat, r"\1"+body+"\n"+r"\2", text, count=1, flags=re.S)
results.write_text(new if n==1 else text+"\n\n## T11 Actual (append)\n\n"+body+"\n")
print("T11 results written, n=", n)

raw12 = Path(os.environ["LAB_DIR"], "results/raw/t12")
parts12 = [f"#### {p.name}\n```\n{p.read_text()}\n```\n" for p in sorted(raw12.glob("*.txt"))]
body12 = "\n".join(parts12)
text = results.read_text()
pat = r"(## T12\. Pausing an agent.*?### Actual\n\n)_\(filled after run\)_\n\n(### Gap)"
new, n = re.subn(pat, r"\1"+body12+"\n"+r"\2", text, count=1, flags=re.S)
results.write_text(new if n==1 else text+"\n\n## T12 Actual (append)\n\n"+body12+"\n")
print("T12 results written, n=", n)
PY

log "T11+T12 done"
