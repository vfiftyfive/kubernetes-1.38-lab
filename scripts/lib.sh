#!/usr/bin/env bash
# Shared helpers for k8s-138-lab tests. Source after env.sh.
set -euo pipefail

: "${LAB_DIR:?source env.sh first}"
: "${KUBECONFIG:?}"
: "${ZONE:?}"
: "${PROJECT_ID:?}"

RAW_ROOT="${RESULTS}/raw"
mkdir -p "$RAW_ROOT"

ssh_node() {
  local node=$1; shift
  gcloud compute ssh "$node" --project="$PROJECT_ID" --zone="$ZONE" --command="$*"
}

# Path of a pod's cgroup on the node (systemd driver)
podcg() {
  local name=$1 ns=${2:-default}
  local uid qos
  uid=$(kubectl -n "$ns" get pod "$name" -o jsonpath='{.metadata.uid}' | tr - _)
  qos=$(kubectl -n "$ns" get pod "$name" -o jsonpath='{.status.qosClass}' | tr 'A-Z' 'a-z')
  if [[ "$qos" == "guaranteed" ]]; then
    echo "/sys/fs/cgroup/kubepods.slice/kubepods-pod${uid}.slice"
  else
    echo "/sys/fs/cgroup/kubepods.slice/kubepods-${qos}.slice/kubepods-${qos}-pod${uid}.slice"
  fi
}

# Read files from the node hosting the pod (does NOT discard SSH errors)
nodecat() {
  local name=$1; shift
  local ns=default
  if [[ "${1:-}" == "-n" ]]; then ns=$2; shift 2; fi
  local node p
  node=$(kubectl -n "$ns" get pod "$name" -o jsonpath='{.spec.nodeName}')
  p=$(podcg "$name" "$ns")
  for f in "$@"; do
    echo -n "$f: "
    gcloud compute ssh "$node" --project="$PROJECT_ID" --zone="$ZONE" \
      --command="sudo cat ${p}/${f}" || echo "(read failed)"
  done
}

# List container cgroup children and read a file in each
nodecat_containers() {
  local name=$1 file=${2:-memory.max}
  local node p
  node=$(kubectl get pod "$name" -o jsonpath='{.spec.nodeName}')
  p=$(podcg "$name")
  gcloud compute ssh "$node" --project="$PROJECT_ID" --zone="$ZONE" --command="
    p='$p'
    for d in \$(sudo ls -d \$p/cri-containerd-*.scope 2>/dev/null || sudo ls -d \$p/*.scope 2>/dev/null); do
      echo \"\$(basename \$d):\"
      echo -n '  $file: '; sudo cat \$d/$file 2>/dev/null || echo missing
    done
  "
}

wait_pod_ready() {
  local name=$1
  local ns=default
  local timeout=120
  # Allow: wait_pod_ready NAME [TIMEOUT] or wait_pod_ready NAME NS TIMEOUT
  if [[ "${2:-}" =~ ^[0-9]+$ ]]; then
    timeout=$2
  elif [[ -n "${2:-}" ]]; then
    ns=$2
    timeout=${3:-120}
  fi
  kubectl -n "$ns" wait --for=condition=Ready "pod/$name" --timeout="${timeout}s"
}

wait_node_ready() {
  local node=$1 timeout=${2:-120}
  local i
  for i in $(seq 1 "$timeout"); do
    local st
    st=$(kubectl get node "$node" -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null || echo Unknown)
    [[ "$st" == "True" ]] && return 0
    sleep 1
  done
  echo "ERROR: node $node not Ready after ${timeout}s" >&2
  return 1
}

# Append a section to RESULTS.md without editing prior content
append_results() {
  cat >>"${RESULTS}/RESULTS.md"
}

# Restore kubelet config + static manifests from baseline and verify allocatable
restore_and_verify() {
  local node=$1
  log "restore_and_verify $node"
  local bak="${STATE}/baseline/${node}-kubelet-config.yaml"
  local flags="${STATE}/baseline/${node}-kubeadm-flags.env"
  [[ -f "$bak" ]] || { echo "missing baseline for $node"; return 1; }

  # Restore kubelet config
  gcloud compute scp --project="$PROJECT_ID" --zone="$ZONE" \
    "$bak" "${node}:/tmp/kubelet-config.restore"
  ssh_node "$node" "sudo mv /tmp/kubelet-config.restore /var/lib/kubelet/config.yaml"

  if [[ -s "$flags" ]]; then
    gcloud compute scp --project="$PROJECT_ID" --zone="$ZONE" \
      "$flags" "${node}:/tmp/kubeadm-flags.restore"
    ssh_node "$node" "sudo mv /tmp/kubeadm-flags.restore /var/lib/kubelet/kubeadm-flags.env"
  fi

  # On cp, restore static pod manifests
  if [[ "$node" == "$CP" ]]; then
    for m in kube-apiserver.yaml kube-controller-manager.yaml kube-scheduler.yaml; do
      local src="${STATE}/baseline/${m}"
      if [[ -f "$src" ]]; then
        gcloud compute scp --project="$PROJECT_ID" --zone="$ZONE" "$src" "${node}:/tmp/${m}.restore"
        ssh_node "$node" "sudo mv /tmp/${m}.restore /etc/kubernetes/manifests/${m}"
      fi
    done
  fi

  ssh_node "$node" "sudo systemctl restart kubelet"
  wait_node_ready "$node" 180

  # Verify checksums
  local now
  now=$(ssh_node "$node" 'sudo sha256sum /var/lib/kubelet/config.yaml /var/lib/kubelet/kubeadm-flags.env 2>/dev/null')
  local expected
  expected=$(cat "${STATE}/baseline/${node}-checksums.txt" | head -2)
  # Compare first two lines (config + flags)
  local now1 exp1
  now1=$(echo "$now" | head -1 | awk '{print $1}')
  exp1=$(echo "$expected" | head -1 | awk '{print $1}')
  if [[ "$now1" != "$exp1" ]]; then
    echo "ERROR: kubelet config checksum mismatch on $node" >&2
    echo "  expected: $exp1" >&2
    echo "  actual:   $now1" >&2
    return 1
  fi

  # Verify allocatable matches baseline
  local alloc_now alloc_base
  alloc_now=$(kubectl get node "$node" -o jsonpath='{.status.allocatable}')
  alloc_base=$(cat "${STATE}/baseline/${node}-allocatable.json" | tr -d '\n')
  if [[ "$alloc_now" != "$alloc_base" ]]; then
    echo "ERROR: allocatable mismatch on $node" >&2
    echo "  baseline: $alloc_base" >&2
    echo "  now:      $alloc_now" >&2
    return 1
  fi
  log "restore_and_verify $node OK"
}

# Snapshot current allocatable for assertion
assert_allocatable_baseline() {
  local node=$1
  local alloc_now alloc_base
  alloc_now=$(kubectl get node "$node" -o jsonpath='{.status.allocatable}')
  alloc_base=$(cat "${STATE}/baseline/${node}-allocatable.json" | tr -d '\n')
  if [[ "$alloc_now" != "$alloc_base" ]]; then
    echo "ERROR: $node allocatable != baseline before test" >&2
    echo "  baseline: $alloc_base" >&2
    echo "  now:      $alloc_now" >&2
    return 1
  fi
}

# Enable feature gates on a control-plane static pod by editing the manifest.
# Inserts --feature-gates=... immediately after the binary name under spec.containers[].command.
set_static_pod_gates() {
  local component=$1  # kube-apiserver | kube-scheduler | kube-controller-manager
  local gates=$2
  local bin="${component#kube-}"
  # component kube-apiserver -> binary kube-apiserver; keep full name for binary
  case "$component" in
    kube-apiserver) bin=kube-apiserver ;;
    kube-scheduler) bin=kube-scheduler ;;
    kube-controller-manager) bin=kube-controller-manager ;;
  esac
  ssh_node "$CP" "sudo python3 - <<'PY'
from pathlib import Path
p = Path('/etc/kubernetes/manifests/${component}.yaml')
lines = p.read_text().splitlines()
gate_arg = '--feature-gates=${gates}'
# Drop any existing --feature-gates entries in command lists
cleaned = [ln for ln in lines if not (ln.strip().startswith('- --feature-gates=') or ln.strip().startswith('- --feature-gates '))]
final = []
inserted = False
for i, line in enumerate(cleaned):
    final.append(line)
    # Match the command binary entry exactly: '    - kube-apiserver'
    if (not inserted) and line.strip() == '- ${bin}':
        indent = line[:len(line) - len(line.lstrip())]
        final.append(f'{indent}- {gate_arg}')
        inserted = True
p.write_text('\\n'.join(final) + '\\n')
print('updated', p, 'binary=${bin}', 'inserted=', inserted)
# sanity: show the command head
for ln in final:
    if 'feature-gates' in ln or ln.strip() == '- ${bin}':
        print(' ', ln)
PY"
  # Give kubelet time to recreate the static pod
  sleep 8
  for i in $(seq 1 60); do
    if kubectl get --raw=/readyz >/dev/null 2>&1; then
      log "${component} ready after gate edit"
      return 0
    fi
    sleep 2
  done
  echo "ERROR: API not ready after editing ${component}" >&2
  return 1
}

# Set kubelet feature gates via kubeadm-flags.env
set_kubelet_gates() {
  local node=$1
  local gates=$2  # e.g. DynamicContainers=true
  ssh_node "$node" "sudo python3 - <<'PY'
from pathlib import Path
p = Path('/var/lib/kubelet/kubeadm-flags.env')
text = p.read_text() if p.exists() else 'KUBELET_KUBEADM_ARGS=\"\"\n'
import re
# Strip any existing --feature-gates=...
text2 = re.sub(r'--feature-gates=[^ \"\\']+', '', text)
# Add new gate into the quoted args
m = re.search(r'KUBELET_KUBEADM_ARGS=\"(.*)\"', text2)
if m:
    args = m.group(1).strip()
    args = (args + ' --feature-gates=${gates}').strip()
    text2 = re.sub(r'KUBELET_KUBEADM_ARGS=\".*\"', f'KUBELET_KUBEADM_ARGS=\"{args}\"', text2)
else:
    text2 = f'KUBELET_KUBEADM_ARGS=\"--feature-gates=${gates}\"\n'
p.write_text(text2)
print(p.read_text())
PY"
  ssh_node "$node" "sudo systemctl restart kubelet"
  wait_node_ready "$node" 180
}

# Run a command on cp (for timing loops close to the API)
on_cp() {
  ssh_node "$CP" "$*"
}

cleanup_lab_pods() {
  kubectl delete pods -l 'lab' --force --grace-period=0 --ignore-not-found 2>/dev/null || true
  kubectl delete pods -l 'lab' --ignore-not-found 2>/dev/null || true
}

log() { printf '[%s] %s\n' "$(date -u +%H:%M:%S)" "$*"; }
