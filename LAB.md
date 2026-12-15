# Kubernetes 1.38 resource management lab

Companion lab for my Kubernetes 1.38 post on the ScaleOps blog. Every number in the post comes from a run of this guide, with the configuration it was measured under.

Each test runs as one loop: **predict** the result from the KEP text, **run** it, **measure** with the commands given, then **record** the numbers and anything surprising in `results/RESULTS.md`. When a prediction fails, keep it. The gap between what the KEP says and what the binary does is the interesting part.

The post relies on T0, T1, T2, T3, T5, T10 and T11. T4, T5b, T6, T7, T9 and T12 are extra checks, and T8 wasn't run because it needs a node with the static CPU manager.

## Status of each KEP in v1.38.0-rc.0

Gate defaults are read from `pkg/features/kube_features.go` at tag `v1.38.0-rc.0`, not from release notes. Two release-note lines disagree with the source (see "Discrepancies" at the end).

| KEP | Feature | Gate | 1.38 stage | Default | Test |
|---|---|---|---|---|---|
| 2837 | Pod-level resources | `PodLevelResources` | GA, locked | on | T1 |
| 5419 | In-place resize of pod-level resources | `InPlacePodLevelResourcesVerticalScaling` | GA, locked | on | T2 |
| 5836 | Scheduler preemption for deferred resizes | `InPlacePodVerticalScalingSchedulerPreemption` | Beta | on | T3 |
| 3953 | In-place node resource resize, layer 1 only | `InPlaceNodeResourceResize` | Alpha | off | T4 |
| 2837 + 2400 | LimitedSwap computed from pod-level memory | none (behavior change) | GA | on | T5 |
| 5359 | Workload-controlled swap (`limits.swap`) | `WorkloadControlledSwap` | Alpha | off | T5b |
| 6063 | Per-pod PID limit (`limits.pids`) | `PerPodPIDLimit` | Alpha | off | T6 |
| 6030 | Resize of memory-backed emptyDir | `InPlacePodVerticalScalingMemoryBackedVolumes` | Beta | on | T7 |
| 5554 | Resize of Guaranteed pods under static CPU manager | `InPlacePodVerticalScalingExclusiveCPUs` | Alpha | off | T8 |
| 6252 | Hugepages in `systemReserved` / `kubeReserved` | none | new | on | T9 |
| 4815 | DRA partitionable devices | `DRAPartitionableDevices` | GA, locked | on | T10 |
| 5075 | DRA consumable capacity | `DRAConsumableCapacity` | GA | on | T10 |
| 5007 | DRA device binding conditions | `DRADeviceBindingConditions` | GA, locked | on | not tested, needs a driver that sets binding conditions |
| 5075 | DRA fractional capacity ranges | `DRAFractionalCapacityRange` | GA | on | not tested |
| 5690 | DRA preemption | `DRAPreemption` (kube-scheduler only) | Alpha | off | T10b, planned on rc.1 |
| 5517 | DRA node allocatable resources | `DRANodeAllocatableResources` | Beta | off (on at min-compat 1.38) | T10 note |
| 4033 | cgroup driver from CRI, fallback removal announced for 1.38 | `KubeletCgroupDriverFromCRI` (GA since 1.34) | announced, did not ship in 1.38 | on | T0 |
| 2570 | Memory QoS reservation policy | `NodeMemoryReservationPolicy` | Alpha | off | out of scope, see 1.37 Memory QoS post |
| 5526 | Pod-level resource managers | `PodLevelResourceManagers` | still Beta | off | not tested, unchanged since 1.37 |
| 5758 | Per-container ulimits | CRI field only, no Pod API gate | plumbing | n/a | not testable from the Pod API |
| 6386 | Pod-level ephemeral storage | gate absent from rc.0 | missed 1.38 | n/a | none |
| 6007 | Topology Manager `numa-allocation-strategy` | `TopologyManagerPolicyAlphaOptions` | Alpha | off | needs multi-NUMA host, optional |
| 4563 | EvictionRequest API | `EvictionRequestAPI` | Alpha | off | sidebar only |
| 5972 | Dynamic Containers (`pods/dynamic` subresource) | `DynamicContainers` | Alpha | off | T11 |
| n/a | Dynamic node-local ephemeral volumes | `DynamicNodeLocalEphemeralVolumes` | Alpha | off | T11 iteration 4 |
| 5823 | Pod-level checkpoint/restore | gate absent from rc.0 | missed 1.38 | n/a | T12 |
| n/a | Container checkpoint (kubelet API) | `ContainerCheckpoint` | Beta since 1.30 | on | T12 |

## Environment

Record all of this in `results/ENV.md` before the first test. Every lab number in the article carries it.

| Item | Value |
|---|---|
| Kubernetes | kubeadm `v1.38.0-rc.0` (repeat on `v1.38.0`) |
| Cloud | GCE, your project, region `europe-west1` |
| Control plane | `e2-standard-4`, Ubuntu 24.04 LTS, cgroup v2 |
| Worker `w1` | `e2-standard-8` (8 vCPU, 32 GiB), Ubuntu 24.04, cgroup v2, no swap |
| Worker `w2` | `e2-standard-8`, Ubuntu 24.04, cgroup v2, 8 GiB swap file, `LimitedSwap` |
| Worker `w3` (optional, T8) | `c3-standard-8`, static CPU manager |
| Runtime | containerd 2.1.x (record exact version and whether it implements `RuntimeConfig`) |
| Kernel | record `uname -r`; T7 depends on it (tmpfs noswap fix for 6.4 to 6.12.59) |

```bash
# On every node, record:
uname -r; containerd --version; stat -fc %T /sys/fs/cgroup   # expect cgroup2fs
kubectl version; kubectl get nodes -o wide
```

Helpers used throughout:

```bash
# Path of a pod's cgroup on the node (systemd driver, Burstable pod)
podcg() { # $1 pod name
  local uid=$(kubectl get pod "$1" -o jsonpath='{.metadata.uid}' | tr - _)
  local qos=$(kubectl get pod "$1" -o jsonpath='{.status.qosClass}' | tr A-Z a-z)
  if [ "$qos" = guaranteed ]; then echo "/sys/fs/cgroup/kubepods.slice/kubepods-pod${uid}.slice"
  else echo "/sys/fs/cgroup/kubepods.slice/kubepods-${qos}.slice/kubepods-${qos}-pod${uid}.slice"; fi
}
# Read files from the node hosting the pod
nodecat() { # $1 pod, rest: files relative to pod cgroup
  local node=$(kubectl get pod "$1" -o jsonpath='{.spec.nodeName}') p=$(podcg "$1"); shift
  for f in "$@"; do echo -n "$f: "; gcloud compute ssh "$node" --command "sudo cat $p/$f" 2>/dev/null; done
}
```

---

## T0. Upgrade gate: the kubelet asks the runtime for its cgroup driver (KEP-4033)

**Why it matters.** The sneak peek calls this the breaking change of 1.38. If the runtime does not answer the CRI `RuntimeConfig` call, the kubelet exits before the node registers.

**Update after the run.** The removal did not ship. At v1.38.0-rc.0 and rc.1, the kubelet still falls back to its configured `cgroupDriver` when the runtime returns Unimplemented, and kubeadm's preflight warning changed from "will be removed in 1.38" to "a future release". The lab nodes reported `systemd` only because `infra/node-bootstrap.sh` sets `SystemdCgroup = true`; stock containerd 2.x reports `cgroupfs`.

**Predict.**
- Default kubeadm init on containerd 2.x: node registers, no `cgroupDriver` in `/var/lib/kubelet/config.yaml`.
- Kubelet config with `cgroupDriver: systemd` added by hand: kubelet refuses to start.
- `--feature-gates=LegacyCgroupDriverFallback=true`: the sneak peek names this gate, but it is **absent** from `kube_features.go` at rc.0, so expect `unrecognized feature gate`. Record what actually happens.

**Run.**
```bash
sudo kubeadm init --kubernetes-version v1.38.0-rc.0 --pod-network-cidr 10.244.0.0/16
grep -i cgroupDriver /var/lib/kubelet/config.yaml || echo "no cgroupDriver field"
journalctl -u kubelet --since "-10m" | grep -iE "cgroup driver|RuntimeConfig" | head

# Iteration 2: legacy field
echo "cgroupDriver: systemd" | sudo tee -a /var/lib/kubelet/config.yaml
sudo systemctl restart kubelet; sleep 15; journalctl -u kubelet -n 30 --no-pager | grep -iE "cgroupDriver|deprecated|error"
# Iteration 3: the fallback gate named in the sneak peek
# add --feature-gates=LegacyCgroupDriverFallback=true to KUBELET_EXTRA_ARGS, restart, read the log
# Restore the original config before moving on.
```

**Measure.** Exact error strings, whether the node goes NotReady, time from `systemctl restart` to Ready.

**Record.** The three outcomes, verbatim log lines, containerd version.

---

## T1. Pod-level resources are GA: one budget, two containers (KEP-2837)

**Why it matters.** This is the headline. A pod can carry one CPU and memory budget that its containers share, which is what a sidecar-heavy pod has always needed. The field-team sidecar lab uses an app plus a Vault agent; this test uses the same shape with a stress tool standing in for the agent.

**Predict.**
- No feature gate flags needed anywhere.
- Pod cgroup: `memory.max` = 512 MiB (536870912), `cpu.max` = `100000 100000` (1 CPU).
- Container cgroups with no container-level limits: `memory.max` = `max`, so either container can use the whole pod budget.
- When the sidecar hogs memory, the OOM kill lands on whichever process the kernel picks inside the pod cgroup, likely the hog.
- QoS class: Burstable (requests below limits at pod level).

**Run.**
```bash
kubectl apply -f - <<'EOF'
apiVersion: v1
kind: Pod
metadata: { name: t1-shared, labels: { lab: t1 } }
spec:
  nodeSelector: { kubernetes.io/hostname: w1 }
  resources:
    requests: { cpu: "500m", memory: "256Mi" }
    limits:   { cpu: "1",    memory: "512Mi" }
  containers:
  - name: app
    image: nginx:1.29
  - name: agent
    image: polinux/stress-ng
    command: ["sleep", "infinity"]
EOF
kubectl get pod t1-shared -o jsonpath='{.status.qosClass}{"\n"}'
nodecat t1-shared memory.max cpu.max
# container cgroups: list children of the pod cgroup and read memory.max in each
```

**Iterations.**
1. Agent allocates 300 MiB: `kubectl exec t1-shared -c agent -- stress-ng --vm 1 --vm-bytes 300M --vm-keep -t 60s`. Predict: both containers keep running. Record `memory.current` at pod level.
2. Agent allocates 600 MiB. Predict: OOM inside the pod cgroup. Record which container restarts, `restartCount` per container, `memory.events` `oom_kill` count at pod and container level.
3. Add `limits.memory: 128Mi` on `agent` only, recreate. Predict: agent capped at 128 MiB, app keeps the rest of the pod budget. Repeat iteration 2 and record the victim.
4. Scheduler view: `kubectl describe node w1` before and after. Predict: requests counted once at pod level (256Mi, 500m), not as a container sum.

**Record.** cgroup values per level, OOM victim per iteration, allocated resources on the node.

---

## T2. Resizing the pod budget in place is GA (KEP-5419)

**Predict.**
- `kubectl patch --subresource resize` on `spec.resources` works with no gates.
- Pod cgroup `memory.max` and `cpu.max` change, `restartCount` stays 0 for both containers.
- `status.resources` and `status.allocatedResources` at pod level reflect the new values.
- Shrinking memory below current usage is refused or left pending, not OOM-killed (the memory limit decrease check).

**Run.**
```bash
kubectl delete pod t1-shared --ignore-not-found; kubectl apply -f manifests/t1-shared.yaml   # iteration-1 shape
kubectl patch pod t1-shared --subresource resize --type merge -p \
  '{"spec":{"resources":{"requests":{"cpu":"1","memory":"512Mi"},"limits":{"cpu":"2","memory":"1Gi"}}}}'
kubectl get pod t1-shared -o jsonpath='{.status.resources}{"\n"}{.status.conditions}{"\n"}'
kubectl get events --field-selector involvedObject.name=t1-shared --sort-by=.lastTimestamp | tail
nodecat t1-shared memory.max cpu.max
```

**Iterations.**
1. Grow CPU and memory. Measure time from the patch to `ResizeCompleted` (event timestamps) and the kubelet histogram `kubelet_pod_resize_duration_milliseconds{pod_resources="true"}`.
2. Shrink memory to 256Mi while the agent holds 300 MiB. Predict: not actuated. Record the condition type, reason and message.
3. Shrink CPU only. Predict: instant, no restart.
4. Resize a pod that was created **without** pod-level resources by adding them. Record whether it is allowed (1.38 fixed an error log for exactly this path, #143781) and what the cgroup does.

**Record.** Latency per iteration (3 runs each, report median), restart counts, condition reasons verbatim.

---

## T3. A deferred resize can now preempt, by default (KEP-5836 beta)

**Why it matters.** In 1.37 this was alpha behind a gate. In 1.38 the scheduler evicts lower-priority pods for a resize out of the box, which changes what "resize safely" means on a full node.

**Predict.**
- Node `w1` filled with a low-priority filler. A high-priority pod asks to grow beyond free allocatable. Kubelet marks it `Deferred`, the scheduler finds a victim, the filler is preempted, the resize completes.
- New pod condition `SchedulerEvaluationCompleted` with reason `DeferredPodResize` appears.
- With `preemptionPolicy: Never` on the high PriorityClass, the resize stays `Deferred`.
- Preemption ignores affinity and topology spread of the victim (the 1.37 finding); check whether that still holds.

**Run.**
```bash
kubectl apply -f - <<'EOF'
apiVersion: scheduling.k8s.io/v1
kind: PriorityClass
metadata: { name: lab-low }
value: 100
---
apiVersion: scheduling.k8s.io/v1
kind: PriorityClass
metadata: { name: lab-high }
value: 10000
EOF
# filler: low priority, takes most of w1 allocatable CPU (adjust to allocatable minus 1.5 CPU)
# hi: high priority, 1 CPU request, then resize to 3 CPU
kubectl patch pod hi --subresource resize --type merge -p '{"spec":{"containers":[{"name":"app","resources":{"requests":{"cpu":"3"},"limits":{"cpu":"3"}}}]}}'
kubectl get pod hi -o jsonpath='{range .status.conditions[*]}{.type}={.status} {.reason}{"\n"}{end}'
kubectl get events -A --sort-by=.lastTimestamp | grep -iE "preempt|resize" | tail -20
```

**Iterations.**
1. Default policy. Measure time from patch to victim termination start, and to `ResizeCompleted`.
2. `lab-high` with `preemptionPolicy: Never`. Record the resize state after 5 minutes.
3. Two pending resizes at the same priority, one `PreemptLowerPriority`, one `Never`. Predict the preempting one is actuated first (#144031).
4. Victim with a `PodDisruptionBudget` of `minAvailable: 1`. Record whether the PDB is honored.

**Record.** Timings (median of 3), victim choice, condition reasons, PDB outcome.

---

## T4. Infeasible resizes now come back on their own when the node grows (KEP-3953 alpha, #143174) (optional)

**Why it matters.** Until now a resize larger than the node stayed stuck. In 1.38 it is marked `Infeasible` and retried when `Node.Status.Allocatable` increases. Layer 1 of KEP-3953 only covers a capacity change triggered by a kubelet restart; the declarative `Node.Spec.ConfiguredCapacity` is planned for 1.39.

**Predict.**
- Resize a pod on `w1` to more CPU than the node's allocatable: status `Infeasible`, not `Deferred`.
- Lower `kubeReserved` / `systemReserved` CPU on `w1`, restart the kubelet with `InPlaceNodeResourceResize=true`: allocatable grows, the resize retries without any change to the pod.

**Run.**
```bash
kubectl get node w1 -o jsonpath='{.status.allocatable.cpu}{"\n"}'
# set kubeReserved cpu: 1500m in /var/lib/kubelet/config.yaml, restart, note allocatable
# resize a pod to allocatable + 500m, read PodResizePending reason
# set kubeReserved cpu: 200m, restart kubelet, watch the pod
kubectl get pod big -w -o jsonpath='{.status.conditions}{"\n"}'
```

**Iterations.**
1. Same test with the gate off. Predict: does the retry still happen? (#143174 lists no gate.) Record.
2. GCE live machine-type change is a stop/start, so it is not an in-place node resize. Note this as a limit of the test, do not fake it.

**Record.** Infeasible message verbatim, seconds from kubelet Ready to resize completion.

---

## T5. LimitedSwap is now computed from the pod budget (breaking change)

**Why it matters.** Upgrade note: a pod whose pod-level memory request equals its limit gets **zero** swap, for the pod and every container, even when a container's own request is below its limit.

**Setup on `w2`.**
```bash
sudo fallocate -l 8G /swapfile && sudo chmod 600 /swapfile && sudo mkswap /swapfile && sudo swapon /swapfile
# kubelet config: failSwapOn: false, memorySwap: { swapBehavior: LimitedSwap }
```

**Predict** with the KEP formula `PodSwapLimit = PodMemoryRequest / NodeTotalMemory * TotalPodsSwapAvailable`. Fill the table before running, using `w2` total memory and swap from `free -b`.

| Pod | Pod-level mem req / lim | Container spec | Predicted pod `memory.swap.max` | Predicted container `memory.swap.max` |
|---|---|---|---|---|
| s1 | 1Gi / 1Gi | app req 256Mi lim 1Gi | 0 | 0 |
| s2 | 1Gi / 2Gi | app has no memory fields | formula(1Gi) | max |
| s3 | 1Gi / 2Gi | app req 256Mi lim 1Gi | formula(1Gi) | formula(256Mi) |
| s4 | 1Gi / 2Gi | app req = lim = 512Mi | formula(1Gi) | 0 |
| s5 | none | app req 1Gi lim 2Gi (container only, 1.37 shape) | formula(1Gi) | formula(1Gi) |

**Run.** Create s1 to s5 pinned to `w2`, read `memory.swap.max` at pod and container level, then push each past its memory request with `stress-ng --vm 1 --vm-bytes <req+300M> --vm-keep` and read `memory.swap.current` after 60 seconds.

**Record.** Predicted vs actual for every cell, swap used under pressure, any OOM. The s1 row is the upgrade trap: it is the shape of a "Guaranteed at pod level, flexible per container" pod someone migrated from container-level specs.

### T5b. Swap as a resource you ask for (KEP-5359 alpha, `WorkloadControlledSwap`) (optional)

Enable the gate on the API server, scheduler and `w2` kubelet. Set `resources.limits.swap: 512Mi` on a pod, read `memory.swap.max`, then resize `limits.swap` to `1Gi` through the `resize` subresource and read it again. Record `kubelet_node_swap_allocated_bytes`. Note the KEP's default: swap is opt-in once the gate is on (`limits.swap` absent means 0). Check whether that silently removes swap from s2 to s5 in T5, and record it.

---

## T6. Per-pod PID limit (KEP-6063 alpha) (optional)

**Predict.** With `PerPodPIDLimit=true`, `spec.resources.limits.pids: 128` sets the pod cgroup `pids.max` to `min(podPidsLimit, 128)`. A fork bomb in one container exhausts the pod, not the node. `requests.pids` is rejected.

**Run.**
```bash
# pod with limits.pids: "128", two containers
nodecat t6 pids.max pids.current
kubectl exec t6 -c bomb -- sh -c 'for i in $(seq 1 500); do sleep 300 & done; echo done'
nodecat t6 pids.current pids.events
```

**Iterations.** (1) Set kubelet `podPidsLimit: 64` and pod `limits.pids: 128`: predict effective 64. (2) Try `requests.pids`: record the API error. (3) Gate off: record whether the field is dropped or rejected.

---

## T7. Resizing memory-backed emptyDir follows the pod (KEP-6030 beta) (optional)

**Predict.** A `medium: Memory` emptyDir without `sizeLimit` is sized from the pod memory limit; after an in-place memory resize the tmpfs size follows. Kernel matters: record `uname -r`, since 1.38 fixed a remount failure on 6.4 to 6.12.59.

**Run.** Pod with pod-level `limits.memory: 512Mi` and a memory emptyDir, `df -h /cache` inside, resize to `1Gi`, `df -h /cache` again, read `kubelet_volume_requested_resizes_total`.

---

## T8. Resize CPUs of a Guaranteed pod under the static CPU manager (KEP-5554 alpha, optional)

`w3` with `cpuManagerPolicy: static`, `reservedSystemCPUs: "0"`, gate `InPlacePodVerticalScalingExclusiveCPUs=true`. Guaranteed pod with 2 CPUs: read `cpuset.cpus.effective`, resize to 4, read again, confirm the original 2 CPUs stay in the set and `restartCount` is 0.

---

## T9. Hugepages in reserved resources (KEP-6252) (optional)

On `w1` with 2 MiB hugepages pre-allocated (`vm.nr_hugepages=512`), set `systemReserved: { hugepages-2Mi: 64Mi }`, restart, compare `hugepages-2Mi` in node capacity vs allocatable. One-line check, record the delta.

---

## T10. DRA: partitions and consumable capacity are GA (KEP-4815, KEP-5075)

**Scope, stated up front.** No GPU in this test unless a driver publishing partitions is available. The example DRA driver publishes counters and partitions without hardware, which is enough to show the scheduler packing partitions inside one device and refusing a combination that overflows it.

**Run.** Deploy `kubernetes-sigs/dra-example-driver` with partitionable devices enabled, create three claims that fit inside one device and a fourth that would overflow its counters. Record which node and device each claim lands on, and the scheduling failure message for the fourth. Then one claim requesting a capacity slice (`capacity.requests`), and record `allocation.devices.results[].consumedCapacity`.

**Requirement for consumable capacity.** Several claims share one device only when the driver sets `allowMultipleAllocations: true` on that device in its ResourceSlice. Without it, the first claim takes the whole device. (Field in `k8s.io/api/resource/v1`, `Device.AllowMultipleAllocations`, at v1.38.0-rc.1.)

**Optional GPU iteration.** `n1-standard-4` + Tesla T4. Record whether the NVIDIA DRA driver version available on the day publishes partitionable devices for this GPU. If it does not, say so in the article, as the 1.36 and 1.37 posts did.

**Note on KEP-5517.** `DRANodeAllocatableResources` is beta but off by default in 1.38, and the alpha status field was replaced (`AdditionalNodeAllocatableResources`). Pods created under the alpha must be recreated after upgrade. This goes in the upgrade checklist, no test.

---

## T10b. DRA preemption (KEP-5690 alpha), planned on rc.1, not run yet

**What changed.** At v1.37.0 the scheduler's DRA plugin returns `nil` from `PreFilterExtensions()`, so a preemption dry run never counts a victim's devices as freed, and a high-priority pod waiting on a DRA device stays Pending. At v1.38.0-rc.1, with `DRAPreemption` on, the plugin simulates the device release when it removes a candidate victim, then holds the freed devices for the nominated preemptor while the victim's claim is deallocated (`preemption.go`, `holds.go`, `victimextensions.go` in `pkg/scheduler/framework/plugins/dynamicresources`).

**Alpha scope, from the code comments.**
- The gate is read by kube-scheduler only.
- The preemptor's claims must be owned by the pod (ResourceClaimTemplate). A shared claim referenced by name turns DRA preemption off for that pod.
- A victim's claim counts as releasable only when the victim owns it, no other consumer reserves it, and at least one of its devices is node-local and allocated exclusively. A victim that only holds shares of a consumable-capacity device frees nothing.
- Pods that use DRA-backed extended resources, or that belong to a PodGroup, are out of scope (workload-aware preemption handles pod groups).

**Predict.** With the gate off, the high-priority pod stays Pending with a DRA filter failure. With it on, the low-priority pod is preempted, its claim is deallocated, and the high-priority pod gets the same device.

**Run.** Example DRA driver from T10, one node with one device. `lab-low` pod with a claim from a ResourceClaimTemplate holds the device. Then a `lab-high` pod with the same template. Repeat with `DRAPreemption=true` in the kube-scheduler manifest. A third iteration with the victim holding only a consumable-capacity share confirms nothing is preempted.

**Record.** Time from the high-priority pod's creation to the victim's `Preempted` event, and to the preemptor's `Running`, n=10. The scheduler events. Which device each claim got.

---

## T11. Dynamic Containers: a running pod as a worker envelope (KEP-5972 alpha)

**Why it matters.** Agent platforms (Agent Substrate, kagent on Substrate, OpenKruise Agents, agent-sandbox warm pools) keep pools of ready pods and multiplex agents onto them outside the pod lifecycle, because Kubernetes had no way to change what runs inside a pod. KEP-5972 adds a `pods/dynamic` subresource that adds and removes regular containers in a running pod, and its motivation section names warm pools for agentic workloads. The KEP treats a new container with resources as a **pod resize**, so everything T2 and T3 measured applies to it.

**Setup.** Enable `DynamicContainers` (and `DynamicNodeLocalEphemeralVolumes` for iteration 4) on kube-apiserver, kube-scheduler and the `w1` kubelet. `pods/dynamic` update is not in the default `admin`/`edit` roles, so grant it:

```bash
kubectl create clusterrole pod-dynamic --verb=update,patch --resource=pods/dynamic
kubectl create clusterrolebinding pod-dynamic --clusterrole=pod-dynamic --user=$(kubectl config view --minify -o jsonpath='{.contexts[0].context.user}')
```

**Predict.**
- A container added to a running "worker" pod reaches Running faster than a fresh pod with the same image, because sandbox creation, CNI setup and scheduling are skipped. Record both, do not guess a ratio.
- The new container's resources are allocated as a resize: if the node has room, `ResizeCompleted`; if not, `Deferred`, and with the T3 PriorityClasses a lower-priority pod gets preempted.
- On the swap node `w2` the add is rejected (the KEP lists swap-enabled pods as unsupported).
- A container added to a BestEffort pod cannot carry resources (the QoS class cannot change).

**Run.** Check first whether `kubectl patch --subresource dynamic` is accepted by the rc.0 kubectl; if not, PATCH the subresource through `kubectl proxy`.

```bash
kubectl apply -f - <<'EOF'
apiVersion: v1
kind: Pod
metadata: { name: worker }
spec:
  nodeSelector: { kubernetes.io/hostname: w1 }
  priorityClassName: lab-high
  containers:
  - name: runtime
    image: python:3.13-slim
    command: ["sleep", "infinity"]
    resources: { requests: { cpu: "250m", memory: "256Mi" }, limits: { cpu: "500m", memory: "512Mi" } }
EOF
kubectl wait --for=condition=Ready pod/worker
# Add an "actor" container
kubectl proxy --port 8001 &
T0=$(date +%s%3N)
curl -s -X PATCH -H 'Content-Type: application/strategic-merge-patch+json' \
  http://127.0.0.1:8001/api/v1/namespaces/default/pods/worker/dynamic \
  -d '{"spec":{"containers":[{"name":"actor-1","image":"python:3.13-slim","command":["sleep","infinity"],"resources":{"requests":{"cpu":"500m","memory":"512Mi"},"limits":{"cpu":"1","memory":"1Gi"}}}]}}'
until kubectl get pod worker -o jsonpath='{.status.containerStatuses[?(@.name=="actor-1")].state.running}' | grep -q startedAt; do sleep 0.2; done
echo "actor-1 running after $(( $(date +%s%3N) - T0 )) ms"
# Baseline: a fresh pod with the same image and resources, same node, image already pulled
```

**Iterations.**
1. Add one actor, image already on the node. Three runs, median, against three fresh-pod runs.
2. Add actors until the node is full, with a `lab-low` filler present. Record whether the add goes `Deferred` and whether resize preemption evicts the filler.
3. Remove an actor. Record whether the pod cgroup shrinks and how fast the resources show as free on the node.
4. Add an `emptyDir` through `/dynamic` (`DynamicNodeLocalEphemeralVolumes`) and an actor container that mounts it. Note: existing containers cannot get new `volumeMounts` in this alpha.
5. Repeat iteration 1 on `w2` (swap). Record the rejection message.
6. Repeat iteration 1 on a worker pod that uses pod-level resources (T1 shape). Record whether the actor's resources must fit inside the pod budget or extend it, and what the pod cgroup shows.

**Record.** Add-to-Running latency vs fresh-pod latency (median of 3), resize states, preemption outcome, cgroup values, rejection messages.

---

## T12. Pausing an agent: what upstream has and does not have (optional)

**Predict.** `--feature-gates=PodLevelCheckpointRestore=true` fails as an unrecognized gate on rc.0 (KEP-5823 carries a v1.38 milestone, but no gate exists in `kube_features.go`). Container-level checkpoint through the kubelet API (`ContainerCheckpoint`, beta since 1.30) still works and produces an archive, with no native restore path in the Pod API.

**Run.**
```bash
# on w1
sudo curl -sk -X POST --cert /etc/kubernetes/pki/apiserver-kubelet-client.crt --key /etc/kubernetes/pki/apiserver-kubelet-client.key \
  https://localhost:10250/checkpoint/default/worker/actor-1
ls -la /var/lib/kubelet/checkpoints/
```

**Record.** The gate error verbatim, checkpoint archive size, time to checkpoint, and that restore needs a runtime-level path (CRI-O or containerd tooling), not a Pod field.

## Discrepancies found while preparing the lab

1. The sneak peek names a `LegacyCgroupDriverFallback` gate. It does not exist in `kube_features.go` at `v1.38.0-rc.0`. T0 iteration 3 settles what the kubelet does with it.
2. The 1.38 changelog line for #143999 says `InPlacePodLevelResourcesVerticalScaling` is "GA in Kubernetes 1.37". The gate table at rc.0 says GA in 1.38. The source wins; the article says 1.38.
3. KEP-6386 (pod-level ephemeral storage) carries a v1.38 milestone in the enhancements repo, but its gate is absent from rc.0. It missed the release.
4. KEP-5758 (per-container ulimits) shipped only the CRI fields in 1.38. There is no Pod API field to test.
5. KEP-5823 (pod-level checkpoint/restore) carries a v1.38 milestone, but its gate is absent from rc.0. It missed the release (T12 confirms).

## Cleanup

```bash
gcloud compute instances delete cp w1 w2 w3 --zone europe-west1-b --quiet
```
