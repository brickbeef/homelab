# If the server is a Windows machine

The playbooks target Debian and Ubuntu. If the home server runs Windows, the options are, in order of preference:

1. **Dual boot or a dedicated Linux install.** Best for a server. Everything here works unchanged.
2. **A Linux VM** (Hyper-V or VirtualBox) with a bridged network adapter. Treat the VM as the host, and point the inventory at it.
   GPU passthrough for Ollama is hard on Windows hypervisors.
3. **WSL2 (Ubuntu) with Docker.** Works for the Docker-based parts, with these changes:
   - Enable systemd in WSL (`/etc/wsl.conf`: `[boot] systemd=true`), or game servers and the Tailscale timer will not run.
     Use `make up-local` from inside WSL.
   - `ufw` inside WSL does not protect the Windows host. Use Windows Defender Firewall rules instead and skip the
     `common` firewall tasks (`common_ufw_enabled: false`).
   - Networking is NAT by default, so other devices cannot reach ports published in WSL. Use mirrored networking mode
     (`networkingMode=mirrored` in `.wslconfig`) or run Tailscale on the Windows side and reach WSL through it.
   - node-exporter and cAdvisor report the WSL VM, not the Windows host. Add `windows_exporter` on the Windows side
     for host-level metrics.
   - Ollama on NVIDIA GPUs works through WSL2 GPU support. Native Ollama for Windows is another option; point the
     exporter at it with `OLLAMA_URL=http://host.docker.internal:11434`.
4. **Docker Desktop on Windows.** Possible for the Compose stacks, but the `common`, `docker` and `tailscale` roles do not
   apply, and the Docker socket and `/var/log/journal` mounts in the Alloy config have to be rewritten.

The game servers in `brickbeef/Tinkering` have native Windows setup scripts as well, so on a Windows host they can run
there directly instead of through this repo.
