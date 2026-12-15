# Kubernetes 1.38 resource management lab

The tests behind my Kubernetes 1.38 post on the ScaleOps blog: ⟦LINK⟧

Everything ran on kubeadm v1.38.0-rc.0 on GCE in December 2026: e2-standard-8 workers, Ubuntu 24.04, kernel 7.0, containerd 2.1.9 (with `SystemdCgroup = true`), cgroup v2. One worker had 8 GiB of swap with `LimitedSwap` for the swap tests.

[LAB.md](LAB.md) is the guide, one test per feature, with the KEP status table at the top. [results/RESULTS.md](results/RESULTS.md) has the first run and [results/RERUN.md](results/RERUN.md) the n=10 timings, plus the T11 rerun. The raw output of every command is under `results/raw/`. Before you upgrade, [UPGRADE-CHECKS.md](UPGRADE-CHECKS.md) has the checklist, the read-only checks and the cleanup steps. If something breaks on your own upgrade, [TROUBLESHOOTING.md](TROUBLESHOOTING.md) has the errors I hit and the 30 feature gates 1.38 removes.

If you want to run it, set `PROJECT_ID`, `REGION` and `ZONE` in `env.sh`, then:

```bash
source env.sh
scripts/run-all.sh
```

That creates the three VMs, bootstraps the cluster, runs the tests in order and tears everything down at the end. If a test fails halfway, run `infra/teardown.sh` yourself, or the VMs keep billing.

One thing that cost me a rerun: add a dynamic container with a strategic merge patch. A JSON merge patch replaces the whole container list.

## License

Apache License 2.0. See [LICENSE](LICENSE).
