#!/usr/bin/env bash
# Fresh machine -> running lab. Run on the machine you want to configure (or on a laptop that can
# SSH to it, after copying ansible/inventory/hosts.example.yml to hosts.yml).
set -euo pipefail

cd "$(dirname "$0")/.."

if [[ -f /etc/os-release ]]; then
  . /etc/os-release
  case "${ID:-}${ID_LIKE:-}" in
    *debian* | *ubuntu*) ;;
    *) echo "This lab targets Debian/Ubuntu hosts (found: ${PRETTY_NAME:-unknown})." >&2; exit 1 ;;
  esac
fi

need=()
command -v make >/dev/null || need+=(make)
command -v git >/dev/null || need+=(git)
python3 -c 'import venv, ensurepip' 2>/dev/null || need+=(python3-venv)
command -v python3 >/dev/null || need+=(python3)
if ((${#need[@]})); then
  echo "Installing prerequisites: ${need[*]}"
  sudo apt-get update -qq
  sudo apt-get install -y "${need[@]}"
fi

if [[ ! -f ansible/inventory/group_vars/all/vault.yml ]]; then
  echo "Note: no ansible/inventory/group_vars/all/vault.yml yet. Copy vault.example.yml, fill it in and"
  echo "      encrypt it (docs/secrets.md) before the first run if you want Tailscale to join automatically."
fi

if [[ ${1:-} == "--local" ]]; then
  exec make up-local
fi
echo "Bootstrapped. Next: copy ansible/inventory/hosts.example.yml to hosts.yml, then run: make ping && make up"
make bootstrap
