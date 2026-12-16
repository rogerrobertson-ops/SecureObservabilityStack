#!/usr/bin/env bash
# scripts/get-outputs.sh
# Prints the Grafana URL, DNS target and admin login for a deployed environment.
#
# Usage:
#   ./scripts/get-outputs.sh dev
#   ./scripts/get-outputs.sh prod --show-password

set -euo pipefail

ENVIRONMENT="${1:-}"
[[ -z "$ENVIRONMENT" ]] && { echo "Usage: $0 <dev|prod> [--show-password]"; exit 1; }
SHOW_PASSWORD="${2:-}"

TF_DIR="$(cd "$(dirname "$0")/.." && pwd)/terraform/environments/${ENVIRONMENT}"
tf_out() { terraform -chdir="$TF_DIR" output -raw "$1"; }

url=$(tf_out grafana_url)
alb=$(tf_out alb_dns_name)
secret_arn=$(tf_out grafana_admin_secret_arn)
region=$(tf_out aws_region)

echo
echo "Environment : ${ENVIRONMENT}"
echo "Grafana URL : ${url}"
echo "DNS         : create a CNAME (or Route 53 alias) from ${url#https://} to ${alb}"
echo "Admin user  : admin"

if [[ "$SHOW_PASSWORD" == "--show-password" ]]; then
  password=$(aws secretsmanager get-secret-value --region "$region" --secret-id "$secret_arn" \
    --query SecretString --output text | jq -r '.password')
  echo "Admin pass  : ${password}"
else
  echo "Admin pass  : run again with --show-password, or:"
  echo "              aws secretsmanager get-secret-value --region ${region} --secret-id ${secret_arn}"
fi
echo
echo "Telemetry ingest endpoints (inside the VPC):"
terraform -chdir="$TF_DIR" output -json ingest_endpoints | jq -r 'to_entries[] | "  \(.key): \(.value)"'
echo
