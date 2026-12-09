#!/usr/bin/env bash
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "${HERE}/../env.sh"
source "${HERE}/lib.sh"
export PATH="${LAB_DIR}/.tools:${PATH}"
RAW="${RESULTS}/raw/t9"
mkdir -p "$RAW"

log "=== T9: hugepages in reserved resources ==="
ssh_node w1 'echo 512 | sudo tee /proc/sys/vm/nr_hugepages; cat /proc/sys/vm/nr_hugepages; grep -i huge /proc/meminfo | head' \
  | tee "${RAW}/hugepages-alloc.txt"

ssh_node w1 'sudo python3 - <<"PY"
import yaml
p="/var/lib/kubelet/config.yaml"
with open(p) as f: cfg=yaml.safe_load(f)
cfg["systemReserved"]=dict(cfg.get("systemReserved") or {})
cfg["systemReserved"]["hugepages-2Mi"]="64Mi"
with open(p,"w") as f: yaml.dump(cfg,f,default_flow_style=False)
print(cfg["systemReserved"])
PY'
ssh_node w1 'sudo systemctl restart kubelet'
wait_node_ready w1 180

{
  echo "capacity:"; kubectl get node w1 -o jsonpath='{.status.capacity.hugepages-2Mi}{"\n"}'
  echo "allocatable:"; kubectl get node w1 -o jsonpath='{.status.allocatable.hugepages-2Mi}{"\n"}'
} | tee "${RAW}/hugepages-delta.txt"

# cleanup hugepages + restore kubelet
ssh_node w1 'echo 0 | sudo tee /proc/sys/vm/nr_hugepages'
restore_and_verify w1

python3 - <<'PY'
import os
from pathlib import Path
import re
results = Path(os.environ["LAB_DIR"], "results/RESULTS.md")
raw = Path(os.environ["LAB_DIR"], "results/raw/t9")
parts = [f"#### {p.name}\n```\n{p.read_text()}\n```\n" for p in sorted(raw.glob("*.txt"))]
body = "\n".join(parts)
text = results.read_text()
pat = r"(## T9\. Hugepages in reserved resources.*?### Actual\n\n)_\(filled after run\)_\n\n(### Gap)"
new, n = re.subn(pat, r"\1"+body+"\n"+r"\2", text, count=1, flags=re.S)
results.write_text(new if n==1 else text+"\n\n## T9 Actual (append)\n\n"+body+"\n")
print("T9 results written, n=", n)
PY

log "T9 done"
