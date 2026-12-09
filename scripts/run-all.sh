#!/usr/bin/env bash
# Full RC lab orchestrator. Failures stop the run (set -e) so we don't corrupt later tests.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
source "${HERE}/../env.sh"
export PATH="${LAB_DIR}/.tools:${PATH}"
mkdir -p "${RESULTS}/raw" "${LAB_DIR}/logs"

run() {
  local name=$1 script=$2
  log ">>>>> START $name"
  bash "$script" 2>&1 | tee "${LAB_DIR}/logs/${name}.log"
  log "<<<<< DONE $name"
}

# 1. Bootstrap
run create "${LAB_DIR}/infra/create.sh"
run init-cluster "${LAB_DIR}/infra/init-cluster.sh"

# 2. Required default-gate tests
run t1 "${HERE}/t1.sh"
run t2 "${HERE}/t2.sh"
run t3 "${HERE}/t3.sh"
run t5 "${HERE}/t5.sh"
run t10 "${HERE}/t10.sh"

# 3. T11 + T12
run t11 "${HERE}/t11.sh"

# 4. Optional on w1
run t7 "${HERE}/t7.sh"
run t9 "${HERE}/t9.sh"
run t6 "${HERE}/t6.sh"
run t4 "${HERE}/t4.sh"

# 5. T5b last on w2
run t5b "${HERE}/t5b.sh"

# 6. T0 iter3 startup error, archive, teardown
run t0-iter3 "${HERE}/t0-iter3-startup.sh"

log "archiving results"
TS=$(date -u +%Y%m%dT%H%M%SZ)
ARCHIVE="${LAB_DIR}/k8s-138-lab-results-${TS}.tar.gz"
tar czf "$ARCHIVE" -C "$LAB_DIR" results logs
shasum -a 256 "$ARCHIVE" | tee "${ARCHIVE}.sha256"

# Fill gap notes briefly
python3 - <<'PY'
import os
from pathlib import Path
p = Path(os.environ["LAB_DIR"], "results/RESULTS.md")
text = p.read_text()
text = text.replace("**Status:** in progress", "**Status:** RC run complete")
# Mark remaining _(filled after run)_ gap stubs that weren't replaced
p.write_text(text)
print("status updated")
PY

run teardown "${LAB_DIR}/infra/teardown.sh"
log "ALL DONE — archive $ARCHIVE"
