# Lab environment

Recorded: 2026-12-07T20:05:46Z

| Item | Value |
| --- | --- |
| Kubernetes | kubeadm v1.38.0-rc.0 |
| Cloud | GCE, region europe-west1, zone europe-west1-b |
| Control plane | e2-standard-4, Ubuntu 24.04 LTS, cgroup v2 |
| Worker w1 | e2-standard-8 (8 vCPU, 32 GiB), Ubuntu 24.04, cgroup v2, no swap |
| Worker w2 | e2-standard-8, Ubuntu 24.04, cgroup v2, 8 GiB swap file, LimitedSwap |
| Worker w3 | not provisioned (T8 not tested) |

## Per-node versions

### cp
```
7.0.0-1021-gcp
containerd github.com/containerd/containerd/v2 v2.1.9 926009266892d80087b532f7f17ea14b43c4f23d
cgroup2fs
Kubernetes v1.38.0-rc.0
               total        used        free      shared  buff/cache   available
Mem:            15Gi       1.0Gi        12Gi       2.1Mi       2.1Gi        14Gi
Swap:             0B          0B          0B
```

### w1
```
7.0.0-1021-gcp
containerd github.com/containerd/containerd/v2 v2.1.9 926009266892d80087b532f7f17ea14b43c4f23d
cgroup2fs
Kubernetes v1.38.0-rc.0
               total        used        free      shared  buff/cache   available
Mem:            31Gi       978Mi        29Gi       1.4Mi       1.6Gi        30Gi
Swap:             0B          0B          0B
```

### w2
```
7.0.0-1021-gcp
containerd github.com/containerd/containerd/v2 v2.1.9 926009266892d80087b532f7f17ea14b43c4f23d
cgroup2fs
Kubernetes v1.38.0-rc.0
               total        used        free      shared  buff/cache   available
Mem:            31Gi       1.0Gi        29Gi       1.7Mi       1.7Gi        30Gi
Swap:          8.0Gi          0B       8.0Gi
```

## Cluster
```
Client Version: v1.38.0-rc.0
Kustomize Version: v5.8.3
Server Version: v1.38.0-rc.0
NAME   STATUS   ROLES           AGE     VERSION        INTERNAL-IP   EXTERNAL-IP   OS-IMAGE             KERNEL-VERSION           CONTAINER-RUNTIME
cp     Ready    control-plane   4m26s   v1.38.0-rc.0   10.132.0.21   <none>        Ubuntu 24.04.5 LTS   7.0.0-1021-gcp (amd64)   containerd://2.1.9
w1     Ready    <none>          87s     v1.38.0-rc.0   10.132.0.22   <none>        Ubuntu 24.04.5 LTS   7.0.0-1021-gcp (amd64)   containerd://2.1.9
w2     Ready    <none>          83s     v1.38.0-rc.0   10.132.0.23   <none>        Ubuntu 24.04.5 LTS   7.0.0-1021-gcp (amd64)   containerd://2.1.9
```
