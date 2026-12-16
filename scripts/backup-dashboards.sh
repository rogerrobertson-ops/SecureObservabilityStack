#!/usr/bin/env bash
# scripts/backup-dashboards.sh
# Exports every Grafana dashboard to grafana/dashboards/ so UI changes can be committed.
#
# Usage:
#   ./scripts/backup-dashboards.sh                                   # local stack
#   GRAFANA_URL=https://grafana.example.com GRAFANA_API_KEY=glsa_... ./scripts/backup-dashboards.sh

set -euo pipefail

GRAFANA_URL="${GRAFANA_URL:-http://localhost:3000}"
API_KEY="${GRAFANA_API_KEY:-}"
OUTPUT_DIR="$(cd "$(dirname "$0")/.." && pwd)/grafana/dashboards"

# Service-account token if given, otherwise the local admin login
if [[ -n "$API_KEY" ]]; then
  auth=(-H "Authorization: Bearer ${API_KEY}")
else
  auth=(-u "admin:${GRAFANA_ADMIN_PASSWORD:-changeme_local}")
fi

echo "Backing up dashboards from ${GRAFANA_URL} to ${OUTPUT_DIR}"
mkdir -p "$OUTPUT_DIR"

dashboards=$(curl -sf "${auth[@]}" "${GRAFANA_URL}/api/search?type=dash-db&limit=5000" \
  | jq -r '.[] | [.uid, .title] | @tsv')
[[ -z "$dashboards" ]] && { echo "No dashboards found, or Grafana is unreachable"; exit 1; }

count=0
while IFS=$'\t' read -r uid title; do
  filename=$(echo "$title" | tr '[:upper:]' '[:lower:]' | sed -e 's/[^a-z0-9]/-/g' -e 's/--*/-/g' -e 's/^-//' -e 's/-$//')
  echo "  ${title} (${uid}) → ${filename}.json"
  curl -sf "${auth[@]}" "${GRAFANA_URL}/api/dashboards/uid/${uid}" \
    | jq '.dashboard | del(.id, .version)' > "${OUTPUT_DIR}/${filename}.json"
  count=$((count + 1))
done <<< "$dashboards"

echo
echo "Exported ${count} dashboard(s). Review and commit:"
echo "  git add grafana/dashboards && git commit -m 'Back up Grafana dashboards'"
