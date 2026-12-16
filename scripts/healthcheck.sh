#!/usr/bin/env bash
# scripts/healthcheck.sh
# Checks that every service in the local stack is ready.
# Exit code 0 = all healthy. Set WAIT_SECONDS to keep retrying while the stack starts.

set -euo pipefail

WAIT_SECONDS="${WAIT_SECONDS:-0}"

if [[ -t 1 ]]; then
  RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; NC='\033[0m'
else
  RED=''; GREEN=''; YELLOW=''; NC=''
fi

checks=(
  "Grafana|http://localhost:3000/api/health"
  "Prometheus|http://localhost:9090/-/ready"
  "Mimir|http://localhost:9009/ready"
  "Loki|http://localhost:3100/ready"
  "Tempo|http://localhost:3200/ready"
  "Alertmanager|http://localhost:9093/-/ready"
  "Alloy|http://localhost:12345/-/ready"
)

run_checks() {
  PASS=0
  FAIL=0
  FAILED=()
  for check in "${checks[@]}"; do
    name="${check%%|*}"
    url="${check#*|}"
    status=$(curl -s -o /dev/null -w "%{http_code}" --max-time 5 "$url" 2>/dev/null || true)
    if [[ "$status" == "200" ]]; then
      PASS=$((PASS + 1))
    else
      FAIL=$((FAIL + 1))
      FAILED+=("$name ($url): HTTP ${status:-none}")
    fi
  done
}

deadline=$((SECONDS + WAIT_SECONDS))
run_checks
while [[ $FAIL -gt 0 && $SECONDS -lt $deadline ]]; do
  sleep 5
  run_checks
done

echo
echo "Secure Observability Stack: health check"
echo "────────────────────────────────────────"
for check in "${checks[@]}"; do
  name="${check%%|*}"
  if grep -q "^${name} " <<< "$(printf '%s\n' "${FAILED[@]:-}")"; then
    echo -e "${RED}✗${NC} ${name}"
  else
    echo -e "${GREEN}✓${NC} ${name}"
  fi
done
echo "────────────────────────────────────────"
echo -e "${GREEN}${PASS} passed${NC}  ${RED}${FAIL} failed${NC}"

if [[ $FAIL -gt 0 ]]; then
  printf '  %s\n' "${FAILED[@]}"
  echo -e "${YELLOW}Tip:${NC} docker compose -f docker/docker-compose.yml logs <service>"
  exit 1
fi
