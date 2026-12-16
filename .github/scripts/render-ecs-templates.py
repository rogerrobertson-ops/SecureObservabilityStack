"""Renders the ECS config templates with sample values, as Terraform's templatefile() would.

Fails if a template uses a variable that isn't supplied, so the templates stay in step
with terraform/modules/ecs/main.tf.
"""
import re
import sys
from pathlib import Path

TEMPLATES = Path("terraform/modules/ecs/templates")
OUT = Path(sys.argv[1] if len(sys.argv) > 1 else "rendered")
OUT.mkdir(parents=True, exist_ok=True)

values = {
    "loki.yaml.tftpl": {"region": "eu-north-1", "bucket": "ci-loki", "retention_hours": 720},
    "mimir.yaml.tftpl": {"region": "eu-north-1", "bucket": "ci-mimir", "retention_hours": 2160},
    "tempo.yaml.tftpl": {"region": "eu-north-1", "bucket": "ci-tempo", "retention_hours": 336,
                         "mimir_url": "http://mimir.ci.internal:9009"},
    "grafana-datasources.yaml.tftpl": {"mimir_url": "http://mimir.ci.internal:9009",
                                       "loki_url": "http://loki.ci.internal:3100",
                                       "tempo_url": "http://tempo.ci.internal:3200"},
}

failed = False
for template in sorted(TEMPLATES.glob("*.tftpl")):
    text = template.read_text()
    supplied = values.get(template.name, {})
    used = set(re.findall(r"\$\{([a-z_]+)\}", text))
    missing = used - set(supplied)
    if missing:
        print(f"{template.name}: variables not supplied by the test: {sorted(missing)}")
        failed = True
        continue
    rendered = re.sub(r"\$\{([a-z_]+)\}", lambda m: str(supplied[m.group(1)]), text)
    if "%{" in rendered or "${" in rendered:
        print(f"{template.name}: unsupported template syntax left after rendering")
        failed = True
    (OUT / template.name.removesuffix(".tftpl")).write_text(rendered)
    print(f"rendered {template.name}")

sys.exit(1 if failed else 0)
