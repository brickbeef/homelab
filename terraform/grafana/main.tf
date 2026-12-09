# Grafana objects that are better as Terraform than file provisioning: alert rules, contact
# points and routing. Dashboards that ship with the host come from the Ansible role (file
# provisioning); this folder is for extras you want versioned and planned.
provider "grafana" {
  url  = var.grafana_url
  auth = var.grafana_auth
}

resource "grafana_folder" "homelab" {
  title = "Homelab (Terraform)"
}

# Extra dashboards: drop *.json exports into ./dashboards and they are applied.
resource "grafana_dashboard" "extra" {
  for_each    = fileset("${path.module}/dashboards", "*.json")
  folder      = grafana_folder.homelab.id
  config_json = file("${path.module}/dashboards/${each.value}")
  overwrite   = true
}

# Contact point for Grafana-managed alerts. Optional: the baseline alerts live in Prometheus
# and Alertmanager (role: observability). Use this for alerts written against Loki logs.
resource "grafana_contact_point" "webhook" {
  count = var.alert_webhook_url == "" ? 0 : 1
  name  = "homelab-webhook"

  webhook {
    url = var.alert_webhook_url
  }
}

# Example Grafana-managed alert on logs: more than 20 error lines in 5 minutes.
resource "grafana_rule_group" "log_errors" {
  name             = "log-errors"
  folder_uid       = grafana_folder.homelab.uid
  interval_seconds = 60

  rule {
    name      = "Error burst in logs"
    condition = "C"
    for       = "5m"

    data {
      ref_id         = "A"
      datasource_uid = "loki"
      relative_time_range {
        from = 300
        to   = 0
      }
      model = jsonencode({
        refId     = "A"
        queryType = "instant"
        expr      = "sum(count_over_time({job=~\"docker|systemd-journal\"} |~ \"(?i)(error|fatal|panic)\" [5m]))"
      })
    }

    data {
      ref_id         = "B"
      datasource_uid = "__expr__"
      relative_time_range {
        from = 300
        to   = 0
      }
      model = jsonencode({
        refId      = "B"
        type       = "reduce"
        expression = "A"
        reducer    = "last"
      })
    }

    data {
      ref_id         = "C"
      datasource_uid = "__expr__"
      relative_time_range {
        from = 300
        to   = 0
      }
      model = jsonencode({
        refId      = "C"
        type       = "threshold"
        expression = "B"
        conditions = [{ evaluator = { type = "gt", params = [var.log_error_threshold] } }]
      })
    }

    no_data_state  = "OK"
    exec_err_state = "Error"
    labels         = { severity = "warning" }
    annotations    = { summary = "More than ${var.log_error_threshold} error lines in 5 minutes" }
  }
}
