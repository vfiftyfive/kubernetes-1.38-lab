#!/usr/bin/env bash
# Capture LegacyCgroupDriverFallback startup error on cp — run LAST before teardown.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "${HERE}/../env.sh"
source "${HERE}/lib.sh"
export PATH="${LAB_DIR}/.tools:${PATH}"
RAW="${RESULTS}/raw/t0"
mkdir -p "$RAW"

log "=== T0 iter3: startup with unrecognized LegacyCgroupDriverFallback ==="
ssh_node "$CP" 'sudo cp /var/lib/kubelet/kubeadm-flags.env /var/lib/kubelet/kubeadm-flags.env.t0i3bak'
ssh_node "$CP" 'sudo python3 - <<"PY"
import os
from pathlib import Path
import re
p = Path("/var/lib/kubelet/kubeadm-flags.env")
text = p.read_text() if p.exists() else "KUBELET_KUBEADM_ARGS=\"\"\n"
m = re.search(r"KUBELET_KUBEADM_ARGS=\"(.*)\"", text)
args = (m.group(1) if m else "").strip()
args = (args + " --feature-gates=LegacyCgroupDriverFallback=true").strip()
p.write_text(f"KUBELET_KUBEADM_ARGS=\"{args}\"\n")
print(p.read_text())
PY'
ssh_node "$CP" 'sudo systemctl restart kubelet'
sleep 10
ssh_node "$CP" 'systemctl is-active kubelet; systemctl is-failed kubelet || true; journalctl -u kubelet -n 80 --no-pager | grep -iE "feature|LegacyCgroup|unrecognized|error|fatal" | head -40' \
  | tee "${RAW}/t0-iter3-startup.txt"

# Restore immediately
ssh_node "$CP" 'sudo mv /var/lib/kubelet/kubeadm-flags.env.t0i3bak /var/lib/kubelet/kubeadm-flags.env; sudo systemctl reset-failed kubelet; sudo systemctl restart kubelet'
wait_node_ready "$CP" 180 || true

python3 - <<'PY'
import os
from pathlib import Path
import re
results = Path(os.environ["LAB_DIR"], "results/RESULTS.md")
raw = Path(os.environ["LAB_DIR"], "results/raw/t0")
parts = []
for name in ["t0-iter1-cgroupDriver.txt","t0-iter1-journal.txt","t0-iter2-journal.txt","t0-iter2-ready.txt","t0-iter2-systemd.txt","t0-iter3-help.txt","t0-iter3-startup.txt"]:
    p = raw/name
    if p.exists():
        parts.append(f"#### {name}\n```\n{p.read_text()}\n```\n")
body = "\n".join(parts)
text = results.read_text()
pat = r"(## T0\. Upgrade gate.*?### Actual\n\n)_\(filled after run\)_\n\n(### Gap)"
new, n = re.subn(pat, r"\1"+body+"\n"+r"\2", text, count=1, flags=re.S)
results.write_text(new if n==1 else text+"\n\n## T0 Actual (append)\n\n"+body+"\n")
print("T0 results written, n=", n)
PY

log "T0 iter3 startup capture done"
