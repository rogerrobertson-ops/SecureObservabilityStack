#!/usr/bin/env bash
# scripts/healthcheck.sh
# Verifies all local stack services are healthy before proceeding.
# Exit code 0 = all healthy. Non-zero = something is wrong.

set -euo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

PASS=0
FAIL=0

check() {
  local name="$1"
  local url="$2"
  local expected="${3:-200}"

  status=$(curl -s -o /dev/null -w "%{http_code}" --max-time 5 "$url" 2>/dev/null || echo "000")

  if [ "$status" = "$expected" ]; then
    echo -e "${GREEN}✓${NC} $name ($url) — HTTP $status"
    ((PASS++)) || true
  else
    echo -e "${RED}✗${NC} $name ($url) — expected HTTP $expected, got $status"
    ((FAIL++)) || true
  fi
}

echo ""
echo "Secure Observability Stack — health check"
echo "────────────────────────────────────────────"

check "Grafana"      "http://localhost:3000/api/health"  "200"
check "Prometheus"   "http://localhost:9090/-/healthy"   "200"
check "Mimir"        "http://localhost:9009/ready"       "200"
check "Loki"         "http://localhost:3100/ready"       "200"
check "Tempo"        "http://localhost:3200/ready"       "200"
check "Alertmanager" "http://localhost:9093/-/healthy"   "200"

echo ""
echo "────────────────────────────────────────────"
echo -e "Results: ${GREEN}$PASS passed${NC}  ${RED}$FAIL failed${NC}"
echo ""

if [ "$FAIL" -gt 0 ]; then
  echo -e "${YELLOW}Tip:${NC} Run 'docker compose -f docker/docker-compose.yml logs <service>' to investigate."
  exit 1
fi

exit 0
