# Deviations from the guide's literal commands

All mechanical. None touch a prediction.

| # | Deviation | Reason |
| --- | --- | --- |
| 1 | `nodecat` / all `gcloud compute ssh` calls include `--zone europe-west1-b` | gcloud default zone is `me-west1-a` |
| 2 | `nodecat` no longer discards SSH stderr (`2>/dev/null` removed) | silent failures hide missing cgroup files |
| 3 | Local kubectl is the rc.0 darwin/arm64 build under `.tools/` | system kubectl is v1.35 |
| 4 | Timing loops for T2, T3, T11 run on `cp` via SSH | client RTT from the laptop (FR → europe-west1) would inflate latencies; polling floor measured once |
| 5 | T12 checkpoint issued from `cp` against w1:10250 | client certificate only exists on the control plane |
| 6 | T0 iter3 and T12 gate presence checked via `kubelet -h \| grep` first | unrecognized feature gate makes kubelet refuse to start; startup-error capture for LegacyCgroupDriverFallback deferred to end of lab on cp |
| 7 | API server reached via SSH tunnel `localhost:16443` with `tls-server-name: kubernetes` | no firewall rule opened for 6443; keeps `kubeadm init` identical to the guide |
| 8 | containerd installed from GitHub release tarball 2.1.9 | guide says 2.1.x; Docker apt repo not required |
| 9 | kubeadm/kubelet/kubectl from `dl.k8s.io` binaries | no 1.38 packages on `pkgs.k8s.io` yet (403) |
| 10 | T8 and T10 GPU iteration labeled "not tested" | no w3 / no T4 node in this run |
| 11 | T3 PDB victim test | `filler-pdb` selected no pods (`expectedPods: 0`), so the PDB result is void; rerun with the label on the filler before drawing any conclusion |
