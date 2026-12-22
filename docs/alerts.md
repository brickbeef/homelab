# Alerts: Discord or ntfy

Alertmanager can send alerts to a **Discord channel** or to your phone with **ntfy**, or both.
Both are one URL, with no SMTP server, mail account or bot token. With neither set, the stack still starts normally:
alerts only show up in the Alertmanager UI (`http://127.0.0.1:9093`).

The URLs live in `.env` in the repo folder inside WSL. `.env` is gitignored. `make up-local` (and `make up`, `make plan`)
reads only the `HOMELAB_*` lines from it and passes them to Ansible, which writes them into the generated
Alertmanager config at `/opt/homelab/observability/alertmanager/alertmanager.yml`.

## Option 1: Discord webhook

1. In Discord: channel settings > Integrations > Webhooks > New Webhook > Copy Webhook URL.
2. In the repo folder in WSL:
   ```bash
   cp -n .env.example .env && echo 'HOMELAB_DISCORD_WEBHOOK_URL=https://discord.com/api/webhooks/PASTE-YOURS-HERE' >> .env
   make up-local TAGS=observability
   ```

Treat the webhook URL like a password: anyone who has it can post to that channel.

## Option 2: ntfy (phone push)

1. Install the **ntfy** app (Android or iOS).
2. Pick a topic name that is hard to guess, because on the public ntfy.sh server anyone who knows the topic can read it.
   For example `homelab-` plus a long random string (`openssl rand -hex 8`). Subscribe to it in the app.
3. In the repo folder in WSL:
   ```bash
   cp -n .env.example .env && echo 'HOMELAB_NTFY_URL=https://ntfy.sh/YOUR-TOPIC' >> .env
   make up-local TAGS=observability
   ```

Ansible adds `?template=alertmanager` to the URL, which makes ntfy format Alertmanager's webhook as a readable notification.

## Both, or something else

Set both lines to get both. `HOMELAB_ALERT_WEBHOOK_URL` sends the raw Alertmanager JSON to any other webhook receiver.
The same values can go in the Ansible vault instead (`vault_alert_discord_webhook_url`, `vault_alert_ntfy_url`,
`vault_alert_webhook_url`); the vault wins if both are set.

After changing `.env`, run `make up-local TAGS=observability` again.

## Test it

```bash
curl -XPOST http://127.0.0.1:9093/api/v2/alerts -H 'Content-Type: application/json' \
  -d '[{"labels":{"alertname":"TestAlert","severity":"warning"},"annotations":{"summary":"test"}}]'
```

The first notification can take about 2 minutes (`group_wait`).

## What is not sent

- `Watchdog` (always firing heartbeat) goes to a silent receiver.
- `severity: info`, used by `GameServerNotRunning`, only shows in the Alertmanager UI, because game servers are often off on purpose.
- Laptop power-offs: see [laptop-power.md](laptop-power.md).
