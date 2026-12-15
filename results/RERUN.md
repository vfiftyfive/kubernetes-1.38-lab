# Rerun session (REVIEW.md iteration plan)

Same cluster shape as the rc.0 run: kubeadm v1.38.0-rc.0, europe-west1-b, containerd 2.1.9. Recreated 2026-12-07 evening. Poll interval 50 ms from `cp`. T3 filler pods used `terminationGracePeriodSeconds: 1`.

## What this rerun changes

Strategic merge does not kill the existing container. `runtime` restartCount stayed 0 on the single add, on the delete, on the preempting add, on the swap node, and on all 10 timing adds. The ~30 s figure from the first run was the JSON merge patch replacing the container list. Not an rc.0 bug.

A dynamic add is faster than a fresh pod once the patch is strategic: add median 302.5 ms, fresh median 930.5 ms (n=10, image already on the node).

Iter2, with no leftover pod: ResizeDeferred (requested 3250, used 6600, capacity 8000), then `Preempted by pod 0d7444a9-...` (the worker), then ResizeCompleted. Preemption did the work.

Iter3 `$patch: delete` stopped actor-1 with exit 0. runtime stayed up.

Iter5 on w2 (LimitedSwap): the add was accepted and ResizeCompleted. The earlier QoS rejection was the merge patch, not swap.

Iter6: an actor inside the pod budget does not grow the pod cgroup (memory.max stayed 536870912, cpu.max 100000 100000). An actor above the budget is rejected: `must be less than or equal to pod limits`.

T3 mixed: both hi-a and hi-b reached cpu=3 in every run, because hi-a's preemption freed the node. "first=" is whose status.resources flipped first. The Preempted events name hi-a.

## T2 grow (status.resources only, 50 ms poll)

n=10, median 203.5 ms, min 199, max 219
raw: [199, 201, 201, 203, 203, 204, 204, 205, 205, 219]

## T3 default preemption

victim n=10, median 88 ms, min 85, max 90
raw: [85, 86, 86, 88, 88, 88, 88, 89, 90, 90]

done n=10, median 297.5 ms, min 294, max 303
raw: [294, 295, 296, 297, 297, 298, 299, 301, 301, 303]

## T3 mixed (who finished first)

```
run=1 filler_m=5500 first=hi-b ms=309
run=2 filler_m=5500 first=hi-a ms=325
run=3 filler_m=5500 first=hi-a ms=316
run=4 filler_m=5500 first=hi-a ms=584
run=5 filler_m=5500 first=hi-a ms=323
```

## T1 OOM victim

```
run=1
agent restart=1 exit=137 reason=OOMKilled
app restart=0 exit= reason=
run=2
agent restart=1 exit=137 reason=OOMKilled
app restart=0 exit= reason=
run=3
agent restart=1 exit=137 reason=OOMKilled
app restart=0 exit= reason=
```

## T11 strategic-merge check

### t11-iter1.txt
```
=== t11-iter1 containers ===
actor-1 restart=0 ready=true state={"running":{"startedAt":"2026-12-07T20:24:36Z"}} last={}
runtime restart=0 ready=true state={"running":{"startedAt":"2026-12-07T20:24:35Z"}} last={}
=== t11-iter1 kubelet ===
Dec 07 20:24:25 w1 kubelet[23359]:         containerLogMaxWorkers: 1
Dec 07 20:24:25 w1 kubelet[23359]: I1207 20:24:25.931795   23359 container_log_manager.go:149] "Initializing container log rotate workers" workers=1 monitorPeriod="10s"
Dec 07 20:24:35 w1 kubelet[23359]: I1207 20:24:35.443927   23359 reconciler_common.go:378] "operationExecutor.VerifyControllerAttachedVolume started for volume \"kube-api-access-7g4hx\" (UniqueName: \"kubernetes.io/projected/c49e8daa-603a-4cc3-8c4d-fe63e2647a91-kube-api-access-7g4hx\") pod \"worker\" (UID: \"c49e8daa-603a-4cc3-8c4d-fe63e2647a91\") " pod="default/worker"
Dec 07 20:24:36 w1 kubelet[23359]: I1207 20:24:36.214162   23359 pod_startup_latency_tracker.go:145] "Observed pod startup duration" pod="default/worker" podStartSLOduration=1.214146191 podStartE2EDuration="1.214146191s" totalImagesPullingTime="0s" totalInitContainerRuntime="0s" isStatefulPod=false podCreationTimestamp="2026-12-07 20:24:35 +0000 UTC" imagePullSessionsCount=0 imagePullSessionsStartsCount=0 observedRunningTime="2026-12-07 20:24:35.953652318 +0000 UTC m=+10.142400288" watchObservedRunningTime="2026-12-07 20:24:36.214146191 +0000 UTC m=+10.402894151"
pod/worker patched
patch_rc=0

```

### t11-iter2.txt
```
=== iter2 ===
pod/worker patched
patch_rc=0
actor-big restart=0 ready=true state={"running":{"startedAt":"2026-12-07T20:25:00Z"}} last={}
runtime restart=0 ready=true state={"running":{"startedAt":"2026-12-07T20:24:58Z"}} last={}
filler gone
PodReadyToStartContainers=True reason= msg=
Initialized=True reason= msg=
Ready=True reason= msg=
ContainersReady=True reason= msg=
PodScheduled=True reason= msg=
43s         Normal    Created            pod/worker   Container created
43s         Normal    Started            pod/worker   Container started
43s         Normal    ResizeCompleted    pod/worker   Pod resize completed: {"containers":[{"name":"actor-1","resources":{"limits":{"cpu":"1","memory":"1Gi"},"requests":{"cpu":"500m","memory":"512Mi"}}},{"name":"runtime","resources":{"limits":{"cpu":"500m","memory":"512Mi"},"requests":{"cpu":"250m","memory":"256Mi"}}}],"generation":2}
33s         Normal    ResizeCompleted    pod/worker   Pod resize completed: {"containers":[{"name":"runtime","resources":{"limits":{"cpu":"500m","memory":"512Mi"},"requests":{"cpu":"250m","memory":"256Mi"}}}],"generation":3}
33s         Normal    ResizeStarted      pod/worker   Pod resize started: {"containers":[{"name":"runtime","resources":{"limits":{"cpu":"500m","memory":"512Mi"},"requests":{"cpu":"250m","memory":"256Mi"}}}],"generation":3}
23s         Normal    Killing            pod/worker   Stopping container runtime
21s         Normal    Pulled             pod/worker   Container image "python:3.13-slim" already present on machine and can be accessed by the pod
21s         Normal    Created            pod/worker   Container created
21s         Normal    Started            pod/worker   Container started
21s         Warning   ResizeDeferred     pod/worker   Pod resize OutOfcpu: {"containers":[{"name":"actor-big","resources":{"limits":{"cpu":"3","memory":"256Mi"},"requests":{"cpu":"3","memory":"256Mi"}}},{"name":"runtime","resources":{"limits":{"cpu":"500m","memory":"512Mi"},"requests":{"cpu":"250m","memory":"256Mi"}}}],"generation":2,"error":"Node didn't have enough resource: cpu, requested: 3250, used: 6600, capacity: 8000"}
19s         Normal    ResizeStarted      pod/worker   Pod resize started: {"containers":[{"name":"actor-big","resources":{"limits":{"cpu":"3","memory":"256Mi"},"requests":{"cpu":"3","memory":"256Mi"}}},{"name":"runtime","resources":{"limits":{"cpu":"500m","memory":"512Mi"},"requests":{"cpu":"250m","memory":"256Mi"}}}],"generation":2}
19s         Normal    Pulled             pod/worker   Container image "python:3.13-slim" already present on machine and can be accessed by the pod
19s         Normal    Created            pod/worker   Container created
19s         Normal    Started            pod/worker   Container started
19s         Normal    ResizeCompleted    pod/worker   Pod resize completed: {"containers":[{"name":"actor-big","resources":{"limits":{"cpu":"3","memory":"256Mi"},"requests":{"cpu":"3","memory":"256Mi"}}},{"name":"runtime","resources":{"limits":{"cpu":"500m","memory":"512Mi"},"requests":{"cpu":"250m","memory":"256Mi"}}}],"generation":2}
Dec 07 20:24:25 w1 kubelet[23359]:         containerLogMaxWorkers: 1
Dec 07 20:24:25 w1 kubelet[23359]: I1207 20:24:25.931795   23359 container_log_manager.go:149] "Initializing container log rotate workers" workers=1 monitorPeriod="10s"
Dec 07 20:24:35 w1 kubelet[23359]: I1207 20:24:35.443927   23359 reconciler_common.go:378] "operationExecutor.VerifyControllerAttachedVolume started for volume \"kube-api-access-7g4hx\" (UniqueName: \"kubernetes.io/projected/c49e8daa-603a-4cc3-8c4d-fe63e2647a91-kube-api-access-7g4hx\") pod \"worker\" (UID: \"c49e8daa-603a-4cc3-8c4d-fe63e2647a91\") " pod="default/worker"
Dec 07 20:24:36 w1 kubelet[23359]: I1207 20:24:36.214162   23359 pod_startup_latency_tracker.go:145] "Observed pod startup duration" pod="default/worker" podStartSLOduration=1.214146191 podStartE2EDuration="1.214146191s" totalImagesPullingTime="0s" totalInitContainerRuntime="0s" isStatef
```

### t11-iter3.txt
```
=== t11-iter3 containers ===
actor-1 restart=0 ready=false state={"terminated":{"containerID":"containerd://f8a27900bc00ae43ee8de88b5613a21cbd98e47de1342210c418d3f9b30575de","exitCode":0,"finishedAt":"2026-12-07T20:24:46Z","reason":"Completed","startedAt":"2026-12-07T20:24:36Z"}} last={}
runtime restart=0 ready=true state={"running":{"startedAt":"2026-12-07T20:24:35Z"}} last={}
=== t11-iter3 kubelet ===
Dec 07 20:24:25 w1 kubelet[23359]:         containerLogMaxWorkers: 1
Dec 07 20:24:25 w1 kubelet[23359]: I1207 20:24:25.931795   23359 container_log_manager.go:149] "Initializing container log rotate workers" workers=1 monitorPeriod="10s"
Dec 07 20:24:35 w1 kubelet[23359]: I1207 20:24:35.443927   23359 reconciler_common.go:378] "operationExecutor.VerifyControllerAttachedVolume started for volume \"kube-api-access-7g4hx\" (UniqueName: \"kubernetes.io/projected/c49e8daa-603a-4cc3-8c4d-fe63e2647a91-kube-api-access-7g4hx\") pod \"worker\" (UID: \"c49e8daa-603a-4cc3-8c4d-fe63e2647a91\") " pod="default/worker"
Dec 07 20:24:36 w1 kubelet[23359]: I1207 20:24:36.214162   23359 pod_startup_latency_tracker.go:145] "Observed pod startup duration" pod="default/worker" podStartSLOduration=1.214146191 podStartE2EDuration="1.214146191s" totalImagesPullingTime="0s" totalInitContainerRuntime="0s" isStatefulPod=false podCreationTimestamp="2026-12-07 20:24:35 +0000 UTC" imagePullSessionsCount=0 imagePullSessionsStartsCount=0 observedRunningTime="2026-12-07 20:24:35.953652318 +0000 UTC m=+10.142400288" watchObservedRunningTime="2026-12-07 20:24:36.214146191 +0000 UTC m=+10.402894151"
pod/worker patched
patch_rc=0

```

### t11-iter5.txt
```
=== iter5 ===
pod/worker-w2 patched
patch_rc=0
actor-1 restart=0 ready=true state={"running":{"startedAt":"2026-12-07T20:25:22Z"}} last={}
runtime restart=0 ready=true state={"running":{"startedAt":"2026-12-07T20:25:22Z"}} last={}
LAST SEEN   TYPE     REASON            OBJECT          MESSAGE
6s          Normal   Scheduled         pod/worker-w2   Successfully assigned default/worker-w2 to w2
6s          Normal   Pulled            pod/worker-w2   Container image "python:3.13-slim" already present on machine and can be accessed by the pod
6s          Normal   Created           pod/worker-w2   Container created
6s          Normal   Started           pod/worker-w2   Container started
6s          Normal   ResizeStarted     pod/worker-w2   Pod resize started: {"containers":[{"name":"actor-1","resources":{"limits":{"cpu":"100m","memory":"64Mi"},"requests":{"cpu":"100m","memory":"64Mi"}}},{"name":"runtime","resources":{"limits":{"cpu":"500m","memory":"512Mi"},"requests":{"cpu":"250m","memory":"256Mi"}}}],"generation":2}
6s          Normal   Pulled            pod/worker-w2   Container image "python:3.13-slim" already present on machine and can be accessed by the pod
6s          Normal   Created           pod/worker-w2   Container created
6s          Normal   Started           pod/worker-w2   Container started
6s          Normal   ResizeCompleted   pod/worker-w2   Pod resize completed: {"containers":[{"name":"actor-1","resources":{"limits":{"cpu":"100m","memory":"64Mi"},"requests":{"cpu":"100m","memory":"64Mi"}}},{"name":"runtime","resources":{"limits":{"cpu":"500m","memory":"512Mi"},"requests":{"cpu":"250m","memory":"256Mi"}}}],"generation":2}

```

### t11-iter6.txt
```
=== iter6 ===
pod/worker-plr patched
patch_rc=0
pod resources {"limits":{"cpu":"1","memory":"512Mi"},"requests":{"cpu":"500m","memory":"256Mi"}}
actor-1 restart=0 ready=true state={"running":{"startedAt":"2026-12-07T20:25:30Z"}} last={}
runtime restart=0 ready=true state={"running":{"startedAt":"2026-12-07T20:25:29Z"}} last={}
memory.max: 536870912
cpu.max: 100000 100000

```

## T11 add vs fresh (alternating, after strategic fix)

add n=10, median 302.5 ms, min 294, max 323
raw: [294, 298, 300, 301, 302, 303, 304, 305, 306, 323]

fresh n=10, median 930.5 ms, min 849, max 1022
raw: [849, 859, 863, 869, 896, 965, 977, 981, 989, 1022]

restart counts after each add:
```
warmup actor-1=0 runtime=0 
1 actor-1=0 runtime=0 
2 actor-1=0 runtime=0 
3 actor-1=0 runtime=0 
4 actor-1=0 runtime=0 
5 actor-1=0 runtime=0 
6 actor-1=0 runtime=0 
7 actor-1=0 runtime=0 
8 actor-1=0 runtime=0 
9 actor-1=0 runtime=0 
10 actor-1=0 runtime=0 
```
