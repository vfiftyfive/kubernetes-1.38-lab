#!/usr/bin/env bash
# kubeadm init on cp, T0 iterations 1-2 + help-text gate check, join workers, flannel, w2 swap.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=../env.sh
source "${HERE}/../env.sh"
export PATH="${LAB_DIR}/.tools:${PATH}"
mkdir -p "${RESULTS}/raw/t0" "${STATE}/baseline"

RAW="${RESULTS}/raw/t0"

ssh_cmd() {
  local node=$1; shift
  "${GCP_SSH[@]}" "$node" --command="$*"
}

# ---------- T0 iteration 1: default kubeadm init ----------
log "T0 iter1: kubeadm init ${K8S_VERSION}"
ssh_cmd "$CP" "sudo kubeadm reset -f >/dev/null 2>&1 || true"
ssh_cmd "$CP" "sudo kubeadm init --kubernetes-version ${K8S_VERSION} --pod-network-cidr ${POD_NETWORK_CIDR} 2>&1" \
  | tee "${RAW}/t0-iter1-kubeadm-init.log"

# Capture cgroupDriver field + RuntimeConfig logs
ssh_cmd "$CP" 'grep -i cgroupDriver /var/lib/kubelet/config.yaml || echo "no cgroupDriver field"' \
  | tee "${RAW}/t0-iter1-cgroupDriver.txt"
ssh_cmd "$CP" 'journalctl -u kubelet --since "-10m" --no-pager | grep -iE "cgroup driver|RuntimeConfig" | head -40' \
  | tee "${RAW}/t0-iter1-journal.txt"

# Set up kubeconfig on cp for local use
ssh_cmd "$CP" 'sudo mkdir -p /root/.kube; sudo cp /etc/kubernetes/admin.conf /root/.kube/config; sudo chown root:root /root/.kube/config'
ssh_cmd "$CP" 'mkdir -p $HOME/.kube; sudo cp /etc/kubernetes/admin.conf $HOME/.kube/config; sudo chown $(id -u):$(id -g) $HOME/.kube/config'

# Fetch admin.conf and rewrite for SSH tunnel access
ssh_cmd "$CP" 'sudo cat /etc/kubernetes/admin.conf' >"${LAB_DIR}/.kube/admin.conf.raw"

# Start SSH tunnel: local 16443 -> cp:6443
pkill -f "ssh.*16443:localhost:6443.*${CP}" 2>/dev/null || true
gcloud compute ssh "$CP" --project="$PROJECT_ID" --zone="$ZONE" \
  --ssh-flag="-N" --ssh-flag="-L" --ssh-flag="16443:localhost:6443" \
  --ssh-flag="-o" --ssh-flag="ExitOnForwardFailure=yes" \
  --ssh-flag="-o" --ssh-flag="ServerAliveInterval=30" \
  >/tmp/k8s138-tunnel.log 2>&1 &
echo $! >"${STATE}/tunnel.pid"
sleep 3

# Build lab kubeconfig pointing at localhost:16443 with tls-server-name
python3 - <<'PY'
import yaml, pathlib
raw = pathlib.Path(os.environ["LAB_DIR"], ".kube/admin.conf.raw").read_text()
# may be multi-doc or just yaml
cfg = yaml.safe_load(raw)
cluster = cfg["clusters"][0]["cluster"]
cluster["server"] = "https://127.0.0.1:16443"
cluster["tls-server-name"] = "kubernetes"
path = pathlib.Path(os.environ["LAB_DIR"], ".kube/config")
path.write_text(yaml.dump(cfg, default_flow_style=False))
print("wrote", path)
PY

export KUBECONFIG="${LAB_DIR}/.kube/config"
kubectl version | tee "${RAW}/kubectl-version.txt"
kubectl get nodes -o wide | tee "${RAW}/nodes-after-init.txt"

# ---------- T0 iteration 2: legacy cgroupDriver field ----------
log "T0 iter2: append cgroupDriver: systemd"
ssh_cmd "$CP" 'sudo cp /var/lib/kubelet/config.yaml /var/lib/kubelet/config.yaml.t0bak'
ssh_cmd "$CP" 'echo "cgroupDriver: systemd" | sudo tee -a /var/lib/kubelet/config.yaml'
T_RESTART=$(date +%s)
ssh_cmd "$CP" 'sudo systemctl restart kubelet'
sleep 15
ssh_cmd "$CP" 'journalctl -u kubelet -n 50 --no-pager | grep -iE "cgroupDriver|cgroup driver|deprecated|error|fatal|RuntimeConfig" | head -40' \
  | tee "${RAW}/t0-iter2-journal.txt"
# Wait for Ready (or NotReady) and time it
for i in $(seq 1 60); do
  st=$(kubectl get node "$CP" -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null || echo Unknown)
  echo "ready_status=$st elapsed=$(( $(date +%s) - T_RESTART ))s" | tee -a "${RAW}/t0-iter2-ready.txt"
  [[ "$st" == "True" || "$st" == "False" ]] && break
  sleep 2
done
# Also check if kubelet is even running
ssh_cmd "$CP" 'systemctl is-active kubelet; systemctl is-failed kubelet || true' | tee "${RAW}/t0-iter2-systemd.txt"

# Restore original config
log "T0 iter2: restore kubelet config"
ssh_cmd "$CP" 'sudo mv /var/lib/kubelet/config.yaml.t0bak /var/lib/kubelet/config.yaml; sudo systemctl restart kubelet'
for i in $(seq 1 60); do
  st=$(kubectl get node "$CP" -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null || echo Unknown)
  [[ "$st" == "True" ]] && break
  sleep 2
done
kubectl get nodes -o wide | tee "${RAW}/nodes-after-t0-iter2-restore.txt"

# ---------- T0 iteration 3 (help-text only; startup error deferred) ----------
log "T0 iter3 help-text: LegacyCgroupDriverFallback"
ssh_cmd "$CP" "kubelet -h 2>&1 | grep -o 'LegacyCgroupDriverFallback' || echo 'ABSENT_FROM_HELP'" \
  | tee "${RAW}/t0-iter3-help.txt"

# ---------- Join workers ----------
log "generating join command"
JOIN_CMD=$(ssh_cmd "$CP" 'sudo kubeadm token create --print-join-command')
echo "$JOIN_CMD" | tee "${RAW}/join-command.txt"

for node in "$W1" "$W2"; do
  log "joining $node"
  ssh_cmd "$node" "sudo kubeadm reset -f >/dev/null 2>&1 || true; sudo ${JOIN_CMD}" \
    | tee "${RAW}/join-${node}.log"
done

# Untaint control plane so we can schedule if needed (workers are primary)
kubectl taint nodes "$CP" node-role.kubernetes.io/control-plane-:NoSchedule 2>/dev/null || true

# Label workers with hostname for nodeSelector
kubectl label node "$W1" kubernetes.io/hostname="$W1" --overwrite
kubectl label node "$W2" kubernetes.io/hostname="$W2" --overwrite
kubectl label node "$CP" kubernetes.io/hostname="$CP" --overwrite

# ---------- Flannel ----------
log "applying flannel ${FLANNEL_VERSION}"
kubectl apply -f "https://github.com/flannel-io/flannel/releases/download/${FLANNEL_VERSION}/kube-flannel.yml" \
  | tee "${RAW}/flannel-apply.txt"

for i in $(seq 1 60); do
  ready=$(kubectl get nodes --no-headers 2>/dev/null | awk '$2=="Ready"{c++} END{print c+0}')
  echo "ready_nodes=$ready"
  [[ "$ready" -ge 3 ]] && break
  sleep 5
done
kubectl get nodes -o wide | tee "${RAW}/nodes-ready.txt"
kubectl get pods -A -o wide | tee "${RAW}/pods-system.txt"

# ---------- w2 swap + LimitedSwap ----------
log "configuring 8GiB swap + LimitedSwap on w2"
ssh_cmd "$W2" 'sudo fallocate -l 8G /swapfile && sudo chmod 600 /swapfile && sudo mkswap /swapfile && sudo swapon /swapfile && free -h'
# Persist across reboot
ssh_cmd "$W2" 'grep -q /swapfile /etc/fstab || echo "/swapfile none swap sw 0 0" | sudo tee -a /etc/fstab'

# Patch kubelet config on w2 for LimitedSwap
ssh_cmd "$W2" 'sudo cp /var/lib/kubelet/config.yaml /var/lib/kubelet/config.yaml.pre-swap'
# Use a python snippet to set failSwapOn and memorySwap
ssh_cmd "$W2" 'sudo python3 - <<"PY"
import yaml
p="/var/lib/kubelet/config.yaml"
with open(p) as f: cfg=yaml.safe_load(f)
cfg["failSwapOn"]=False
cfg["memorySwap"]={"swapBehavior":"LimitedSwap"}
with open(p,"w") as f: yaml.dump(cfg,f,default_flow_style=False)
print("updated",p)
print("failSwapOn",cfg.get("failSwapOn"))
print("memorySwap",cfg.get("memorySwap"))
PY'
ssh_cmd "$W2" 'sudo systemctl restart kubelet'
for i in $(seq 1 40); do
  st=$(kubectl get node "$W2" -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null || echo Unknown)
  [[ "$st" == "True" ]] && break
  sleep 3
done
kubectl get node "$W2" -o wide | tee "${RAW}/w2-after-swap.txt"
ssh_cmd "$W2" 'free -b; swapon --show' | tee "${RAW}/w2-swap-info.txt"

# ---------- ENV.md ----------
log "writing ENV.md"
{
  echo "# Lab environment"
  echo
  echo "Recorded: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo
  echo "| Item | Value |"
  echo "| --- | --- |"
  echo "| Kubernetes | kubeadm ${K8S_VERSION} |"
  echo "| Cloud | GCE, project ${PROJECT_ID}, region ${REGION}, zone ${ZONE} |"
  echo "| Control plane | e2-standard-4, Ubuntu 24.04 LTS, cgroup v2 |"
  echo "| Worker w1 | e2-standard-8 (8 vCPU, 32 GiB), Ubuntu 24.04, cgroup v2, no swap |"
  echo "| Worker w2 | e2-standard-8, Ubuntu 24.04, cgroup v2, 8 GiB swap file, LimitedSwap |"
  echo "| Worker w3 | not provisioned (T8 not tested) |"
  echo
  echo "## Per-node versions"
  echo
  for n in "$CP" "$W1" "$W2"; do
    echo "### $n"
    echo '```'
    ssh_cmd "$n" 'uname -r; containerd --version; stat -fc %T /sys/fs/cgroup; kubelet --version; free -h | head -3'
    echo '```'
    echo
  done
  echo "## Cluster"
  echo '```'
  kubectl version
  kubectl get nodes -o wide
  echo '```'
} >"${RESULTS}/ENV.md"

# ---------- baseline snapshot ----------
log "taking baseline snapshot"
mkdir -p "${STATE}/baseline"
kubectl get nodes -o json >"${STATE}/baseline/nodes.json"
for n in "$CP" "$W1" "$W2"; do
  kubectl get node "$n" -o jsonpath='{.status.allocatable}' >"${STATE}/baseline/${n}-allocatable.json"
  echo >>"${STATE}/baseline/${n}-allocatable.json"
  ssh_cmd "$n" 'sudo sha256sum /var/lib/kubelet/config.yaml /var/lib/kubelet/kubeadm-flags.env /etc/default/kubelet 2>/dev/null; ls /etc/kubernetes/manifests 2>/dev/null' \
    >"${STATE}/baseline/${n}-checksums.txt"
  ssh_cmd "$n" 'sudo cat /var/lib/kubelet/config.yaml' >"${STATE}/baseline/${n}-kubelet-config.yaml"
  ssh_cmd "$n" 'sudo cat /var/lib/kubelet/kubeadm-flags.env 2>/dev/null || true' >"${STATE}/baseline/${n}-kubeadm-flags.env"
done
# Static pod manifests on cp
for m in kube-apiserver.yaml kube-controller-manager.yaml kube-scheduler.yaml etcd.yaml; do
  ssh_cmd "$CP" "sudo cat /etc/kubernetes/manifests/${m}" >"${STATE}/baseline/${m}" || true
done

echo "ok" >"${STATE}/cluster-ready"
log "cluster ready"
