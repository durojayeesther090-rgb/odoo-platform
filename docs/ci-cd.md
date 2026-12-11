# CI/CD

## Overview

```
 Pull request ─► CI ──────────────────────────────────────────────┐
                 │ yamllint · ansible-lint · syntax-check         │ must be green to merge
                 │ terraform fmt · validate · Trivy scan          │
                 │ packer fmt · validate                          │
                 └────────────────────────────────────────────────┘
 Merge to main ─► CD
     images (bastion, odoo in parallel) ─► plan ─► [ human approval ] ─► apply ─► configure ─► verify
```

* **CI** needs *no* AWS credentials and *no* secrets. It cannot change anything; it only catches mistakes early.
* **CD** builds immutable images, shows the Terraform plan in the job summary, **pauses for approval** (GitHub Environment `production` with required reviewers), applies *the saved plan file* (so what was reviewed is exactly what runs), configures servers with Ansible, then runs the smoke tests. A failing smoke test fails the pipeline.

## One-time GitHub setup

1. **AWS OIDC role** (no stored keys): create an IAM OIDC identity provider for `token.actions.githubusercontent.com` and a role whose trust policy allows `repo:<you>/<repo>:*` (tighten to `environment:production` for deploys). Attach permissions for EC2, VPC, ELB, S3 state, DynamoDB lock.
2. **Repository variables** (Settings → Secrets and variables → Variables):
   `AWS_REGION`, `AWS_ROLE_ARN`, `TF_STATE_BUCKET`, `TF_LOCK_TABLE`.
3. **Repository secrets:**

| Secret | Content |
|---|---|
| `TF_VARS` | The full text of your `terraform.tfvars` |
| `SSH_PRIVATE_KEY` | Contents of the EC2 key pair's `.pem` |
| `ANSIBLE_VAULT_PASSWORD` | The vault password |

4. **Environment `production`** (Settings → Environments): add yourself as a required reviewer.
5. Commit the **encrypted** `vault.yml`. CI refuses the build if it is not encrypted.

## Stage by stage

| Stage | Tool | Purpose | Fails when |
|---|---|---|---|
| Lint | yamllint, ansible-lint | Style and best-practice violations (production profile) | rule violation |
| Syntax | `ansible-playbook --syntax-check` | Playbooks parse and modules resolve | broken YAML/module |
| Validate | `terraform validate`, `packer validate` | Config is internally consistent | invalid HCL |
| Format | `terraform fmt -check`, `packer fmt -check` | Consistent formatting | unformatted (run `make fmt`) |
| Scan | Trivy config | Misconfigurations (report-only for now) | n/a |
| Build | Packer | Create AMIs named with the commit SHA | provisioning error |
| Plan | Terraform | Preview infrastructure changes | invalid plan |
| Approve | GitHub Environment | Human gate before changes | rejected |
| Apply | Terraform | Create/update infrastructure; writes inventory | AWS error |
| Configure | Ansible | DB, Odoo, monitoring | any task fails |
| Verify | `verify.yml` | Connectivity, security, health, monitoring | any assertion fails |

## Safety properties

* `concurrency: cd-production` — only one deployment at a time, never cancelled mid-way.
* Terraform state locking (DynamoDB) — second guard against concurrent applies.
* Ansible `serial: 1` for Odoo — a bad config stops after the first node, leaving the other serving traffic.
* Secrets are removed from the runner at the end (`if: always()`).
* AMIs are tagged with the commit SHA, so every running server traces back to the exact code that built it.

## Testing, honestly

The pipeline's "test" layer is the **smoke tests** in `verify.yml` (integration level). There are no unit tests for the roles; the next steps would be Molecule (role tests in containers/VMs) and `terratest` or `terraform test` for modules.
