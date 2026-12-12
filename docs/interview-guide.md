# Interview guide

Goal: be able to explain *every line* and *every choice*. Read this the night before; keep `docs/design-decisions.md` open while practising.

## 1. The 60-second pitch

> "I built a secure, observable, three-tier Odoo ERP platform on AWS. **Packer** bakes two immutable images — a hardened bastion and an Odoo server. **Terraform** builds a VPC with public, private-app and private-DB subnets, security groups that reference each other, an ALB, and the instances; it also generates the Ansible inventory. **Ansible** configures PostgreSQL on the private subnet, applies Odoo's environment-specific config, and installs Prometheus, a blackbox exporter and Grafana. **GitHub Actions** lints and validates on every PR, and a CD pipeline builds, plans, waits for human approval, applies, configures and runs smoke tests — including a test that proves the bastion *cannot* reach the database. One deliberate deviation: the brief said MySQL, but Odoo only supports PostgreSQL, so I automated PostgreSQL instead."

## 2. Suggested live demo order (10 minutes)

1. Architecture diagram (`docs/architecture.md`) — walk a request: internet → ALB → Odoo → PostgreSQL.
2. `terraform/security.tf` — show "DB accepts 5432 from the Odoo SG only".
3. `packer/odoo.pkr.hcl` + `roles/odoo_image` — "software baked in, service disabled, no secrets".
4. `roles/odoo_app` + `odoo.conf.j2` — "environment settings applied at deploy".
5. `roles/postgresql` + `pg_hba.conf.j2` — explain one `host` line field by field.
6. `playbooks/verify.yml` — the negative test.
7. Grafana dashboard via tunnel (or screenshot) and the Prometheus targets page.
8. `.github/workflows/cd.yml` — approval gate and plan-then-apply.

## 3. Concepts you must be able to explain

| Term | One-sentence explanation |
|---|---|
| **Machine image / AMI** | A snapshot of a disk (OS + software) from which identical servers are launched. |
| **Immutable infrastructure** | You replace servers with new images instead of editing running ones, so there is no configuration drift. |
| **Packer** | Tool that launches a temporary server, runs a provisioner (Ansible) on it, and saves the result as an AMI. |
| **Bastion / jump host** | The single hardened server exposed to SSH; the only way into private servers, so access is concentrated, logged and easy to lock down. |
| **Public vs private subnet** | A subnet whose route table has a route to the Internet Gateway (public) or not (private). Private hosts with no public IP can't be reached from outside. |
| **NAT gateway** | Lets private hosts start outbound connections (updates) without allowing inbound ones. |
| **Security group** | Stateful, instance-level firewall; allow-rules only; can reference other security groups. |
| **NACL** | Stateless, subnet-level firewall with ordered allow/deny rules; left at default here. |
| **Idempotency** | Running Ansible twice gives the same result and the second run changes nothing. |
| **Handler** | An Ansible task that runs only when notified by a change (e.g. restart a service only if its config changed). |
| **Ansible Vault** | Encrypts secrets at rest so they can live in git. |
| **ProxyCommand / ProxyJump** | Makes SSH connect to a private host *through* the bastion in one step. |
| **Prometheus pull model** | Prometheus fetches `/metrics` from targets on a schedule; `up == 0` instantly reveals a dead target. |
| **Exporter** | A small service that translates a system's state (Linux, PostgreSQL) into Prometheus metrics. |
| **Blackbox probing** | Testing a service from the outside (does the URL answer?) rather than reading its internals. |
| **IMDSv2** | Session-token protected instance-metadata service; blocks SSRF attacks from stealing instance credentials. |
| **OIDC for CI** | GitHub proves its identity to AWS for short-lived credentials; no long-lived keys stored. |
| **Terraform state / locking** | State maps code to real resources; the S3 + DynamoDB backend shares it and prevents two applies at once. |
| **`scram-sha-256`** | Modern PostgreSQL password authentication; passwords are never sent or stored in a reversible form (stronger than MD5). |

## 4. Questions you should expect — and strong answers

**Why PostgreSQL when the task said MySQL?**
Odoo requires PostgreSQL; it won't run on MySQL. I kept the intent — Ansible automating a database in a private subnet — and documented the deviation up front rather than silently ignoring the brief.

**Why images for some servers and Ansible for others?**
Stateless, replaceable servers (bastion, Odoo) are images: fast, identical, rollbackable. The database is stateful and the monitoring config depends on the live inventory, so they're configured with Ansible. Rule: stateless → image, stateful → config management.

**Why not bake the Odoo config into the image?**
Settings differ per environment, and secrets in an AMI leak whenever the AMI is copied or shared. So the image holds software only; Ansible applies settings at deploy.

**How do you keep the database private?**
Four layers: no public IP, a subnet with no inbound internet route, a security group allowing 5432 only from the Odoo security group, and `pg_hba.conf` allowing only user `odoo` on database `odoo` from the app subnets with SCRAM. `verify.yml` proves the bastion can't connect.

**Why can't you just SSH to the database directly?**
It has no public IP and its security group only accepts SSH from the bastion's security group. Ansible hops through the bastion using ProxyCommand.

**Walk me through `pg_hba.conf`.**
`host odoo odoo 10.0.10.0/24 scram-sha-256`: connection type TCP; database `odoo`; user `odoo`; client address range; authentication method. First matching line wins; unmatched connections are rejected.

**What does `proxy_mode = True` do?**
Tells Odoo it's behind a reverse proxy so it trusts `X-Forwarded-For/Proto` headers — correct client IPs and HTTPS-aware URLs.

**Why `workers = 0`?**
Threaded mode is simplest and works with an ALB because websockets share port 8069. For heavier load I'd use workers > 0, which moves websockets to 8072 and requires an extra ALB listener rule and target group.

**Why no `dbfilter`?**
With `db_name` set and no `dbfilter`, Odoo doesn't enumerate databases at runtime. First-run init does check `pg_database` via the `postgres` maintenance DB, which I only found by deploying for real, so `pg_hba.conf` allows `odoo` on `odoo` and on `postgres` (read-only catalog, no privileges). Removable after init.

**How do you know the deployment worked?**
`verify.yml` runs: negative network test, app→DB login, Odoo health, all Prometheus targets up, Grafana datasource healthy, and the ALB end-to-end.

**How is monitoring made secure?**
Prometheus and Grafana listen on loopback; the monitoring security group only allows SSH from the bastion; I reach dashboards via an SSH tunnel. Exporters are scoped by security group to the monitoring server only.

**Why pull-based monitoring?**
No credentials on targets, immediate detection of dead targets, and targets are generated from the inventory so new nodes are monitored automatically.

**How would you roll back a bad Odoo release?**
Re-point Terraform at the previous AMI (AMIs are tagged with the commit SHA), apply, and re-run the Odoo play, which is rolling so there is no downtime.

**How would you make this highly available?**
Odoo already runs two nodes across two AZs behind the ALB. I'd move the database to RDS Multi-AZ (or Patroni with replicas), add a NAT gateway per AZ, and put the monitoring server behind an auto-recovery alarm.

**What about backups?**
Not implemented — I'd flag that as the top gap. Plan: nightly `pg_dump` plus WAL archiving to encrypted S3, EBS snapshot lifecycle policy, and a tested restore runbook. Odoo's filestore (`/var/lib/odoo`) must be backed up too, or moved to shared storage when running multiple nodes.

**Multiple Odoo nodes — what problem arises?**
Odoo stores uploaded files in a local filestore. With two nodes behind a load balancer, files saved on one node aren't on the other. In production use EFS/NFS (shared filestore) or object storage. *I'd raise this myself as a limitation of my current design.*

**Why OIDC instead of access keys in GitHub?**
Short-lived credentials scoped to the repo/environment; nothing long-lived to leak or rotate.

**What is the difference between `terraform plan` output and `apply tfplan`?**
Applying the saved plan guarantees that what was reviewed is exactly what executes; a fresh `apply` could include changes made since the review.

**How do you handle secrets end to end?**
Vault-encrypted vars in git; vault password only in CI secrets/your machine; `no_log` on tasks that touch secrets; env files with `0640`; nothing secret in AMIs or Terraform state.

**What would you do with another week?**
HTTPS with ACM; RDS or replica + backups with restore tests; Alertmanager to Slack/email; shared filestore; Molecule tests for roles; checksum-pinned downloads; SSM Session Manager replacing SSH; centralised logging; Odoo version pinning.

## 5. Mistakes to avoid in the interview

* Don't claim it was tested end-to-end on AWS unless you have actually run it. Say what you validated and what you'd verify on the first deployment.
* Don't say "MySQL isn't needed". Say "Odoo doesn't support MySQL, so I used PostgreSQL" and point to the README note.
* Don't hide the gaps; naming them with fixes (section 13 of `design-decisions.md`) shows seniority.
* Know the *why* behind each security setting, not only that it exists.

## 6. Hands-on exercises (do these before the interview)

1. Run the whole pipeline once on a small budget and note any errors you hit — real troubleshooting stories are the most convincing.
2. Edit one Ansible template, re-run, and show `changed=1` then `changed=0` (idempotency).
3. Change `admin_cidr` and watch the plan touch exactly one rule.
4. Stop `odoo` on one node; watch the ALB mark it unhealthy and the Grafana panel go red.
5. From the bastion, run `nc -zv -w5 <db_ip> 5432` and explain why it times out.
6. Trace one HTTP request from your browser to a row in PostgreSQL, naming every security rule it crosses.
