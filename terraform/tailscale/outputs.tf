output "server_auth_key" {
  description = "One-time key for the Ansible vault (vault_tailscale_auth_key). Null unless create_server_auth_key is true."
  value       = try(tailscale_tailnet_key.server[0].key, null)
  sensitive   = true
}
