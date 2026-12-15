# Before you upgrade to 1.38

The checklist and commands from the blog post, in one place. The read-only checks come first, so you can run them on production today. The cleanup steps come after, for the nodes that fail a check.

## Checklist

1. Confirm your container runtime implements the CRI `RuntimeConfig` call, and start it before the kubelet.
2. Remove `cgroupDriver` from your kubelet and kubeadm configs.
3. Delete any of the 30 removed feature gates from kubelet configs, kubeadm `extraArgs` and component flags.
4. List the pods on `LimitedSwap` nodes whose pod-level memory request equals their limit.
5. Delete `KUBECTL_REMOTE_COMMAND_WEBSOCKETS` and `KUBECTL_PORT_FORWARD_WEBSOCKETS` from scripts and CI.
6. Change `name` to `command` in the allowlist entries of kuberc.
7. Review webhooks that match TokenReview, SubjectAccessReview or the other review resources.
8. Plan the move of any cgroup v1 node to cgroup v2.
9. Recreate pods that relied on the alpha status field of DRA node allocatable resources (KEP-5517).

## Read-only checks

### The runtime reports its cgroup driver

Run on each node. The line is logged at every kubelet start since 1.34.

```bash
journalctl -u kubelet | grep "Using cgroup driver setting received from the CRI runtime"
# I1207 13:04:30.258485 2911 server.go:1537] "Using cgroup driver setting received from the CRI runtime" cgroupDriver="systemd"
```

If the line is missing, fix the runtime on that node before you upgrade it.

### No cgroupDriver left in the kubelet config

```bash
grep -i cgroupDriver /var/lib/kubelet/config.yaml || echo "no cgroupDriver field"
# no cgroupDriver field
```

That output is from a fresh kubeadm 1.38 control plane (`results/raw/t0/t0-iter1-cgroupDriver.txt`). rc.0 still accepted a hand-set `cgroupDriver` and used the runtime's answer instead (T0 in `results/RESULTS.md`), but don't count on that staying true.

### No removed feature gates

```bash
grep -rnE "$(sed -n 's/^| \([A-Za-z]*\) |.*/\1/p' results/removed-feature-gates.md | grep -v '^Gate$' | paste -sd'|')" \
  /var/lib/kubelet/config.yaml /etc/kubernetes/manifests/ /etc/kubernetes/kubeadm*.yaml 2>/dev/null
```

Any hit stops that component from starting with `unrecognized feature gate`. See [TROUBLESHOOTING.md](TROUBLESHOOTING.md).

### Pods that lose swap

On `LimitedSwap` nodes, these pods get no swap after the upgrade:

```bash
kubectl get pods -A -o json | jq -r '.items[]
  | select(.spec.resources.requests.memory != null
      and .spec.resources.requests.memory == .spec.resources.limits.memory)
  | "\(.spec.nodeName)\t\(.metadata.namespace)/\(.metadata.name)"'
```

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

Delete the name from the file the grep above pointed to, then restart that component.
