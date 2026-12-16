#!/usr/bin/env bash
# scripts/import-dashboards.sh
# Loads the dashboards in grafana/dashboards/ into a Grafana instance through its API.
# The local stack provisions them from disk automatically; use this for the AWS deployment.
#
# Usage:
#   GRAFANA_URL=https://grafana.example.com GRAFANA_API_KEY=glsa_... ./scripts/import-dashboards.sh

set -euo pipefail

: "${GRAFANA_URL:?Set GRAFANA_URL}"
: "${GRAFANA_API_KEY:?Set GRAFANA_API_KEY (a service-account token with the Editor role)}"
DASHBOARD_DIR="$(cd "$(dirname "$0")/.." && pwd)/grafana/dashboards"

for file in "$DASHBOARD_DIR"/*.json; do
  title=$(jq -r '.title' "$file")
  jq '{dashboard: (. | del(.id)), overwrite: true, message: "Imported from git"}' "$file" \
    | curl -sf -X POST -H "Authorization: Bearer ${GRAFANA_API_KEY}" -H "Content-Type: application/json" \
        --data-binary @- "${GRAFANA_URL}/api/dashboards/db" >/dev/null
  echo "  ✓ ${title}"
done
