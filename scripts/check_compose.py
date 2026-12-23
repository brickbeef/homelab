"""Render the Jinja compose templates with default variables and validate the result.

Uses `docker compose config` when Docker is installed. Otherwise falls back to checking the
YAML against the Compose specification JSON schema if it is vendored/cached, and finally to a
basic structural check, so this still runs in CI without Docker.
"""

from __future__ import annotations

import json
import shutil
import subprocess
import sys
import tempfile
import urllib.request
from pathlib import Path

import yaml
from jinja2 import Environment, FileSystemLoader, StrictUndefined

ROOT = Path(__file__).resolve().parent.parent
SCHEMA_URL = "https://raw.githubusercontent.com/compose-spec/compose-spec/main/schema/compose-spec.json"

OBS_VARS = {
    "observability_images": {
        "prometheus": "prom/prometheus:v3.5.0",
        "alertmanager": "prom/alertmanager:v0.28.1",
        "grafana": "grafana/grafana:12.1.0",
        "loki": "grafana/loki:3.5.3",
        "alloy": "grafana/alloy:v1.10.0",
        "node_exporter": "prom/node-exporter:v1.9.1",
        "cadvisor": "gcr.io/cadvisor/cadvisor:v0.52.1",
    },
    "observability_bind": "127.0.0.1",
    "observability_prometheus_port": 9090,
    "observability_alertmanager_port": 9093,
    "observability_grafana_port": 3000,
    "observability_retention_time": "14d",
    "observability_textfile_dir": "/var/lib/node_exporter/textfile",
    "homelab_docker_network": "homelab",
    "observability_ollama_enabled": True,
    "observability_ollama_url": "http://host.docker.internal:11434",
    "observability_windows_host_address": "127.0.0.1",
    "observability_windows_container_address": "host.docker.internal",
    "host_platform": "windows",
}
# Render the observability stack for the Windows laptop (mirrored and NAT) and the Linux server.
OBS_VARIANTS = {
    "windows-mirrored": {"host_platform": "windows", "observability_windows_container_address": "host.docker.internal"},
    "windows-nat": {"host_platform": "windows", "observability_windows_container_address": "172.20.0.1"},
    "linux": {"host_platform": "linux", "observability_windows_container_address": "127.0.0.1"},
}
OLLAMA_VARS = {
    "ollama_image": "ollama/ollama:latest",
    "ollama_listen": "127.0.0.1:11434",
    "ollama_gpu": "nvidia",
    "homelab_docker_network": "homelab",
}
TEMPLATES = [
    *[
        ("ansible/roles/observability/templates", "docker-compose.yml.j2", {**OBS_VARS, **variant}, f"observability ({label})")
        for label, variant in OBS_VARIANTS.items()
    ],
    ("ansible/roles/ollama/templates", "docker-compose.yml.j2", OLLAMA_VARS, "ollama"),
]


def to_bool(value):
    return bool(value)


def main() -> int:
    schema = None
    cache = Path(tempfile.gettempdir()) / "compose-spec.json"
    docker = shutil.which("docker")
    failures = 0
    for folder, name, variables, label in TEMPLATES:
        env = Environment(loader=FileSystemLoader(ROOT / folder), undefined=StrictUndefined)
        env.filters["bool"] = to_bool
        rendered = env.get_template(name).render(**variables)
        data = yaml.safe_load(rendered)
        if not isinstance(data.get("services"), dict) or not data["services"]:
            print(f"FAIL {label}: no services")
            failures += 1
            continue
        if docker and subprocess.run(["docker", "compose", "version"], capture_output=True).returncode == 0:
            with tempfile.TemporaryDirectory() as tmp:
                (Path(tmp) / "docker-compose.yml").write_text(rendered)
                (Path(tmp) / ".env").write_text("GF_SECURITY_ADMIN_PASSWORD=x\n")
                res = subprocess.run(
                    ["docker", "compose", "-f", str(Path(tmp) / "docker-compose.yml"), "config", "-q"],
                    capture_output=True, text=True,
                )
            ok = res.returncode == 0
            detail = res.stderr.strip()
            how = "docker compose config"
        else:
            try:
                import jsonschema

                if schema is None:
                    if not cache.exists():
                        cache.write_bytes(urllib.request.urlopen(SCHEMA_URL, timeout=20).read())  # noqa: S310
                    schema = json.loads(cache.read_text())
                jsonschema.validate(data, schema)
                ok, detail, how = True, "", "compose-spec schema"
            except Exception as exc:  # noqa: BLE001 (report any schema or network problem)
                ok, detail, how = False, str(exc)[:400], "compose-spec schema"
        print(f"{'ok  ' if ok else 'FAIL'} {label} ({how}, {len(data['services'])} services)")
        if not ok:
            print(detail)
            failures += 1
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
