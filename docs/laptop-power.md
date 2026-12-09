# Laptop power: sleep, hibernate and gaps

A laptop sleeps. While it sleeps, nothing is collected, alerts cannot be sent from it, and the game servers and Ollama are unreachable.
That is expected and is handled like this.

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

- `WindowsHostDown` fires when `windows_exporter` is unreachable for 5 minutes. It also fires when the laptop sleeps. If the laptop is
  *meant* to sleep, treat that alert as informational, or raise its `for:` and route it to a quiet receiver.
- **Watchdog**: this alert always fires and is meant for an external dead-man's-switch (a service that pages when the heartbeat *stops*).
  On a laptop that sleeps, the heartbeat stops every night, so a naive dead-man's-switch would page daily. Options:
  1. Do not use a dead-man's-switch on the laptop. Use it only after the migration to an always-on Linux server.
  2. Use one with a long grace period (for example 12 hours) so overnight sleep is tolerated.
  3. Only count the heartbeat during hours you expect the laptop to be awake.
- Gaps in graphs show as breaks in lines. Dashboards use `lastNotNull`, so stat panels show the last value before the gap.

## Telling sleep from failure

If the Windows targets *and* the WSL targets all go quiet at the same moment and return together, it was sleep. If only some
targets are down, something failed. The runbook has failure drills for the second case.
