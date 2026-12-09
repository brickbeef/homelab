# homelab

A home server rebuilt from code. One command takes a fresh Debian or Ubuntu box to a running lab:
VPN, a self-hosted LLM, game servers, and a full observability stack, with the monitoring
installed as part of the same code rather than bolted on afterwards.

> Status: **scaffold (Phase 0 done, Phase 1 next).** The Ansible roles and the observability stack are
> written and lint-clean, but have not yet been run against a real host. See the [roadmap](#roadmap).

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
  subgraph control["Control machine (laptop or the server itself)"]
    make["make up"] --> ansible["Ansible playbook"]
    tf["Terraform<br/>(Tailscale policy, Grafana alerts)"]
  end

  ansible -->|SSH or local| host

  subgraph host["Home server (Debian / Ubuntu)"]
    direction TB
    base["common + docker<br/>ufw, updates, Docker Engine"]
    ts["Tailscale / Headscale client"]
    subgraph svc["Services"]
      ollama["Ollama (Docker)<br/>custom LLM"]
      games["Game servers (systemd)<br/>UT99, Tribes 2, Sauerbraten"]
    end
    subgraph obs["Observability (Docker Compose)"]
      prom["Prometheus"] --> am["Alertmanager"]
      graf["Grafana"]
      loki["Loki"]
      alloy["Alloy<br/>(logs shipper)"] --> loki
      nodee["node-exporter"] --> prom
      cadv["cAdvisor"] --> prom
      oexp["ollama-exporter<br/>(latency, tokens/s)"] --> prom
      prom --> graf
      loki --> graf
    end
    ollama -. "API probe" .-> oexp
    ts -. "tailscale metrics (textfile)" .-> nodee
    games -. "journald" .-> alloy
    svc -. "container logs" .-> alloy
  end

  tf -->|API| tsnet(["Tailnet"])
  tf -->|API| graf
  ts <--> tsnet
  phone(["Your devices"]) <-->|"WireGuard"| tsnet
  am -->|"webhook (optional)"| notify(["Phone / chat notification"])
```

Nothing listens on the public internet. Game servers and dashboards are reachable over the tailnet only
(`ufw` rules are scoped to `tailscale0` by default).

## Quick start

On a Debian or Ubuntu machine you can log in to:

```bash
git clone <this repo> && cd homelab

# 1. Secrets (once): see docs/secrets.md
cp ansible/inventory/group_vars/all/vault.example.yml ansible/inventory/group_vars/all/vault.yml
$EDITOR ansible/inventory/group_vars/all/vault.yml        # Tailscale auth key etc.
ansible-vault encrypt ansible/inventory/group_vars/all/vault.yml   # after `make bootstrap`, use .venv/bin/ansible-vault

# 2a. Configure this machine directly
make up-local

# 2b. ...or configure a remote server over SSH
cp ansible/inventory/hosts.example.yml ansible/inventory/hosts.yml && $EDITOR ansible/inventory/hosts.yml
make ping
make up
```

Useful variations:

| Command | What it does |
| --- | --- |
| `make plan` | Dry run (`--check --diff`) so you can see what would change |
| `make up TAGS=observability` | Apply only one part: `base`, `docker`, `vpn`, `ollama`, `games`, `observability` |
| `make check` | yamllint, ansible-lint, syntax check, `terraform fmt`/`validate`, compose and Prometheus config checks |
| `make tf-plan-tailscale` | Plan the Tailscale policy from `terraform/tailscale` |

`make help` lists everything. Game servers are skipped until you set `game_servers_accept_tos: true`,
because their setup scripts download the games and need you to accept the download terms.

## What is in here

```text
ansible/
  site.yml, site-local.yml          the whole lab as one playbook
  inventory/                        example inventory (placeholders), group_vars with every knob
  roles/
    common/                         packages, timezone, auto security updates, ufw baseline
    docker/                         Docker Engine + Compose plugin, log rotation, shared network
    tailscale/                      Tailscale client, works against Headscale (vpn_provider var),
                                    metrics for node-exporter
    ollama/                         Ollama in Docker, model pulls, custom models from Modelfiles
    game_servers/                   installs UT99, Tribes 2, Sauerbraten via github.com/brickbeef/Tinkering
    observability/                  Prometheus, Alertmanager, Grafana, Loki, Alloy, node-exporter,
                                    cAdvisor, ollama-exporter, starter dashboards and alerts
terraform/
  tailscale/                        tailnet ACL (policy as code) and a one-time bootstrap auth key
  grafana/                          extra dashboards and Grafana-managed alert rules
scripts/                            bootstrap, compose checker, dashboard generator
docs/                               secrets, Windows hosts, Phase 0 inventory, runbook, write-up outline
```

### Observability stack

| Signal | Source | Notes |
| --- | --- | --- |
| Host metrics | node-exporter | CPU, memory, disk, network, systemd units, textfile collector |
| Container metrics | cAdvisor | Per-container CPU, memory, restarts |
| Logs | Alloy -> Loki | Docker container logs and the systemd journal (covers game servers and tailscaled) |
| LLM health | `ollama-exporter` (this repo) | API up, latency, loaded models, VRAM, plus an optional synthetic probe for tokens/s |
| VPN health | `tailscale metrics write` -> textfile | Needs Tailscale 1.78 or newer |
| Alerts | Prometheus rules -> Alertmanager | Host down, disk almost full or filling fast, container restart loop, Ollama down or slow, and a `Watchdog` heartbeat |
| Dashboards | Grafana, provisioned from files | `Homelab overview`, `Ollama` |

Honest limits: the Ollama numbers come from a synthetic probe, not real client traffic; real per-request
tracing is a Phase 3 item. A one-box lab cannot alert on its own death, so the `Watchdog` alert is meant
to feed an external dead-man's-switch (see the [runbook](docs/runbook.md)).

## Roadmap

- [x] **Phase 0: inventory and bootstrap.** Repo scaffold, tooling, CI, decisions written down.
  Remaining: fill in [docs/phase0-inventory.md](docs/phase0-inventory.md) from the real host.
- [ ] **Phase 1: base host and Docker (Ansible).** Run `common` and `docker` against the real server, fix what
  the real OS teaches us, add SSH hardening and a backup of `/opt/homelab` state.
  Exit test: a fresh VM goes from nothing to "Docker running, firewall on" with one command, twice, with no changes on the second run.
- [ ] **Phase 2: services as code.** Tailscale or Headscale join, Ollama with the real model and Modelfile,
  game servers, per-game health checks. Terraform owns the tailnet policy.
  Exit test: destroy the VM, rebuild it, and all services are back and reachable over the tailnet.
- [ ] **Phase 3: observability.** Deploy the stack on the real host, confirm every target is up, wire up real Ollama request
  metrics (reverse proxy or OpenTelemetry in front of Ollama), game-server probes, log-based alerts.
  Exit test: every service has at least one metric and one alert.
- [ ] **Phase 4: alerts, dashboards, write-up.** Tune thresholds from real data, route alerts to a phone, set up the
  dead-man's-switch, run failure drills (fill the disk, kill a container, take the VPN down), publish the write-up.
  Exit test: each drill produces the alert and dashboard evidence described in [docs/portfolio-writeup.md](docs/portfolio-writeup.md).

## Portfolio write-up checklist

- [ ] Architecture diagram that matches reality (update the one above after Phase 3)
- [ ] One-command rebuild recorded: a terminal recording or screenshots of a from-scratch `make up`
- [ ] Before and after: time to rebuild by hand vs. by code
- [ ] Dashboard screenshots (overview, Ollama) with real data, secrets and hostnames blurred
- [ ] Three failure drills with the alert that fired, the dashboard view, and the fix
- [ ] "What broke" section: honest list of problems hit and how they were found with the telemetry
- [ ] Decisions and trade-offs (why Compose over Kubernetes here, why Prometheus + Loki, why Ansible + Terraform split)
- [ ] Security notes: threat model for the VPN policy, secrets handling, what is not exposed
- [ ] Cost and power: what the lab costs to run
- [ ] Public version: a sanitized copy of this repo or a blog post, with no real IPs, hostnames or keys

## Design notes

- **Ansible for the host, Terraform for APIs.** Ansible configures the machine (packages, Docker, services).
  Terraform manages things behind an API (the tailnet policy, Grafana alert rules). Each does what it is good at.
- **Docker Compose, not Kubernetes, for now.** One host does not need an orchestrator. A k3s version is a possible follow-up project.
- **Prometheus + Loki + Grafana + Alloy** are the common open-source stack, so the skills transfer to any employer's setup.
- **Pinned image versions** in `observability_images`; bump them on purpose.
- **Windows host?** This targets Linux. See [docs/windows-host.md](docs/windows-host.md) for what changes under WSL2 or Docker Desktop.

## Security rules for this repo

No real IPs, hostnames, keys or tokens go in git. Secrets live in an `ansible-vault` file or in environment
variables (see [docs/secrets.md](docs/secrets.md)). `.gitignore` blocks `.env`, `vault.yml`, `hosts.yml`, Terraform state and keys.
