# Before you upgrade to 1.38

The checklist and commands from the blog post, in one place. The read-only checks come first, so you can run them on production today. The cleanup steps come after, for the nodes that fail a check.

A note on the cgroup driver: the November sneak peek announced that 1.38 would remove the kubelet's fallback to its own `cgroupDriver` setting. That removal didn't ship. At v1.38.0-rc.0 and rc.1, the kubelet still falls back to its config when the runtime doesn't implement `RuntimeConfig`, and kubeadm's warning now says "a future release". The cgroup checks below prepare you for it.

## Checklist

1. Confirm your container runtime implements the CRI `RuntimeConfig` call (containerd 2.0 or later, CRI-O 1.28 or later) and reports the cgroup driver you expect, ahead of the fallback removal planned for a future release.
2. Remove `cgroupDriver` from your kubelet and kubeadm configs.
3. Delete any of the 30 removed feature gates from kubelet configs, kubeadm `extraArgs`, component flags and the `kube-proxy` ConfigMap.
4. List the pods on `LimitedSwap` nodes whose pod-level memory request equals their limit.
5. Delete `KUBECTL_REMOTE_COMMAND_WEBSOCKETS` and `KUBECTL_PORT_FORWARD_WEBSOCKETS` from scripts and CI, since kubectl exec, attach, cp and port-forward now always use WebSockets, with SPDY as a fallback.
6. Change `name` to `command` in the allowlist entries of kuberc.
7. Plan the move of any cgroup v1 node to cgroup v2.
8. Recreate pods that relied on the alpha status field of DRA node allocatable resources (KEP-5517).

## Read-only checks

### The runtime reports its cgroup driver

Run on each node. The line is logged at every kubelet start since 1.34.

```bash
journalctl -u kubelet | grep "Using cgroup driver setting received from the CRI runtime"
# I1207 13:04:30.258485 2911 server.go:1537] "Using cgroup driver setting received from the CRI runtime" cgroupDriver="systemd"
```

If the line is missing, look for the fallback instead:

```bash
journalctl -u kubelet | grep "Falling back to using cgroupDriver from kubelet config"
```

A hit means the runtime doesn't implement `RuntimeConfig`. It still works in 1.38, but fix the runtime before the fallback goes away.

The runtime's answer comes from its own config. Stock containerd 2.x reports `cgroupfs`. The lab nodes report `systemd` because `infra/node-bootstrap.sh` sets `SystemdCgroup = true` in `/etc/containerd/config.toml`. Make sure your runtime reports the driver you intend to use.

### No cgroupDriver left in the kubelet config

```bash
grep -i cgroupDriver /var/lib/kubelet/config.yaml || echo "no cgroupDriver field"
# no cgroupDriver field
```

That output is from a fresh kubeadm 1.38 control plane (`results/raw/t0/t0-iter1-cgroupDriver.txt`). rc.0 accepted a hand-set `cgroupDriver` and used the runtime's answer instead (T0 in `results/RESULTS.md`). That is the designed behaviour when the runtime reports its driver, so the field is safe to remove.

### No removed feature gates

```bash
grep -rnwE "$(sed -n 's/^| \([A-Za-z]*\) |.*/\1/p' results/removed-feature-gates.md | grep -v '^Gate$' | paste -sd'|')" \
  /var/lib/kubelet/config.yaml /etc/kubernetes/manifests/ /etc/kubernetes/kubeadm*.yaml 2>/dev/null
```

Run it from a checkout of this repo, or copy `results/removed-feature-gates.md` to the node first. The `-w` flag keeps live gates such as `InPlacePodVerticalScalingSchedulerPreemption` from matching `InPlacePodVerticalScaling`. Any hit stops that component from starting with `unrecognized feature gate`. See [TROUBLESHOOTING.md](TROUBLESHOOTING.md).

kube-proxy doesn't read its gates from disk on a kubeadm cluster: they live in the `kube-proxy` ConfigMap, and `NFTablesProxyMode` is a kube-proxy gate. Run the same pattern against it from any machine with cluster access:

```bash
kubectl -n kube-system get cm kube-proxy -o yaml | \
  grep -nwE "$(sed -n 's/^| \([A-Za-z]*\) |.*/\1/p' results/removed-feature-gates.md | grep -v '^Gate$' | paste -sd'|')"
```

The same applies to any other component you run as a DaemonSet with its own config.

### Pods that lose swap

On `LimitedSwap` nodes, these pods get no swap after the upgrade. Set `NODES` to the names of your `LimitedSwap` nodes:

```bash
NODES='["w2"]'
kubectl get pods -A -o json | jq -r --argjson nodes "$NODES" '.items[]
  | select(.spec.nodeName as $n | $nodes | index($n))
  | select(.spec.resources.requests.memory != null
      and .spec.resources.requests.memory == .spec.resources.limits.memory)
  | "\(.spec.nodeName)\t\(.metadata.namespace)/\(.metadata.name)"'
```

jq compares the quantities as written, so a request of `1Gi` with a limit of `1024Mi` won't show up. Check pods that mix units by hand.

## Cleanup

### Remove cgroupDriver

kubeadm keeps a shared copy of the kubelet config in the `kubelet-config` ConfigMap, and nodes pick it up on `kubeadm upgrade node`. Remove the field in both places. These are standard kubeadm steps, not a lab run.

```bash
# on each node that still has the field
sudo sed -i '/^cgroupDriver:/d' /var/lib/kubelet/config.yaml
sudo systemctl restart kubelet

# once per cluster
kubectl -n kube-system edit configmap kubelet-config   # delete the cgroupDriver line
```

Also drop `cgroupDriver` from any `KubeletConfiguration` in the kubeadm config files you keep for `kubeadm init` or `join`.

### Remove a removed feature gate

Delete the name from the file the grep above pointed to, then restart that component. For kube-proxy, edit the ConfigMap with `kubectl -n kube-system edit cm kube-proxy`, then restart the DaemonSet with `kubectl -n kube-system rollout restart ds kube-proxy`.
