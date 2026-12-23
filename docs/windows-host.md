# Windows laptop host (primary)

The lab runs on a **Windows laptop with an NVIDIA RTX 4060 (laptop GPU, 8 GB VRAM)**. Two layers:

| Layer | What runs there | Set up by |
| --- | --- | --- |
| Windows | Tailscale, Ollama (native, uses the GPU), `windows_exporter`, `nvidia_gpu_exporter`, firewall rules, game servers | `windows\setup.cmd` (this repo) and the Tinkering `setup.cmd` scripts (games) |
| WSL2 Ubuntu | Docker Engine, the observability stack (Prometheus, Grafana, Loki, Alloy, exporters) | `make up-local` inside Ubuntu |

A Linux home server is a later migration target. The same Ansible code supports it with `host_platform: linux`.

## Steps

1. **Windows side.** Right-click `windows\setup.cmd` and choose *Run as administrator*. It is idempotent, logs to
   `%LOCALAPPDATA%\homelab\setup.log`, and pauses at the end so you can read errors. With no arguments it first shows **Step 1**:
   - `[1] One-click auto setup`: runs every phase without questions, as before.
   - `[2] Guided setup`: opens `windows\GUIDED-SETUP.txt` in Notepad and runs `setup.ps1 -Guided`, which explains each
     Windows phase (WSL2 and `.wslconfig`, Tailscale, Ollama, `windows_exporter`, `nvidia_gpu_exporter`, firewall) and asks
     `[Enter] Run step | [S] Skip | [Q] Quit`.
   - `[3] Walkthrough only`: opens `windows\GUIDED-SETUP.txt` for doing it by hand and runs nothing. This works without admin.

   With arguments, `setup.cmd` skips the menu and passes them to `setup.ps1` (for example `setup.cmd -Guided`).
   It sets WSL mirrored networking by default (Windows 11 22H2 or newer). Add `-NatNetworking`
   (PowerShell: `.\setup.ps1 -NatNetworking`) to leave WSL networking unchanged. `-MirroredNetworking` still works and does nothing extra.
   If WSL or Ubuntu was just installed, restart, open Ubuntu once and create your Linux user.
2. **Sign in to Tailscale** from the tray icon.
3. **WSL side.** In Ubuntu: `git clone <this repo> homelab && cd homelab && make up-local`.
   You need `make`, `git` and `python3-venv`; `scripts/bootstrap.sh` installs them.
4. **Check.** Open Grafana at `http://localhost:3000` (or the Grafana port from WSL). In Prometheus, *Status > Targets*
   should show `windows`, `gpu` and `ollama` as up.

## What `windows\setup.cmd` does

- Checks that **winget** exists. Without it, Tailscale and Ollama are skipped with a hint; WSL and the exporters do not need winget.
- Enables **WSL2** and installs **Ubuntu** (`wsl --install -d Ubuntu --no-launch`). Skipped if an Ubuntu distro exists.
- Sets **`networkingMode=mirrored`** in `%USERPROFILE%\.wslconfig` on Windows 11 22H2 (build 22621) or newer, unless `-NatNetworking`
  is passed. If `.wslconfig` already exists it is backed up to `.wslconfig.homelab-backup` first, and a different
  `networkingMode` already set there is left alone. Run `wsl --shutdown` once afterwards to apply it.
- Caps **WSL memory at 2 GB** (`memory=2GB` under `[wsl2]`) and sets **`autoMemoryReclaim=gradual`** under `[experimental]` in
  `%USERPROFILE%\.wslconfig`, so WSL leaves memory for games and Windows and gives cached memory back when it is idle.
  A `memory=` or `autoMemoryReclaim=` line that is already set is left alone. See [Memory limit for a gaming laptop](#memory-limit-for-a-gaming-laptop).
- Installs **Tailscale for Windows** (`winget install Tailscale.Tailscale`) and reports whether it is signed in. It never handles your login.
- Installs **Ollama for Windows** (`winget install Ollama.Ollama`) and sets `OLLAMA_HOST=0.0.0.0:11434` for your user so WSL can reach it in NAT mode.
  Restart Ollama from the tray after this.
- Installs **windows_exporter** 0.32.2 (MSI, checksum-verified) with collectors `cpu,memory,logical_disk,net,os,system,service,process`, port 9182.
- Installs **nvidia_gpu_exporter** 2.2.0 (zip, checksum-verified) as a Windows service, port 9835. It reads NVML from the NVIDIA driver.
- Adds Windows Firewall rules named `homelab ...` for TCP 9182, 9835 and 11434, allowing only `127.0.0.1`, the WSL adapter subnet and the
  Tailscale range (100.64.0.0/10). Re-running refreshes the WSL subnet. Game server ports are left to the Tinkering scripts.

Options: `-NatNetworking`, `-MirroredNetworking` (default, kept for compatibility), `-SkipWsl`, `-SkipTailscale`, `-SkipOllama`,
`-SkipExporters`, `-SkipFirewall`.

## How WSL reaches Windows

Prometheus and the `ollama-exporter` run in Docker inside WSL, so they need a route to the Windows side.

1. **Mirrored networking (default here, set by `windows\setup.cmd`; Windows 11 22H2 or newer).** In `%USERPROFILE%\.wslconfig`:
   ```ini
   [wsl2]
   networkingMode=mirrored
   ```
   Then `wsl --shutdown`. WSL shares the Windows network: `localhost` in WSL is the Windows `localhost`, and there is no
   separate WSL virtual network whose address changes after a reboot.
   From a Docker container, `localhost` is the container itself, so the stack uses `host.docker.internal`
   (mapped to the Docker host gateway, `172.17.0.1`) instead.

   **`win-bridge`.** With mirrored networking, containers on the Docker bridge cannot reach Windows services through
   `host.docker.internal` (`172.17.0.1` refuses the connection), and mirrored mode reserves the Windows port numbers on
   every address inside WSL. The observability role therefore runs a small permanent container, `win-bridge`
   (`network_mode: host`, `restart: unless-stopped`, built from the `ollama-exporter` image), that listens on offset
   ports on the docker0 address and forwards to the Windows services on localhost:

   | Listen on `172.17.0.1` | Forward to Windows `127.0.0.1` | Service |
   | --- | --- | --- |
   | `19182` | `9182` | `windows_exporter` |
   | `19835` | `9835` | `nvidia_gpu_exporter` |
   | `21434` | `11434` | Ollama (used by `ollama-exporter`) |

   Prometheus scrapes `host.docker.internal:19182` and `:19835`, and `ollama-exporter` calls `host.docker.internal:21434`.
   `win-bridge` only binds to `172.17.0.1` (Docker's private bridge), never to a LAN address. It is not started on Linux
   or in NAT mode.

   Firewall: with mirrored networking, connections from WSL and its containers to Windows services arrive on the
   Windows loopback or from an address the existing `homelab ...` rules already allow (`127.0.0.1`, the WSL subnet if one
   exists, and Tailscale). The rules are unchanged. If the `windows`, `gpu` or `ollama` targets stay down after
   `wsl --shutdown`, check those rules and, on Windows 11, the Hyper-V firewall
   (`Get-NetFirewallHyperVVMSetting -PolicyStore ActiveStore`). Fallback: set `windows_host_reach: gateway`, or go back to
   NAT by removing the `networkingMode=mirrored` line and running `wsl --shutdown`.
2. **NAT mode (WSL default, used if mirrored networking is off).** WSL has its own virtual network. The Windows host is the default gateway inside WSL:
   `ip -4 route show default`. The gateway IP can change after a reboot, so re-run `make up-local` if targets go down.

The observability role detects this automatically (`windows_host_reach: auto`): it tries Ollama on `localhost`, otherwise
uses the gateway IP. Force it with `windows_host_reach: localhost` or `gateway`.

## Memory limit for a gaming laptop

The laptop is also used for games, so WSL should not hold on to a large share of RAM. `windows\setup.cmd` writes this to
`%USERPROFILE%\.wslconfig` (backing up an existing file to `.wslconfig.homelab-backup` first):

```ini
[wsl2]
networkingMode=mirrored
memory=2GB

[experimental]
autoMemoryReclaim=gradual
```

- `memory=2GB` is the most RAM the WSL2 VM can use. Without it, WSL2 may use up to half of installed RAM.
  The monitoring stack (Prometheus, Grafana, Loki, Alloy and the exporters) fits in 2 GB.
- `autoMemoryReclaim=gradual` slowly returns cached memory from WSL to Windows after WSL has been idle for a few minutes.
- Apply changes with `wsl --shutdown`, then open Ubuntu again.
- **Bump it** if containers are killed or builds run out of memory (check `dmesg | grep -i -E 'oom|killed process'` in Ubuntu):
  change `memory=2GB` to `memory=4GB`, or to `6GB` on a 16 GB laptop or more.
- **Remove it** by deleting the `memory=2GB` and `autoMemoryReclaim=gradual` lines (or restore `.wslconfig.homelab-backup`),
  then run `wsl --shutdown`.
- Setup never overwrites a `memory=` or `autoMemoryReclaim=` value that is already in `.wslconfig`.
- Check: in Task Manager, *Details*, the `vmmemWSL` process shows how much memory WSL is using.

## Game servers on Windows

All three game servers from [brickbeef/Tinkering](https://github.com/brickbeef/Tinkering) are part of the lab:
**UT99**, **Tribes 2** and **Sauerbraten**. Daggerfall Unity is single-player, so it has no server and is not monitored.

| Server | Windows setup | Server process | Ports |
| --- | --- | --- | --- |
| UT99 TDM | `ut99-tdm-server\windows\setup.cmd` | `ucc.exe` | UDP 7777-7779, 8777 |
| Tribes 2 | `tribes2-server\windows\setup.cmd` | `Tribes2.exe` | UDP 28000 |
| Sauerbraten | `sauerbraten-server\windows\setup.cmd` | `sauerbraten.exe -d` | UDP 28785-28786 |

On Windows they are installed with those `setup.cmd` scripts and started or stopped from their desktop icons.
The Ansible `game_servers` role is **skipped** when `host_platform: windows`; on a Linux server it installs all three.

Monitoring: `windows_exporter` already collects per-process metrics (`process` collector). Prometheus turns them into
`homelab:game_server_running{game="ut99"|"tribes2"|"sauerbraten"}` (1 = running, 0 = not), and the informational alert
`GameServerNotRunning` shows in the Alertmanager UI if one has been stopped for 30 minutes while Windows is up.
It does not notify, because the servers are started by hand and are often off on purpose. Notes:

- The process label is the executable name without `.exe`. If a server runs under a different executable name, its
  recording rule in `ansible/roles/observability/files/prometheus/rules/homelab.yml` needs that name.
- `Tribes2.exe` is both the dedicated server and the game client, so playing Tribes 2 counts as running.
- A UDP query probe (players, map) is still a Phase 3 item.

## GPU and Ollama

- `ollama_mode: windows_native` (default): Ollama runs on Windows and uses the 4060. The `ollama` role does nothing.
- `ollama_mode: docker`: Ollama runs in a container managed by the `ollama` role (Linux server later). GPU in Docker on WSL needs the
  NVIDIA Container Toolkit and is not wired up.
- Default model: `qwen2.5:7b`, plus the starter custom model `homelab-assistant`. See [ollama-model.md](ollama-model.md).
- The 4060 laptop GPU has 8 GB VRAM. Models that fit in 8 GB (roughly 7-8B parameters at 4-bit) run fully on the GPU; bigger ones spill to
  system RAM and get slower. The `Ollama` dashboard compares GPU VRAM with the memory Ollama reports for loaded models.

## Laptop realities

Sleep and hibernate stop everything and create gaps in the graphs. See [laptop-power.md](laptop-power.md).
