#!/usr/bin/env bash
# Rerun session from results/REVIEW.md "Iteration plan".
# Assumes the cluster is up (init-cluster.sh done) and KUBECONFIG points at it.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "${HERE}/../env.sh"
source "${HERE}/lib.sh"
export PATH="${LAB_DIR}/.tools:${PATH}"
export KUBECONFIG="${LAB_DIR}/.kube/config"

RAW="${RESULTS}/raw/rerun"
mkdir -p "$RAW"
REPORT="${RESULTS}/RERUN.md"

RUNTIME_CMD='trap "exit 0" TERM; sleep infinity & wait'

log "rerun plan start"

# ---------- helpers ----------
on_cp_script() {
  # Run a bash script on cp (stdin). kubectl there talks to the local API.
  ssh_node "$CP" "bash -s"
}

stats() {
  # stdin: one number per line. prints n median min max
  python3 -c '
import sys
xs=[float(l) for l in sys.stdin if l.strip()]
xs.sort()
n=len(xs)
med=xs[n//2] if n%2 else (xs[n//2-1]+xs[n//2])/2
print(f"n={n} median={med:.1f} min={min(xs):.0f} max={max(xs):.0f}")
print("raw="+",".join(str(int(x)) if x==int(x) else str(x) for x in xs))
'
}

dump_containers() {
  local pod=$1
  kubectl get pod "$pod" -o jsonpath='{range .status.containerStatuses[*]}{.name} restart={.restartCount} ready={.ready} state={.state} last={.lastState}{"\n"}{end}' 2>/dev/null || true
}

kubelet_worker_log() {
  ssh_node w1 "journalctl -u kubelet --since '-2m' --no-pager | grep -i worker | tail -80" || true
}

# ---------- T2 grow: warmup + 10, one signal ----------
t2_grow() {
  log "T2 grow warmup+10"
  : >"${RAW}/t2-grow.txt"
  local i
  for i in warmup $(seq 1 10); do
    kubectl delete pod t2-grow --ignore-not-found --wait=true --timeout=90s >/dev/null
    kubectl apply -f - <<'EOF' >/dev/null
apiVersion: v1
kind: Pod
metadata: { name: t2-grow, labels: { lab: rerun } }
spec:
  nodeSelector: { kubernetes.io/hostname: w1 }
  resources:
    requests: { cpu: "500m", memory: "256Mi" }
    limits:   { cpu: "1", memory: "512Mi" }
  containers:
  - name: app
    image: nginx:1.29
  - name: agent
    image: polinux/stress-ng
    command: ["sleep", "infinity"]
EOF
    wait_pod_ready t2-grow 180
    local out
    out=$(on_cp_script <<'EOS'
set -e
kubectl patch pod t2-grow --subresource resize --type merge -p \
  '{"spec":{"resources":{"requests":{"cpu":"1","memory":"512Mi"},"limits":{"cpu":"2","memory":"1Gi"}}}}' >/dev/null
T0=$(date +%s%3N)
for _ in $(seq 1 400); do
  mem=$(kubectl get pod t2-grow -o jsonpath='{.status.resources.limits.memory}' 2>/dev/null || true)
  if [[ "$mem" == "1Gi" || "$mem" == "1073741824" ]]; then
    echo "$(( $(date +%s%3N) - T0 ))"
    exit 0
  fi
  sleep 0.05
done
echo timeout
exit 1
EOS
)
    echo "$i $out" | tee -a "${RAW}/t2-grow.txt"
  done
  kubectl delete pod t2-grow --ignore-not-found --wait=false >/dev/null || true
}

# ---------- T3 default: warmup + 10 ----------
t3_default() {
  log "T3 default warmup+10"
  kubectl apply -f "${MANIFESTS}/priority-classes.yaml" >/dev/null
  local alloc filler
  alloc=$(kubectl get node w1 -o jsonpath='{.status.allocatable.cpu}')
  filler=$(python3 -c "
a='${alloc}'
m=int(a[:-1]) if a.endswith('m') else int(float(a)*1000)
print(max(m-2000,1000))
")
  echo "alloc=$alloc filler_m=$filler" | tee "${RAW}/t3-filler.txt"
  : >"${RAW}/t3-default.txt"
  local i
  for i in warmup $(seq 1 10); do
    kubectl delete pod hi filler --ignore-not-found --wait=true --timeout=60s >/dev/null || true
    kubectl apply -f - <<EOF >/dev/null
apiVersion: v1
kind: Pod
metadata: { name: filler, labels: { lab: rerun, role: filler } }
spec:
  nodeSelector: { kubernetes.io/hostname: w1 }
  priorityClassName: lab-low
  terminationGracePeriodSeconds: 1
  containers:
  - name: pause
    image: registry.k8s.io/pause:3.10
    resources:
      requests: { cpu: "${filler}m", memory: "128Mi" }
      limits:   { cpu: "${filler}m", memory: "128Mi" }
---
apiVersion: v1
kind: Pod
metadata: { name: hi, labels: { lab: rerun } }
spec:
  nodeSelector: { kubernetes.io/hostname: w1 }
  priorityClassName: lab-high
  containers:
  - name: app
    image: registry.k8s.io/pause:3.10
    resources:
      requests: { cpu: "1", memory: "64Mi" }
      limits:   { cpu: "1", memory: "64Mi" }
EOF
    wait_pod_ready filler 180
    wait_pod_ready hi 180
    local out
    out=$(on_cp_script <<'EOS'
set -e
T0=$(date +%s%3N)
kubectl patch pod hi --subresource resize --type merge -p \
  '{"spec":{"containers":[{"name":"app","resources":{"requests":{"cpu":"3","memory":"64Mi"},"limits":{"cpu":"3","memory":"64Mi"}}}]}}' >/dev/null
VICTIM=""
for _ in $(seq 1 600); do
  now=$(( $(date +%s%3N) - T0 ))
  if [[ -z "$VICTIM" ]]; then
    del=$(kubectl get pod filler -o jsonpath='{.metadata.deletionTimestamp}' 2>/dev/null || true)
    [[ -n "$del" ]] && VICTIM=$now
  fi
  cpu=$(kubectl get pod hi -o jsonpath='{.status.resources.requests.cpu}' 2>/dev/null || true)
  if [[ "$cpu" == "3" || "$cpu" == "3000m" ]]; then
    echo "victim_ms=${VICTIM:-na} done_ms=$now"
    exit 0
  fi
  sleep 0.05
done
echo "timeout victim_ms=${VICTIM:-na}"
exit 1
EOS
)
    echo "$i $out" | tee -a "${RAW}/t3-default.txt"
    kubectl get pod hi -o jsonpath='{range .status.conditions[*]}{.type}={.status} reason={.reason}{"\n"}{end}' >>"${RAW}/t3-default-conditions.txt" || true
  done
  kubectl delete pod hi filler --ignore-not-found --wait=false >/dev/null || true
}

# ---------- T3 mixed: 5 runs, who finishes first ----------
t3_mixed() {
  log "T3 mixed x5"
  : >"${RAW}/t3-mixed.txt"
  local filler alloc i
  alloc=$(kubectl get node w1 -o jsonpath='{.status.allocatable.cpu}')
  filler=$(python3 -c "
a='${alloc}'
m=int(a[:-1]) if a.endswith('m') else int(float(a)*1000)
print(max(m-2500,1000))
")
  for i in $(seq 1 5); do
    kubectl delete pod filler hi-a hi-b --ignore-not-found --wait=true --timeout=60s >/dev/null || true
    kubectl apply -f - <<EOF >/dev/null
apiVersion: v1
kind: Pod
metadata: { name: filler, labels: { lab: rerun } }
spec:
  nodeSelector: { kubernetes.io/hostname: w1 }
  priorityClassName: lab-low
  terminationGracePeriodSeconds: 1
  containers:
  - name: pause
    image: registry.k8s.io/pause:3.10
    resources:
      requests: { cpu: "${filler}m", memory: "128Mi" }
      limits:   { cpu: "${filler}m", memory: "128Mi" }
---
apiVersion: v1
kind: Pod
metadata: { name: hi-a, labels: { lab: rerun } }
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
metadata: { name: hi-b, labels: { lab: rerun } }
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
    wait_pod_ready filler 180
    wait_pod_ready hi-a 180
    wait_pod_ready hi-b 180
    local out
    out=$(on_cp_script <<'EOS'
set -e
T0=$(date +%s%3N)
kubectl patch pod hi-a --subresource resize --type merge -p \
  '{"spec":{"containers":[{"name":"app","resources":{"requests":{"cpu":"3","memory":"64Mi"},"limits":{"cpu":"3","memory":"64Mi"}}}]}}' >/dev/null &
kubectl patch pod hi-b --subresource resize --type merge -p \
  '{"spec":{"containers":[{"name":"app","resources":{"requests":{"cpu":"3","memory":"64Mi"},"limits":{"cpu":"3","memory":"64Mi"}}}]}}' >/dev/null &
wait
FIRST=""
for _ in $(seq 1 600); do
  now=$(( $(date +%s%3N) - T0 ))
  for p in hi-a hi-b; do
    cpu=$(kubectl get pod $p -o jsonpath='{.status.resources.requests.cpu}' 2>/dev/null || true)
    if [[ "$cpu" == "3" || "$cpu" == "3000m" ]]; then
      echo "first=$p ms=$now"
      exit 0
    fi
  done
  sleep 0.05
done
echo timeout
exit 1
EOS
)
    echo "run=$i filler_m=$filler $out" | tee -a "${RAW}/t3-mixed.txt"
    {
      echo "run=$i"
      for p in hi-a hi-b filler; do
        echo -n "$p "
        kubectl get pod "$p" -o jsonpath='phase={.status.phase} del={.metadata.deletionTimestamp} cpu={.status.resources.requests.cpu}{"\n"}' 2>/dev/null || echo gone
      done
    } >>"${RAW}/t3-mixed-detail.txt"
  done
  kubectl delete pod filler hi-a hi-b --ignore-not-found --wait=false >/dev/null || true
}

# ---------- T1 OOM victim x3 ----------
t1_oom() {
  log "T1 OOM x3"
  : >"${RAW}/t1-oom.txt"
  local i
  for i in $(seq 1 3); do
    kubectl delete pod t1-oom --ignore-not-found --wait=true --timeout=90s >/dev/null || true
    kubectl apply -f - <<'EOF' >/dev/null
apiVersion: v1
kind: Pod
metadata: { name: t1-oom, labels: { lab: rerun } }
spec:
  nodeSelector: { kubernetes.io/hostname: w1 }
  resources:
    requests: { cpu: "500m", memory: "256Mi" }
    limits:   { cpu: "1", memory: "512Mi" }
  containers:
  - name: app
    image: nginx:1.29
  - name: agent
    image: polinux/stress-ng
    command: ["sleep", "infinity"]
EOF
    wait_pod_ready t1-oom 180
    kubectl exec t1-oom -c agent -- stress-ng --vm 1 --vm-bytes 600M --vm-keep -t 20s >/dev/null 2>&1 || true
    sleep 3
    {
      echo "run=$i"
      kubectl get pod t1-oom -o jsonpath='{range .status.containerStatuses[*]}{.name} restart={.restartCount} exit={.lastState.terminated.exitCode} reason={.lastState.terminated.reason}{"\n"}{end}'
    } | tee -a "${RAW}/t1-oom.txt"
  done
  kubectl delete pod t1-oom --ignore-not-found --wait=false >/dev/null || true
}

# ---------- T11 gates ----------
enable_t11_gates() {
  log "enable DynamicContainers gates"
  set_static_pod_gates kube-apiserver "DynamicContainers=true,DynamicNodeLocalEphemeralVolumes=true"
  set_static_pod_gates kube-scheduler "DynamicContainers=true,DynamicNodeLocalEphemeralVolumes=true"
  set_kubelet_gates w1 "DynamicContainers=true,DynamicNodeLocalEphemeralVolumes=true"
  set_kubelet_gates w2 "DynamicContainers=true,DynamicNodeLocalEphemeralVolumes=true"
  kubectl delete clusterrolebinding pod-dynamic pod-dynamic-admin --ignore-not-found >/dev/null 2>&1 || true
  kubectl delete clusterrole pod-dynamic --ignore-not-found >/dev/null 2>&1 || true
  kubectl create clusterrole pod-dynamic --verb=update,patch --resource=pods/dynamic >/dev/null
  local user
  user=$(kubectl config view --minify -o jsonpath='{.contexts[0].context.user}')
  kubectl create clusterrolebinding pod-dynamic --clusterrole=pod-dynamic --user="$user" >/dev/null
  kubectl create clusterrolebinding pod-dynamic-admin --clusterrole=pod-dynamic --user=kubernetes-admin >/dev/null 2>&1 || true
  kubectl apply -f "${MANIFESTS}/priority-classes.yaml" >/dev/null
}

prepull() {
  log "prepull python on w1 and w2"
  kubectl delete pod pull-python pull-python-w2 --ignore-not-found --wait=false >/dev/null || true
  kubectl apply -f - <<'EOF' >/dev/null
apiVersion: v1
kind: Pod
metadata: { name: pull-python, labels: { lab: rerun } }
spec:
  nodeSelector: { kubernetes.io/hostname: w1 }
  restartPolicy: Never
  containers:
  - name: p
    image: python:3.13-slim
    command: ["true"]
---
apiVersion: v1
kind: Pod
metadata: { name: pull-python-w2, labels: { lab: rerun } }
spec:
  nodeSelector: { kubernetes.io/hostname: w2 }
  restartPolicy: Never
  containers:
  - name: p
    image: python:3.13-slim
    command: ["true"]
EOF
  kubectl wait --for=jsonpath='{.status.phase}'=Succeeded pod/pull-python --timeout=300s || true
  kubectl wait --for=jsonpath='{.status.phase}'=Succeeded pod/pull-python-w2 --timeout=300s || true
  kubectl delete pod pull-python pull-python-w2 --ignore-not-found --wait=false >/dev/null || true
}

# Strategic dynamic add. Echoes patch rc.
dyn_add() {
  local pod=$1 name=$2 cpu_req=$3 mem_req=$4 cpu_lim=$5 mem_lim=$6
  local patch
  patch=$(python3 -c '
import json,sys
name,cpu_req,mem_req,cpu_lim,mem_lim=sys.argv[1:]
print(json.dumps({"spec":{"containers":[{
  "name":name,"image":"python:3.13-slim",
  "command":["sh","-c","trap \"exit 0\" TERM; sleep infinity & wait"],
  "resources":{"requests":{"cpu":cpu_req,"memory":mem_req},"limits":{"cpu":cpu_lim,"memory":mem_lim}},
}]}}))
' "$name" "$cpu_req" "$mem_req" "$cpu_lim" "$mem_lim")
  kubectl patch pod "$pod" --subresource dynamic --type strategic -p "$patch"
}

record_after_add() {
  local tag=$1 pod=$2
  {
    echo "=== $tag containers ==="
    dump_containers "$pod"
    echo "=== $tag kubelet ==="
    kubelet_worker_log
  } | tee "${RAW}/${tag}.txt"
}

# ---------- T11 qualitative iters ----------
t11_qual() {
  log "T11 strategic iters 1,2,3,5,6"
  # clear leftovers that could satisfy a deferred resize without preemption
  kubectl delete pod fresh-actor worker worker-w2 worker-plr filler --ignore-not-found --wait=true --timeout=60s >/dev/null || true

  # Iter1: one add, record whether runtime is killed
  kubectl apply -f - <<EOF >/dev/null
apiVersion: v1
kind: Pod
metadata: { name: worker, labels: { lab: rerun } }
spec:
  nodeSelector: { kubernetes.io/hostname: w1 }
  priorityClassName: lab-high
  terminationGracePeriodSeconds: 5
  containers:
  - name: runtime
    image: python:3.13-slim
    command:
    - sh
    - -c
    - 'trap "exit 0" TERM; sleep infinity & wait'
    resources:
      requests: { cpu: "250m", memory: "256Mi" }
      limits:   { cpu: "500m", memory: "512Mi" }
EOF
  wait_pod_ready worker 180
  set +e
  dyn_add worker actor-1 500m 512Mi 1 1Gi >"${RAW}/t11-iter1-patch.txt" 2>&1
  echo "patch_rc=$?" >>"${RAW}/t11-iter1-patch.txt"
  set -e
  sleep 8
  record_after_add t11-iter1 worker
  cat "${RAW}/t11-iter1-patch.txt" | tee -a "${RAW}/t11-iter1.txt"

  # Iter3: remove actor-1 with strategic \$patch delete, while runtime should stay
  set +e
  kubectl patch pod worker --subresource dynamic --type strategic -p \
    '{"spec":{"containers":[{"name":"actor-1","$patch":"delete"}]}}' >"${RAW}/t11-iter3-patch.txt" 2>&1
  echo "patch_rc=$?" >>"${RAW}/t11-iter3-patch.txt"
  set -e
  sleep 8
  record_after_add t11-iter3 worker
  cat "${RAW}/t11-iter3-patch.txt" | tee -a "${RAW}/t11-iter3.txt"

  # Iter2: filler present, leftover pods gone, add that does not fit -> preemption or stay Deferred
  kubectl delete pod worker --ignore-not-found --wait=true --timeout=60s >/dev/null || true
  local alloc filler
  alloc=$(kubectl get node w1 -o jsonpath='{.status.allocatable.cpu}')
  filler=$(python3 -c "
a='${alloc}'
m=int(a[:-1]) if a.endswith('m') else int(float(a)*1000)
print(max(m-1500,1000))
")
  echo "iter2 alloc=$alloc filler_m=$filler" | tee "${RAW}/t11-iter2-size.txt"
  kubectl apply -f - <<EOF >/dev/null
apiVersion: v1
kind: Pod
metadata: { name: filler, labels: { lab: rerun, role: filler } }
spec:
  nodeSelector: { kubernetes.io/hostname: w1 }
  priorityClassName: lab-low
  terminationGracePeriodSeconds: 1
  containers:
  - name: pause
    image: registry.k8s.io/pause:3.10
    resources:
      requests: { cpu: "${filler}m", memory: "128Mi" }
      limits:   { cpu: "${filler}m", memory: "128Mi" }
---
apiVersion: v1
kind: Pod
metadata: { name: worker, labels: { lab: rerun } }
spec:
  nodeSelector: { kubernetes.io/hostname: w1 }
  priorityClassName: lab-high
  terminationGracePeriodSeconds: 5
  containers:
  - name: runtime
    image: python:3.13-slim
    command:
    - sh
    - -c
    - 'trap "exit 0" TERM; sleep infinity & wait'
    resources:
      requests: { cpu: "250m", memory: "256Mi" }
      limits:   { cpu: "500m", memory: "512Mi" }
EOF
  wait_pod_ready filler 180
  wait_pod_ready worker 180
  # confirm no fresh-actor
  kubectl get pod fresh-actor >/dev/null 2>&1 && kubectl delete pod fresh-actor --wait=true --timeout=60s || true
  set +e
  dyn_add worker actor-big 3 256Mi 3 256Mi >"${RAW}/t11-iter2-patch.txt" 2>&1
  echo "patch_rc=$?" >>"${RAW}/t11-iter2-patch.txt"
  set -e
  sleep 20
  {
    echo "=== iter2 ==="
    cat "${RAW}/t11-iter2-patch.txt"
    dump_containers worker
    echo -n "filler "
    kubectl get pod filler -o jsonpath='phase={.status.phase} del={.metadata.deletionTimestamp}{"\n"}' 2>/dev/null || echo gone
    kubectl get pod worker -o jsonpath='{range .status.conditions[*]}{.type}={.status} reason={.reason} msg={.message}{"\n"}{end}'
    kubectl get events --field-selector involvedObject.name=worker --sort-by=.lastTimestamp | tail -15
    kubelet_worker_log
  } | tee "${RAW}/t11-iter2.txt"
  kubectl delete pod worker filler --ignore-not-found --wait=false >/dev/null || true

  # Iter5: swap node
  kubectl apply -f - <<EOF >/dev/null
apiVersion: v1
kind: Pod
metadata: { name: worker-w2, labels: { lab: rerun } }
spec:
  nodeSelector: { kubernetes.io/hostname: w2 }
  terminationGracePeriodSeconds: 5
  containers:
  - name: runtime
    image: python:3.13-slim
    command:
    - sh
    - -c
    - 'trap "exit 0" TERM; sleep infinity & wait'
    resources:
      requests: { cpu: "250m", memory: "256Mi" }
      limits:   { cpu: "500m", memory: "512Mi" }
EOF
  wait_pod_ready worker-w2 180
  set +e
  dyn_add worker-w2 actor-1 100m 64Mi 100m 64Mi >"${RAW}/t11-iter5-patch.txt" 2>&1
  echo "patch_rc=$?" >>"${RAW}/t11-iter5-patch.txt"
  set -e
  sleep 5
  {
    echo "=== iter5 ==="
    cat "${RAW}/t11-iter5-patch.txt"
    dump_containers worker-w2
    kubectl get events --field-selector involvedObject.name=worker-w2 --sort-by=.lastTimestamp | tail -12
  } | tee "${RAW}/t11-iter5.txt"
  kubectl delete pod worker-w2 --ignore-not-found --wait=false >/dev/null || true

  # Iter6: pod-level budget
  kubectl apply -f - <<EOF >/dev/null
apiVersion: v1
kind: Pod
metadata: { name: worker-plr, labels: { lab: rerun } }
spec:
  nodeSelector: { kubernetes.io/hostname: w1 }
  terminationGracePeriodSeconds: 5
  resources:
    requests: { cpu: "500m", memory: "256Mi" }
    limits:   { cpu: "1", memory: "512Mi" }
  containers:
  - name: runtime
    image: python:3.13-slim
    command:
    - sh
    - -c
    - 'trap "exit 0" TERM; sleep infinity & wait'
EOF
  wait_pod_ready worker-plr 180
  set +e
  dyn_add worker-plr actor-1 500m 256Mi 1 512Mi >"${RAW}/t11-iter6-patch.txt" 2>&1
  echo "patch_rc=$?" >>"${RAW}/t11-iter6-patch.txt"
  set -e
  sleep 8
  {
    echo "=== iter6 ==="
    cat "${RAW}/t11-iter6-patch.txt"
    echo -n "pod resources "
    kubectl get pod worker-plr -o jsonpath='{.status.resources}{"\n"}'
    dump_containers worker-plr
    nodecat worker-plr memory.max cpu.max || true
  } | tee "${RAW}/t11-iter6.txt"
  kubectl delete pod worker-plr --ignore-not-found --wait=false >/dev/null || true
}

# ---------- T11 timing: alternate add and fresh, warmup+10 ----------
t11_timing() {
  log "T11 add vs fresh, alternate, warmup+10"
  : >"${RAW}/t11-add.txt"
  : >"${RAW}/t11-fresh.txt"
  : >"${RAW}/t11-add-restarts.txt"
  local i kind
  # 1 warmup pair + 10 pairs, alternating add then fresh within each pair
  for i in warmup $(seq 1 10); do
    kubectl delete pod worker fresh-actor --ignore-not-found --wait=true --timeout=60s >/dev/null || true
    kubectl apply -f - <<EOF >/dev/null
apiVersion: v1
kind: Pod
metadata: { name: worker, labels: { lab: rerun } }
spec:
  nodeSelector: { kubernetes.io/hostname: w1 }
  terminationGracePeriodSeconds: 5
  containers:
  - name: runtime
    image: python:3.13-slim
    command:
    - sh
    - -c
    - 'trap "exit 0" TERM; sleep infinity & wait'
    resources:
      requests: { cpu: "250m", memory: "256Mi" }
      limits:   { cpu: "500m", memory: "512Mi" }
EOF
    wait_pod_ready worker 180
    local add_out
    add_out=$(on_cp_script <<'EOS'
set -e
T0=$(date +%s%3N)
kubectl patch pod worker --subresource dynamic --type strategic -p \
  '{"spec":{"containers":[{"name":"actor-1","image":"python:3.13-slim","command":["sh","-c","trap \"exit 0\" TERM; sleep infinity & wait"],"resources":{"requests":{"cpu":"200m","memory":"128Mi"},"limits":{"cpu":"200m","memory":"128Mi"}}}]}}' >/dev/null
for _ in $(seq 1 600); do
  st=$(kubectl get pod worker -o jsonpath='{.status.containerStatuses[?(@.name=="actor-1")].state.running.startedAt}' 2>/dev/null || true)
  if [[ -n "$st" ]]; then
    echo "$(( $(date +%s%3N) - T0 ))"
    exit 0
  fi
  sleep 0.05
done
echo timeout
exit 1
EOS
)
    local restarts
    restarts=$(kubectl get pod worker -o jsonpath='{range .status.containerStatuses[*]}{.name}={.restartCount} {end}')
    echo "$i add_ms=$add_out restarts=[$restarts]" | tee -a "${RAW}/t11-add.txt"
    echo "$i $restarts" >>"${RAW}/t11-add-restarts.txt"

    kubectl delete pod fresh-actor --ignore-not-found --wait=true --timeout=60s >/dev/null || true
    local fresh_out
    fresh_out=$(on_cp_script <<'EOS'
set -e
T0=$(date +%s%3N)
kubectl apply -f - <<'EOF' >/dev/null
apiVersion: v1
kind: Pod
metadata: { name: fresh-actor, labels: { lab: rerun } }
spec:
  nodeSelector: { kubernetes.io/hostname: w1 }
  terminationGracePeriodSeconds: 5
  containers:
  - name: actor-1
    image: python:3.13-slim
    command: ["sh","-c","trap \"exit 0\" TERM; sleep infinity & wait"]
    resources:
      requests: { cpu: "200m", memory: "128Mi" }
      limits:   { cpu: "200m", memory: "128Mi" }
EOF
for _ in $(seq 1 600); do
  st=$(kubectl get pod fresh-actor -o jsonpath='{.status.containerStatuses[?(@.name=="actor-1")].state.running.startedAt}' 2>/dev/null || true)
  if [[ -n "$st" ]]; then
    echo "$(( $(date +%s%3N) - T0 ))"
    exit 0
  fi
  sleep 0.05
done
echo timeout
exit 1
EOS
)
    echo "$i fresh_ms=$fresh_out" | tee -a "${RAW}/t11-fresh.txt"
  done
  kubectl delete pod worker fresh-actor --ignore-not-found --wait=false >/dev/null || true
}

write_report() {
  python3 - <<'PY'
import os
from pathlib import Path
raw = Path(os.environ["LAB_DIR"], "results/raw/rerun")
out = Path(os.environ["LAB_DIR"], "results/RERUN.md")

def nums(path, key=None):
    xs=[]
    if not path.exists():
        return xs
    for line in path.read_text().splitlines():
        if line.startswith("warmup"):
            continue
        if key:
            for part in line.split():
                if part.startswith(key):
                    v=part.split("=",1)[1]
                    if v.isdigit():
                        xs.append(int(v))
        else:
            parts=line.split()
            if len(parts)>=2 and parts[-1].isdigit():
                xs.append(int(parts[-1]))
    return xs

def fmt(xs):
    if not xs:
        return "no samples"
    xs=sorted(xs)
    n=len(xs)
    med = xs[n//2] if n%2 else (xs[n//2-1]+xs[n//2])/2
    return f"n={n}, median {med:.1f} ms, min {min(xs)}, max {max(xs)}\nraw: {xs}"

lines=[]
lines.append("# Rerun session (REVIEW.md iteration plan)\n")
lines.append("Same cluster shape as the rc.0 run: kubeadm v1.38.0-rc.0, europe-west1-b, containerd 2.1.9.\n")
lines.append("## T2 grow (status.resources only, 50 ms poll)\n")
lines.append(fmt(nums(raw/"t2-grow.txt"))+"\n")
lines.append("## T3 default preemption\n")
# parse victim and done
vict=[]; done=[]
p=raw/"t3-default.txt"
if p.exists():
    for line in p.read_text().splitlines():
        if line.startswith("warmup"): continue
        for part in line.split():
            if part.startswith("victim_ms=") and part.split("=",1)[1].isdigit():
                vict.append(int(part.split("=",1)[1]))
            if part.startswith("done_ms=") and part.split("=",1)[1].isdigit():
                done.append(int(part.split("=",1)[1]))
lines.append("victim "+fmt(vict)+"\n")
lines.append("done "+fmt(done)+"\n")
lines.append("## T3 mixed (who finished first)\n")
mp=raw/"t3-mixed.txt"
lines.append("```\n"+(mp.read_text() if mp.exists() else "")+"```\n")
lines.append("## T1 OOM victim\n")
op=raw/"t1-oom.txt"
lines.append("```\n"+(op.read_text() if op.exists() else "")+"```\n")
lines.append("## T11 strategic-merge check\n")
for name in ["t11-iter1.txt","t11-iter2.txt","t11-iter3.txt","t11-iter5.txt","t11-iter6.txt"]:
    fp=raw/name
    body=fp.read_text()[:4000] if fp.exists() else "(missing)"
    lines.append(f"### {name}\n```\n{body}\n```\n")
lines.append("## T11 add vs fresh (alternating, after strategic fix)\n")
lines.append("add "+fmt(nums(raw/"t11-add.txt","add_ms="))+"\n")
lines.append("fresh "+fmt(nums(raw/"t11-fresh.txt","fresh_ms="))+"\n")
rp=raw/"t11-add-restarts.txt"
if rp.exists():
    lines.append("restart counts after each add:\n```\n"+rp.read_text()+"```\n")
out.write_text("\n".join(lines))
print(out)
PY
}

case "${1:-all}" in
  all)
    t2_grow; t3_default; t3_mixed; t1_oom
    enable_t11_gates; prepull; t11_qual; t11_timing
    ;;
  t11)
    enable_t11_gates; prepull; t11_qual; t11_timing
    ;;
esac
write_report
log "rerun plan done"
