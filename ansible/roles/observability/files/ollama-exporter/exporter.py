"""Prometheus exporter for Ollama.

Ollama has no /metrics endpoint, so this turns its HTTP API into metrics:

* Scrape-time (cheap, no model load): is the API up, how long /api/tags takes,
  which models are installed, which are loaded in memory and how much VRAM they use.
* Optional synthetic probe (OLLAMA_PROBE_MODEL set): every OLLAMA_PROBE_INTERVAL seconds, run a
  tiny generation and record tokens/sec, load time, prompt-eval time and total time. This is what
  lets you alert on "the LLM got slow" without waiting for a user to notice.

Limits: it measures a synthetic request, not real client traffic. For real per-request latency
and token counts, put a reverse proxy or OpenTelemetry instrumentation in front of Ollama
(roadmap, Phase 4).
"""

from __future__ import annotations

import json
import logging
import os
import threading
import time
import urllib.error
import urllib.request

from prometheus_client import start_http_server
from prometheus_client.core import CounterMetricFamily, GaugeMetricFamily, REGISTRY

LOG = logging.getLogger("ollama-exporter")

OLLAMA_URL = os.environ.get("OLLAMA_URL", "http://ollama:11434").rstrip("/")
PROBE_MODEL = os.environ.get("OLLAMA_PROBE_MODEL", "").strip()
PROBE_INTERVAL = int(os.environ.get("OLLAMA_PROBE_INTERVAL", "300"))
PROBE_PROMPT = os.environ.get("OLLAMA_PROBE_PROMPT", "Reply with the single word: ok")
PROBE_MAX_TOKENS = int(os.environ.get("OLLAMA_PROBE_MAX_TOKENS", "16"))
PORT = int(os.environ.get("EXPORTER_PORT", "9877"))
TIMEOUT = float(os.environ.get("OLLAMA_TIMEOUT", "10"))

NS = 1e9  # Ollama reports durations in nanoseconds


def _request(path: str, payload: dict | None = None, timeout: float = TIMEOUT) -> dict:
    data = json.dumps(payload).encode() if payload is not None else None
    req = urllib.request.Request(
        OLLAMA_URL + path,
        data=data,
        headers={"Content-Type": "application/json"} if data else {},
    )
    with urllib.request.urlopen(req, timeout=timeout) as resp:  # noqa: S310 (fixed internal URL)
        return json.load(resp)


class ProbeState:
    """Last synthetic probe result, written by the probe thread and read by the collector."""

    def __init__(self) -> None:
        self.lock = threading.Lock()
        self.result: dict | None = None
        self.success = 0
        self.last_success = 0.0
        self.prompt_tokens_total = 0
        self.eval_tokens_total = 0


PROBE = ProbeState()


def run_probe() -> None:
    started = time.time()
    try:
        out = _request(
            "/api/generate",
            {
                "model": PROBE_MODEL,
                "prompt": PROBE_PROMPT,
                "stream": False,
                "options": {"num_predict": PROBE_MAX_TOKENS, "temperature": 0},
            },
            timeout=max(TIMEOUT, 300),
        )
    except (urllib.error.URLError, TimeoutError, ValueError, OSError) as exc:
        LOG.warning("probe failed: %s", exc)
        with PROBE.lock:
            PROBE.success = 0
        return
    eval_count = out.get("eval_count", 0)
    eval_dur = out.get("eval_duration", 0) / NS
    with PROBE.lock:
        PROBE.success = 1
        PROBE.last_success = time.time()
        PROBE.prompt_tokens_total += out.get("prompt_eval_count", 0)
        PROBE.eval_tokens_total += eval_count
        PROBE.result = {
            "tokens_per_second": (eval_count / eval_dur) if eval_dur > 0 else 0.0,
            "load_seconds": out.get("load_duration", 0) / NS,
            "prompt_eval_seconds": out.get("prompt_eval_duration", 0) / NS,
            "total_seconds": out.get("total_duration", 0) / NS,
            "wall_seconds": time.time() - started,
        }


def probe_loop() -> None:
    while True:
        run_probe()
        time.sleep(PROBE_INTERVAL)


class OllamaCollector:
    def collect(self):  # noqa: D401 (prometheus_client interface)
        up = GaugeMetricFamily("ollama_up", "1 if the Ollama API answered /api/tags")
        latency = GaugeMetricFamily(
            "ollama_api_latency_seconds", "Time to answer an API request", labels=["endpoint"]
        )
        installed = GaugeMetricFamily("ollama_models_installed", "Number of installed models")
        size = GaugeMetricFamily(
            "ollama_model_size_bytes", "On-disk size of an installed model", labels=["model"]
        )
        running = GaugeMetricFamily("ollama_models_loaded", "Number of models loaded in memory")
        loaded_size = GaugeMetricFamily(
            "ollama_loaded_model_size_bytes", "Memory used by a loaded model", labels=["model"]
        )
        loaded_vram = GaugeMetricFamily(
            "ollama_loaded_model_vram_bytes", "VRAM used by a loaded model", labels=["model"]
        )

        t0 = time.monotonic()
        try:
            tags = _request("/api/tags")
            latency.add_metric(["tags"], time.monotonic() - t0)
            up.add_metric([], 1)
            models = tags.get("models", [])
            installed.add_metric([], len(models))
            for m in models:
                size.add_metric([m.get("name", "unknown")], m.get("size", 0))
            t1 = time.monotonic()
            ps = _request("/api/ps")
            latency.add_metric(["ps"], time.monotonic() - t1)
            loaded = ps.get("models", [])
            running.add_metric([], len(loaded))
            for m in loaded:
                name = m.get("name", "unknown")
                loaded_size.add_metric([name], m.get("size", 0))
                loaded_vram.add_metric([name], m.get("size_vram", 0))
        except (urllib.error.URLError, TimeoutError, ValueError, OSError) as exc:
            LOG.warning("scrape failed: %s", exc)
            up.add_metric([], 0)
        yield from (up, latency, installed, size, running, loaded_size, loaded_vram)

        if not PROBE_MODEL:
            return
        with PROBE.lock:
            result, success = PROBE.result, PROBE.success
            last_ok = PROBE.last_success
            ptok, etok = PROBE.prompt_tokens_total, PROBE.eval_tokens_total
        ok = GaugeMetricFamily("ollama_probe_success", "1 if the last synthetic generation worked", labels=["model"])
        ok.add_metric([PROBE_MODEL], success)
        yield ok
        last = GaugeMetricFamily(
            "ollama_probe_last_success_timestamp_seconds", "Unix time of the last good probe", labels=["model"]
        )
        last.add_metric([PROBE_MODEL], last_ok)
        yield last
        for name, help_, total in (
            ("ollama_probe_prompt_tokens", "Prompt tokens used by probes", ptok),
            ("ollama_probe_generated_tokens", "Tokens generated by probes", etok),
        ):
            c = CounterMetricFamily(name, help_, labels=["model"])
            c.add_metric([PROBE_MODEL], total)
            yield c
        if result:
            for key, help_ in (
                ("tokens_per_second", "Generation speed of the last probe"),
                ("load_seconds", "Model load time of the last probe (0 when already loaded)"),
                ("prompt_eval_seconds", "Prompt processing time of the last probe"),
                ("total_seconds", "Total time Ollama reports for the last probe"),
                ("wall_seconds", "Wall-clock time of the last probe request"),
            ):
                g = GaugeMetricFamily(f"ollama_probe_{key}", help_, labels=["model"])
                g.add_metric([PROBE_MODEL], result[key])
                yield g


def main() -> None:
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    REGISTRY.register(OllamaCollector())
    if PROBE_MODEL:
        LOG.info("synthetic probe on %s every %ss", PROBE_MODEL, PROBE_INTERVAL)
        threading.Thread(target=probe_loop, daemon=True).start()
    else:
        LOG.info("synthetic probe disabled (set OLLAMA_PROBE_MODEL to enable)")
    start_http_server(PORT)
    LOG.info("listening on :%s, target %s", PORT, OLLAMA_URL)
    threading.Event().wait()


if __name__ == "__main__":
    main()
