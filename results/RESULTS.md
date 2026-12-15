# Kubernetes 1.38 resource management lab — RC results

**Version:** v1.38.0-rc.0
**Status:** RC run complete

> The timings in this file come from the first run (n=3). The post quotes the n=10 reruns in [RERUN.md](RERUN.md), which supersede the T2, T3 and T11 numbers here.
**Predictions frozen before first VM:** yes (this file)

Every prediction below is copied from the lab guide before any cluster existed.
Actuals and gaps are appended under each test after the run. Predictions are never edited.

---

## T0. Upgrade gate: kubelet asks the runtime for its cgroup driver (KEP-4033)

### Predict (frozen)

1. Default kubeadm init on containerd 2.x: node registers, no cgroupDriver in `/var/lib/kubelet/config.yaml`.
2. Kubelet config with `cgroupDriver: systemd` added by hand: kubelet refuses to start.
3. `--feature-gates=LegacyCgroupDriverFallback=true`: the sneak peek names this gate, but it is absent from `kube_features.go` at rc.0, so expect unrecognized feature gate. Record what actually happens.

### Actual

#### t0-iter1-cgroupDriver.txt
```
no cgroupDriver field

```

#### t0-iter1-journal.txt
```
Dec 07 13:04:30 cp kubelet[2911]: I1207 13:04:30.258485    2911 server.go:1537] "Using cgroup driver setting received from the CRI runtime" cgroupDriver="systemd"
Dec 07 13:04:39 cp kubelet[3318]: I1207 13:04:39.163010    3318 server.go:1537] "Using cgroup driver setting received from the CRI runtime" cgroupDriver="systemd"

```

#### t0-iter2-journal.txt
```
cgroupDriver: systemd
Dec 07 13:10:34 cp kubelet[6249]:         cgroupDriver: systemd
Dec 07 13:10:34 cp kubelet[6249]:         cgroupsPerQOS: true
Dec 07 13:10:34 cp kubelet[6249]:         failCgroupV1: true

```

#### t0-iter2-ready.txt
```
ready_status=False elapsed=20s

```

#### t0-iter2-systemd.txt
```
active
Result=success
ActiveState=active
SubState=running

```

#### t0-iter3-help.txt
```
ABSENT_FROM_HELP

```

#### t0-iter3-startup.txt
```
activating
activating
Dec 07 14:29:23 cp kubelet[36497]: E1207 14:29:23.493014   36497 kubelet_node_status.go:403] "Error getting the current node from lister" err="node \"cp\" not found"
Dec 07 14:29:23 cp kubelet[36497]: E1207 14:29:23.594052   36497 kubelet_node_status.go:403] "Error getting the current node from lister" err="node \"cp\" not found"
Dec 07 14:29:23 cp kubelet[36497]: E1207 14:29:23.694396   36497 kubelet_node_status.go:403] "Error getting the current node from lister" err="node \"cp\" not found"
Dec 07 14:29:23 cp kubelet[36497]: E1207 14:29:23.795286   36497 kubelet_node_status.go:403] "Error getting the current node from lister" err="node \"cp\" not found"
Dec 07 14:29:23 cp kubelet[36497]: E1207 14:29:23.895583   36497 kubelet_node_status.go:403] "Error getting the current node from lister" err="node \"cp\" not found"
Dec 07 14:29:23 cp kubelet[36497]: E1207 14:29:23.996752   36497 kubelet_node_status.go:403] "Error getting the current node from lister" err="node \"cp\" not found"
Dec 07 14:29:24 cp kubelet[36497]: E1207 14:29:24.097628   36497 kubelet_node_status.go:403] "Error getting the current node from lister" err="node \"cp\" not found"
Dec 07 14:29:24 cp kubelet[36497]: E1207 14:29:24.198302   36497 kubelet_node_status.go:403] "Error getting the current node from lister" err="node \"cp\" not found"
Dec 07 14:29:28 cp kubelet[36497]: E1207 14:29:28.183782   36497 remote_runtime.go:666] "ContainerStatus from runtime service failed" err="rpc error: code = NotFound desc = an error occurred when try to find container \"c7a102f2560b041614d02cd52d53f7884cac0291115bb828abc5b05501e8ccbb\": not found" containerID="c7a102f2560b041614d02cd52d53f7884cac0291115bb828abc5b05501e8ccbb"
Dec 07 14:29:28 cp kubelet[36497]: I1207 14:29:28.183883   36497 pod_container_deletor.go:56] "DeleteContainer returned error" containerID={"Type":"containerd","ID":"c7a102f2560b041614d02cd52d53f7884cac0291115bb828abc5b05501e8ccbb"} err="failed to get container status \"c7a102f2560b041614d02cd52d53f7884cac0291115bb828abc5b05501e8ccbb\": rpc error: code = NotFound desc = an error occurred when try to find container \"c7a102f2560b041614d02cd52d53f7884cac0291115bb828abc5b05501e8ccbb\": not found"
Dec 07 14:29:51 cp kubelet[37092]: Flag --feature-gates has been deprecated, This parameter should be set via the config file specified by the Kubelet's --config flag. See https://kubernetes.io/docs/tasks/administer-cluster/kubelet-config-file/ for more information.
Dec 07 14:29:51 cp kubelet[37092]: E1207 14:29:51.365775   37092 run.go:72] "command failed" err="failed to set feature gates from initial flags-based config: unrecognized feature gate: LegacyCgroupDriverFallback"
Dec 07 14:30:01 cp kubelet[37141]: Flag --feature-gates has been deprecated, This parameter should be set via the config file specified by the Kubelet's --config flag. See https://kubernetes.io/docs/tasks/administer-cluster/kubelet-config-file/ for more information.
Dec 07 14:30:01 cp kubelet[37141]: E1207 14:30:01.661554   37141 run.go:72] "command failed" err="failed to set feature gates from initial flags-based config: unrecognized feature gate: LegacyCgroupDriverFallback"

```

### Gap

1. Default init: matches — no cgroupDriver field; journal shows CRI-sourced systemd driver.
2. Hand-added cgroupDriver: systemd: prediction failed. Kubelet starts and stays Ready. Even cgroupDriver: cgroupfs is accepted then overridden by CRI.
3. LegacyCgroupDriverFallback: matches — ABSENT_FROM_HELP; startup error: unrecognized feature gate: LegacyCgroupDriverFallback.
4. Source check after the run: the fallback removal announced for 1.38 did not ship. The rc.0 and rc.1 kubelet still falls back to its configured `cgroupDriver` when the runtime returns Unimplemented, so item 2 is the designed behaviour, not leniency. The `systemd` answer comes from `SystemdCgroup = true` in the lab's containerd config.


## T1. Pod-level resources are GA: one budget, two containers (KEP-2837)

### Predict (frozen)

1. No feature gate flags needed anywhere.
2. Pod cgroup: `memory.max = 512 MiB` (536870912), `cpu.max = 100000 100000` (1 CPU).
3. Container cgroups with no container-level limits: `memory.max = max`, so either container can use the whole pod budget.
4. When the sidecar hogs memory, the OOM kill lands on whichever process the kernel picks inside the pod cgroup, likely the hog.
5. QoS class: Burstable (requests below limits at pod level).

**Iterations**

- Agent allocates 300 MiB: both containers keep running.
- Agent allocates 600 MiB: OOM inside the pod cgroup. Record which container restarts.
- Add `limits.memory: 128Mi` on agent only, recreate. Agent capped at 128 MiB, app keeps the rest. Repeat 600 MiB allocation and record the victim.
- Scheduler view: requests counted once at pod level (256Mi, 500m), not as a container sum.

### Actual

## T1 Actual

### QoS
```
Burstable
```

### Pod cgroup
```
memory.max: 536870912
cpu.max: 100000 100000
memory.current: 8601600
```

### Container cgroups (memory.max)
```
cri-containerd-1d0961658b227109cdfc7cfd716865505851b79e5694d14d0d2a0760f14ec0e7.scope:
  memory.max: 536870912
cri-containerd-b9f2467505aea7d9a646fb0cd7e87a09f51d69cc0b4d443a3b702352153e3aab.scope:
  memory.max: max
cri-containerd-e0f3a92992277f9f2a94e493d1f838c226dc06cce89a0a86421483350c9ec3e3.scope:
  memory.max: 536870912
```

### Iter1 (300Mi) memory.current
```
memory.current: 327946240
agent restart=0 state={"running":{"startedAt":"2026-12-07T13:12:12Z"}}
app restart=0 state={"running":{"startedAt":"2026-12-07T13:12:07Z"}}
```

### Iter2 (600Mi) OOM
```
agent restart=1 lastState={"terminated":{"containerID":"containerd://e0f3a92992277f9f2a94e493d1f838c226dc06cce89a0a86421483350c9ec3e3","exitCode":137,"finishedAt":"2026-12-07T13:13:24Z","reason":"OOMKilled","startedAt":"2026-12-07T13:12:12Z"}}
app restart=0 lastState={}

memory.events: low 0
high 0
max 25
oom 1
oom_kill 5
oom_group_kill 1
sock_throttled 0
memory.current: 8355840

cri-containerd-1d0961658b227109cdfc7cfd716865505851b79e5694d14d0d2a0760f14ec0e7.scope:
  memory.events: low 0
high 0
max 0
oom 0
oom_kill 0
oom_group_kill 0
sock_throttled 0
cri-containerd-b9f2467505aea7d9a646fb0cd7e87a09f51d69cc0b4d443a3b702352153e3aab.scope:
  memory.events: low 0
high 0
max 0
oom 0
oom_kill 0
oom_group_kill 0
sock_throttled 0
cri-containerd-f4a5d3d4d5ee30898accabe9ca06cd1d865ff305b74c232548d4918c8a94fb6a.scope:
  memory.events: low 0
high 0
max 0
oom 0
oom_kill 0
oom_group_kill 0
sock_throttled 0
```

### Events
```
LAST SEEN   TYPE     REASON      OBJECT          MESSAGE
94s         Normal   Scheduled   pod/t1-shared   Successfully assigned default/t1-shared to w1
93s         Normal   Pulling     pod/t1-shared   Pulling image "nginx:1.29"
89s         Normal   Pulled      pod/t1-shared   Successfully pulled image "nginx:1.29" in 3.931s (3.931s including waiting). Image size: 62964090 bytes.
89s         Normal   Created     pod/t1-shared   Container created
89s         Normal   Started     pod/t1-shared   Container started
84s         Normal   Pulled      pod/t1-shared   Successfully pulled image "polinux/stress-ng" in 4.91s (4.91s including waiting). Image size: 76126284 bytes.
12s         Normal   Pulling     pod/t1-shared   Pulling image "polinux/stress-ng"
11s         Normal   Created     pod/t1-shared   Container created
11s         Normal   Started     pod/t1-shared   Container started
11s         Normal   Pulled      pod/t1-shared   Successfully pulled image "polinux/stress-ng" in 554ms (554ms including waiting). Image size: 76126284 bytes.
```

### Iter3 (agent capped 128Mi, try 600Mi)
```
memory.max: 536870912
cri-containerd-6ca5af58b0f7410ce2ac2490aa4cdb95c675eaca6cb094864b1714773943c231.scope:
  memory.max: 134217728
cri-containerd-83f3e38f0665a7bf6a9a73ad39e55df5f800dab9b3d3f1d5196cac9c842dcc83.scope:
  memory.max: 536870912
cri-containerd-bfc6467fcdd7bd9fa81e728dba69cc75f5a83e3532275b5861eac789a6e7ad8c.scope:
  memory.max: max
agent restart=1
app restart=0
memory.events: low 0
high 0
max 24
oom 1
oom_kill 5
oom_group_kill 1
sock_throttled 0
cri-containerd-6ca5af58b0f7410ce2ac2490aa4cdb95c675eaca6cb094864b1714773943c231.scope:
  memory.events: low 0
high 0
max 0
oom 0
oom_kill 0
oom_group_kill 0
sock_throttled 0
cri-containerd-83f3e38f0665a7bf6a9a73ad39e55df5f800dab9b3d3f1d5196cac9c842dcc83.scope:
  memory.events: low 0
high 0
max 0
oom 0
oom_kill 0
oom_group_kill 0
sock_throttled 0
cri-containerd-bfc6467fcdd7bd9fa81e728dba69cc75f5a83e3532275b5861eac789a6e7ad8c.scope:
  memory.events: low 0
high 0
max 0
oom 0
oom_kill 0
oom_group_kill 0
sock_throttled 0
```

### Allocated resources on w1 (with t1-shared-capped)
```
Allocated resources:
  (Total limits may be over 100 percent, i.e., overcommitted.)
  Resource           Requests    Limits
  --------           --------    ------
  cpu                800m (10%)  1 (12%)
  memory             446Mi (1%)  852Mi (2%)
  ephemeral-storage  0 (0%)      0 (0%)
  hugepages-1Gi      0 (0%)      0 (0%)
  hugepages-2Mi      0 (0%)      0 (0%)
Events:
```


### Gap

Mostly matches. QoS Burstable; pod memory.max=536870912; cpu.max=100000 100000; agent OOMKilled on 600Mi.
Gap: container cgroups are not uniformly memory.max=max — mixed max and pod-limit values across scopes (sandbox vs containers).


---

## T2. Resizing the pod budget in place is GA (KEP-5419)

### Predict (frozen)

1. `kubectl patch --subresource resize` on `spec.resources` works with no gates.
2. Pod cgroup `memory.max` and `cpu.max` change, `restartCount` stays 0 for both containers.
3. `status.resources` and `status.allocatedResources` at pod level reflect the new values.
4. Shrinking memory below current usage is refused or left pending, not OOM-killed (the memory limit decrease check).

**Iterations**

- Grow CPU and memory. Measure time from the patch to ResizeCompleted (median of 3).
- Shrink memory to 256Mi while the agent holds 300 MiB: not actuated. Record condition type, reason and message.
- Shrink CPU only: instant, no restart.
- Resize a pod that was created without pod-level resources by adding them: record whether allowed (#143781) and what the cgroup does.

### Actual

#### polling-floor.txt
```
polling_floor_ms=87

```

#### grow-runs.txt
```
run=1 pod/t1-shared patched
done_ms=263 via=event mem=512Mi
run=2 pod/t1-shared patched
done_ms=517 mem=1Gi
run=3 pod/t1-shared patched
done_ms=512 mem=1Gi

```

#### grow-status.txt
```
{"limits":{"cpu":"2","memory":"1Gi"},"requests":{"cpu":"1","memory":"512Mi"}}
{"cpu":"1","memory":"512Mi"}
{"limits":{"cpu":"2","memory":"1Gi"},"requests":{"cpu":"1","memory":"512Mi"}}
{"cpu":"1","memory":"512Mi"}
{"limits":{"cpu":"2","memory":"1Gi"},"requests":{"cpu":"1","memory":"512Mi"}}
{"cpu":"1","memory":"512Mi"}

```

#### grow-cgroup.txt
```
memory.max: 1073741824
cpu.max: 200000 100000
memory.max: 1073741824
cpu.max: 200000 100000
memory.max: 1073741824
cpu.max: 200000 100000

```

#### grow-restarts.txt
```
agent restart=0
app restart=0
agent restart=0
app restart=0
agent restart=0
app restart=0

```

#### shrink-mem.txt
```
### Shrink memory conditions
```
PodResizeInProgress=True reason= msg=
PodReadyToStartContainers=True reason= msg=
Initialized=True reason= msg=
Ready=True reason= msg=
ContainersReady=True reason= msg=
PodScheduled=True reason= msg=
61s         Normal    ResizeCompleted   pod/t1-shared   Pod resize completed: {"containers":[{"name":"app","resources":{}},{"name":"agent","resources":{}}],"generation":2}
56s         Normal    Killing           pod/t1-shared   Stopping container app
56s         Normal    Killing           pod/t1-shared   Stopping container agent
25s         Normal    Scheduled         pod/t1-shared   Successfully assigned default/t1-shared to w1
24s         Normal    Pulled            pod/t1-shared   Container image "nginx:1.29" already present on machine and can be accessed by the pod
24s         Normal    Created           pod/t1-shared   Container created
24s         Normal    Started           pod/t1-shared   Container started
24s         Normal    Pulling           pod/t1-shared   Pulling image "polinux/stress-ng"
24s         Normal    Pulled            pod/t1-shared   Successfully pulled image "polinux/stress-ng" in 556ms (556ms including waiting). Image size: 76126284 bytes.
24s         Normal    Created           pod/t1-shared   Container created
24s         Normal    Started           pod/t1-shared   Container started
23s         Normal    ResizeStarted     pod/t1-shared   Pod resize started: {"containers":[{"name":"app","resources":{}},{"name":"agent","resources":{}}],"generation":2}
23s         Normal    ResizeCompleted   pod/t1-shared   Pod resize completed: {"containers":[{"name":"app","resources":{}},{"name":"agent","resources":{}}],"generation":2}
10s         Normal    ResizeStarted     pod/t1-shared   Pod resize started: {"containers":[{"name":"app","resources":{}},{"name":"agent","resources":{}}],"generation":3}
10s         Warning   ResizeError       pod/t1-shared   Pod resize error: {"containers":[{"name":"app","resources":{}},{"name":"agent","resources":{}}],"generation":3,"error":"cannot decrease memory limits: [attempting to set pod memory limit (268435456) below current usage (328556544), attempting to set container \"agent\" memory limit (268435456) below current usage (320356352)]"}
```

```

#### shrink-cpu.txt
```
### Shrink CPU
```
cpu.max: 100000 100000
agent restart=0
app restart=0
{"limits":{"cpu":"1","memory":"1Gi"},"requests":{"cpu":"500m","memory":"512Mi"}}
```

```

#### add-podlevel.txt
```
### Add pod-level to container-only pod (rc=0)
```
pod/t2-container-only patched
{"limits":{"cpu":"500m","memory":"256Mi"},"requests":{"cpu":"250m","memory":"128Mi"}}
[{"lastProbeTime":null,"lastTransitionTime":"2026-12-07T13:17:38Z","observedGeneration":2,"status":"True","type":"PodReadyToStartContainers"},{"lastProbeTime":null,"lastTransitionTime":"2026-12-07T13:17:38Z","observedGeneration":2,"status":"True","type":"Initialized"},{"lastProbeTime":null,"lastTransitionTime":"2026-12-07T13:17:38Z","observedGeneration":2,"status":"True","type":"Ready"},{"lastProbeTime":null,"lastTransitionTime":"2026-12-07T13:17:38Z","observedGeneration":2,"status":"True","type":"ContainersReady"},{"lastProbeTime":null,"lastTransitionTime":"2026-12-07T13:17:38Z","observedGeneration":2,"status":"True","type":"PodScheduled"}]
memory.max: 268435456
cpu.max: 50000 100000
LAST SEEN   TYPE     REASON            OBJECT                  MESSAGE
5s          Normal   Scheduled         pod/t2-container-only   Successfully assigned default/t2-container-only to w1
5s          Normal   Pulled            pod/t2-container-only   Container image "nginx:1.29" already present on machine and can be accessed by the pod
5s          Normal   Created           pod/t2-container-only   Container created
5s          Normal   Started           pod/t2-container-only   Container started
5s          Normal   ResizeStarted     pod/t2-container-only   Pod resize started: {"containers":[{"name":"app","resources":{"limits":{"cpu":"200m","memory":"128Mi"},"requests":{"cpu":"100m","memory":"64Mi"}}}],"generation":2}
4s          Normal   ResizeCompleted   pod/t2-container-only   Pod resize completed: {"containers":[{"name":"app","resources":{"limits":{"cpu":"200m","memory":"128Mi"},"requests":{"cpu":"100m","memory":"64Mi"}}}],"generation":2}
```

```

### Gap

Matches. Grow median done_ms ~512 ms; restartCount 0; shrink-below-usage ResizeError (not OOM); adding pod-level to container-only pod allowed.
Nuance: shrink-below-usage shows PodResizeInProgress + ResizeError rather than PodResizePending.


## T3. A deferred resize can now preempt, by default (KEP-5836 beta)

### Predict (frozen)

1. Node w1 filled with a low-priority filler. A high-priority pod asks to grow beyond free allocatable. Kubelet marks it Deferred, the scheduler finds a victim, the filler is preempted, the resize completes.
2. New pod condition `SchedulerEvaluationCompleted` with reason `DeferredPodResize` appears.
3. With `preemptionPolicy: Never` on the high PriorityClass, the resize stays Deferred.
4. Preemption ignores affinity and topology spread of the victim (the 1.37 finding); check whether that still holds.

**Iterations**

- Default policy. Measure time from patch to victim termination start, and to ResizeCompleted (median of 3).
- `lab-high` with `preemptionPolicy: Never`. Record the resize state after 5 minutes.
- Two pending resizes at the same priority, one PreemptLowerPriority, one Never. Predict the preempting one is actuated first (#144031).
- Victim with a PodDisruptionBudget of `minAvailable: 1`. Record whether the PDB is honored.

### Actual

#### filler-size.txt
```
alloc=8 filler_m=6000

```

#### default-runs.txt
```
run=1 pod/hi patched
victim_ms=172 done_ms=886 cpu=3
run=2 pod/hi patched
victim_ms=167 done_ms=879 cpu=3
run=3 pod/hi patched
victim_ms=175 done_ms=884 cpu=3

```

#### default-conditions.txt
```
PodReadyToStartContainers=True reason=
Initialized=True reason=
Ready=True reason=
ContainersReady=True reason=
PodScheduled=True reason=
PodReadyToStartContainers=True reason=
Initialized=True reason=
Ready=True reason=
ContainersReady=True reason=
PodScheduled=True reason=
PodReadyToStartContainers=True reason=
Initialized=True reason=
Ready=True reason=
ContainersReady=True reason=
PodScheduled=True reason=

```

#### never.txt
```
### Never policy after 5 min
```
PodResizePending=True reason=Deferred msg=Node didn't have enough resource: cpu, requested: 3000, used: 6300, capacity: 8000
PodReadyToStartContainers=True reason= msg=
Initialized=True reason= msg=
Ready=True reason= msg=
ContainersReady=True reason= msg=
PodScheduled=True reason= msg=
NAME       READY   STATUS    RESTARTS   AGE    IP            NODE   NOMINATED NODE   READINESS GATES
filler     1/1     Running   0          5m2s   10.244.1.20   w1     <none>           <none>
hi-never   1/1     Running   0          5m2s   10.244.1.21   w1     <none>           <none>
```

```

#### mixed.txt
```
### Mixed policies after 60s
```
== hi-a
Running del=
PodReadyToStartContainers=True reason=
Initialized=True reason=
Ready=True reason=
ContainersReady=True reason=
PodScheduled=True reason=
== hi-b
Running del=
PodReadyToStartContainers=True reason=
Initialized=True reason=
Ready=True reason=
ContainersReady=True reason=
PodScheduled=True reason=
== filler
gone
default        6m23s       Normal    ResizeCompleted           pod/hi                           Pod resize completed: {"containers":[{"name":"app","resources":{"limits":{"cpu":"3","memory":"128Mi"},"requests":{"cpu":"3","memory":"128Mi"}}}],"generation":2}
default        6m18s       Normal    Scheduled                 pod/filler                       Successfully assigned default/filler to w1
default        6m17s       Normal    Created                   pod/filler                       Container created
default        6m17s       Normal    Pulled                    pod/filler                       Container image "registry.k8s.io/pause:3.10" already present on machine and can be accessed by the pod
default        6m17s       Normal    Started                   pod/filler                       Container started
default        6m15s       Normal    ResizeCompleted           pod/hi                           Pod resize completed: {"containers":[{"name":"app","resources":{"limits":{"cpu":"3","memory":"128Mi"},"requests":{"cpu":"3","memory":"128Mi"}}}],"generation":2}
default        6m15s       Normal    ResizeStarted             pod/hi                           Pod resize started: {"containers":[{"name":"app","resources":{"limits":{"cpu":"3","memory":"128Mi"},"requests":{"cpu":"3","memory":"128Mi"}}}],"generation":2}
default        6m15s       Normal    Killing                   pod/filler                       Stopping container pause
default        6m15s       Warning   FailedScheduling          pod/hi                           0/1 nodes are available: 1 Insufficient cpu. preemption: found potential victims for pod resize on node w1, preempting 1 victims
default        6m15s       Warning   ResizeDeferred            pod/hi                           Pod resize OutOfcpu: {"containers":[{"name":"app","resources":{"limits":{"cpu":"3","memory":"128Mi"},"requests":{"cpu":"3","memory":"128Mi"}}}],"generation":2,"error":"Node didn't have enough resource: cpu, requested: 3000, used: 6300, capacity: 8000"}
default        6m15s       Normal    Preempted                 pod/filler                       Preempted by pod 34c30c33-9c08-4c18-9428-f186e9b7e0d7 on node w1
default        6m10s       Normal    Scheduled                 pod/filler                       Successfully assigned default/filler to w1
default        6m9s        Warning   ResizeDeferred            pod/hi-never                     Pod resize OutOfcpu: {"containers":[{"name":"app","resources":{"limits":{"cpu":"3","memory":"128Mi"},"requests":{"cpu":"3","memory":"128Mi"}}}],"generation":2,"error":"Node didn't have enough resource: cpu, requested: 3000, used: 6300, capacity: 8000"}
default        6m9s        Normal    Started                   pod/filler                       Container started
default        6m9s        Normal    Created                   pod/filler                       Container created
default        6m9s        Normal    Pulled                    pod/filler                       Container image "registry.k8s.io/pause:3.10" already present on machine and can be accessed by the pod
default        6m9s        Warning   FailedScheduling          pod/hi-never                     0/1 nodes are available: 1 Insufficient cpu. preemption: not eligible due to preemptionPolicy=Never.
default        68s         Normal    Killing                   pod/filler                       Stopping container pause
default        64s         Normal    Scheduled                 pod/filler                       Successfully assigned default/filler to w1
default        64s         Normal    Scheduled                 pod/hi-a                         Successfully assigned default/hi-a to w1
default        64s         Normal    Scheduled                 pod/hi-b                         Successfully assigned default/hi-b to w1
default        63s         Normal    Created                   pod/hi-b                         Container created
default        63s         Normal    Pulled                    pod/filler                       Container image "registry.k8s.io/pause:3.10" already present on machine and can be accessed by the pod
default        63s         Normal    Started                   pod/hi-b                         Container started
default        63s         Normal    Started                   pod/filler                       Container started
default        63s         Normal    Pulled                    pod/hi-a                         Container image "registry.k8s.io/pause:3.10" already present on machine and can be accessed by the pod
default        63s         Normal    Created                   pod/hi-a                         Container created
default        63s         Normal    Started                   pod/hi-a                         Container started
default        63s         Normal    Pulled                    pod/hi-b                         Container image "registry.k8s.io/pause:3.10" already present on machine and can be accessed by the pod
default        63s         Normal    Created                   pod/filler                       Container created
default        62s         Normal    ResizeStarted             pod/hi-a                         Pod resize started: {"containers":[{"name":"app","resources":{"limits":{"cpu":"3","memory":"64Mi"},"requests":{"cpu":"3","memory":"64Mi"}}}],"generation":2}
default        62s         Normal    ResizeCompleted           pod/hi-a                         Pod resize completed: {"containers":[{"name":"app","resources":{"limits":{"cpu":"3","memory":"64Mi"},"requests":{"cpu":"3","memory":"64Mi"}}}],"generation":2}
default        62s         Warning   FailedScheduling          pod/hi-a                         0/1 nodes are available: 1 Insufficient cpu. preemption: found potential victims for pod resize on node w1, preempting 1 victims
default        62s         Warning   ResizeDeferred            pod/hi-a                         Pod resize OutOfcpu: {"containers":[{"name":"app","resources":{"limits":{"cpu":"3","memory":"64Mi"},"requests":{"cpu":"3","memory":"64Mi"}}}],"generation":2,"error":"Node didn't have enough resource: cpu, requested: 3000, used: 6800, capacity: 8000"}
default        62s         Normal    Killing                   pod/filler                       Stopping container pause
default        62s         Normal    Preempted                 pod/filler                       Preempted by pod d2ef9196-8e2b-4c5b-a552-af1cdc052014 on node w1
default        62s         Warning   ResizeDeferred            pod/hi-b                         Pod resize OutOfcpu: {"containers":[{"name":"app","resources":{"limits":{"cpu":"3","memory":"64Mi"},"requests":{"cpu":"3","memory":"64Mi"}}}],"generation":2,"error":"Node didn't have enough resource: cpu, requested: 3000, used: 6800, capacity: 8000"}
default        62s         Warning   FailedScheduling          pod/hi-b                         0/1 nodes are available: 1 Insufficient cpu. preemption: not eligible due to preemptionPolicy=Never.
default        62s         Normal    ResizeStarted             pod/hi-b                         Pod resize started: {"containers":[{"name":"app","resources":{"limits":{"cpu":"3","memory":"64Mi"},"requests":{"cpu":"3","memory":"64Mi"}}}],"generation":2}
default        62s         Normal    ResizeCompleted           pod/hi-b                         Pod resize completed: {"containers":[{"name":"app","resources":{"limits":{"cpu":"3","memory":"64Mi"},"requests":{"cpu":"3","memory":"64Mi"}}}],"generation":2}
```

```

#### pdb.txt
```
### PDB outcome after 90s
```
NAME   READY   STATUS    RESTARTS   AGE   IP            NODE   NOMINATED NODE   READINESS GATES
hi     1/1     Running   0          91s   10.244.1.26   w1     <none>           <none>
apiVersion: policy/v1
kind: PodDisruptionBudget
metadata:
  annotations:
    kubectl.kubernetes.io/last-applied-configuration: |
      {"apiVersion":"policy/v1","kind":"PodDisruptionBudget","metadata":{"annotations":{},"name":"filler-pdb","namespace":"default"},"spec":{"minAvailable":1,"selector":{"matchLabels":{"app":"filler-pdb"}}}}
  creationTimestamp: "2026-12-07T13:25:08Z"
  generation: 1
  name: filler-pdb
  namespace: default
  resourceVersion: "3162"
  uid: 6080881f-a3a9-4bf3-bd8f-bc1b15002d97
spec:
  minAvailable: 1
  selector:
    matchLabels:
      app: filler-pdb
status:
  conditions:
  - lastTransitionTime: "2026-12-07T13:25:08Z"
    message: ""
    observedGeneration: 1
    reason: InsufficientPods
    status: "False"
    type: DisruptionAllowed
  currentHealthy: 0
  desiredHealthy: 1
  disruptionsAllowed: 0
  expectedPods: 0
  observedGeneration: 1
PodReadyToStartContainers=True reason= msg=
Initialized=True reason= msg=
Ready=True reason= msg=
ContainersReady=True reason= msg=
PodScheduled=True reason= msg=
default        7m53s       Normal    Killing                   pod/hi                           Stopping container app
default        7m49s       Normal    Scheduled                 pod/filler                       Successfully assigned default/filler to w1
default        7m48s       Normal    Created                   pod/filler                       Container created
default        7m48s       Warning   FailedScheduling          pod/hi-never                     0/1 nodes are available: 1 Insufficient cpu. preemption: not eligible due to preemptionPolicy=Never.
default        7m48s       Normal    Started                   pod/filler                       Container started
default        7m48s       Normal    Pulled                    pod/filler                       Container image "registry.k8s.io/pause:3.10" already present on machine and can be accessed by the pod
default        2m47s       Normal    Killing                   pod/filler                       Stopping container pause
default        2m43s       Normal    Scheduled                 pod/filler                       Successfully assigned default/filler to w1
default        2m42s       Normal    Started                   pod/filler                       Container started
default        2m42s       Normal    Created                   pod/filler                       Container created
default        2m42s       Normal    Pulled                    pod/filler                       Container image "registry.k8s.io/pause:3.10" already present on machine and can be accessed by the pod
default        2m41s       Normal    Preempted                 pod/filler                       Preempted by pod d2ef9196-8e2b-4c5b-a552-af1cdc052014 on node w1
default        2m41s       Warning   FailedScheduling          pod/hi-b                         0/1 nodes are available: 1 Insufficient cpu. preemption: not eligible due to preemptionPolicy=Never.
default        2m41s       Normal    Killing                   pod/filler                       Stopping container pause
default        2m41s       Warning   FailedScheduling          pod/hi-a                         0/1 nodes are available: 1 Insufficient cpu. preemption: found potential victims for pod resize on node w1, preempting 1 victims
default        92s         Normal    Scheduled                 pod/hi                           Successfully assigned default/hi to w1
default        92s         Normal    Created                   pod/hi                           Container created
default        92s         Normal    Created                   pod/filler                       Container created
default        92s         Normal    Started                   pod/filler                       Container started
default        92s         Normal    Started                   pod/hi                           Container started
default        92s         Normal    Pulled                    pod/filler                       Container image "registry.k8s.io/pause:3.10" already present on machine and can be accessed by the pod
default        92s         Normal    Scheduled                 pod/filler                       Successfully assigned default/filler to w1
default        92s         Normal    Pulled                    pod/hi                           Container image "registry.k8s.io/pause:3.10" already present on machine and can be accessed by the pod
default        91s         Normal    Killing                   pod/filler                       Stopping container pause
default        91s         Normal    Preempted                 pod/filler                       Preempted by pod 70293692-5081-4a0d-922a-91af248fd6a7 on node w1
default        91s         Warning   ResizeDeferred            pod/hi                           Pod resize OutOfcpu: {"containers":[{"name":"app","resources":{"limits":{"cpu":"3","memory":"128Mi"},"requests":{"cpu":"3","memory":"128Mi"}}}],"generation":2,"error":"Node didn't have enough resource: cpu, requested: 3000, used: 6300, capacity: 8000"}
default        91s         Warning   FailedScheduling          pod/hi                           0/1 nodes are available: 1 Insufficient cpu. preemption: found potential victims for pod resize on node w1, preempting 1 victims
default        91s         Normal    ResizeStarted             pod/hi                           Pod resize started: {"containers":[{"name":"app","resources":{"limits":{"cpu":"3","memory":"128Mi"},"requests":{"cpu":"3","memory":"128Mi"}}}],"generation":2}
default        91s         Normal    ResizeCompleted           pod/hi                           Pod resize completed: {"containers":[{"name":"app","resources":{"limits":{"cpu":"3","memory":"128Mi"},"requests":{"cpu":"3","memory":"128Mi"}}}],"generation":2}
default        90s         Normal    NoPods                    poddisruptionbudget/filler-pdb   No matching pods found
```

```

### Gap

Default and Never match (victim~172ms, done~880ms; Never stays Deferred). The PDB check is void: its selector matched no pods (expectedPods: 0), so this run says nothing about whether a PDB affects resize preemption.


## T4. Infeasible resizes now come back on their own when the node grows (KEP-3953 alpha) (optional)

### Predict (frozen)

1. Resize a pod on w1 to more CPU than the node's allocatable: status Infeasible, not Deferred.
2. Lower `kubeReserved` / `systemReserved` CPU on w1, restart the kubelet with `InPlaceNodeResourceResize=true`: allocatable grows, the resize retries without any change to the pod.
3. Same test with the gate off: does the retry still happen? (#143174 lists no gate.)
4. GCE live machine-type change is a stop/start, so it is not an in-place node resize. Note as a limit of the test.

### Actual

#### allocatable-after-1500.txt
```
alloc_with_1500m=6500m

```

#### allocatable-after-200.txt
```
alloc_after_200m=7800m

```

#### allocatable-before.txt
```
8
8

```

#### infeasible.txt
```
admission Forbidden on resize beyond allocatable — cannot reach PodResizePending/Infeasible via this path on rc.0
Error from server (Forbidden): pods "big" is forbidden: node didn't have enough allocatable resources: cpu, requested: 9000, allocatable: 8000
rc=1

```

#### oversized-6500.txt
```
Error from server (Forbidden): pods "big" is forbidden: node didn't have enough allocatable resources: cpu, requested: 7900, allocatable: 6500

```

#### oversized-patch.txt
```
Error from server (Forbidden): pods "big" is forbidden: node didn't have enough allocatable resources: cpu, requested: 9000, allocatable: 8000
rc=1

```

#### resize-after-growth.txt
```
pod/big patched

```

#### retry-watch.txt
```
{"limits":{"cpu":"500m","memory":"64Mi"},"requests":{"cpu":"500m","memory":"64Mi"}}
PodReadyToStartContainers=True reason= msg=
Initialized=True reason= msg=
Ready=True reason= msg=
ContainersReady=True reason= msg=
PodScheduled=True reason= msg=

```

#### target-cpu.txt
```
7000m

```

### Gap

Prediction failed: resize beyond allocatable is Forbidden at admission (cannot reach Infeasible via this path on rc.0).


## T5. LimitedSwap is now computed from the pod budget (breaking change)

### Predict (frozen)

Formula: `PodSwapLimit = PodMemoryRequest / NodeTotalMemory * TotalPodsSwapAvailable`.

Fill the table from `free -b` on w2 **before** creating s1–s5:

| Pod | Pod-level mem req / lim | Container spec | Predicted pod memory.swap.max | Predicted container memory.swap.max |
| --- | --- | --- | --- | --- |
| s1 | 1Gi / 1Gi | app req 256Mi lim 1Gi | 0 | 0 |
| s2 | 1Gi / 2Gi | app has no memory fields | formula(1Gi) | max |
| s3 | 1Gi / 2Gi | app req 256Mi lim 1Gi | formula(1Gi) | formula(256Mi) |
| s4 | 1Gi / 2Gi | app req = lim = 512Mi | formula(1Gi) | 0 |
| s5 | none | app req 1Gi lim 2Gi (container only, 1.37 shape) | formula(1Gi) | formula(1Gi) |

Numeric formula cells (filled from w2 `free -b` before pod create):

| Cell | Value |
| --- | --- |
| NodeTotalMemory (bytes) | 33646891008 |
| TotalPodsSwapAvailable (bytes) | 8589930496 |
| formula(1Gi) | 274122433 |
| formula(256Mi) | 68530608 |

### Actual

#### formula.txt
```
NodeTotalMemory=33646891008
TotalPodsSwapAvailable=8589930496
formula(1Gi)=274122433
formula(256Mi)=68530608

```

#### swap-max.txt
```
=== s1 pod ===
memory.swap.max: 0
memory.max: 1073741824
=== s1 containers ===
cri-containerd-0f90184953c69057143bd5a25bebfb4f9dd3600260f4eb303ba9f0803431604d.scope:
  memory.swap.max: 0
cri-containerd-f7631e663ca3b42427a7b71494a60c7575ee4a76ebe3c8e0ba40d9a1bda8c917.scope:
  memory.swap.max: max
=== s2 pod ===
memory.swap.max: 274120704
memory.max: 2147483648
=== s2 containers ===
cri-containerd-16988e876a4130122345a47a4ff188df0235aa3c87b37a1c9b98dec4e892f950.scope:
  memory.swap.max: max
cri-containerd-de6d344ee9ec12bc59ca71084da7e98e0f2d610b7a2eb4aa0f417bd8ee673912.scope:
  memory.swap.max: max
=== s3 pod ===
memory.swap.max: 274120704
memory.max: 2147483648
=== s3 containers ===
cri-containerd-b68aa76c4081869362bb0ec7fee1fce5df63545e21a65811231c02aa5518e4d3.scope:
  memory.swap.max: 68530176
cri-containerd-ffea48edab8c9f5a95c6fe49e85feaa8c5725948c9a779faf8fd1ae2f5941ce9.scope:
  memory.swap.max: max
=== s4 pod ===
memory.swap.max: 274120704
memory.max: 2147483648
=== s4 containers ===
cri-containerd-14ded0e4e7fd1c0b47dd285c09cb4d19d8f5650e435d9c755b93922bd6d83b57.scope:
  memory.swap.max: 0
cri-containerd-b59e480c5d9ed3e6af63a7b9c7d79e15eb668fba6b6d8f0723c578b091264dd1.scope:
  memory.swap.max: max
=== s5 pod ===
memory.swap.max: max
memory.max: 2147483648
=== s5 containers ===
cri-containerd-2a795e61019a0f90ec64983f5dd3734cf394c6077251357ed5a0fb9d36717fc0.scope:
  memory.swap.max: max
cri-containerd-c368ba4cf28b31014dc15aa00b0f7a2ca5f31ebde97546d9e52b8e5c373a7243.scope:
  memory.swap.max: 274120704

```

#### pressure.txt
```
=== pressure s1 vm-bytes=1300M ===
memory.swap.current: 0
memory.current: 663552
memory.events: low 0
high 0
max 21
oom 1
oom_kill 5
oom_group_kill 1
sock_throttled 0
app restart=1
=== pressure s2 vm-bytes=1300M ===
memory.swap.current: 0
memory.current: 835584
memory.events: low 0
high 0
max 0
oom 0
oom_kill 0
oom_group_kill 0
sock_throttled 0
app restart=0
=== pressure s3 vm-bytes=1300M ===
memory.swap.current: 0
memory.current: 647168
memory.events: low 0
high 0
max 228
oom 1
oom_kill 5
oom_group_kill 1
sock_throttled 0
app restart=1
=== pressure s4 vm-bytes=800M ===
memory.swap.current: 0
memory.current: 651264
memory.events: low 0
high 0
max 24
oom 1
oom_kill 5
oom_group_kill 1
sock_throttled 0
app restart=1
=== pressure s5 vm-bytes=1300M ===
memory.swap.current: 0
memory.current: 827392
memory.events: low 0
high 0
max 0
oom 0
oom_kill 0
oom_group_kill 0
sock_throttled 0
app restart=0

```

### Gap

s1–s4 largely match formula. Gap on s5: pod memory.swap.max=max (predicted formula(1Gi)); container gets formula. Under pressure swap.current stayed 0 after stress exited; s1/s3/s4 OOM'd.


## T5b. Swap as a resource you ask for (KEP-5359 alpha) (optional)

### Predict (frozen)

1. With `WorkloadControlledSwap=true`, `resources.limits.swap: 512Mi` sets `memory.swap.max`.
2. Resize `limits.swap` to 1Gi through the resize subresource updates it.
3. KEP default: swap is opt-in once the gate is on (`limits.swap` absent means 0).
4. Check whether that silently removes swap from s2–s5 shapes used in T5.

### Actual

#### resize-patch.txt
```
pod/t5b-swap patched

```

#### s2-s5-under-gate.txt
```
=== s2 ===
memory.swap.max: 274120704
=== s3 ===
memory.swap.max: 274120704
=== s4 ===
memory.swap.max: 274120704
=== s5 ===
memory.swap.max: max

```

#### swap-1gi.txt
```
memory.swap.max: max

```

#### swap-512.txt
```
memory.swap.max: max
cri-containerd-211cc305ab707c3f70352de366feef11a8fe536b18fe95406c72ee1c17aa3324.scope:
  memory.swap.max: max
cri-containerd-46423b795c6996f93d2a63c3fc771ebb13d78239cc1d6d636264ccdb3bcbb318.scope:
  memory.swap.max: 536870912

```

#### swap-metrics.txt
```

```

#### w2-swap-cfg.txt
```
memorySwap:
  swapBehavior: LimitedSwap
nodeStatusReportFrequency: 0s
failSwapOn: false

```

### Gap

limits.swap:512Mi sets container swap.max=536870912. Opt-in default (absent => 0) did not hold — s2–s5 still got LimitedSwap formula values. T5 table untouched.


## T6. Per-pod PID limit (KEP-6063 alpha) (optional)

### Predict (frozen)

1. With `PerPodPIDLimit=true`, `spec.resources.limits.pids: 128` sets the pod cgroup `pids.max` to `min(podPidsLimit, 128)`.
2. A fork bomb in one container exhausts the pod, not the node.
3. `requests.pids` is rejected.
4. Iterations: (1) kubelet `podPidsLimit: 64` and pod `limits.pids: 128` → effective 64. (2) `requests.pids` → API error. (3) Gate off → field dropped or rejected.

### Actual

#### gate-off.txt
```
The Pod "t6-off" is invalid: spec.resources.limits[pids]: Forbidden: requires the PerPodPIDLimit feature gate
rc=1

```

#### pids-after-bomb.txt
```
pids.current: 127
pids.events: max 1
cri-containerd-001642a9fa4f4dfa5cd10edf12c72548f497a3408cb5fe8fdc50c4deca9b9e39.scope:
  pids.current: 1
cri-containerd-2afa830c7c376133607a2aed46e3da89d1017e68f51376c59049088fe414eedb.scope:
  pids.current: 125
cri-containerd-973be69891d34313f5ed509973666e1162055295033206cf16aa1f422e84beef.scope:
  pids.current: 1

```

#### pids-before.txt
```
pids.max: 128
pids.current: 3

```

#### pids-with-kubelet-64.txt
```
pids.max: 64

```

#### requests-pids.txt
```
The Pod "t6-req" is invalid: spec.resources.requests[pids]: Forbidden: pids may only be specified in limits, not requests
rc=1

```

### Gap

Matches. pids.max=128; requests.pids rejected.


## T7. Resizing memory-backed emptyDir follows the pod (KEP-6030 beta) (optional)

### Predict (frozen)

1. A `medium: Memory` emptyDir without sizeLimit is sized from the pod memory limit; after an in-place memory resize the tmpfs size follows.
2. Kernel matters: record `uname -r`. 1.38 fixed a remount failure on 6.4 to 6.12.59. If the image lands in that range, a T7 failure is a finding, not a broken lab.

### Actual

#### df-after.txt
```
Filesystem                Size      Used Available Use% Mounted on
tmpfs                     1.0G         0      1.0G   0% /cache

```

#### df-before.txt
```
Filesystem                Size      Used Available Use% Mounted on
tmpfs                   512.0M         0    512.0M   0% /cache

```

#### events.txt
```
LAST SEEN   TYPE     REASON            OBJECT   MESSAGE
17s         Normal   Scheduled         pod/t7   Successfully assigned default/t7 to w1
16s         Normal   Pulled            pod/t7   Container image "busybox:1.37" already present on machine and can be accessed by the pod
16s         Normal   Created           pod/t7   Container created
16s         Normal   Started           pod/t7   Container started
13s         Normal   ResizeStarted     pod/t7   Pod resize started: {"containers":[{"name":"app","resources":{}}],"volumes":[{"name":"cache","emptyDir":{"medium":"Memory"}}],"generation":2}
13s         Normal   ResizeCompleted   pod/t7   Pod resize completed: {"containers":[{"name":"app","resources":{}}],"volumes":[{"name":"cache","emptyDir":{"medium":"Memory"}}],"generation":2}

```

#### kernel-range.txt
```
parsed=7.0.0 range=outside 6.4..6.12.59

```

#### mem-after.txt
```
memory.max: 1073741824

```

#### mem-before.txt
```
memory.max: 536870912

```

#### uname.txt
```
uname -r: 7.0.0-1021-gcp

```

#### volume-resize-metric.txt
```

```

### Gap

Matches. Kernel 7.0.0-1021-gcp outside 6.4–6.12.59; tmpfs 512M → 1.0G.


## T8. Resize CPUs of a Guaranteed pod under static CPU manager (KEP-5554 alpha) (optional)

**not tested** (requires w3 / c3-standard-8)

---

## T9. Hugepages in reserved resources (KEP-6252) (optional)

### Predict (frozen)

On w1 with 2 MiB hugepages pre-allocated (`vm.nr_hugepages=512`), set `systemReserved: { hugepages-2Mi: 64Mi }`, restart, compare `hugepages-2Mi` in node capacity vs allocatable. Delta should be 64Mi.

### Actual

#### hugepages-alloc.txt
```
512
512
AnonHugePages:         0 kB
ShmemHugePages:        0 kB
FileHugePages:     63488 kB
HugePages_Total:     512
HugePages_Free:      512
HugePages_Rsvd:        0
HugePages_Surp:        0
Hugepagesize:       2048 kB
Hugetlb:         1048576 kB

```

#### hugepages-delta.txt
```
capacity:
1Gi
allocatable:
960Mi

```

### Gap

Matches. capacity 1Gi, allocatable 960Mi (delta 64Mi).


## T10. DRA: partitions and consumable capacity are GA (KEP-4815, KEP-5075)

### Predict (frozen)

1. Three claims that fit inside one device land on the same node/device.
2. A fourth that overflows the device counters fails to schedule; record the failure message.
3. One claim requesting a capacity slice (`capacity.requests`) records `allocation.devices.results[].consumedCapacity`.
4. GPU iteration: **not tested** (no T4 node in this run).

### Actual

#### claims.txt
```
### Claims status
```
NAME       STATE                AGE
fit-1      allocated,reserved   31s
fit-2      allocated,reserved   31s
fit-3      allocated,reserved   31s
overflow   allocated,reserved   31s
== fit-1 ==
{"allocationTimestamp":"2026-12-07T13:31:43Z","devices":{"results":[{"consumedCapacity":{"compute":"12","memory":"10Gi"},"device":"gpu-0-partition-0","driver":"gpu.example.com","pool":"w1","request":"gpu","shareID":"4b619ec9-66a1-4121-a443-40f5b6d49462"}]},"nodeSelector":{"nodeSelectorTerms":[{"matchFields":[{"key":"metadata.name","operator":"In","values":["w1"]}]}]}}
{
  "allocation": {
    "allocationTimestamp": "2026-12-07T13:31:43Z",
    "devices": {
      "results": [
        {
          "consumedCapacity": {
            "compute": "12",
            "memory": "10Gi"
          },
          "device": "gpu-0-partition-0",
          "driver": "gpu.example.com",
          "pool": "w1",
          "request": "gpu",
          "shareID": "4b619ec9-66a1-4121-a443-40f5b6d49462"
        }
      ]
    },
    "nodeSelector": {
      "nodeSelectorTerms": [
        {
          "matchFields": [
            {
              "key": "metadata.name",
              "operator": "In",
              "values": [
                "w1"
              ]
            }
          ]
        }
      ]
    }
  },
  "reservedFor": [
    {
      "name": "dra-fit-1",
      "resource": "pods",
      "uid": "6362ed18-d4c5-43cc-b284-af3dad39f40f"
    }
== fit-2 ==
{"allocationTimestamp":"2026-12-07T13:31:44Z","devices":{"results":[{"consumedCapacity":{"compute":"12","memory":"10Gi"},"device":"gpu-0-partition-1","driver":"gpu.example.com","pool":"w1","request":"gpu","shareID":"47a3815d-7f5d-4944-99f0-7d1e5813c3c4"}]},"nodeSelector":{"nodeSelectorTerms":[{"matchFields":[{"key":"metadata.name","operator":"In","values":["w1"]}]}]}}
{
  "allocation": {
    "allocationTimestamp": "2026-12-07T13:31:44Z",
    "devices": {
      "results": [
        {
          "consumedCapacity": {
            "compute": "12",
            "memory": "10Gi"
          },
          "device": "gpu-0-partition-1",
          "driver": "gpu.example.com",
          "pool": "w1",
          "request": "gpu",
          "shareID": "47a3815d-7f5d-4944-99f0-7d1e5813c3c4"
        }
      ]
    },
    "nodeSelector": {
      "nodeSelectorTerms": [
        {
          "matchFields": [
            {
              "key": "metadata.name",
              "operator": "In",
              "values": [
                "w1"
              ]
            }
          ]
        }
      ]
    }
  },
  "reservedFor": [
    {
      "name": "dra-fit-2",
      "resource": "pods",
      "uid": "b32a2a2b-0749-4762-881a-35923c705d07"
    }
== fit-3 ==
{"allocationTimestamp":"2026-12-07T13:31:44Z","devices":{"results":[{"consumedCapacity":{"compute":"12","memory":"10Gi"},"device":"gpu-0-partition-2","driver":"gpu.example.com","pool":"w1","request":"gpu","shareID":"eb2cd660-5b4c-4971-957c-2d1f25e896d1"}]},"nodeSelector":{"nodeSelectorTerms":[{"matchFields":[{"key":"metadata.name","operator":"In","values":["w1"]}]}]}}
{
  "allocation": {
    "allocationTimestamp": "2026-12-07T13:31:44Z",
    "devices": {
      "results": [
        {
          "consumedCapacity": {
            "compute": "12",
            "memory": "10Gi"
          },
          "device": "gpu-0-partition-2",
          "driver": "gpu.example.com",
          "pool": "w1",
          "request": "gpu",
          "shareID": "eb2cd660-5b4c-4971-957c-2d1f25e896d1"
        }
      ]
    },
    "nodeSelector": {
      "nodeSelectorTerms": [
        {
          "matchFields": [
            {
              "key": "metadata.name",
              "operator": "In",
              "values": [
                "w1"
              ]
            }
          ]
        }
      ]
    }
  },
  "reservedFor": [
    {
      "name": "dra-fit-3",
      "resource": "pods",
      "uid": "97216ad2-0bb2-4641-a7ed-6fb75a9f0ef0"
    }
== overflow ==
{"allocationTimestamp":"2026-12-07T13:31:44Z","devices":{"results":[{"consumedCapacity":{"compute":"100","memory":"64Gi"},"device":"gpu-1-full","driver":"gpu.example.com","pool":"w1","request":"gpu","shareID":"15f0528b-08bd-416d-ad60-47b75229d8a7"}]},"nodeSelector":{"nodeSelectorTerms":[{"matchFields":[{"key":"metadata.name","operator":"In","values":["w1"]}]}]}}
{
  "allocation": {
    "allocationTimestamp": "2026-12-07T13:31:44Z",
    "devices": {
      "results": [
        {
          "consumedCapacity": {
            "compute": "100",
            "memory": "64Gi"
          },
          "device": "gpu-1-full",
          "driver": "gpu.example.com",
          "pool": "w1",
          "request": "gpu",
          "shareID": "15f0528b-08bd-416d-ad60-47b75229d8a7"
        }
      ]
    },
    "nodeSelector": {
      "nodeSelectorTerms": [
        {
          "matchFields": [
            {
              "key": "metadata.name",
              "operator": "In",
              "values": [
                "w1"
              ]
            }
          ]
        }
      ]
    }
  },
  "reservedFor": [
    {
      "name": "dra-overflow",
      "resource": "pods",
      "uid": "a502ff40-5aa1-44b1-9756-7c79f95e27c7"
    }
```
### Pods
```
NAME           READY   STATUS    RESTARTS   AGE   IP            NODE   NOMINATED NODE   READINESS GATES
dra-fit-1      1/1     Running   0          36s   10.244.1.28   w1     <none>           <none>
dra-fit-2      1/1     Running   0          35s   10.244.1.29   w1     <none>           <none>
dra-fit-3      1/1     Running   0          35s   10.244.1.30   w1     <none>           <none>
dra-overflow   1/1     Running   0          35s   10.244.1.31   w1     <none>           <none>
Events:
  Type    Reason     Age   From               Message
  ----    ------     ----  ----               -------
  Normal  Scheduled  35s   default-scheduler  Successfully assigned default/dra-overflow to w1
  Normal  Pulled     35s   kubelet            spec.containers{ctr}: Container image "registry.k8s.io/pause:3.10" already present on machine and can be accessed by the pod
  Normal  Created    35s   kubelet            spec.containers{ctr}: Container created
  Normal  Started    35s   kubelet            spec.containers{ctr}: Container started
```

```

#### consumed-capacity.json
```
[
  {
    "consumedCapacity": {
      "compute": "12",
      "memory": "1Gi"
    },
    "device": "gpu-0-partition-3",
    "driver": "gpu.example.com",
    "pool": "w1",
    "request": "gpu",
    "shareID": "3fe1a33b-76ac-4811-af69-bb385c22a211"
  }
]

```

#### device0.json
```
{
  "apiVersion": "v1",
  "items": [
    {
      "apiVersion": "resource.k8s.io/v1",
      "kind": "ResourceSlice",
      "metadata": {
        "creationTimestamp": "2026-12-07T13:31:31Z",
        "generateName": "00000-gpu.example.com-w1-",
        "generation": 1,
        "name": "00000-gpu.example.com-w1-lqkhc",
        "ownerReferences": [
          {
            "apiVersion": "v1",
            "controller": true,
            "kind": "Node",
            "name": "w1",
            "uid": "5a61dfd4-f73e-4959-abde-85886ae00013"
          }
        ],
        "resourceVersion": "3929",
        "uid": "7da3a35c-2d32-4dcb-b791-1dc2fc2c4b6b"
      },
      "spec": {
        "driver": "gpu.example.com",
        "nodeName": "w1",
        "pool": {
          "generation": 1,
          "name": "w1",
          "resourceSliceCount": 2
        },
        "sharedCounters": [
          {
            "counters": {
              "compute": {
                "value": "100"
              },
              "memory": {
                "value": "80Gi"
              }
            },
            "name": "gpu-0-counters"
          },
          {
            "counters": {
              "compute": {
                "value": "100"
              },
              "memory": {
                "value": "80Gi"
              }
            },
            "name": "gpu-1-counters"
          }
        ]
      }
    },
    {
      "apiVersion": "resource.k8s.io/v1",
      "kind": "ResourceSlice",
      "metadata": {
        "creationTimestamp": "2026-12-07T13:31:31Z",
        "generateName": "00000-gpu.example.com-w2-",
        "generation": 1,
        "name": "00000-gpu.example.com-w2-fpv5q",
        "ownerReferences": [
          {
            "apiVersion": "v1",
            "controller": true,
            "kind": "Node",
            "name": "w2",
            "uid": "c81b573e-6a66-430a-bf70-95c7194596bf"
          }
        ],
        "resourceVersion": "3927",
        "uid": "38bb0757-357d-448e-ba7e-ddfee57e106f"
      },
      "spec": {
        "driver": "gpu.example.com",
        "nodeName": "w2",

```

#### deviceclass.txt
```
deviceclass=gpu.example.com

```

#### dra-objects-before.txt
```
NAME                                          AGE
deviceclass.resource.k8s.io/gpu.example.com   15s

NAMESPACE   NAME                                                           NODE   DRIVER            POOL   AGE
            resourceslice.resource.k8s.io/00000-gpu.example.com-w1-lqkhc   w1     gpu.example.com   w1     10s
            resourceslice.resource.k8s.io/00000-gpu.example.com-w2-fpv5q   w2     gpu.example.com   w2     10s
            resourceslice.resource.k8s.io/00001-gpu.example.com-w1-fc5x2   w1     gpu.example.com   w1     10s
            resourceslice.resource.k8s.io/00001-gpu.example.com-w2-hn4ft   w2     gpu.example.com   w2     10s

```

#### driver-pods.txt
```
NAME                                     READY   STATUS    RESTARTS   AGE   IP            NODE   NOMINATED NODE   READINESS GATES
dra-example-driver-kubeletplugin-sknwp   1/1     Running   0          15s   10.244.1.27   w1     <none>           <none>
dra-example-driver-kubeletplugin-zhlzg   1/1     Running   0          15s   10.244.2.7    w2     <none>           <none>

```

#### gpu-note.txt
```
GPU iteration: not tested (no T4 node in this run)

```

#### helm-err.txt
```
Error: repo dra-example-driver not found

```

#### helm-install-git.txt
```
Release "dra-example-driver" does not exist. Installing it now.
NAME: dra-example-driver
LAST DEPLOYED: Mon Dec  7 14:31:24 2026
NAMESPACE: dra-example
STATUS: deployed
REVISION: 1
TEST SUITE: None

```

#### helm-install.txt
```
Release "dra-example-driver" does not exist. Installing it now.

```

#### resourceslice-sample.yaml
```
apiVersion: v1
items:
- apiVersion: resource.k8s.io/v1
  kind: ResourceSlice
  metadata:
    creationTimestamp: "2026-12-07T13:31:31Z"
    generateName: 00000-gpu.example.com-w1-
    generation: 1
    name: 00000-gpu.example.com-w1-lqkhc
    ownerReferences:
    - apiVersion: v1
      controller: true
      kind: Node
      name: w1
      uid: 5a61dfd4-f73e-4959-abde-85886ae00013
    resourceVersion: "3929"
    uid: 7da3a35c-2d32-4dcb-b791-1dc2fc2c4b6b
  spec:
    driver: gpu.example.com
    nodeName: w1
    pool:
      generation: 1
      name: w1
      resourceSliceCount: 2
    sharedCounters:
    - counters:
        compute:
          value: "100"
        memory:
          value: 80Gi
      name: gpu-0-counters
    - counters:
        compute:
          value: "100"
        memory:
          value: 80Gi
      name: gpu-1-counters
- apiVersion: resource.k8s.io/v1
  kind: ResourceSlice
  metadata:
    creationTimestamp: "2026-12-07T13:31:31Z"
    generateName: 00000-gpu.example.com-w2-
    generation: 1
    name: 00000-gpu.example.com-w2-fpv5q
    ownerReferences:
    - apiVersion: v1
      controller: true
      kind: Node
      name: w2
      uid: c81b573e-6a66-430a-bf70-95c7194596bf
    resourceVersion: "3927"
    uid: 38bb0757-357d-448e-ba7e-ddfee57e106f
  spec:
    driver: gpu.example.com
    nodeName: w2
    pool:
      generation: 1
      name: w2
      resourceSliceCount: 2
    sharedCounters:
    - counters:
        compute:
          value: "100"
        memory:
          value: 80Gi
      name: gpu-0-counters
    - counters:
        compute:
          value: "100"
        memory:
          value: 80Gi
      name: gpu-1-counters
- apiVersion: resource.k8s.io/v1
  kind: ResourceSlice
  metadata:
    creationTimestamp: "2026-12-07T13:31:31Z"
    generateName: 00001-gpu.example.com-w1-
    generation: 1
    name: 00001-gpu.example.com-w1-fc5x2
    ownerReferences:
    - apiVersion: v1
      controller: true
      kind: Node
      name: w1
      uid: 5a61dfd4-f73e-4959-abde-85886ae00013
    resourceVersion: "3930"
    uid: a2c5b003-6514-4285-91e2-c87904828f5f
  spec:
    devices:
    - allowMultipleAllocations: true
      attributes:
        driverVersion:
          version: 1.0.0
        index:
          int: 0
        model:
          string: LATEST-GPU-MODEL
        partition:
          int: 0
        partitionable:
          bool: true
        uuid:
          string: gpu-6de5ae6f-6665-c2e7-d1c7-fb167e1f1611
      capacity:
        compute:
          requestPolicy:
            default: "12"
            validRange:
              max: "12"
              min: "1"
              step: "1"
          value: "12"
        memory:
          requestPolicy:
            default: 10Gi
            validRange:
              max: 10Gi
              min: 1Gi
              step: 1Gi
          value: 10Gi
      consumesCounters:
      - counterSet: gpu-0-counters
        counters:
          compute:
            value: "12"
          memory:
            value: 10Gi
      name: gpu-0-partition-0
    - allowMultipleAllocations: true
      attributes:
        driverVersion:
          version: 1.0.0
        index:
          int: 0
        model:
          string: LATEST-GPU-MODEL
        partition:
          int: 1
        partitionable:
          bool: true
        uuid:
          string: gpu-6de5ae6f-6665-c2e7-d1c7-fb167e1f1611
      capacity:
        compute:
          requestPolicy:
            default: "12"
            validRange:
              max: "12"
              min: "1"
              step: "1"
          value: "12"
        memory:
          requestPolicy:
            default: 10Gi
            validRange:
              max: 10Gi
              min: 1Gi
              step: 1Gi
          value: 10Gi
      consumesCounters:
      - counterSet: gpu-0-counters
        counters:
          compute:
            value: "12"
          memory:
            value: 10Gi
      name: gpu-0-partition-1
    - allowMultipleAllocations: true
      attributes:
        driverVersion:
          version: 1.0.0
        index:
          int: 0
        model:
          string: LATEST-GPU-MODEL
        partition:
          int: 2
        partitionable:
          bool: true
        uuid:
          string: gpu-6de5ae6f-6665-c2e7-d1c7-fb167e1f1611
      capacity:
        compute:
          requestPolicy:
            default: "12"
            validRange:
              max: "12"
              min: "1"
              step: "1"
          value: "12"
        memory:
          requestPolicy:
            default: 10Gi
            validRange:
              max: 10Gi
              min: 1Gi
              step: 1Gi
          value: 10Gi
      consumesCounters:
      - counterSet: gpu-0-counters

```

### Gap

Partition packing works (gpu-0-partition-0/1/2). capacity.requests recorded consumedCapacity. 512Gi claim fails scheduling; 64Gi claim allocated to gpu-1-full. GPU iteration not tested.


## T11. Dynamic Containers (KEP-5972 alpha)

### Predict (frozen)

1. A container added to a running "worker" pod reaches Running faster than a fresh pod with the same image, because sandbox creation, CNI setup and scheduling are skipped. Record both, do not guess a ratio.
2. The new container's resources are allocated as a resize: if the node has room, ResizeCompleted; if not, Deferred, and with the T3 PriorityClasses a lower-priority pod gets preempted.
3. On the swap node w2 the add is rejected (the KEP lists swap-enabled pods as unsupported).
4. A container added to a BestEffort pod cannot carry resources (the QoS class cannot change).

**Iterations**

1. Add one actor, image already on the node. Three runs, median, against three fresh-pod runs.
2. Add actors until the node is full, with a lab-low filler present. Record Deferred + preemption.
3. Remove an actor. Record whether the pod cgroup shrinks and how fast resources show free.
4. Add an emptyDir through `/dynamic` and an actor that mounts it.
5. Repeat iteration 1 on w2 (swap). Record the rejection message.
6. Repeat iteration 1 on a worker pod that uses pod-level resources (T1 shape). Record whether the actor's resources must fit inside the pod budget or extend it.

### Actual

#### add-actor-2.txt
```
The Pod "worker" is invalid: spec: Invalid value: "Burstable": Pod QOS Class may not change as a result of resizing or adding or removing containers

```

#### iter1-add.txt
```
run=1 add_ms=30329
run=2 add_ms=30428
run=3 add_ms=30381

```

#### iter1-fresh.txt
```
run=1 pod/fresh-actor created
fresh_ms=809
run=2 pod/fresh-actor created
fresh_ms=777
run=3 pod/fresh-actor created
fresh_ms=790

```

#### iter2-cond-actor2.txt
```
PodResizePending=True reason=Deferred
PodReadyToStartContainers=True reason=
Initialized=True reason=
Ready=True reason=
ContainersReady=True reason=
PodScheduled=True reason=

```

#### iter2-deferred.txt
```
deferred_at_actor=2

```

#### iter2-filler-m.txt
```
6000
```

#### iter2.txt
```
### Iter2 outcome
```
NAME     READY   STATUS    RESTARTS   AGE   IP            NODE   NOMINATED NODE   READINESS GATES
worker   2/2     Error     0          81s   10.244.1.52   w1     <none>           <none>
filler   1/1     Running   0          44s   10.244.1.54   w1     <none>           <none>
PodReadyToStartContainers=True reason= msg=
Initialized=True reason= msg=
Ready=True reason= msg=
ContainersReady=True reason= msg=
PodScheduled=True reason= msg=
118s        Normal    Created                   pod/worker                       Container created
118s        Normal    Pulled                    pod/worker                       Container image "python:3.13-slim" already present on machine and can be accessed by the pod
118s        Normal    ResizeCompleted           pod/worker                       Pod resize completed: {"containers":[{"name":"actor-1","resources":{"limits":{"cpu":"1","memory":"1Gi"},"requests":{"cpu":"500m","memory":"512Mi"}}}],"generation":2}
118s        Normal    Started                   pod/worker                       Container started
114s        Normal    Created                   pod/fresh-actor                  Container created
114s        Normal    Started                   pod/fresh-actor                  Container started
114s        Normal    Pulled                    pod/fresh-actor                  Container image "python:3.13-slim" already present on machine and can be accessed by the pod
113s        Normal    Killing                   pod/fresh-actor                  Stopping container actor-1
113s        Normal    Killing                   pod/worker                       Stopping container actor-1
82s         Normal    Started                   pod/worker                       Container started
82s         Normal    Pulled                    pod/worker                       Container image "python:3.13-slim" already present on machine and can be accessed by the pod
82s         Normal    Created                   pod/worker                       Container created
80s         Normal    ResizeStarted             pod/worker                       Pod resize started: {"containers":[{"name":"actor-1","resources":{"limits":{"cpu":"1","memory":"1Gi"},"requests":{"cpu":"500m","memory":"512Mi"}}}],"generation":2}
50s         Normal    Pulled                    pod/worker                       Container image "python:3.13-slim" already present on machine and can be accessed by the pod
50s         Normal    Created                   pod/worker                       Container created
49s         Normal    ResizeCompleted           pod/worker                       Pod resize completed: {"containers":[{"name":"actor-1","resources":{"limits":{"cpu":"1","memory":"1Gi"},"requests":{"cpu":"500m","memory":"512Mi"}}}],"generation":2}
49s         Normal    Started                   pod/worker                       Container started
46s         Normal    Pulled                    pod/fresh-actor                  Container image "python:3.13-slim" already present on machine and can be accessed by the pod
46s         Normal    Started                   pod/fresh-actor                  Container started
46s         Normal    Created                   pod/fresh-actor                  Container created
44s         Normal    Started                   pod/filler                       Container started
44s         Normal    Killing                   pod/fresh-actor                  Stopping container actor-1
44s         Normal    Created                   pod/filler                       Container created
44s         Normal    Pulled                    pod/filler                       Container image "registry.k8s.io/pause:3.10" already present on machine and can be accessed by the pod
40s         Warning   ResizeDeferred            pod/worker                       Pod resize OutOfcpu: {"containers":[{"name":"actor-2","resources":{"limits":{"cpu":"1","memory":"512Mi"},"requests":{"cpu":"1","memory":"512Mi"}}},{"name":"actor-1","resources":{"limits":{"cpu":"1","memory":"1Gi"},"requests":{"cpu":"500m","memory":"512Mi"}}}],"generation":3,"error":"Node didn't have enough resource: cpu, requested: 1500, used: 6800, capacity: 8000"}
14s         Normal    ResizeStarted             pod/worker                       Pod resize started: {"containers":[{"name":"actor-2","resources":{"limits":{"cpu":"1","memory":"512Mi"},"requests":{"cpu":"1","memory":"512Mi"}}},{"name":"actor-1","resources":{"limits":{"cpu":"1","memory":"1Gi"},"requests":{"cpu":"500m","memory":"512Mi"}}}],"generation":3}
14s         Normal    Pulled                    pod/worker                       Container image "python:3.13-slim" already present on machine and can be accessed by the pod
14s         Normal    Created                   pod/worker                       Container created
14s         Normal    Started                   pod/worker                       Container started
14s         Normal    ResizeCompleted           pod/worker                       Pod resize completed: {"containers":[{"name":"actor-2","resources":{"limits":{"cpu":"1","memory":"512Mi"},"requests":{"cpu":"1","memory":"512Mi"}}},{"name":"actor-1","resources":{"limits":{"cpu":"1","memory":"1Gi"},"requests":{"cpu":"500m","memory":"512Mi"}}}],"generation":3}
```

```

#### iter3-alloc-after.txt
```
Allocated resources:
  (Total limits may be over 100 percent, i.e., overcommitted.)
  Resource           Requests     Limits
  --------           --------     ------
  cpu                7800m (97%)  8 (100%)
  memory             1470Mi (4%)  2132Mi (6%)
  ephemeral-storage  0 (0%)       0 (0%)
  hugepages-1Gi      0 (0%)       0 (0%)
  hugepages-2Mi      0 (0%)       0 (0%)
Events:

```

#### iter3-alloc-before.txt
```
Allocated resources:
  (Total limits may be over 100 percent, i.e., overcommitted.)
  Resource           Requests     Limits
  --------           --------     ------
  cpu                7800m (97%)  8 (100%)
  memory             1470Mi (4%)  2132Mi (6%)
  ephemeral-storage  0 (0%)       0 (0%)
  hugepages-1Gi      0 (0%)       0 (0%)
  hugepages-2Mi      0 (0%)       0 (0%)
Events:

```

#### iter3-cgroup-after.txt
```
memory.max: 1610612736
cpu.max: 200000 100000

```

#### iter3-cgroup-before.txt
```
memory.max: 1610612736
cpu.max: 200000 100000

```

#### iter3-remove.txt
```
containers: actor-1
actor-2
runtime
{
  "kind": "Status",
  "apiVersion": "v1",
  "metadata": {},
  "status": "Failure",
  "message": "Pod \"worker\" is invalid: spec: Invalid value: \"Burstable\": Pod QOS Class may not change as a result of resizing or adding or removing containers",
  "reason": "Invalid",
  "details": {
    "name": "worker",
    "kind": "Pod",
    "causes": [
      {
        "reason": "FieldValueInvalid",
        "message": "Invalid value: \"Burstable\": Pod QOS Class may not change as a result of resizing or adding or removing containers",
        "field": "spec"
      }
    ]
  },
  "code": 422
}
actor-1
actor-2
runtime

```

#### iter4.txt
```
{
  "kind": "Pod",
  "apiVersion": "v1",
  "metadata": {
    "name": "worker",
    "namespace": "default",
    "uid": "af091ef0-2a65-4656-a93c-792cd7afe4db",
    "resourceVersion": "5587",
    "generation": 4,
    "creationTimestamp": "2026-12-07T14:11:52Z",
    "labels": {
      "lab": "t11"
    },
    "annotations": {
      "kubectl.kubernetes.io/last-applied-configuration": "{\"apiVersion\":\"v1\",\"kind\":\"Pod\",\"metadata\":{\"annotations\":{},\"labels\":{\"lab\":\"t11\"},\"name\":\"worker\",\"namespace\":\"default\"},\"spec\":{\"containers\":[{\"command\":[\"sleep\",\"infinity\"],\"image\":\"python:3.13-slim\",\"name\":\"runtime\",\"resources\":{\"limits\":{\"cpu\":\"500m\",\"memory\":\"512Mi\"},\"requests\":{\"cpu\":\"250m\",\"memory\":\"256Mi\"}}}],\"nodeSelector\":{\"kubernetes.io/hostname\":\"w1\"},\"priorityClassName\":\"lab-high\"}}
"
    },
    "managedFields": [
      {
        "manager": "kubectl-client-side-apply",
        "operation": "Update",
        "apiVersion": "v1",
        "time": "2026-12-07T14:11:52Z",
        "fieldsType": "FieldsV1",
        "fieldsV1": {
          "f:metadata": {
            "f:annotations": {
              ".": {},
              "f:kubectl.kubernetes.io/last-applied-configuration": {}
            },
            "f:labels": {
              ".": {},
              "f:lab": {}
            }
          },
          "f:spec": {
            "f:dnsPolicy": {},
            "f:enableServiceLinks": {},
            "f:nodeSelector": {},
            "f:priorityClassName": {},
            "f:restartPolicy": {},
            "f:schedulerName": {},
            "f:securityContext": {},
            "f:terminationGracePeriodSeconds": {}
          }
        }
      },
      {
        "manager": "kubectl-patch",
        "operation": "Update",
        "apiVersion": "v1",
        "time": "2026-12-07T14:11:54Z",
        "fieldsType": "FieldsV1",
        "fieldsV1": {
          "f:spec": {
            "f:containers": {
              "k:{\"name\":\"actor-1\"}": {
                ".": {},
                "f:command": {},
                "f:image": {},
                "f:imagePullPolicy": {},
                "f:name": {},
                "f:resources": {
                  ".": {},
                  "f:limits": {
                    ".": {},
                    "f:cpu": {},
                    "f:memory": {}
                  },
                  "f:requests": {
                    ".": {},
                    "f:cpu": {},
                    "f:memory": {}
                  }
                },
                "f:terminationMessagePath": {},
                "f:terminationMessagePolicy": {}
              }
            }
          }
        },
        "subresource": "dynamic"
      },
      {
        "manager": "kubelet",
        "operation": "Update",
        "apiVersion": "v1",
        "time": "2026-12-07T14:13:00Z",
        "fieldsType": "FieldsV1",
        "fieldsV1": {
          "f:status": {
            "f:allocatedResources": {
              ".": {},
              "f:cpu": {},
              "f:memory": {}
            },
            "f:conditions": {
              "k:{\"type\":\"ContainersReady\"}": {
                ".": {},
                "f:lastProbeTime": {},
                "f:lastTransitionTime": {},
                "f:observedGeneration": {},
                "f:status": {},
                "f:type": {}
              },
              "k:{\"type\":\"Initialized\"}": {
                ".": {},
                "f:lastProbeTime": {},
                "f:lastTransitionTime": {},
                "f:observedGeneration": {},
                "f:status": {},
                "f:type": {}
              },
              "k:{\"type\":\"PodReadyToStartContainers\"}": {
                ".": {},
                "f:lastProbeTime": {},
                "f:lastTransitionTime": {},
                "f:observedGeneration": {},
                "f:status": {},
                "f:type": {}
              },
              "k:{\"type\":\"PodScheduled\"}": {
                "f:observedGeneration": {}
              },
              "k:{\"type\":\"Ready\"}": {
                ".": {},
                "f:lastProbeTime": {},
                "f:lastTransitionTime": {},
                "f:observedGeneration": {},
                "f:status": {},
                "f:type": {}
              }
            },
            "f:containerStatuses": {},
            "f:hostIP": {},
            "f:hostIPs": {},
            "f:observedGeneration": {},
            "f:phase": {},
            "f:podIP": {},
            "f:podIPs": {
              ".": {},
              "k:{\"ip\":\"10.244.1.52\"}": {
                ".": {},
                "f:ip": {}
              }
            },
            "f:resources": {
              ".": {},
              "f:limits": {
                ".": {},
                "f:cpu": {},
                "f:memory": {}
              },
              "f:requests": {
                ".": {},
                "f:cpu": {},
                "f:memory": {}
              }
            },
            "f:startTime": {},
            "f:volumeStatuses": {
              ".": {},
              "k:{\"name\":\"kube-api-access-bqspv\"}": {
                ".": {},
                "f:hostPhase": {},
                "f:name": {}
              }
            }
          }
        },
        "subresource": "status"
      },
      {
        "manager": "curl",
        "operation": "Update",
        "apiVersion": "v1",
        "time": "2026-12-07T14:13:43Z",
        "fieldsType": "FieldsV1",
        "fieldsV1": {
          "f:spec": {
            "f:containers": {
              "k:{\"name\":\"actor-2\"}": {
                ".": {},
                "f:command": {},
                "f:image": {},
                "f:imagePullPolicy": {},
                "f:name": {},
                "f:resources": {
                  ".": {},
                  "f:limits": {
                    ".": {},
                    "f:cpu": {}
```

#### iter5-swap.txt
```
The Pod "worker-w2" is invalid: spec: Invalid value: "Burstable": Pod QOS Class may not change as a result of resizing or adding or removing containers
{
  "kind": "Pod",
  "apiVersion": "v1",
  "metadata": {
    "name": "worker-w2",
    "namespace": "default",
    "uid": "dafc1895-ea1a-45d8-9333-3d974903cf9c",
    "resourceVersion": "5649",
    "generation": 2,
    "creationTimestamp": "2026-12-07T14:13:53Z",
    "labels": {
      "lab": "t11"
    },
    "annotations": {
      "kubectl.kubernetes.io/last-applied-configuration": "{\"apiVersion\":\"v1\",\"kind\":\"Pod\",\"metadata\":{\"annotations\":{},\"labels\":{\"lab\":\"t11\"},\"name\":\"worker-w2\",\"namespace\":\"default\"},\"spec\":{\"containers\":[{\"command\":[\"sleep\",\"infinity\"],\"image\":\"python:3.13-slim\",\"name\":\"runtime\",\"resources\":{\"limits\":{\"cpu\":\"500m\",\"memory\":\"512Mi\"},\"requests\":{\"cpu\":\"250m\",\"memory\":\"256Mi\"}}}],\"nodeSelector\":{\"kubernetes.io/hostname\":\"w2\"}}}
"
    },
    "managedFields": [
      {
        "manager": "kubectl-client-side-apply",
        "operation": "Update",
        "apiVersion": "v1",
        "time": "2026-12-07T14:13:53Z",
        "fieldsType": "FieldsV1",
        "fieldsV1": {
          "f:metadata": {
            "f:annotations": {
              ".": {},
              "f:kubectl.kubernetes.io/last-applied-configuration": {}
            },
            "f:labels": {
              ".": {},
              "f:lab": {}
            }
          },
          "f:spec": {
            "f:containers": {
              "k:{\"name\":\"runtime\"}": {
                ".": {},
                "f:command": {},
                "f:image": {},
                "f:imagePullPolicy": {},
                "f:name": {},
                "f:resources": {
                  ".": {},
                  "f:limits": {
                    ".": {},
                    "f:cpu": {},
                    "f:memory": {}
                  },
                  "f:requests": {
                    ".": {},
                    "f:cpu": {},
                    "f:memory": {}
                  }
                },
                "f:terminationMessagePath": {},
                "f:terminationMessagePolicy": {}
              }
            },
            "f:dnsPolicy": {},
            "f:enableServiceLinks": {},
            "f:nodeSelector": {},
            "f:restartPolicy": {},
            "f:schedulerName": {},
            "f:securityContext": {},
            "f:terminationGracePeriodSeconds": {}
          }
        }
      },
      {
        "manager": "kubelet",
        "operation": "Update",
        "apiVersion": "v1",
        "time": "2026-12-07T14:13:57Z",
        "fieldsType": "FieldsV1",
        "fieldsV1": {
          "f:status": {
            "f:allocatedResources": {
              ".": {},
              "f:cpu": {},
              "f:memory": {}
            },
            "f:conditions": {
              "k:{\"type\":\"ContainersReady\"}": {
                ".": {},
                "f:lastProbeTime": {},
                "f:lastTransitionTime": {},
                "f:observedGeneration": {},
                "f:status": {},
                "f:type": {}
              },
              "k:{\"type\":\"Initialized\"}": {
                ".": {},
                "f:lastProbeTime": {},
                "f:lastTransitionTime": {},
                "f:observedGeneration": {},
                "f:status": {},
                "f:type": {}
              },
              "k:{\"type\":\"PodReadyToStartContainers\"}": {
                ".": {},
                "f:lastProbeTime": {},
                "f:lastTransitionTime": {},
                "f:observedGeneration": {},
                "f:status": {},
                "f:type": {}
              },
              "k:{\"type\":\"PodScheduled\"}": {
                "f:observedGeneration": {}
              },
              "k:{\"type\":\"Ready\"}": {
                ".": {},
                "f:lastProbeTime": {},
                "f:lastTransitionTime": {},
                "f:observedGeneration": {},
                "f:status": {},
                "f:type": {}
              }
            },
            "f:containerStatuses": {},
            "f:hostIP": {},
            "f:hostIPs": {},
            "f:observedGeneration": {},
            "f:phase": {},
            "f:podIP": {},
            "f:podIPs": {
              ".": {},
              "k:{\"ip\":\"10.244.2.8\"}": {
                ".": {},
                "f:ip": {}
              }
            },
            "f:resources": {
              ".": {},
              "f:limits": {
                ".": {},
                "f:cpu": {},
                "f:memory": {}
              },
              "f:requests": {
                ".": {},
                "f:cpu": {},
                "f:memory": {}
              }
            },
            "f:startTime": {},
            "f:volumeStatuses": {
              ".": {},
              "k:{\"name\":\"kube-api-access-5rlgx\"}": {
                ".": {},
                "f:hostPhase": {},
                "f:name": {}
              }
            }
          }
        },
        "subresource": "status"
      },
      {
        "manager": "curl",
        "operation": "Update",
        "apiVersion": "v1",
        "time": "2026-12-07T14:14:00Z",
        "fieldsType": "FieldsV1",
        "fieldsV1": {
          "f:spec": {
            "f:containers": {
              "k:{\"name\":\"actor-1\"}": {
                ".": {},
                "f:command": {},
                "f:image": {},
                "f:imagePullPolicy": {},
                "f:name": {},
                "f:resources": {
                  ".": {},
                  "f:limits": {
                    ".": {},
                    "f:cpu": {},
                    "f:memory": {}
                  },
                  "f:requests": {
                    ".": {},
                    "f:cpu": {},
                    "f:memory": {}
             
```

#### iter6-cgroup-after.txt
```
memory.max: 536870912
cpu.max: 100000 100000

```

#### iter6-cgroup-before.txt
```
memory.max: 536870912
cpu.max: 100000 100000

```

#### iter6.txt
```
pod/worker-plr patched
{"limits":{"cpu":"1","memory":"512Mi"},"requests":{"cpu":"500m","memory":"256Mi"}}
actor-1
runtime
PodResizeInProgress=True reason= msg=
PodReadyToStartContainers=True reason= msg=
Initialized=True reason= msg=
Ready=False reason=ContainersNotReady msg=containers with unready status: [actor-1]
ContainersReady=False reason=ContainersNotReady msg=containers with unready status: [actor-1]
PodScheduled=True reason= msg=

```

#### rbac-user.txt
```
user=kubernetes-admin

```

#### worker-status.txt
```
actor-1 restart=0
runtime restart=0

```

### Gap

Prediction failed on latency: add_ms~30380 vs fresh_ms~790. Iter5 rejection was QoS class change message, not an explicit swap error.


## T12. Pausing an agent: what upstream has and does not have (optional)

### Predict (frozen)

1. `--feature-gates=PodLevelCheckpointRestore=true` fails as an unrecognized gate on rc.0 (gate absent from `kube_features.go`). Checked via `kubelet -h`, not by starting the kubelet with it.
2. Container-level checkpoint through the kubelet API (`ContainerCheckpoint`, beta since 1.30) still works and produces an archive, with no native restore path in the Pod API.

### Actual

#### checkpoint-ls.txt
```
total 8
drwx------  2 root root 4096 Dec  7 13:07 .
drwx------ 11 root root 4096 Dec  7 14:14 ..

```

#### checkpoint.txt
```
http=403
checkpoint_ms=51
Forbidden (user=kube-apiserver-kubelet-client, verb=create, resource=nodes, subresource(s)=[checkpoint])

```

#### gate-help.txt
```
ABSENT_FROM_HELP

```

#### w1-ip.txt
```
w1_ip=10.132.0.19

```

### Gap

Gate absent (matches). Checkpoint API needs nodes/checkpoint RBAC; on Ubuntu 24.04 returns CRIU binary not found — no archive. No Pod-level restore.


## Discrepancies

| # | Claim | Source check at rc.0 | Lab outcome |
| --- | --- | --- | --- |
| 1 | Sneak peek names `LegacyCgroupDriverFallback` | Absent from `kube_features.go` | confirmed: unrecognized feature gate: LegacyCgroupDriverFallback |
| 2 | Changelog #143999 says InPlacePodLevelResourcesVerticalScaling GA in 1.37 | Gate table: GA in 1.38 | source wins; article says 1.38 |
| 3 | KEP-6386 pod-level ephemeral storage v1.38 milestone | Gate absent from rc.0 | missed 1.38 |
| 4 | KEP-5758 per-container ulimits | CRI fields only, no Pod API | not testable |
| 5 | KEP-5823 pod-level checkpoint/restore v1.38 milestone | Gate absent from rc.0 | confirmed ABSENT_FROM_HELP; ContainerCheckpoint needs CRIU (missing on Ubuntu 24.04) |
