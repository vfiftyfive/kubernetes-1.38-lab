#!/usr/bin/env bash
# Delete only the VMs this lab created.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=../env.sh
source "${HERE}/../env.sh"

log "deleting ${NODES[*]} in ${ZONE}"
gcloud compute instances delete "${NODES[@]}" \
  --project="$PROJECT_ID" --zone="$ZONE" --quiet || true

log "remaining instances in ${REGION}:"
gcloud compute instances list --project="$PROJECT_ID" --filter="zone~${REGION}" \
  --format="table(name,zone.basename(),status)" || true

rm -f "${STATE}/vms-ready" "${STATE}/cluster-ready" "${STATE}/baseline"/* 2>/dev/null || true
log "teardown done"
