# Runbook

## Rebuild from scratch

1. Install Debian or Ubuntu, create a sudo user, add your SSH key.
2. `git clone` this repo on your laptop, then `make bootstrap`.
3. Restore secrets: `vault.yml` and the vault passphrase from your password manager.
4. `make ping && make up`.
5. Restore data (Ollama models re-download; game configs and Grafana data come from backup; backup steps are still open, planned for Phase 4).

## Where things are

| What | Where on the host |
| --- | --- |
| Compose projects | `/opt/homelab/<service>/` (`ollama`, `observability`) |
| Observability data | Docker volumes `observability_*` |
| Game servers | `/opt/<game>/`, systemd units `ut99-tdm`, `tribes2`, `sauerbraten` |
| Dashboards | http://127.0.0.1:3000 on the host, or `tailscale serve --bg 3000` to reach it over the tailnet |

## Test the alerting pipeline

```bash
# Fire a fake alert straight into Alertmanager
curl -XPOST http://127.0.0.1:9093/api/v2/alerts -H 'Content-Type: application/json' \
  -d '[{"labels":{"alertname":"TestAlert","severity":"warning"},"annotations":{"summary":"test"}}]'
```

## Dead-man's switch (Phase 4)

`Watchdog` always fires. Send it to an external service that pages you when it *stops* arriving
(for example a healthchecks.io ping URL). That is the only way a single-box lab can tell you the box itself died.
Do it by adding a webhook receiver for the `Watchdog` route in `alertmanager.yml.j2`.

## Failure drills (for the write-up)

| Drill | How | Expect |
| --- | --- | --- |
| Container crash loop | `docker run -d --name crashy --restart always alpine false` | `ContainerRestarting` fires; fix, then `docker rm -f crashy` |
| Disk filling | Fill a scratch filesystem or lower the threshold temporarily | `DiskFillingFast` then `DiskAlmostFull` |
| LLM down | `docker stop ollama` | `OllamaDown`; Ollama dashboard flatlines; logs show the stop |
| VPN down | `systemctl stop tailscaled` | Tailscale panels drop; reachability alert (TODO, still open) |
| Slow LLM | Run a big model alongside | `OllamaSlowGeneration` (needs `observability_ollama_probe_model`) |

## Windows laptop

- Windows-side setup and logs: `windows\setup.cmd`, log at `%LOCALAPPDATA%\homelab\setup.log`.
- Exporter services: `Get-Service windows_exporter, nvidia_gpu_exporter`. Test locally: `curl.exe http://localhost:9182/metrics`,
  `curl.exe http://localhost:9835/metrics`.
- Ollama: `curl.exe http://localhost:11434/api/version`. If WSL cannot reach it, check `OLLAMA_HOST` and the `homelab Ollama` firewall rule.
- Restart WSL after changing `.wslconfig`: `wsl --shutdown`.
- Sleep and hibernate: see [laptop-power.md](laptop-power.md).
