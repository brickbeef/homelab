# Auth: set TAILSCALE_OAUTH_CLIENT_ID and TAILSCALE_OAUTH_CLIENT_SECRET (and optionally
# TAILSCALE_TAILNET) in the environment. Nothing secret lives in this folder.
# Headscale users: this provider only talks to Tailscale's hosted control plane. For Headscale,
# keep the same policy file and load it through headscale's `policy.path` (Ansible role TODO).
provider "tailscale" {}

# The tailnet access policy, as code. Edit policy.hujson.tftpl, not the admin console.
resource "tailscale_acl" "this" {
  acl = templatefile("${path.module}/policy.hujson.tftpl", {
    admin_users = var.admin_users
    server_tag  = var.server_tag
    game_ports  = var.game_ports
  })
  overwrite_existing_content = var.overwrite_existing_acl
}

# A short-lived, single-use, tagged key for the Ansible run. Create it, put the value in the
# ansible vault, apply, and let it expire. State holds the key: keep state private.
resource "tailscale_tailnet_key" "server" {
  count         = var.create_server_auth_key ? 1 : 0
  reusable      = false
  ephemeral     = false
  preauthorized = true
  expiry        = var.server_key_expiry_seconds
  description   = "homelab server bootstrap"
  tags          = [var.server_tag]

  depends_on = [tailscale_acl.this]
}
