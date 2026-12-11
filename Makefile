# One-line shortcuts for the whole workflow. Run `make help`.
SHELL := /bin/bash
ANSIBLE_DIR := ansible
TF_DIR := terraform
PACKER_DIR := packer

.DEFAULT_GOAL := help

.PHONY: help
help: ## Show this help
	@grep -E '^[a-zA-Z_-]+:.*?## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-14s\033[0m %s\n", $$1, $$2}'

.PHONY: deps
deps: ## Install Ansible collections
	ansible-galaxy collection install -r $(ANSIBLE_DIR)/requirements.yml

.PHONY: lint
lint: ## yamllint + ansible-lint + syntax check
	yamllint .
	cd $(ANSIBLE_DIR) && ansible-lint playbooks/ roles/
	cd $(ANSIBLE_DIR) && for p in playbooks/*.yml; do ansible-playbook -i inventory/hosts.ini.example --syntax-check $$p; done

.PHONY: fmt
fmt: ## Auto-format Terraform and Packer files (run before committing)
	cd $(TF_DIR) && terraform fmt -recursive
	packer fmt -recursive $(PACKER_DIR)

.PHONY: validate
validate: ## terraform fmt/validate + packer fmt/validate
	cd $(TF_DIR) && terraform fmt -check -recursive && terraform init -backend=false -input=false && terraform validate
	packer fmt -check -recursive $(PACKER_DIR)
	cd $(PACKER_DIR) && packer init . && packer validate -syntax-only .

.PHONY: images
images: ## Build both AMIs with Packer
	cd $(PACKER_DIR) && packer init . && packer build .

.PHONY: image-bastion
image-bastion: ## Build only the bastion AMI
	cd $(PACKER_DIR) && packer init . && packer build -only='bastion.amazon-ebs.bastion' .

.PHONY: image-odoo
image-odoo: ## Build only the Odoo AMI
	cd $(PACKER_DIR) && packer init . && packer build -only='odoo.amazon-ebs.odoo' .

.PHONY: plan
plan: ## terraform plan
	cd $(TF_DIR) && terraform init && terraform plan -out=tfplan

.PHONY: apply
apply: ## terraform apply (also writes ansible/inventory/hosts.ini)
	cd $(TF_DIR) && terraform apply tfplan

.PHONY: configure
configure: ## Run the full Ansible deployment + smoke tests
	cd $(ANSIBLE_DIR) && ansible-playbook playbooks/site.yml

.PHONY: verify
verify: ## Run only the smoke tests
	cd $(ANSIBLE_DIR) && ansible-playbook playbooks/verify.yml

.PHONY: tunnel
tunnel: ## SSH tunnel to Grafana (localhost:3000) and Prometheus (localhost:9090)
	cd $(TF_DIR) && eval "$$(terraform output -raw grafana_tunnel_command)"

.PHONY: destroy
destroy: ## Tear everything down (AMIs are NOT deleted)
	cd $(TF_DIR) && terraform destroy
