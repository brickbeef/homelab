# One-command homelab. Run `make help`.
SHELL := /bin/bash
VENV ?= .venv
BIN := $(abspath $(VENV))/bin
ANSIBLE_DIR := ansible
TAGS ?=
LIMIT ?=
ANSIBLE_ARGS ?=
VAULT_ARGS := $(if $(wildcard $(ANSIBLE_DIR)/inventory/group_vars/all/vault.yml),--ask-vault-pass,)
TAG_ARGS := $(if $(TAGS),--tags $(TAGS),)
LIMIT_ARGS := $(if $(LIMIT),--limit $(LIMIT),)
# Allow a tool already on PATH (CI, or a box that installed them another way).
PY ?= python3

.DEFAULT_GOAL := help

.PHONY: help
help: ## Show this help
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-18s\033[0m %s\n", $$1, $$2}'

$(BIN)/ansible-playbook: ansible/requirements.txt
	$(PY) -m venv $(VENV)
	$(BIN)/pip install --quiet --upgrade pip
	$(BIN)/pip install --quiet -r ansible/requirements.txt
	@touch $@

.PHONY: bootstrap
bootstrap: $(BIN)/ansible-playbook ## Install Ansible + linters into ./.venv and fetch Ansible collections
	cd $(ANSIBLE_DIR) && $(BIN)/ansible-galaxy collection install -r requirements.yml -p .ansible/collections

# Load alert settings (HOMELAB_DISCORD_WEBHOOK_URL, HOMELAB_NTFY_URL) from .env if it exists.
# Only these keys are exported, so other .env values (Terraform tokens) are not passed to Ansible.
HOMELAB_ENV_KEYS := HOMELAB_DISCORD_WEBHOOK_URL HOMELAB_NTFY_URL HOMELAB_ALERT_WEBHOOK_URL
LOAD_ALERT_ENV := if [ -f .env ]; then for k in $(HOMELAB_ENV_KEYS); do v="$$(grep -E "^[[:space:]]*$$k=" .env | tail -n 1 | cut -d= -f2- | tr -d '\r' | sed -e 's/^"//' -e 's/"$$//' -e "s/^'//" -e "s/'$$//")"; export "$$k=$$v"; done; fi;

.PHONY: up
up: bootstrap ## Bring the whole lab up on the inventory host (TAGS=observability LIMIT=lab01 to narrow)
	$(LOAD_ALERT_ENV) cd $(ANSIBLE_DIR) && $(BIN)/ansible-playbook site.yml $(VAULT_ARGS) $(TAG_ARGS) $(LIMIT_ARGS) $(ANSIBLE_ARGS)

.PHONY: up-local
up-local: bootstrap ## Same as `up`, but on this machine (no SSH, no inventory file)
	$(LOAD_ALERT_ENV) cd $(ANSIBLE_DIR) && $(BIN)/ansible-playbook -i inventory/localhost.yml site-local.yml --ask-become-pass $(VAULT_ARGS) $(TAG_ARGS) $(ANSIBLE_ARGS)

.PHONY: plan
plan: bootstrap ## Dry run: show what Ansible would change (--check --diff)
	$(LOAD_ALERT_ENV) cd $(ANSIBLE_DIR) && $(BIN)/ansible-playbook site.yml --check --diff $(VAULT_ARGS) $(TAG_ARGS) $(LIMIT_ARGS) $(ANSIBLE_ARGS)

.PHONY: stack-up
stack-up: ## Start the observability stack again after a reboot (WSL, or the Linux server)
	sudo docker compose -f /opt/homelab/observability/docker-compose.yml up -d

.PHONY: stack-stop
stack-stop: ## Stop the observability stack cleanly before shutting the laptop down (data is kept)
	sudo docker compose -f /opt/homelab/observability/docker-compose.yml stop

.PHONY: ping
ping: bootstrap ## Check Ansible can reach and sudo on the inventory host
	cd $(ANSIBLE_DIR) && $(BIN)/ansible homelab -m ansible.builtin.ping

.PHONY: check
check: lint tf-validate compose-check prom-check ## Everything CI runs: yamllint, ansible-lint, terraform fmt/validate, config checks

.PHONY: lint
lint: bootstrap ## yamllint + ansible-lint + ansible syntax check
	$(BIN)/yamllint .
	cd $(ANSIBLE_DIR) && $(BIN)/ansible-lint
	cd $(ANSIBLE_DIR) && $(BIN)/ansible-playbook site.yml -i inventory/hosts.example.yml --syntax-check
	$(PY) -m json.tool ansible/roles/observability/files/grafana/dashboards/homelab-overview.json > /dev/null
	$(PY) -m json.tool ansible/roles/observability/files/grafana/dashboards/homelab-ollama.json > /dev/null

.PHONY: tf-validate
tf-validate: ## terraform fmt -check and validate for each module (no cloud calls, no secrets)
	@command -v terraform >/dev/null || { echo "terraform not installed"; exit 1; }
	terraform fmt -check -recursive terraform
	@for d in terraform/*/; do \
	  echo "== $$d"; \
	  (cd $$d && terraform init -backend=false -input=false -no-color >/dev/null && terraform validate -no-color) || exit 1; \
	done

.PHONY: compose-check
compose-check: bootstrap ## Render the compose templates and validate them (docker compose config, or schema fallback)
	$(BIN)/python scripts/check_compose.py

.PHONY: prom-check
prom-check: bootstrap ## Render prometheus.yml for windows and linux and run promtool (skipped if promtool is missing)
	@if command -v promtool >/dev/null; then \
	  for plat in windows linux; do \
	    (cd $(ANSIBLE_DIR) && $(BIN)/ansible-playbook -i inventory/localhost.yml ../scripts/render_prometheus.yml -e plat=$$plat >/dev/null) || exit 1; \
	    sed "s|/etc/prometheus/rules|$$PWD/ansible/roles/observability/files/prometheus/rules|" /tmp/prom-$$plat.yml > /tmp/prom-$$plat-check.yml; \
	    promtool check config /tmp/prom-$$plat-check.yml || exit 1; \
	  done; \
	  promtool check rules ansible/roles/observability/files/prometheus/rules/*.yml; \
	else echo "promtool not installed: skipping Prometheus config checks"; fi

.PHONY: dashboards
dashboards: ## Regenerate the starter Grafana dashboards from scripts/gen_dashboards.py
	$(PY) scripts/gen_dashboards.py

.PHONY: tf-plan-tailscale
tf-plan-tailscale: ## terraform plan for the Tailscale policy (reads .env)
	set -a; [ -f .env ] && . ./.env; set +a; cd terraform/tailscale && terraform init -input=false && terraform plan

.PHONY: down-observability
down-observability: ## Stop the observability stack on the inventory host (data volumes are kept)
	cd $(ANSIBLE_DIR) && $(BIN)/ansible homelab -b -m ansible.builtin.command -a "docker compose -f /opt/homelab/observability/docker-compose.yml down"
