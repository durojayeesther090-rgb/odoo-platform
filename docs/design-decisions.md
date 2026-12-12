# Design decisions

Each decision: **what**, **why**, **trade-off / alternative**. These are the answers to "why did you do it this way?"

## 1. PostgreSQL instead of MySQL

* **What:** the database tier is PostgreSQL 14, automated with Ansible.
* **Why:** Odoo supports PostgreSQL only; it uses PostgreSQL-specific features and will not start on MySQL. The *requirement's intent* (Ansible-automated database on a private subnet, secured and monitored) is fully met.
* **Trade-off:** it deviates from the literal wording of the brief, so it is stated openly in the README. The role structure (install → configure → create users/db → secure → export metrics) is the same one would write for MySQL.

## 2. Machine images (Packer AMIs), not containers

* **What:** bastion and Odoo are baked into AMIs.
* **Why:** the brief asks for "machine images". An AMI is an immutable, versioned snapshot: every launch is identical, launch is fast (nothing to install at boot), and a bad change is rolled back by launching the previous AMI.
* **Trade-off:** image builds take minutes, and applying a patch means building a new image rather than editing a server. Containers would give faster builds but add an orchestration layer the task does not call for.

## 3. Which servers are images and which are configured live

| Server | Approach | Reason |
|---|---|---|
| Bastion | Image | Identical, security-critical, almost never changes |
| Odoo | Image | Scaled out; fast, identical launches |
| PostgreSQL | **Ansible on a running server** | The brief asks for Ansible to configure MySQL on a server; databases are *stateful* so they are patched in place, never replaced casually |
| Monitoring | Ansible on a running server | Single instance, configuration is generated from the live inventory |

Rule of thumb: **stateless and replaceable → image; stateful or inventory-dependent → configuration management.**

## 4. "Bake the software, configure at deploy"

The Odoo AMI contains the application but *no environment settings*. `odoo_app` renders `odoo.conf` (DB host, passwords) after launch. One image therefore works in dev, staging and production, and **no secret is ever stored in an AMI** (AMIs can be shared or copied; secrets in them would leak with them).

## 5. Network tiers and security groups

* Three tiers (public / private app / private DB) across two AZs.
* **Security groups reference other security groups**, not IP ranges: "the DB accepts 5432 from *the Odoo group*". If Odoo nodes change IP or scale out, no rule changes. This is the standard least-privilege pattern.
* Rules are separate Terraform resources (`aws_vpc_security_group_ingress_rule`) to avoid circular dependencies between groups.
* **Defence in depth** at three layers: security group (network), host firewall `ufw` on the bastion, and `pg_hba.conf` (database login rules: one user, one database, app subnets only).
* NACLs are left at the default (allow). Security groups are stateful and sufficient here; NACLs add stateless, rule-ordering complexity with little gain.

## 6. Bastion design

* Single SSH entry point, restricted to **your /32** by the security group, with an Elastic IP so the address is stable.
* `AllowTcpForwarding yes` is required for `ProxyJump`/`ProxyCommand`, so Ansible and tunnels work. Agent forwarding, X11 and tunnels are off. **Agent forwarding is disabled on purpose**: a compromised bastion could otherwise use your forwarded key. Instead the key is used locally and the bastion only relays bytes.
* fail2ban bans repeated failures; auditd records changes to SSH config, sudoers and identity files.
* **Alternative:** AWS Systems Manager Session Manager removes the need for a bastion and port 22 entirely. It is the modern approach; the brief explicitly asks for a bastion, so this design builds one and mentions SSM as the evolution.

## 7. Odoo specifics (the subtle ones)

* **`proxy_mode = True`:** Odoo sits behind the ALB, so it must trust `X-Forwarded-*` headers to know the real client IP and protocol.
* **`workers = 0` (threaded mode):** simple, and websockets/longpolling share port 8069, which works with the ALB. Production-scale setups use `workers > 0`, which moves websockets to port 8072 and needs an ALB path rule `/websocket` → 8072 plus a second target group. Documented as a scaling step, not done by default.
* **No `dbfilter`:** with `db_name` set and no `dbfilter`, Odoo never lists databases at runtime. The one exception is first-run initialisation (`--init`), which checks `pg_database` through the `postgres` maintenance database. So `pg_hba.conf` allows the `odoo` role on `odoo` and on `postgres` (no privileges there beyond reading the catalog). Found by deploying: the first run failed with `no pg_hba.conf entry ... database postgres`. The `postgres` line can be removed after first init for stricter lockdown.
* **`list_db = False`:** hides the database manager so nobody can create/drop/back up databases from the web UI.
* **Pre-created empty database, init once:** Ansible creates the DB (owner `odoo`, UTF-8, collation `C`) and Odoo runs `--init=base` once, guarded by a marker file, so reruns are idempotent and a re-deploy never re-initialises data.
* **Health check = `/web/health`:** returns 200 only when the app is up; used by the ALB, the blackbox exporter and the smoke tests.
* **Rolling deploy (`serial: 1`):** restarts one node at a time so the ALB always has a healthy target.

## 8. PostgreSQL hardening

* Listens only on `localhost` and the private IP (never `0.0.0.0`).
* `password_encryption = scram-sha-256` and `pg_hba.conf` uses SCRAM for every network rule (MD5 is weaker).
* The `odoo` role is not a superuser, cannot create databases or roles; `PUBLIC` connect on the database is revoked.
* Memory settings derive from the host's RAM (`shared_buffers` = 25 %, `effective_cache_size` = 60 %), so resizing the instance and re-running Ansible re-tunes it.
* A **separate** `postgres_exporter` role with only `pg_monitor`: monitoring can read statistics, not data.

## 9. Observability design

* **Pull model:** Prometheus scrapes targets. No agent needs credentials to push; a dead target is detected immediately because `up` becomes 0.
* **Targets generated from the Ansible inventory**, so a new Odoo node is monitored automatically after the next run.
* **Blackbox probing** gives an end-user-style signal (does the app answer?) which system metrics alone cannot.
* **Prometheus and Grafana bind to `127.0.0.1`** and the monitoring SG exposes only SSH. Access is an SSH tunnel through the bastion, so dashboards are never on the network.
* **Provisioning as code:** datasource and dashboards are files, so the monitoring server is rebuildable with no manual steps.
* **No Alertmanager (yet):** alert rules exist and show as firing, but nothing sends email/Slack. Listed under improvements.

## 10. Terraform ↔ Ansible handoff

Terraform renders `ansible/inventory/hosts.ini` (IPs, bastion ProxyCommand, subnet CIDRs, DB host, ALB DNS). One source of truth, so the tools cannot drift, and Ansible needs no hand-typed IPs. The inventory is generated and git-ignored.

## 11. Secrets

* `ansible-vault` encrypts the four passwords; the encrypted file is committed, the vault password lives only in a CI secret / your password file.
* Grafana and exporter credentials are written to `0640` environment files (not world-readable unit files or `grafana.ini`).
* IMDSv2 is required on every instance, blocking the common SSRF-to-credential-theft attack.
* Nothing secret is baked into an AMI; no secret appears in Terraform state (instances take no passwords).

## 12. CI/CD shape

* **CI** (no credentials): lint, syntax, `terraform validate`, `packer validate`, plus a guard that rejects an unencrypted vault file.
* **CD**: build images → `terraform plan` → **manual approval** → apply *the exact reviewed plan* → Ansible → smoke tests. Authentication to AWS uses **OIDC** (short-lived credentials), never stored access keys.
* `concurrency` prevents two deployments overlapping; Terraform state locking (S3 + DynamoDB) is the second safety net.

## 13. Known limitations (be upfront about these)

| Gap | Impact | Fix |
|---|---|---|
| ALB is HTTP only | Traffic to the ALB is unencrypted | ACM certificate + 443 listener + redirect 80→443 |
| Single DB instance | No HA, no automatic failover | RDS Multi-AZ, or Patroni/streaming replica |
| No backups configured | Data loss on DB failure | `pg_dump`/WAL archiving to S3, or EBS snapshot lifecycle (DLM) |
| Single NAT gateway | AZ failure removes outbound access for private hosts | One NAT per AZ |
| DB subnet has outbound NAT route | Needed for apt/GitHub during Ansible | Bake a DB AMI or use mirrors/VPC endpoints, then remove the route |
| Exporter/Prometheus tarballs not checksum-verified | Supply-chain risk | Set the `*_checksum` variables (node_exporter supports it) |
| No Alertmanager | Alerts are visible, not delivered | Add Alertmanager → email/Slack |
| Odoo `admin_passwd` stored in plain text in `odoo.conf` | Readable by root and group `odoo` only (0640) | Use a hashed value (`passlib` PBKDF2) |
| Odoo nightly `.deb` is "latest" | Rebuilds can differ over time | Pin a dated build or a checksum |
| **Odoo filestore is local to each node** | Attachments uploaded on one node are missing on the other (two nodes behind the ALB) | Shared filestore (EFS/NFS) mounted at `/var/lib/odoo`, or run one node until then |
