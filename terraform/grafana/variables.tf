variable "grafana_url" {
  description = "Grafana base URL, e.g. http://127.0.0.1:3000 (reach it over the tailnet or an SSH tunnel)."
  type        = string
}

variable "grafana_auth" {
  description = "Service account token (preferred) or user:password. Pass via TF_VAR_grafana_auth, never a tfvars file in git."
  type        = string
  sensitive   = true
}

variable "alert_webhook_url" {
  description = "Webhook for the Grafana-managed contact point. Empty disables it."
  type        = string
  default     = ""
  sensitive   = true
}

variable "log_error_threshold" {
  description = "Error lines in 5 minutes before the log-error alert fires."
  type        = number
  default     = 20
}
