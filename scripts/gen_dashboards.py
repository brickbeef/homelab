# Regenerates the starter Grafana dashboards. Run from the repo root: python3 scripts/gen_dashboards.py
# Edit panels here, or build in the Grafana UI and export JSON into the dashboards folder.
import json, sys

DS_P = {"type": "prometheus", "uid": "prometheus"}
DS_L = {"type": "loki", "uid": "loki"}
_id = [0]

def nid():
    _id[0] += 1
    return _id[0]

def stat(title, expr, x, y, w=4, h=4, unit="none", thresholds=None, mappings=None):
    steps = thresholds or [{"color": "green", "value": None}]
    return {
        "id": nid(), "type": "stat", "title": title, "datasource": DS_P,
        "gridPos": {"x": x, "y": y, "w": w, "h": h},
        "targets": [{"expr": expr, "refId": "A", "datasource": DS_P}],
        "fieldConfig": {"defaults": {"unit": unit, "thresholds": {"mode": "absolute", "steps": steps}, "mappings": mappings or []}, "overrides": []},
        "options": {"reduceOptions": {"calcs": ["lastNotNull"], "fields": "", "values": False}, "colorMode": "background", "graphMode": "none"},
    }

def ts(title, targets, x, y, w=12, h=8, unit="none", ds=None, stack=False, minv=None, maxv=None):
    d = {"unit": unit, "custom": {"lineWidth": 1, "fillOpacity": 10}}
    if minv is not None: d["min"] = minv
    if maxv is not None: d["max"] = maxv
    if stack: d["custom"]["stacking"] = {"mode": "normal"}
    return {
        "id": nid(), "type": "timeseries", "title": title, "datasource": ds or DS_P,
        "gridPos": {"x": x, "y": y, "w": w, "h": h},
        "targets": [{"expr": e, "legendFormat": l, "refId": chr(65 + i), "datasource": ds or DS_P} for i, (e, l) in enumerate(targets)],
        "fieldConfig": {"defaults": d, "overrides": []},
        "options": {"legend": {"displayMode": "list", "placement": "bottom"}, "tooltip": {"mode": "multi"}},
    }

def row(title, y):
    return {"id": nid(), "type": "row", "title": title, "collapsed": False, "gridPos": {"x": 0, "y": y, "w": 24, "h": 1}, "panels": []}

def dash(uid, title, tags, panels, refresh="30s"):
    return {
        "uid": uid, "title": title, "tags": tags, "schemaVersion": 39, "version": 1,
        "editable": True, "refresh": refresh, "time": {"from": "now-6h", "to": "now"},
        "timezone": "browser", "panels": panels, "templating": {"list": []}, "annotations": {"list": []},
        "links": [{"title": "Ollama", "type": "link", "url": "/d/homelab-ollama"}] if uid == "homelab-overview" else [{"title": "Overview", "type": "link", "url": "/d/homelab-overview"}],
    }

red_green_up = [{"color": "red", "value": None}, {"color": "green", "value": 1}]
pct_thresh = [{"color": "green", "value": None}, {"color": "orange", "value": 75}, {"color": "red", "value": 90}]
updown = [{"type": "value", "options": {"0": {"text": "DOWN"}, "1": {"text": "UP"}}}]
FS = 'fstype!~"tmpfs|overlay|squashfs|ramfs|fuse.*",mountpoint!~"/(boot|run|snap)(/.*)?"'

p = []
p.append(row("At a glance", 0))
p.append(stat("Targets up", 'sum(up) / count(up)', 0, 1, unit="percentunit", thresholds=[{"color": "red", "value": None}, {"color": "orange", "value": 0.99}, {"color": "green", "value": 1}]))
p.append(stat("CPU use", '100 - avg(rate(node_cpu_seconds_total{mode="idle"}[5m])) * 100', 4, 1, unit="percent", thresholds=pct_thresh))
p.append(stat("Memory use", '100 * (1 - node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes)', 8, 1, unit="percent", thresholds=pct_thresh))
p.append(stat("Fullest disk", f'100 * max(1 - node_filesystem_avail_bytes{{{FS}}} / node_filesystem_size_bytes{{{FS}}})', 12, 1, unit="percent", thresholds=pct_thresh))
p.append(stat("Uptime", 'time() - node_boot_time_seconds', 16, 1, unit="s"))
p.append(stat("Firing alerts", 'count(ALERTS{alertstate="firing",alertname!="Watchdog"}) or vector(0)', 20, 1, thresholds=[{"color": "green", "value": None}, {"color": "red", "value": 1}]))
p.append(row("Host", 5))
p.append(ts("CPU by mode", [('sum by (mode) (rate(node_cpu_seconds_total{mode!="idle"}[5m]))', "{{mode}}")], 0, 6, unit="percentunit", stack=True))
p.append(ts("Memory", [("node_memory_MemTotal_bytes - node_memory_MemAvailable_bytes", "used"), ("node_memory_MemTotal_bytes", "total")], 12, 6, unit="bytes"))
p.append(ts("Network", [('sum(rate(node_network_receive_bytes_total{device!~"lo|veth.*|br-.*|docker.*"}[5m]))', "receive"), ('sum(rate(node_network_transmit_bytes_total{device!~"lo|veth.*|br-.*|docker.*"}[5m]))', "transmit")], 0, 14, unit="Bps"))
p.append(ts("Disk used %", [(f'100 * (1 - node_filesystem_avail_bytes{{{FS}}} / node_filesystem_size_bytes{{{FS}}})', "{{mountpoint}}")], 12, 14, unit="percent", minv=0, maxv=100))
p.append(row("Containers", 22))
p.append(ts("Container CPU", [('sum by (name) (rate(container_cpu_usage_seconds_total{name!=""}[5m]))', "{{name}}")], 0, 23, unit="percentunit"))
p.append(ts("Container memory", [('sum by (name) (container_memory_working_set_bytes{name!=""})', "{{name}}")], 12, 23, unit="bytes"))
p.append(row("VPN", 31))
p.append(ts("Tailscale traffic (needs tailscale 1.78+ metrics)", [('rate(tailscaled_inbound_bytes_total[5m])', "in {{path}}"), ('rate(tailscaled_outbound_bytes_total[5m])', "out {{path}}")], 0, 32, unit="Bps"))
p.append(ts("Tailscale health messages", [('tailscaled_health_messages', "{{type}}")], 12, 32))
p.append(row("Logs", 40))
p.append({
    "id": nid(), "type": "logs", "title": "Errors and warnings (journal + containers)", "datasource": DS_L,
    "gridPos": {"x": 0, "y": 41, "w": 24, "h": 10},
    "targets": [{"expr": '{job=~"docker|systemd-journal"} != "logger=tsdb.loki" |~ "(?i)(error|warn|fail|panic|fatal)"', "refId": "A", "datasource": DS_L}],
    "options": {"showTime": True, "wrapLogMessage": True, "sortOrder": "Descending", "enableLogDetails": True},
})
p.append(row("Windows host (windows_exporter, Windows laptop only)", 50))
WINCPU = '100 * sum(rate(windows_cpu_time_seconds_total{mode!="idle"}[5m])) / sum(rate(windows_cpu_time_seconds_total[5m]))'
WINMEM = '100 * (1 - windows_memory_available_bytes / windows_memory_physical_total_bytes)'
WINDSK = '100 * max(1 - windows_logical_disk_free_bytes{volume=~"[A-Z]:"} / windows_logical_disk_size_bytes{volume=~"[A-Z]:"})'
p.append(stat("Windows up", 'up{job="windows"}', 0, 51, thresholds=red_green_up, mappings=updown))
p.append(stat("Windows CPU use", WINCPU, 4, 51, unit="percent", thresholds=pct_thresh))
p.append(stat("Windows memory use", WINMEM, 8, 51, unit="percent", thresholds=pct_thresh))
p.append(stat("Fullest Windows drive", WINDSK, 12, 51, unit="percent", thresholds=pct_thresh))
p.append(stat("Windows uptime", 'time() - windows_system_boot_time_timestamp', 16, 51, unit="s", w=8))
p.append(ts("Windows CPU and memory %", [(WINCPU, "CPU"), (WINMEM, "memory")], 0, 55, unit="percent", minv=0, maxv=100))
p.append(ts("Windows drive used %", [('100 * (1 - windows_logical_disk_free_bytes{volume=~"[A-Z]:"} / windows_logical_disk_size_bytes{volume=~"[A-Z]:"})', "{{volume}}")], 12, 55, unit="percent", minv=0, maxv=100))

p.append(row("GPU (nvidia_gpu_exporter on the Windows laptop, RTX 4060 8 GB)", 63))
temp_thresh = [{"color": "green", "value": None}, {"color": "orange", "value": 75}, {"color": "red", "value": 85}]
p.append(stat("GPU up", 'up{job="gpu"}', 0, 64, thresholds=red_green_up, mappings=updown))
p.append(stat("GPU utilization", '100 * max(nvidia_smi_utilization_gpu_ratio)', 4, 64, unit="percent"))
p.append(stat("VRAM used", 'max(nvidia_smi_memory_used_bytes)', 8, 64, unit="bytes"))
p.append(stat("VRAM used %", '100 * max(nvidia_smi_memory_used_bytes / nvidia_smi_memory_total_bytes)', 12, 64, unit="percent", thresholds=pct_thresh))
p.append(stat("GPU temperature", 'max(nvidia_smi_temperature_gpu)', 16, 64, unit="celsius", thresholds=temp_thresh))
p.append(stat("GPU power", 'max(nvidia_smi_power_draw_watts)', 20, 64, unit="watt"))
p.append(ts("GPU utilization and VRAM %", [('100 * nvidia_smi_utilization_gpu_ratio', "utilization {{name}}"), ('100 * nvidia_smi_memory_used_bytes / nvidia_smi_memory_total_bytes', "VRAM % {{name}}")], 0, 68, unit="percent", minv=0, maxv=100))
p.append(ts("GPU temperature and power", [('nvidia_smi_temperature_gpu', "temperature C {{name}}"), ('nvidia_smi_power_draw_watts', "power W {{name}}")], 12, 68))
overview = dash("homelab-overview", "Homelab overview", ["homelab"], p)

q = []
q.append(row("Ollama", 0))
q.append(stat("API", "ollama_up", 0, 1, unit="none", thresholds=red_green_up, mappings=updown))
q.append(stat("Models installed", "ollama_models_installed", 4, 1))
q.append(stat("Models loaded", "ollama_models_loaded", 8, 1))
q.append(stat("VRAM in use", "sum(ollama_loaded_model_vram_bytes)", 12, 1, unit="bytes"))
q.append(stat("Probe tokens/s", "max(ollama_probe_tokens_per_second)", 16, 1, thresholds=[{"color": "red", "value": None}, {"color": "orange", "value": 5}, {"color": "green", "value": 15}]))
q.append(stat("Last good probe", "time() - max(ollama_probe_last_success_timestamp_seconds)", 20, 1, unit="s"))
q.append(ts("Generation speed (synthetic probe)", [("ollama_probe_tokens_per_second", "{{model}}")], 0, 5, unit="none"))
q.append(ts("Probe time breakdown", [("ollama_probe_load_seconds", "load"), ("ollama_probe_prompt_eval_seconds", "prompt eval"), ("ollama_probe_total_seconds", "total")], 12, 5, unit="s"))
q.append(ts("API latency", [("ollama_api_latency_seconds", "{{endpoint}}")], 0, 13, unit="s"))
q.append(ts("Loaded model memory", [("ollama_loaded_model_size_bytes", "{{model}} total"), ("ollama_loaded_model_vram_bytes", "{{model}} VRAM")], 12, 13, unit="bytes"))
q.append(ts("Probe tokens generated (cumulative)", [("ollama_probe_generated_tokens_total", "{{model}}")], 0, 21))
q.append({
    "id": nid(), "type": "logs", "title": "Ollama logs", "datasource": DS_L,
    "gridPos": {"x": 12, "y": 21, "w": 12, "h": 8},
    "targets": [{"expr": '{compose_service="ollama"}', "refId": "A", "datasource": DS_L}],
    "options": {"showTime": True, "wrapLogMessage": True, "sortOrder": "Descending"},
})
q.append(row("GPU (nvidia_gpu_exporter, Windows laptop)", 29))
q.append(ts("GPU utilization vs Ollama generation speed", [('100 * nvidia_smi_utilization_gpu_ratio', "GPU utilization %"), ('ollama_probe_tokens_per_second', "probe tokens/s {{model}}")], 0, 30))
q.append(ts("VRAM used vs Ollama loaded-model VRAM", [('nvidia_smi_memory_used_bytes', "GPU VRAM used (all processes)"), ('sum(ollama_loaded_model_vram_bytes)', "Ollama loaded models")], 12, 30, unit="bytes"))
ollama = dash("homelab-ollama", "Ollama", ["homelab", "llm"], q)

for name, d in (("homelab-overview", overview), ("homelab-ollama", ollama)):
    with open(f"ansible/roles/observability/files/grafana/dashboards/{name}.json", "w") as f:
        json.dump(d, f, indent=2); f.write("\n")
