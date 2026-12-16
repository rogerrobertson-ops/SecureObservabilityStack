#!/usr/bin/env bash
# scripts/rotate-secrets.sh
# Rotates the Grafana service-account token used by automation and stores it in Secrets Manager.
# Run every 90 days or after a security event.
#
# Usage:
#   ./scripts/rotate-secrets.sh --environment prod [--service-account monitoring-agent]
#
# Order matters: the new token is created and stored before the old ones are revoked,
# so anything reading the secret is never left without a working token.

set -euo pipefail

ENVIRONMENT=""
SERVICE_ACCOUNT="monitoring-agent"
PROJECT="${PROJECT:-obs-stack}"
export AWS_REGION="${AWS_REGION:-eu-north-1}"

usage() {
  echo "Usage: $0 --environment <dev|prod> [--service-account <name>]"
  exit 1
}

while [[ $# -gt 0 ]]; do
  case $1 in
    --environment)     ENVIRONMENT="$2"; shift 2 ;;
    --service-account) SERVICE_ACCOUNT="$2"; shift 2 ;;
    -h|--help)         usage ;;
    *)                 echo "Unknown argument: $1"; usage ;;
  esac
done
[[ -z "$ENVIRONMENT" ]] && { echo "Error: --environment is required"; usage; }

for tool in aws curl jq; do
  command -v "$tool" >/dev/null || { echo "Error: $tool is not installed"; exit 1; }
done

PREFIX="${PROJECT}-${ENVIRONMENT}"
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GRAFANA_URL="${GRAFANA_URL:-$(terraform -chdir="$REPO_ROOT/terraform/environments/$ENVIRONMENT" output -raw grafana_url 2>/dev/null || true)}"
[[ -z "$GRAFANA_URL" ]] && { echo "Error: set GRAFANA_URL or run from a checkout with Terraform state"; exit 1; }

ADMIN_SECRET="${PREFIX}/grafana/admin-password"
TOKEN_SECRET="${PREFIX}/grafana/api-key-${SERVICE_ACCOUNT}"

echo
echo "Rotating Grafana token for service account '${SERVICE_ACCOUNT}' (${ENVIRONMENT})"
echo "Grafana: ${GRAFANA_URL}"
echo

admin_pass=$(aws secretsmanager get-secret-value --secret-id "$ADMIN_SECRET" \
  --query SecretString --output text | jq -r '.password')
auth=(-u "admin:${admin_pass}")

sa_id=$(curl -sf "${auth[@]}" "${GRAFANA_URL}/api/serviceaccounts/search?query=${SERVICE_ACCOUNT}" \
  | jq -r --arg name "$SERVICE_ACCOUNT" '.serviceAccounts[] | select(.name == $name) | .id' | head -n1)
[[ -z "$sa_id" ]] && { echo "Error: service account '${SERVICE_ACCOUNT}' not found in Grafana"; exit 1; }

old_tokens=$(curl -sf "${auth[@]}" "${GRAFANA_URL}/api/serviceaccounts/${sa_id}/tokens" | jq -r '.[].id')

# 1. Create the new token
new_token=$(curl -sf -X POST "${auth[@]}" -H "Content-Type: application/json" \
  "${GRAFANA_URL}/api/serviceaccounts/${sa_id}/tokens" \
  -d "{\"name\": \"rotated-$(date -u +%Y%m%d%H%M%S)\"}" | jq -r '.key')
[[ -z "$new_token" || "$new_token" == "null" ]] && { echo "Error: Grafana did not return a token"; exit 1; }

# 2. Store it (creating the secret, encrypted with the stack's key, on first run)
payload=$(jq -n --arg token "$new_token" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '{token: $token, rotated_at: $at}')
if aws secretsmanager describe-secret --secret-id "$TOKEN_SECRET" >/dev/null 2>&1; then
  aws secretsmanager put-secret-value --secret-id "$TOKEN_SECRET" --secret-string "$payload" >/dev/null
else
  aws secretsmanager create-secret --name "$TOKEN_SECRET" \
    --kms-key-id "alias/${PREFIX}-observability" --secret-string "$payload" >/dev/null
fi
echo "  ✓ New token stored in ${TOKEN_SECRET}"

# 3. Revoke the old tokens
for token_id in $old_tokens; do
  curl -sf -X DELETE "${auth[@]}" "${GRAFANA_URL}/api/serviceaccounts/${sa_id}/tokens/${token_id}" >/dev/null
  echo "  ✓ Revoked old token ${token_id}"
done

echo
echo "Done. Record the rotation:"
echo "  Date:     $(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo "  Operator: $(aws sts get-caller-identity --query Arn --output text)"
echo
echo "Alertmanager webhook URLs and routing keys are rotated at the provider (Slack, PagerDuty);"
echo "update the files mounted at /etc/alertmanager/secrets and restart Alertmanager."
