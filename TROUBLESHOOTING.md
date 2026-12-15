# Errors I hit on 1.38

Every message below came from this lab on v1.38.0-rc.0. The raw output is in `results/`.

## `unrecognized feature gate: <name>`

```
"command failed" err="failed to set feature gates from initial flags-based config: unrecognized feature gate: LegacyCgroupDriverFallback"
```

The kubelet (or the API server, scheduler, controller manager) won't start if you pass a gate it doesn't know. 1.38 removes 30 gates, most of them GA and locked on for a few releases already, `InPlacePodVerticalScaling`, `NodeSwap` and `DynamicResourceAllocation` included. The full list is in [results/removed-feature-gates.md](results/removed-feature-gates.md).

Fix: grep your kubelet config, kubeadm `extraArgs` and static pod manifests for those names and delete them before you upgrade the node.

```bash
grep -rnE "$(sed -n 's/^| \([A-Za-z]*\) |.*/\1/p' results/removed-feature-gates.md | grep -v '^Gate$' | paste -sd'|')" \
  /var/lib/kubelet/config.yaml /etc/kubernetes/manifests/ /etc/kubernetes/kubeadm*.yaml 2>/dev/null
```

The `LegacyCgroupDriverFallback` gate from the sneak peek never shipped, so it fails the same way.

## `cannot decrease memory limits`

```
Pod resize error: ... "error":"cannot decrease memory limits: [attempting to set pod memory limit (268435456) below current usage (328556544), ...]"
```

You tried to shrink a pod-level (or container) memory limit below what the pod uses right now. The kubelet refuses instead of OOM-killing it. The resize stays in `ResizeError`; nothing restarts.

Fix: shrink to a value above current usage, or wait for usage to drop.

## Resize stuck in `Deferred`

```
PodResizePending=True reason=Deferred msg=Node didn't have enough resource: cpu, requested: 3000, used: 6300, capacity: 8000
FailedScheduling ... preemption: not eligible due to preemptionPolicy=Never.
```

Resize preemption is beta and on in 1.38, but it follows the pod's PriorityClass. With `preemptionPolicy: Never`, the resize waits for room forever. Mine was still `Deferred` after 5 minutes.

Fix: use a PriorityClass with `PreemptLowerPriority` for pods that should be allowed to grow, or free capacity on the node.

## `Forbidden: node didn't have enough allocatable resources`

```
Error from server (Forbidden): pods "big" is forbidden: node didn't have enough allocatable resources: cpu, requested: 9000, allocatable: 8000
```

A resize larger than the node's whole allocatable is rejected at admission. It never reaches `Infeasible`. With `InPlaceNodeResourceResize` on, the check uses the node's current allocatable, so it moves when the node is resized.

Fix: nothing to fix on the pod. That pod needs a bigger node.

## Dynamic container add kills the main container

No error message for this one. The add takes ~30 s and the main container is killed (exit 137), leaving the pod in Error.

That's a JSON merge patch on `pods/dynamic`: it replaces the whole container list. Use a strategic merge patch and the add takes ~300 ms and the main container keeps running. See `results/RERUN.md`.

## `cannot allocate all claims`

```
cannot allocate all claims, 1 node(s) didn't match Pod's node affinity/selector, ...
```

A DRA claim asked for more than the remaining partitions or capacity on any matching device. Normal behavior, but the message also lists unrelated filter failures, which makes it look worse than it is.
