#!/usr/bin/env bash
# scripts/backup-dashboards.sh
# Exports all Grafana dashboards to JSON files in grafana/dashboards/.
# Run this after making changes in the UI to commit them to git.
# Usage: ./scripts/backup-dashboards.sh [--grafana-url URL] [--api-key KEY]

set -euo pipefail

GRAFANA_URL="${GRAFANA_URL:-http://localhost:3000}"
API_KEY="${GRAFANA_API_KEY:-}"
OUTPUT_DIR="grafana/dashboards"
TIMESTAMP=$(date +%Y%m%d_%H%M%S)

# Use basic auth if no API key provided (local dev)
if [ -z "$API_KEY" ]; then
  AUTH="-u admin:changeme_local"
else
  AUTH="-H \"Authorization: Bearer $API_KEY\""
fi

echo "Backing up Grafana dashboards from $GRAFANA_URL"
echo "Output directory: $OUTPUT_DIR"
echo ""

mkdir -p "$OUTPUT_DIR"

# Fetch all dashboard UIDs
dashboard_list=$(curl -sf $AUTH \
  "$GRAFANA_URL/api/search?type=dash-db&limit=500" \
  | jq -r '.[] | [.uid, .title] | @tsv')

if [ -z "$dashboard_list" ]; then
  echo "No dashboards found or unable to connect to Grafana."
  exit 1
fi

count=0
while IFS=$'\t' read -r uid title; do
  # Sanitise title for use as filename
  filename=$(echo "$title" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9]/-/g' | sed 's/--*/-/g')
  output_file="$OUTPUT_DIR/${filename}.json"

  echo "  Exporting: $title ($uid)"

  curl -sf $AUTH \
    "$GRAFANA_URL/api/dashboards/uid/$uid" \
    | jq '.dashboard | del(.id, .version)' \
    > "$output_file"

  ((count++)) || true
done <<< "$dashboard_list"

echo ""
echo "Exported $count dashboard(s) to $OUTPUT_DIR"
echo ""
echo "Next steps:"
echo "  git add $OUTPUT_DIR"
echo "  git commit -m 'chore: backup Grafana dashboards $TIMESTAMP'"
