# Phase 0: inventory

Fill this in from the real server before starting Phase 1. Do not paste IP addresses, hostnames or keys:
describe, don't identify.

## Host

- [ ] OS and version (`cat /etc/os-release`): ______
- [ ] CPU / RAM / disks (`lscpu`, `free -h`, `lsblk`): ______
- [ ] Bare metal, VM, or WSL2: ______
- [ ] GPU (`lspci | grep -i vga`), driver version, VRAM: ______
- [ ] SSH access method (key, user with sudo): ______
- [ ] Is it behind CGNAT? (affects whether anything can be reached without the VPN): ______

## VPN

- [ ] Tailscale (hosted) or Headscale (self-hosted)? ______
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
