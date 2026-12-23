# homelab

A home lab rebuilt from code, **Windows-first**. The primary host is a Windows laptop with an NVIDIA RTX 4060
(laptop GPU, 8 GB VRAM). A PowerShell bootstrap sets up the Windows side, and Ansible inside WSL2 Ubuntu sets up Docker and the
observability stack, so the monitoring is part of the same code as the services rather than bolted on afterwards.
A Linux home server is the later migration target, and moving from laptop to server is part of the story.

> Status: **running live on Windows 11 + WSL2 Ubuntu (RTX 4060).** The PowerShell bootstrap, Ansible observability stack, and all 10 Prometheus scrape targets (Windows, GPU, Ollama, WSL node, cAdvisor, Prometheus, Grafana, Loki, Alloy, Alertmanager) are up and verified. See the [roadmap](#roadmap).

![Live Grafana overview dashboard and Prometheus target health showing 10/10 targets up](docs/screenshots/grafana-prometheus-live.png)

## Defaults for this lab

| Setting | Default | Where |
| --- | --- | --- |
| Primary host | Windows laptop, RTX 4060 (8 GB) | `host_platform: windows` |
| Linux inside Windows | WSL2 Ubuntu, runs Docker and the observability stack | `windows\setup.cmd`, then `make up-local` |
| VPN | Tailscale (Headscale is supported but not the default) | `vpn_provider: tailscale` |
| LLM | Ollama for Windows, native, uses the GPU | `ollama_mode: windows_native` (`docker` for a Linux server) |
| Model | `qwen2.5:7b`, plus starter custom model `homelab-assistant` ([docs/ollama-model.md](docs/ollama-model.md)) | `ollama_default_model` |
| WSL networking | Mirrored (`networkingMode=mirrored` in `.wslconfig`), set by `windows\setup.cmd` | `windows_host_reach: auto` |
| Alerts | Optional Discord webhook or ntfy phone push, set in `.env` ([docs/alerts.md](docs/alerts.md)) | `HOMELAB_DISCORD_WEBHOOK_URL`, `HOMELAB_NTFY_URL` |
| Game servers | UT99, Tribes 2 and Sauerbraten, installed on Windows by the Tinkering `setup.cmd` scripts; the Ansible role is skipped | `host_platform: windows` |
| GPU monitoring | `nvidia_gpu_exporter` on Windows | `windows\setup.cmd` |
| Later target | Linux home server, everything native | `host_platform: linux` |

## Goals

- **Reproducible.** Wipe the machine, run `make up`, get the same lab back. No hand-edited state.
- **Observable from day one.** Metrics, logs, dashboards and alerts are deployed by the same playbook
  that deploys the services, and each service ships with its own signals (LLM latency and tokens/s,
  container restarts, disk, VPN health).
- **Safe by default.** Private by default (nothing is exposed to the internet), least-privilege VPN
  policy, no secrets in git.
- **Documented like a real platform.** Runbook, decisions, and a write-up of what broke and how it was found.

## Architecture

```mermaid
flowchart LR
  subgraph win["Windows laptop (primary host, RTX 4060)"]
    direction TB
    setup["windows\setup.cmd<br/>(PowerShell bootstrap)"]
    ts["Tailscale for Windows"]
    ollama["Ollama for Windows<br/>native, uses the GPU"]
    wexp["windows_exporter<br/>:9182"]
    gexp["nvidia_gpu_exporter<br/>:9835"]
    games["Game servers<br/>(Tinkering setup.cmd)"]
    setup --> ts
    setup --> ollama
    setup --> wexp
    setup --> gexp

    subgraph wsl["WSL2 Ubuntu"]
      direction TB
      ansible["make up-local<br/>(Ansible)"]
      subgraph obs["Observability (Docker Compose)"]
        prom["Prometheus"] --> am["Alertmanager"]
        graf["Grafana"]
        loki["Loki"]
        alloy["Alloy<br/>(logs shipper)"] --> loki
        nodee["node-exporter<br/>(WSL VM)"]
        cadv["cAdvisor"]
        oexp["ollama-exporter<br/>(latency, tokens/s)"]
        bridge["win-bridge<br/>(mirrored mode only)<br/>172.17.0.1 :19182/:19835/:21434"]
        prom --> graf
        loki --> graf
      end
      ansible --> obs
    end
  end

  wexp -. "127.0.0.1:9182" .-> bridge
  gexp -. "127.0.0.1:9835" .-> bridge
  ollama -. "127.0.0.1:11434" .-> bridge
  bridge -. "scrape :19182" .-> prom
  bridge -. "scrape :19835" .-> prom
  bridge -. "API :21434" .-> oexp
  oexp -. "scrape" .-> prom
  nodee -. "scrape" .-> prom
  cadv -. "scrape" .-> prom

  tf["Terraform<br/>(Tailscale policy, Grafana alerts)"] -->|API| tsnet(["Tailnet"])
  tf -->|API| graf
  ts <--> tsnet
  phone(["Your devices"]) <-->|"WireGuard"| tsnet
  am -->|"webhook (optional)"| notify(["Phone / chat notification"])

  linux["Later: Linux home server<br/>(host_platform: linux)"]
  wsl -. "same Ansible code" .-> linux
```

Prometheus and the Ollama exporter run in Docker inside WSL and reach the Windows-side exporters and Ollama through
`host.docker.internal`. With mirrored networking (the default), `win-bridge` forwards the docker0 address (`172.17.0.1`)
offset ports `19182`, `19835` and `21434` to Windows `127.0.0.1` ports `9182`, `9835` and `11434`. With NAT networking,
`host.docker.internal` is the Windows host gateway IP and the real ports are used. See [docs/windows-host.md](docs/windows-host.md).

Nothing listens on the public internet. Exporter and Ollama ports are limited by Windows Firewall to localhost, WSL and the tailnet;
dashboards are published on loopback and reached with `tailscale serve`.

## Quick start

**Windows laptop (primary):**

1. Right-click `windows\setup.cmd` and choose *Run as administrator*. It installs or verifies WSL2 + Ubuntu, Tailscale, Ollama,
   `windows_exporter`, `nvidia_gpu_exporter` and the firewall rules, and sets WSL mirrored networking. Log: `%LOCALAPPDATA%\homelab\setup.log`.
   **Step 1** asks how you want to set it up: `[1]` one-click auto setup (runs everything), `[2]` guided setup (opens the
   `windows\GUIDED-SETUP.txt` walkthrough in Notepad and asks before each phase, so you can learn, skip or quit), or `[3]` walkthrough
   only (opens the walkthrough and runs nothing; no admin needed). Running `setup.cmd` with arguments, such as `setup.cmd -Guided`
   or `setup.cmd -SkipWsl`, skips the menu and passes them to `setup.ps1`.
2. Sign in to Tailscale from the tray icon. If WSL was just installed, restart and open Ubuntu once.
3. Inside Ubuntu, clone this repo. On a fresh Ubuntu WSL install, run `scripts/bootstrap.sh` first (it installs `make`, `git` and `python3-venv`), then run `make up-local`. Details: [docs/windows-host.md](docs/windows-host.md).
4. Optional: pull the default model and build the assistant ([docs/ollama-model.md](docs/ollama-model.md)), and add a Discord
   or ntfy URL to `.env` for alert notifications ([docs/alerts.md](docs/alerts.md)).

**Linux server (later migration target):** set `host_platform: linux` and `ollama_mode: docker` in
`ansible/inventory/group_vars/all/main.yml`, then:

```bash
git clone <this repo> && cd homelab
make up-local            # on the server itself
# or, from a laptop over SSH:
cp ansible/inventory/hosts.example.yml ansible/inventory/hosts.yml && $EDITOR ansible/inventory/hosts.yml
make ping && make up
```

Secrets (Tailscale auth key, Grafana password) are optional for the first run: see [docs/secrets.md](docs/secrets.md).

Useful variations:

| Command | What it does |
| --- | --- |
| `make plan` | Dry run (`--check --diff`) so you can see what would change |
| `make up TAGS=observability` | Apply only one part: `base`, `docker`, `vpn`, `ollama`, `games`, `observability` |
| `make check` | yamllint, ansible-lint, syntax check, `terraform fmt`/`validate`, compose and Prometheus config checks |
| `make tf-plan-tailscale` | Plan the Tailscale policy from `terraform/tailscale` |
| `make stack-up` | Start the monitoring stack again after a reboot |
| `make stack-stop` | Stop the monitoring stack cleanly before shutting down |

`make help` lists everything. Game servers are skipped until you set `game_servers_accept_tos: true`,
because their setup scripts download the games and need you to accept the download terms.
On the Windows laptop the game servers come from the Tinkering `setup.cmd` scripts and the `game_servers` role is skipped.

## What is in here

```text
ansible/
  site.yml, site-local.yml          the whole lab as one playbook
  inventory/                        example inventory (placeholders), group_vars with every knob
  roles/
    common/                         packages, timezone, auto security updates, ufw baseline
                                    (ufw is skipped on WSL)
    docker/                         Docker Engine + Compose plugin, log rotation, shared network
    tailscale/                      Tailscale client, works against Headscale (vpn_provider var),
                                    metrics for node-exporter
    ollama/                         Ollama in Docker, model pulls, custom models from Modelfiles
    game_servers/                   Linux only: installs UT99, Tribes 2, Sauerbraten via github.com/brickbeef/Tinkering
    observability/                  Prometheus, Alertmanager, Grafana, Loki, Alloy, node-exporter,
                                    cAdvisor, ollama-exporter, win-bridge (WSL2 mirrored networking),
                                    starter dashboards and alerts
terraform/
  tailscale/                        tailnet ACL (policy as code) and a one-time bootstrap auth key
  grafana/                          extra dashboards and Grafana-managed alert rules
windows/
  setup.cmd, setup.ps1              Windows laptop bootstrap (WSL2, Tailscale, Ollama, exporters, firewall)
ollama/
  Modelfile.homelab-assistant       starter custom model on qwen2.5:7b
scripts/                            bootstrap, compose checker, dashboard generator, Prometheus render for checks
docs/                               windows-host, laptop-power, alerts, ollama-model, secrets, Phase 0 inventory, runbook, write-up outline
```

### Observability stack

| Signal | Source | Notes |
| --- | --- | --- |
| Host metrics | node-exporter | The WSL2 VM (or the Linux server): CPU, memory, disk, network, systemd units, textfile collector |
| Windows host metrics | windows_exporter (Windows service) | Windows CPU, memory, drives, network, services, processes |
| GPU metrics | nvidia_gpu_exporter (Windows service) | GPU utilization, VRAM, temperature, power (RTX 4060) |
| Container metrics | cAdvisor | Per-container CPU, memory, restarts |
| Logs | Alloy -> Loki | Docker container logs and the systemd journal (covers game servers and tailscaled) |
| LLM health | `ollama-exporter` (this repo) | API up, latency, loaded models, VRAM, plus an optional synthetic probe for tokens/s |
| VPN health | `tailscale metrics write` -> textfile | Needs Tailscale 1.78 or newer |
| Alerts | Prometheus rules -> Alertmanager | Host down, Windows host down, disk almost full or filling fast, container restart loop, Ollama down or slow, GPU temperature high, GPU exporter down, game server not running (info), and a `Watchdog` heartbeat. Optional delivery to Discord or ntfy |
| Game servers | windows_exporter process metrics | `homelab:game_server_running` for UT99, Tribes 2 and Sauerbraten |
| Dashboards | Grafana, provisioned from files | `Homelab overview`, `Ollama` |

Honest limits: the Ollama numbers come from a synthetic probe, not real client traffic; real per-request
tracing is a Phase 3 item. A one-box lab cannot alert on its own death, so the `Watchdog` alert is meant
to feed an external dead-man's-switch (see the [runbook](docs/runbook.md)). On a laptop that powers off or sleeps often, that heartbeat stops
each time; see [docs/laptop-power.md](docs/laptop-power.md) for how the Watchdog and the down alerts are treated.

## Roadmap

Windows-first, with a Linux server as the later migration target.

- [x] **Phase 0: inventory and bootstrap.** Repo scaffold, tooling, CI, Windows bootstrap script, decisions written down.
- [x] **Phase 1: Windows host and WSL2 base.** Ran `windows\setup.cmd` on the Windows 11 laptop and `make up-local` in WSL2 Ubuntu (`common`, `docker`), baked real-world WSL2 mirrored-networking fixes (`win-bridge`, `node-exporter` mount, Docker DNS, `ufw` skip, LF `.gitattributes`) back into the repo, and verified survival across WSL restarts.
- [ ] **Phase 2: services (in progress).** Ollama is live on Windows and scraped from WSL; remaining: verify the `homelab-assistant` Modelfile, apply the Terraform tailnet policy, and wire up the game servers via the Tinkering `setup.cmd` scripts.
- [x] **Phase 3: core observability.** Deployed Prometheus, Grafana, Loki, Alloy, Alertmanager, cAdvisor, `node-exporter`, `windows_exporter`, `nvidia_gpu_exporter`, and `ollama-exporter` with all 10/10 targets green and live dashboards/alerts verified.
- [ ] **Phase 4: alerts, tuning, and write-up.** Wire Discord alert delivery, tune thresholds from real usage (GPU temperature, disk), add log-based alerts and per-request Ollama tracing, run failure drills, and finish the write-up.
- [ ] **Phase 5: migration to a Linux server.** Switch `host_platform: linux` and `ollama_mode: docker`, move Tailscale, Ollama and the
  game servers to Linux, compare before and after (uptime, gaps from sleep, GPU behaviour). This migration is a portfolio story of its own.

## Portfolio write-up checklist

- [x] Architecture diagram that matches reality (includes `win-bridge` and the mirrored-mode flow)
- [ ] One-command rebuild recorded: a terminal recording or screenshots of a from-scratch `make up`
- [ ] Before and after: time to rebuild by hand vs. by code
- [x] Dashboard screenshots (overview, Prometheus targets) with real data, no secrets or hostnames exposed
- [ ] Three failure drills with the alert that fired, the dashboard view, and the fix
- [ ] "What broke" section: honest list of problems hit and how they were found with the telemetry
- [ ] Decisions and trade-offs (why Compose over Kubernetes here, why Prometheus + Loki, why Ansible + Terraform split)
- [ ] Security notes: threat model for the VPN policy, secrets handling, what is not exposed
- [ ] Cost and power: what the lab costs to run
- [x] Public version: sanitized public repo with no real IPs, hostnames, or keys

## Design notes

- **Ansible for the host, Terraform for APIs.** Ansible configures the machine (packages, Docker, services).
  Terraform manages things behind an API (the tailnet policy, Grafana alert rules). Each does what it is good at.
- **Docker Compose, not Kubernetes, for now.** One host does not need an orchestrator. A k3s version is a possible follow-up project.
- **Prometheus + Loki + Grafana + Alloy** are the common open-source stack, so the skills transfer to any employer's setup.
- **Pinned image versions** in `observability_images`; bump them on purpose.
- **Windows-first.** The Windows side is PowerShell (native installers, services, firewall); the Linux side inside WSL2 is Ansible.
  See [docs/windows-host.md](docs/windows-host.md). The same Ansible code targets a Linux server with `host_platform: linux`.

## Security rules for this repo

No real IPs, hostnames, keys or tokens go in git. Secrets live in an `ansible-vault` file or in environment
variables (see [docs/secrets.md](docs/secrets.md)). `.gitignore` blocks `.env`, `vault.yml`, `hosts.yml`, Terraform state and keys.

Container privileges: Alloy mounts the Docker socket read-only (`/var/run/docker.sock:ro`) to read container logs, and
cAdvisor runs `privileged: true`, which is the standard setup for per-container metrics. Neither publishes a host port.
