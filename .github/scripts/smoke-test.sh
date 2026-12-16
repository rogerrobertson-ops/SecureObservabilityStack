#!/usr/bin/env bash
# End-to-end test of the local stack: every service ready, datasources healthy, and
# metrics, logs and a trace each make it all the way through to storage.
set -euo pipefail

GRAFANA_AUTH=(-u "admin:${GRAFANA_ADMIN_PASSWORD:-changeme_local}")
fail() { echo "FAIL: $*"; exit 1; }

echo "== Services ready"
WAIT_SECONDS=240 ./scripts/healthcheck.sh

echo "== Grafana datasources"
# Mimir and Loki implement Grafana's health API; Tempo and Alertmanager are checked through
# Grafana's datasource proxy, which proves Grafana can reach them.
for uid in mimir loki; do
  status=$(curl -s "${GRAFANA_AUTH[@]}" "http://localhost:3000/api/datasources/uid/${uid}/health" | jq -r '.status')
  echo "  ${uid}: ${status}"
  [[ "$status" == "OK" ]] || fail "datasource ${uid} is not healthy"
done
code=$(curl -s -o /dev/null -w '%{http_code}' "${GRAFANA_AUTH[@]}" "http://localhost:3000/api/datasources/proxy/uid/tempo/api/echo")
echo "  tempo (via proxy): HTTP ${code}"
[[ "$code" == "200" ]] || fail "Grafana cannot reach Tempo"
code=$(curl -s -o /dev/null -w '%{http_code}' "${GRAFANA_AUTH[@]}" "http://localhost:3000/api/datasources/proxy/uid/alertmanager/api/v2/status")
echo "  alertmanager (via proxy): HTTP ${code}"
[[ "$code" == "200" ]] || fail "Grafana cannot reach Alertmanager"

echo "== Dashboards provisioned"
count=$(curl -s "${GRAFANA_AUTH[@]}" "http://localhost:3000/api/search?type=dash-db" | jq 'length')
echo "  ${count} dashboards"
[[ "$count" -ge 2 ]] || fail "expected the provisioned dashboards"

echo "== Alert rules loaded and Alertmanager connected"
groups=$(curl -s http://localhost:9090/api/v1/rules | jq '.data.groups | length')
ams=$(curl -s http://localhost:9090/api/v1/alertmanagers | jq '.data.activeAlertmanagers | length')
echo "  ${groups} rule groups, ${ams} Alertmanager(s)"
[[ "$groups" -ge 3 && "$ams" -ge 1 ]] || fail "rules or Alertmanager missing"

echo "== Send a test trace through Alloy"
trace_id=$(openssl rand -hex 16)
span_id=$(openssl rand -hex 8)
now=$(date +%s%N)
curl -sf -X POST http://localhost:4318/v1/traces -H 'Content-Type: application/json' -d @- <<JSON
{"resourceSpans":[{"resource":{"attributes":[{"key":"service.name","value":{"stringValue":"ci-smoke-test"}}]},
 "scopeSpans":[{"spans":[{"traceId":"${trace_id}","spanId":"${span_id}","name":"smoke-test",
 "kind":1,"startTimeUnixNano":"${now}","endTimeUnixNano":"$((now + 50000000))"}]}]}]}
JSON
echo "  sent trace ${trace_id}"

echo "== Wait for metrics, logs and the trace to land"
deadline=$((SECONDS + 180))
metrics=0; logs=0; trace=0
while [[ $SECONDS -lt $deadline ]]; do
  [[ $metrics -eq 1 ]] || { n=$(curl -s "http://localhost:9009/prometheus/api/v1/query?query=up" | jq '.data.result | length'); [[ "$n" -gt 0 ]] && metrics=1 && echo "  Mimir: ${n} 'up' series"; }
  [[ $logs -eq 1 ]] || { n=$(curl -s -G http://localhost:3100/loki/api/v1/query_range --data-urlencode 'query={service="grafana"}' --data-urlencode 'limit=5' | jq '[.data.result[].values[]] | length'); [[ "$n" -gt 0 ]] && logs=1 && echo "  Loki: Grafana logs present"; }
  [[ $trace -eq 1 ]] || { code=$(curl -s -o /dev/null -w '%{http_code}' "http://localhost:3200/api/traces/${trace_id}"); [[ "$code" == "200" ]] && trace=1 && echo "  Tempo: trace found"; }
  [[ $metrics -eq 1 && $logs -eq 1 && $trace -eq 1 ]] && break
  sleep 5
done
[[ $metrics -eq 1 ]] || fail "no metrics reached Mimir"
[[ $logs -eq 1 ]] || fail "no logs reached Loki"
[[ $trace -eq 1 ]] || fail "the test trace did not reach Tempo"

echo "== Alloy processed logs without errors"
# Ignored: Alloy's start-up notice that remote configuration (remotecfg) is not set up
alloy_errors=$(docker logs alloy 2>&1 | grep 'level=error' | grep -v 'node=remotecfg' || true)
echo "  $(grep -c . <<< "$alloy_errors" || true) error lines"
[[ -z "$alloy_errors" ]] || { head -5 <<< "$alloy_errors"; fail "Alloy logged errors"; }

echo "All checks passed"
