# Secrets

Rule: **nothing secret is committed, ever.** The repo only holds placeholders.

| Secret | Where it lives | Used by |
| --- | --- | --- |
| Tailscale auth key (one-time, tagged) | `ansible/inventory/group_vars/all/vault.yml`, encrypted with ansible-vault | `tailscale` role, first login only |
| Grafana admin password | `vault.yml` (`vault_grafana_admin_password`), or auto-generated into `ansible/.secrets/` (gitignored) | `observability` role |
| Alert webhook URL | `vault.yml` (`vault_alert_webhook_url`) | Alertmanager |
| Discord webhook URL, ntfy topic URL | `.env` (`HOMELAB_DISCORD_WEBHOOK_URL`, `HOMELAB_NTFY_URL`), or the vault (`vault_alert_discord_webhook_url`, `vault_alert_ntfy_url`) | Alertmanager, see [alerts.md](alerts.md) |
| Tailscale OAuth client | environment variables or `.env` (gitignored) | `terraform/tailscale` |
| Grafana service account token | `TF_VAR_grafana_auth` in `.env` | `terraform/grafana` |

## Ansible Vault

```bash
cp ansible/inventory/group_vars/all/vault.example.yml ansible/inventory/group_vars/all/vault.yml
$EDITOR ansible/inventory/group_vars/all/vault.yml
.venv/bin/ansible-vault encrypt ansible/inventory/group_vars/all/vault.yml
```

`make up` adds `--ask-vault-pass` automatically when `vault.yml` exists. Edit later with
`.venv/bin/ansible-vault edit ansible/inventory/group_vars/all/vault.yml`.
To avoid typing the passphrase, put it in `.vault-pass` (gitignored, `chmod 600`) and run with
`ANSIBLE_ARGS="--vault-password-file ../.vault-pass"`.

## Terraform

State can contain secrets (for example the generated bootstrap key). Keep state out of git (already ignored).
For a real setup use an encrypted remote backend, or keep local state on an encrypted disk.
Prefer a Tailscale **OAuth client** with minimal scopes over a personal API key.

## Container access

Alloy mounts the Docker socket read-only (`/var/run/docker.sock:ro`) to collect container logs, and cAdvisor runs
`privileged: true`, which is the standard setup for per-container metrics. Neither publishes a host port.

## If something leaks

Rotate it first (revoke the Tailscale key, regenerate the Grafana token), then remove it from history.
The repo is public, so run a secret scanner such as `gitleaks` before pushing any change that touches secrets, `.env`,
vault files, Terraform state or other sensitive-adjacent files.
