#!/usr/bin/env bash
# scripts/rotate-secrets.sh
# Rotates Grafana service account API keys stored in AWS Secrets Manager.
# Run on a schedule (recommended: every 90 days) or after a security event.
# Usage:
#   ./scripts/rotate-secrets.sh --environment prod
#   ./scripts/rotate-secrets.sh --all --environment prod

set -euo pipefail

ENVIRONMENT=""
ROTATE_ALL=false
AWS_REGION="${AWS_REGION:-eu-north-1}"
PROJECT="${PROJECT:-obs-stack}"

usage() {
  echo "Usage: $0 --environment <env> [--all]"
  echo ""
  echo "  --environment   Environment to rotate secrets in (dev, prod)"
  echo "  --all           Rotate all secrets (default: only Grafana API key)"
  exit 1
}

while [[ $# -gt 0 ]]; do
  case $1 in
    --environment) ENVIRONMENT="$2"; shift 2 ;;
    --all)         ROTATE_ALL=true; shift ;;
    -h|--help)     usage ;;
    *)             echo "Unknown argument: $1"; usage ;;
  esac
done

[ -z "$ENVIRONMENT" ] && { echo "Error: --environment is required"; usage; }

PREFIX="${PROJECT}/${ENVIRONMENT}"
GRAFANA_URL=$(aws ssm get-parameter --name "/${PREFIX}/grafana-url" --query 'Parameter.Value' --output text 2>/dev/null || echo "")
GRAFANA_ADMIN_SECRET="${PREFIX}/grafana/admin-password"

echo ""
echo "Secret rotation — ${ENVIRONMENT}"
echo "──────────────────────────────────────────"
echo "Project prefix: ${PREFIX}"
echo "Region:         ${AWS_REGION}"
echo ""

rotate_grafana_api_key() {
  local service_account="$1"
  local secret_name="${PREFIX}/grafana/api-key-${service_account}"

  echo "  Rotating Grafana API key: ${service_account}"

  # Get current Grafana admin password from Secrets Manager
  admin_pass=$(aws secretsmanager get-secret-value \
    --secret-id "$GRAFANA_ADMIN_SECRET" \
    --query 'SecretString' \
    --output text | jq -r '.password')

  # Get service account ID
  sa_id=$(curl -sf -u "admin:${admin_pass}" \
    "${GRAFANA_URL}/api/serviceaccounts/search?query=${service_account}" \
    | jq -r '.serviceAccounts[0].id // empty')

  if [ -z "$sa_id" ]; then
    echo "  Warning: Service account '${service_account}' not found in Grafana. Skipping."
    return
  fi

  # Delete existing tokens
  existing_tokens=$(curl -sf -u "admin:${admin_pass}" \
    "${GRAFANA_URL}/api/serviceaccounts/${sa_id}/tokens" \
    | jq -r '.[].id // empty')

  for token_id in $existing_tokens; do
    curl -sf -X DELETE -u "admin:${admin_pass}" \
      "${GRAFANA_URL}/api/serviceaccounts/${sa_id}/tokens/${token_id}" > /dev/null
    echo "  Deleted old token ID: ${token_id}"
  done

  # Generate new token
  new_token=$(curl -sf -X POST -u "admin:${admin_pass}" \
    -H "Content-Type: application/json" \
    "${GRAFANA_URL}/api/serviceaccounts/${sa_id}/tokens" \
    -d "{\"name\": \"rotated-$(date +%Y%m%d)\", \"role\": \"Viewer\"}" \
    | jq -r '.key')

  # Store new token in Secrets Manager
  aws secretsmanager put-secret-value \
    --secret-id "$secret_name" \
    --secret-string "{\"token\": \"${new_token}\", \"rotated_at\": \"$(date -u +%Y-%m-%dT%H:%M:%SZ)\"}"

  echo "  ✓ New token stored in Secrets Manager: ${secret_name}"
}

rotate_alertmanager_webhooks() {
  echo ""
  echo "  Alertmanager webhook rotation requires manual steps:"
  echo "  1. Generate new webhook URL in Slack/PagerDuty"
  echo "  2. Update Secrets Manager: aws secretsmanager put-secret-value --secret-id ${PREFIX}/alertmanager/slack-webhook --secret-string '{\"url\": \"NEW_URL\"}'"
  echo "  3. Restart Alertmanager ECS service to pick up new webhook"
  echo "     aws ecs update-service --cluster ${PROJECT}-${ENVIRONMENT}-cluster --service ${PROJECT}-${ENVIRONMENT}-alertmanager --force-new-deployment"
  echo ""
}

# Always rotate Grafana API key
if [ -n "$GRAFANA_URL" ]; then
  rotate_grafana_api_key "monitoring-agent"
else
  echo "Warning: GRAFANA_URL not found in SSM. Skipping Grafana API key rotation."
  echo "Set it with: aws ssm put-parameter --name /${PREFIX}/grafana-url --value https://your-grafana-url"
fi

if [ "$ROTATE_ALL" = true ]; then
  rotate_alertmanager_webhooks
fi

echo ""
echo "Rotation complete. Verify secrets are working:"
echo "  ./scripts/healthcheck.sh"
echo ""
echo "Document this rotation:"
echo "  Date: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo "  Operator: $(aws sts get-caller-identity --query 'Arn' --output text)"
