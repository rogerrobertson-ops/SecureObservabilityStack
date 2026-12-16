# Contributing

Contributions are welcome. This project follows a few conventions worth reading before you open a PR.

## What this project is

A **reference implementation**, not a tutorial. Every file in this repo should be something you'd be comfortable deploying in a real environment. That means:

- Security controls are not optional. Don't open PRs that weaken them.
- Configuration should be explained. If a setting isn't obvious, add a comment.
- Runbooks should be actionable. Copy-paste commands, not hand-wavy instructions.

## Setting up locally

```bash
git clone https://github.com/rogerrobertson-ops/SecureObservabilityStack.git
cd SecureObservabilityStack
docker compose -f docker/docker-compose.yml up -d
./scripts/healthcheck.sh
```

## Contribution areas

### High value
- **Additional cloud providers** — Azure (Bicep/ARM or Terraform AzureRM) and GCP (Terraform Google provider) modules following the same security pattern
- **Helm chart** — Kubernetes-native deployment of the stack
- **Additional dashboards** — Grafana JSON for specific use cases (Kubernetes, AWS services, application RED metrics)
- **Compliance framework extensions** — HIPAA, PCI-DSS, ISO 27001 control mappings following the SOC2 format in `docs/security/`

### Medium value
- Additional Alertmanager receivers (Opsgenie, Microsoft Teams, email)
- Grafana Alloy config examples for common platforms (Kubernetes, ECS, bare metal)
- PromQL recording rules for common dashboards

## Pull request checklist

- [ ] CI is green: Terraform fmt/validate, config checks (promtool, amtool, Loki, Alloy) and the end-to-end stack test
- [ ] `docker compose -f docker/docker-compose.yml up -d` and `./scripts/healthcheck.sh` pass locally
- [ ] New Terraform resources have appropriate tags
- [ ] No secrets or credentials committed (check with `git grep -i 'password\|secret\|key' -- '*.tf' '*.yml' '*.yaml'`)
- [ ] New IAM policies follow least-privilege (no `*` actions or resources without justification)
- [ ] Documentation updated if behaviour changed

## Code style

**Terraform:** `terraform fmt` before committing. Resource names use `snake_case`. Tags block on every resource.

**YAML:** 2-space indent. Comments on non-obvious settings. Long files get section separators (`# ── Section name ──`).

**Shell scripts:** `set -euo pipefail`. Meaningful variable names. `echo` progress to stdout.

## Security issues

Please do not open public GitHub issues for security vulnerabilities. Email directly: see contact in README.
