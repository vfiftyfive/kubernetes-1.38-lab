#!/usr/bin/env bash
# Runs on each GCE VM as root via startup-script / SSH.
# Env: K8S_VERSION, CONTAINERD_VERSION, ROLE (cp|worker), NODE_NAME
set -euo pipefail

K8S_VERSION="${K8S_VERSION:-v1.38.0-rc.0}"
CONTAINERD_VERSION="${CONTAINERD_VERSION:-2.1.9}"
ROLE="${ROLE:-worker}"
NODE_NAME="${NODE_NAME:-$(hostname)}"

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq curl ca-certificates apt-transport-https gnupg lsb-release \
  socat conntrack ebtables ethtool iptables iproute2 jq util-linux

# kernel modules + sysctl for k8s
modprobe br_netfilter || true
modprobe overlay || true
cat >/etc/modules-load.d/k8s.conf <<'EOF'
br_netfilter
overlay
EOF
cat >/etc/sysctl.d/99-k8s.conf <<'EOF'
net.bridge.bridge-nf-call-iptables = 1
net.bridge.bridge-nf-call-ip6tables = 1
net.ipv4.ip_forward = 1
EOF
sysctl --system >/dev/null

# Disable swap by default (w2 re-enables later)
swapoff -a || true
sed -i '/ swap /s/^/#/' /etc/fstab || true

# --- containerd from release tarball ---
if ! command -v containerd >/dev/null 2>&1 || ! containerd --version 2>/dev/null | grep -q "${CONTAINERD_VERSION}"; then
  cd /tmp
  curl -fsSLO "https://github.com/containerd/containerd/releases/download/v${CONTAINERD_VERSION}/containerd-${CONTAINERD_VERSION}-linux-amd64.tar.gz"
  tar Cxzf /usr/local "containerd-${CONTAINERD_VERSION}-linux-amd64.tar.gz"
  curl -fsSLO "https://raw.githubusercontent.com/containerd/containerd/v${CONTAINERD_VERSION}/containerd.service"
  mv containerd.service /etc/systemd/system/containerd.service
  # runc
  RUNC_VER=$(curl -fsSL https://api.github.com/repos/opencontainers/runc/releases/latest | jq -r .tag_name)
  curl -fsSLo /usr/local/sbin/runc "https://github.com/opencontainers/runc/releases/download/${RUNC_VER}/runc.amd64"
  chmod +x /usr/local/sbin/runc
  # CNI plugins
  CNI_VER=v1.6.2
  mkdir -p /opt/cni/bin
  curl -fsSLO "https://github.com/containernetworking/plugins/releases/download/${CNI_VER}/cni-plugins-linux-amd64-${CNI_VER}.tgz"
  tar Cxzf /opt/cni/bin "cni-plugins-linux-amd64-${CNI_VER}.tgz"
fi

mkdir -p /etc/containerd
containerd config default >/etc/containerd/config.toml
# Force SystemdCgroup = true for the runc runtime
sed -i 's/SystemdCgroup = false/SystemdCgroup = true/g' /etc/containerd/config.toml
if ! grep -q 'SystemdCgroup' /etc/containerd/config.toml; then
  cat >>/etc/containerd/config.toml <<'CTD'

[plugins."io.containerd.grpc.v1.cri".containerd.runtimes.runc.options]
  SystemdCgroup = true
CTD
fi
systemctl daemon-reload
systemctl enable --now containerd
systemctl restart containerd
sleep 2

# crictl
curl -fsSLO "https://github.com/kubernetes-sigs/cri-tools/releases/download/v1.33.0/crictl-v1.33.0-linux-amd64.tar.gz"
tar Cxzf /usr/local/bin crictl-v1.33.0-linux-amd64.tar.gz
cat >/etc/crictl.yaml <<'EOF'
runtime-endpoint: unix:///run/containerd/containerd.sock
image-endpoint: unix:///run/containerd/containerd.sock
EOF

# --- kubeadm / kubelet / kubectl from dl.k8s.io ---
ARCH=amd64
cd /tmp
for bin in kubeadm kubelet kubectl; do
  curl -fsSLo "/usr/local/bin/${bin}" "https://dl.k8s.io/release/${K8S_VERSION}/bin/linux/${ARCH}/${bin}"
  chmod +x "/usr/local/bin/${bin}"
done

# kubelet systemd unit
cat >/etc/systemd/system/kubelet.service <<'EOF'
[Unit]
Description=kubelet: The Kubernetes Node Agent
Documentation=https://kubernetes.io/docs/
Wants=network-online.target
After=network-online.target

[Service]
ExecStart=/usr/local/bin/kubelet
Restart=always
StartLimitInterval=0
RestartSec=10

[Install]
WantedBy=multi-user.target
EOF

mkdir -p /etc/systemd/system/kubelet.service.d
cat >/etc/systemd/system/kubelet.service.d/10-kubeadm.conf <<'EOF'
[Service]
Environment="KUBELET_KUBECONFIG_ARGS=--bootstrap-kubeconfig=/etc/kubernetes/bootstrap-kubelet.conf --kubeconfig=/etc/kubernetes/kubelet.conf"
Environment="KUBELET_CONFIG_ARGS=--config=/var/lib/kubelet/config.yaml"
EnvironmentFile=-/var/lib/kubelet/kubeadm-flags.env
EnvironmentFile=-/etc/default/kubelet
ExecStart=
ExecStart=/usr/local/bin/kubelet $KUBELET_KUBECONFIG_ARGS $KUBELET_CONFIG_ARGS $KUBELET_KUBEADM_ARGS $KUBELET_EXTRA_ARGS
EOF

systemctl daemon-reload
systemctl enable kubelet

# hostname
hostnamectl set-hostname "${NODE_NAME}"
# ensure /etc/hosts has the node name
if ! grep -q "${NODE_NAME}" /etc/hosts; then
  echo "127.0.0.1 ${NODE_NAME}" >>/etc/hosts
fi

# Record versions for ENV.md
{
  echo "NODE=${NODE_NAME}"
  echo "ROLE=${ROLE}"
  uname -r
  containerd --version
  stat -fc %T /sys/fs/cgroup
  kubelet --version
  kubeadm version -o short
  kubectl version --client -o yaml | head -5
} >/var/tmp/k8s138-bootstrap.env

touch /var/tmp/k8s138-bootstrap-ready
echo "bootstrap complete on ${NODE_NAME}"
