# Windows laptop host (primary)

The lab runs on a **Windows laptop with an NVIDIA RTX 4060 (laptop GPU, 8 GB VRAM)**. Two layers:

| Layer | What runs there | Set up by |
| --- | --- | --- |
| Windows | Tailscale, Ollama (native, uses the GPU), `windows_exporter`, `nvidia_gpu_exporter`, firewall rules, game servers | `windows\setup.cmd` (this repo) and the Tinkering `setup.cmd` scripts (games) |
| WSL2 Ubuntu | Docker Engine, the observability stack (Prometheus, Grafana, Loki, Alloy, exporters) | `make up-local` inside Ubuntu |

A Linux home server is a later migration target. The same Ansible code supports it with `host_platform: linux`.

## Steps

1. **Windows side.** Right-click `windows\setup.cmd` and choose *Run as administrator*. It is idempotent, logs to
   `%LOCALAPPDATA%\homelab\setup.log`, and pauses at the end so you can read errors.
   Add `-MirroredNetworking` (PowerShell: `.\setup.ps1 -MirroredNetworking`) to also set WSL mirrored networking.
   If WSL or Ubuntu was just installed, restart, open Ubuntu once and create your Linux user.
2. **Sign in to Tailscale** from the tray icon.
3. **WSL side.** In Ubuntu: `git clone <this repo> homelab && cd homelab && make up-local`.
   You need `make`, `git` and `python3-venv`; `scripts/bootstrap.sh` installs them.
4. **Check.** Open Grafana at `http://localhost:3000` (or the Grafana port from WSL). In Prometheus, *Status > Targets*
   should show `windows`, `gpu` and `ollama` as up.

## What `windows\setup.cmd` does

- Checks that **winget** exists. Without it, Tailscale and Ollama are skipped with a hint; WSL and the exporters do not need winget.
- Enables **WSL2** and installs **Ubuntu** (`wsl --install -d Ubuntu --no-launch`). Skipped if an Ubuntu distro exists.
- Installs **Tailscale for Windows** (`winget install Tailscale.Tailscale`) and reports whether it is signed in. It never handles your login.
- Installs **Ollama for Windows** (`winget install Ollama.Ollama`) and sets `OLLAMA_HOST=0.0.0.0:11434` for your user so WSL can reach it in NAT mode.
  Restart Ollama from the tray after this.
- Installs **windows_exporter** 0.32.2 (MSI, checksum-verified) with collectors `cpu,memory,logical_disk,net,os,system,service,process`, port 9182.
- Installs **nvidia_gpu_exporter** 2.2.0 (zip, checksum-verified) as a Windows service, port 9835. It reads NVML from the NVIDIA driver.
- Adds Windows Firewall rules named `homelab ...` for TCP 9182, 9835 and 11434, allowing only `127.0.0.1`, the WSL adapter subnet and the
  Tailscale range (100.64.0.0/10). Re-running refreshes the WSL subnet. Game server ports are left to the Tinkering scripts.

Options: `-SkipWsl`, `-SkipTailscale`, `-SkipOllama`, `-SkipExporters`, `-SkipFirewall`.

## How WSL reaches Windows

Prometheus and the `ollama-exporter` run in Docker inside WSL, so they need a route to the Windows side.

1. **Mirrored networking (preferred, Windows 11 22H2 or newer).** In `%USERPROFILE%\.wslconfig`:
   ```ini
   [wsl2]
   networkingMode=mirrored
   ```
   Then `wsl --shutdown`. WSL shares the Windows network: `localhost` in WSL is the Windows `localhost`.
   From a Docker container, `localhost` is the container itself, so the stack uses `host.docker.internal`
   (mapped to the Docker host gateway) instead.
2. **NAT mode (default).** WSL has its own virtual network. The Windows host is the default gateway inside WSL:
   `ip -4 route show default`. The gateway IP can change after a reboot, so re-run `make up-local` if targets go down.

The observability role detects this automatically (`windows_host_reach: auto`): it tries Ollama on `localhost`, otherwise
uses the gateway IP. Force it with `windows_host_reach: localhost` or `gateway`.

## Game servers on Windows

On Windows the game servers (UT99, Tribes 2, Sauerbraten) are installed with their own `windows\setup.cmd` in
[brickbeef/Tinkering](https://github.com/brickbeef/Tinkering). The Ansible `game_servers` role is **skipped** when
`host_platform: windows`. Monitoring them is a stub for now (see TODO in the observability role): a small PowerShell probe that
checks the game process and does a UDP query, exposed as Prometheus metrics.

## GPU and Ollama

- `ollama_mode: windows_native` (default): Ollama runs on Windows and uses the 4060. The `ollama` role does nothing.
- `ollama_mode: docker`: Ollama runs in a container managed by the `ollama` role (Linux server later). GPU in Docker on WSL needs the
  NVIDIA Container Toolkit and is not wired up.
- The 4060 laptop GPU has 8 GB VRAM. Models that fit in 8 GB (roughly 7-8B parameters at 4-bit) run fully on the GPU; bigger ones spill to
  system RAM and get slower. The `Ollama` dashboard compares GPU VRAM with the memory Ollama reports for loaded models.

## Laptop realities

Sleep and hibernate stop everything and create gaps in the graphs. See [laptop-power.md](laptop-power.md).
