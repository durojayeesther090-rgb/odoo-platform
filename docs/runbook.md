# Runbook

Step-by-step. Every command is run from the repository root unless stated.

## 1. Prerequisites

| Need | How to check |
|---|---|
| AWS credentials with EC2/VPC/ELB permissions | `aws sts get-caller-identity` |
| EC2 key pair + private key file | Create in EC2 console → Key pairs; save `~/.ssh/odoo-platform.pem`; `chmod 600` |
| Tools | `terraform -v` (≥1.5), `packer -v` (≥1.9), `ansible --version` (≥2.15), `make -v` |
| Your public IP | `curl -s https://checkip.amazonaws.com` → use as `<IP>/32` |

## 2. Bootstrap (once)

**Remote Terraform state** (needed for CI; optional for a solo trial):

```bash
aws s3api create-bucket --bucket <unique-name> --region eu-west-1 \
  --create-bucket-configuration LocationConstraint=eu-west-1
aws s3api put-bucket-versioning --bucket <unique-name> --versioning-configuration Status=Enabled
aws dynamodb create-table --table-name odoo-platform-lock \
  --attribute-definitions AttributeName=LockID,AttributeType=S \
  --key-schema AttributeName=LockID,KeyType=HASH --billing-mode PAY_PER_REQUEST
```

**Secrets:**

```bash
cd ansible
ansible-galaxy collection install -r requirements.yml
cp inventory/group_vars/all/vault.yml.example inventory/group_vars/all/vault.yml
# edit the 4 passwords (letters, digits, - _ . only), then:
ansible-vault encrypt inventory/group_vars/all/vault.yml
echo 'your-vault-password' > ~/.vault_pass && chmod 600 ~/.vault_pass
export ANSIBLE_VAULT_PASSWORD_FILE=~/.vault_pass
```

**Terraform variables:** `cp terraform/terraform.tfvars.example terraform/terraform.tfvars` and set `key_name`, `ssh_private_key_path`, `admin_cidr`.

## 3. Deploy

| Step | Command | What happens | Expect |
|---|---|---|---|
| 1 | `make fmt` (first time only) | Normalises formatting so CI's format check passes | files may change |
| 2 | `make images` | Packer builds the bastion and Odoo AMIs | `==> Builds finished`; two AMIs in EC2 → AMIs |
| 3 | `make plan` | Terraform shows what it will create | dozens of resources to add, 0 to destroy |
| 4 | `make apply` | Creates network, instances, ALB; writes `ansible/inventory/hosts.ini` | outputs: ALB DNS, bastion IP |
| 5 | `make configure` | DB → Odoo → monitoring → smoke tests | `failed=0` on every host |
| 6 | open `http://<alb_dns_name>` | Odoo login page | first load may take ~30 s |

Odoo login after first init: email `admin`, password `admin` — **change it immediately** in *Settings → Users*.

## 4. Operating

**SSH to a private server** (bastion hop is automatic through the generated inventory settings):

```bash
ssh -i ~/.ssh/odoo-platform.pem -J ubuntu@<bastion_ip> ubuntu@<private_ip>
```

**Grafana / Prometheus:**

```bash
make tunnel          # then browse http://localhost:3000 (admin / vault_grafana_admin_password)
                     # Prometheus: http://localhost:9090  (Status → Targets, Alerts)
```

**Re-run only one tier:** `cd ansible && ansible-playbook playbooks/db.yml` (or `odoo.yml`, `monitoring.yml`). Roles are idempotent: a second run should show `changed=0`.

**Check logs:**

| What | Command |
|---|---|
| Odoo | `sudo tail -f /var/log/odoo/odoo-server.log` and `journalctl -u odoo` |
| PostgreSQL | `sudo tail -f /var/log/postgresql/postgresql-14-main.log` |
| Bastion logins | `sudo journalctl -u ssh`, `sudo fail2ban-client status sshd` |
| Prometheus | `journalctl -u prometheus` |

## 5. Change management

| Change | Procedure |
|---|---|
| Patch/upgrade the bastion or Odoo OS/app | Change the role → `make image-odoo` → `make plan` (new AMI replaces instances) → `make apply` → `make configure` |
| Change an Odoo or DB setting | Edit the role template/defaults → `make configure` (rolling for Odoo) |
| Add an Odoo node | Raise `odoo_instance_count` → `make apply` → `make configure` (Prometheus picks it up automatically) |
| Change the admin IP | Edit `admin_cidr` → `make apply` |
| **Rollback an image** | Point `odoo_ami_name_pattern` at the previous AMI name (or deregister the bad one) → `make apply` → `make configure` |
| Rotate a password | `ansible-vault edit …/vault.yml` → `make configure`. Note: Grafana's admin password only applies at first start; change an existing one with `sudo grafana cli admin reset-admin-password '<new>'` |

## 6. Troubleshooting

| Symptom | Likely cause | Check / fix |
|---|---|---|
| `terraform plan`: no AMI found | Images not built, or built in another region | `make images`; match `aws_region` in Packer and Terraform |
| Can't SSH to bastion | Your IP changed | Update `admin_cidr`, `make apply` |
| Ansible: `Connection timed out` to private hosts | Bastion unreachable or key path wrong | Test `ssh -i KEY ubuntu@<bastion>`; check `ansible_ssh_common_args` in `hosts.ini` |
| Ansible: `Could not get lock /var/lib/dpkg/lock` | First-boot updates running | Re-run; roles wait up to 5 min |
| ALB targets **unhealthy** before `make configure` | Expected: Odoo is disabled until configured | Run `make configure` |
| ALB targets unhealthy after configure | Odoo not running or DB unreachable | On the node: `systemctl status odoo`; `psql -h <db> -U odoo -d odoo` |
| Odoo log: `password authentication failed` | Vault password differs from the DB role's | Re-run `db.yml` then `odoo.yml` |
| Odoo log: `no pg_hba.conf entry` | Node IP outside `app_subnet_cidrs`, or wrong db/user | Check rendered `/etc/postgresql/14/main/pg_hba.conf` |
| verify: "bastion → DB should fail" **fails** | A security group is too permissive | Review `terraform/security.tf`; the DB SG must only allow the Odoo SG on 5432 |
| Prometheus target **down** | SG/ufw blocks the exporter port, or exporter stopped | `curl http://<ip>:9100/metrics` from the monitoring host; `systemctl status node_exporter` |
| Grafana tunnel refuses | Wrong host or Grafana down | Confirm `systemctl status grafana-server` on the monitoring host |
| Reports/PDF fail in Odoo | wkhtmltopdf missing | `wkhtmltopdf --version`; set `odoo_image_install_wkhtmltopdf: true`, rebuild image |

## 7. Teardown

```bash
make destroy
# Then in the AWS console: deregister the AMIs and delete their snapshots (otherwise small storage costs continue),
# and delete the Terraform state bucket / lock table if no longer needed.
```

**Approximate running cost (eu-west-1, on-demand):** two t3.medium + t3.medium DB + t3.small + t3.micro + ALB + NAT gateway is roughly **USD 150–200/month**; the NAT gateway and ALB are the largest fixed items. Destroy when not in use.
