# Laptop power: shutdowns, sleep and gaps

This laptop powers off often, and it can also sleep or hibernate. While it is off or asleep, nothing is collected,
alerts cannot be sent from it, and the game servers and Ollama are unreachable. That is expected. The setup below makes
normal power-offs and boots quiet, keeps the monitoring data safe, and gets the stack running again after a reboot.

## What happens on shutdown and boot

1. **Windows shuts down.** Windows stops WSL2, and Docker inside WSL stops its containers. Every stack container uses
   `restart: unless-stopped`, and the stateful ones get extra time to finish writing: `stop_grace_period` is 1 minute for
   Prometheus and Loki and 30 seconds for Alertmanager, Grafana and Alloy (Docker's default is 10 seconds).
   Prometheus writes its WAL, Loki its WAL, and Alertmanager its silences and notification log, so history, silences and
   dashboards survive a normal shutdown.
2. **Windows starts again.** The Windows services come back by themselves: `windows_exporter`, `nvidia_gpu_exporter`,
   Tailscale, and Ollama (when you sign in).
3. **WSL2 does not start by itself.** It starts when something runs it, for example opening Ubuntu or the scheduled task below.
   Once WSL starts and systemd is enabled in it, Docker starts, and the containers with `restart: unless-stopped` come back.
   If systemd is not enabled in WSL, start Docker yourself (`sudo service docker start`).

For the cleanest shutdown, stop the stack first from Ubuntu: `make stack-stop`, or from PowerShell `wsl --shutdown`.
A hard power cut can lose the last few minutes of metrics; Prometheus replays its WAL on start and repairs what it can.

## Start the monitoring stack after a reboot

Manual, in Ubuntu, from the repo folder:

```bash
make stack-up        # sudo docker compose -f /opt/homelab/observability/docker-compose.yml up -d
```

Automatic at sign-in (optional), from an **Administrator PowerShell** on Windows:

```powershell
$action = New-ScheduledTaskAction -Execute 'wsl.exe' -Argument '-d Ubuntu -u root -- docker compose -f /opt/homelab/observability/docker-compose.yml up -d'
$trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
Register-ScheduledTask -TaskName 'homelab start monitoring' -Action $action -Trigger $trigger -Description 'Start WSL and the homelab observability stack at sign-in'
```

Starting WSL this way also starts Docker and the other containers through their restart policy.
Remove it with `Unregister-ScheduledTask -TaskName 'homelab start monitoring'`.

Game servers are started by hand from their desktop icons (UT99, Tribes 2, Sauerbraten), so they stay off after a reboot until you start them.

## Memory on a gaming laptop

`windows\setup.cmd` limits WSL to 2 GB (`memory=2GB` under `[wsl2]` in `%USERPROFILE%\.wslconfig`) and sets
`autoMemoryReclaim=gradual` under `[experimental]`, so games get the rest of the RAM and WSL gives cached memory back when idle.
With 14-day retention for Prometheus and Loki (down from 30 days), the monitoring data also uses less disk and memory.
To bump or remove the cap, see [windows-host.md](windows-host.md#memory-limit-for-a-gaming-laptop). Run `wsl --shutdown` after changing `.wslconfig`.

## Power settings to check

- **Plugged in: never sleep** while you want the lab up. Settings > System > Power & battery > Screen and sleep, or
  `powercfg /change standby-timeout-ac 0`. On battery, pick a sensible timeout.
- **Lid close** on AC: "Do nothing" if you want it to keep serving with the lid shut (only if it has airflow).
- **Hibernate** behaves the same as sleep for monitoring.
- **Modern Standby** on many laptops still lets the machine doze. If you see unexplained gaps, check `powercfg /a` and the sleep events in
  Event Viewer (System log, source Kernel-Power).
- Keep the laptop **plugged in** for GPU work; on battery the GPU is usually limited and tokens/s drop.
- WSL2 stops when Windows sleeps. Containers restart with `restart: unless-stopped` when it wakes.

## How the alerts treat this

While the laptop is off, Prometheus and Alertmanager are off too, so nothing fires during the off time itself.
The noisy part is booting, when services come up at different times. The rules wait long enough to ride that out:

| Alert | Waits (`for:`) | Why |
| --- | --- | --- |
| `TargetDown` | 10m | WSL, Docker and the exporters start over a few minutes |
| `HostDown` (node-exporter) | 10m | same |
| `OllamaDown` | 10m | Ollama for Windows starts with the user session |
| `WindowsHostDown` | 15m | Windows exporter reachable again after WSL and networking settle |
| `GpuExporterDown` | 15m | same |
| `GameServerNotRunning` | 30m | informational only; game servers are often off on purpose |

Alertmanager waits 2 minutes before the first notification of a group (`group_wait`) and repeats a still-firing alert
at most every 12 hours (`repeat_interval`), so a day with several reboots does not mean repeated messages.
If `WindowsHostDown` fires, the GPU exporter alert is suppressed.

- **Watchdog**: this alert always fires and is meant for an external dead-man's-switch (a service that pages when the heartbeat *stops*).
  It is routed to a silent receiver. On a laptop that is often off, a naive dead-man's-switch would page every time it is off. Options:
  1. Do not use a dead-man's-switch on the laptop. Use it only after the migration to an always-on Linux server.
  2. Use one with a long grace period (for example 12 hours or more) so normal off time is tolerated.
  3. Only count the heartbeat during hours you expect the laptop to be on.
- Gaps in graphs show as breaks in lines. Dashboards use `lastNotNull`, so stat panels show the last value before the gap.

Alert delivery setup: [alerts.md](alerts.md).

## Telling a shutdown or sleep from failure

If the Windows targets *and* the WSL targets all go quiet at the same moment and return together, it was a shutdown or sleep.
If only some targets are down, something failed. The runbook has failure drills for the second case.
