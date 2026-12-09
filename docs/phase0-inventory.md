# Phase 0: inventory

Fill this in from the real host before starting Phase 1. The current primary host is a Windows laptop with an RTX 4060 (8 GB); the Linux server is a later migration target. Do not paste IP addresses, hostnames or keys:
describe, don't identify.

## Host

Already known: Windows laptop, NVIDIA RTX 4060 laptop GPU, assume 8 GB VRAM.

- [ ] OS and version (`cat /etc/os-release`): ______
- [ ] CPU / RAM / disks (`lscpu`, `free -h`, `lsblk`): ______
- [ ] Windows version and build (`winver`), and the WSL version (`wsl --version`): ______
- [ ] Bare metal, VM, or WSL2: WSL2 on Windows
- [ ] GPU (`lspci | grep -i vga`), driver version, VRAM: ______
- [ ] SSH access method (key, user with sudo): ______
- [ ] Is it behind CGNAT? (affects whether anything can be reached without the VPN): ______

## VPN

- [ ] Tailscale (hosted) or Headscale (self-hosted)? Tailscale
- [ ] If Headscale: where does the control server run, and is there a domain and TLS for it? ______
- [ ] Current ACLs: any existing tags or groups to preserve? ______

## LLM

- [ ] Ollama installed how today (package, Docker)? ______
- [ ] Base model and any Modelfile or fine-tune that makes it "custom": ______
- [ ] Model size and expected memory use: ______

## Game servers

- [ ] Which to include: UT99 / Tribes 2 / Sauerbraten / Daggerfall Unity (single-player, no server): ______
- [ ] Who connects (just you, friends over the tailnet, anyone on the LAN)? ______

## Observability

- [ ] Where should alerts go (phone push, chat webhook, email)? ______
- [ ] Retention wanted for metrics and logs (defaults: 30 days): ______
- [ ] How much disk can the stack use? ______

## Backups

- [ ] What state must survive a rebuild (Ollama models, game saves and configs, Grafana data, Prometheus history)? ______
- [ ] Where do backups go? ______
