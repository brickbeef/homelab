variable "admin_users" {
  description = "Tailnet user logins (emails) allowed to reach everything. Example: [\"you@example.com\"]"
  type        = list(string)
}

variable "server_tag" {
  description = "Tag applied to the homelab server."
  type        = string
  default     = "tag:homelab"
}

variable "game_ports" {
  description = "Game server ports reachable by any tailnet member (ACL syntax, e.g. udp ports as \"7777\")."
  type        = list(string)
  default     = ["7777", "28000", "28785"]
}

variable "create_server_auth_key" {
  description = "Create a one-time auth key for bootstrapping the server."
  type        = bool
  default     = false
}

variable "server_key_expiry_seconds" {
  description = "Lifetime of the bootstrap key."
  type        = number
  default     = 3600
}

variable "overwrite_existing_acl" {
  description = "Set true on first apply to replace the policy currently in the admin console. Review `terraform plan` first."
  type        = bool
  default     = false
}
