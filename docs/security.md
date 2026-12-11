# Security

## Controls by layer

| Layer | Control | Where |
|---|---|---|
| Edge | Only ALB (80) and bastion SSH (22, **your /32 only**) are reachable from the internet | `terraform/security.tf` |
| Network | Three tiers; app and DB subnets have no inbound internet path and no public IPs | `terraform/network.tf` |
| Network | Security groups reference *groups*, not IPs (identity-based least privilege) | `terraform/security.tf` |
| Host | Bastion: key-only SSH, no root, `AllowUsers`, 3 tries, fail2ban, auditd, ufw, warning banner | `ansible/roles/bastion` |
| Host | Exporters run as unprivileged system users with systemd sandboxing (`NoNewPrivileges`, `ProtectSystem`) | exporter roles |
| Database | SCRAM-SHA-256; one app role, non-superuser; `pg_hba.conf` limits to `odoo`/`odoo`/app subnets; `PUBLIC` revoked | `ansible/roles/postgresql` |
| Database | Separate read-only monitoring role (`pg_monitor`) | `ansible/roles/postgres_exporter` |
| Application | `list_db = False`, `proxy_mode = True`, `odoo.conf` mode `0640` | `ansible/roles/odoo_app` |
| Data | All EBS volumes (and AMI snapshots) encrypted | Packer + Terraform |
| Cloud | IMDSv2 required on all instances | `terraform/compute.tf` |
| Monitoring | Grafana/Prometheus bound to loopback; reached only via SSH tunnel | monitoring roles |
| Secrets | Ansible Vault; env files `0640`; no secrets in AMIs or Terraform state; `no_log` on sensitive tasks | all |
| CI/CD | OIDC short-lived AWS credentials; manual approval; plan applied exactly as reviewed; unencrypted-vault guard | `.github/workflows` |

## Proving it works

`ansible/playbooks/verify.yml` includes a **negative test**: from the bastion it tries to open TCP 5432 to the database and the play *fails if the connection succeeds*. Security properties are tested, not assumed.

## Manual checks you can demonstrate

```bash
# From the bastion: the DB must be unreachable
nc -zv -w 5 <db_private_ip> 5432          # expected: timeout

# From an Odoo node: the DB must work
PGPASSWORD=... psql -h <db_private_ip> -U odoo -d odoo -c 'select 1'

# From your laptop: nothing but 22 (bastion) and 80 (ALB) should answer
nmap -Pn -p 22,80,3000,5432,8069,9090,9100 <bastion_ip> <alb_dns>
```

## Known gaps (and the fix for each)

1. **HTTP only on the ALB** → add an ACM certificate, a 443 listener and a 80→443 redirect.
2. **No backups** → `pg_dump`/WAL archive to an encrypted S3 bucket, or EBS snapshot lifecycle policy; test a restore.
3. **Single DB host, single NAT** → RDS Multi-AZ (or Patroni); one NAT per AZ.
4. **Downloaded binaries aren't checksum-verified** (Prometheus, exporters) → pin SHA-256 sums.
5. **No Alertmanager** → alerts are visible but not delivered.
6. **No centralised logs** → ship logs to CloudWatch/Loki; enable VPC Flow Logs and CloudTrail.
7. **`admin_passwd` is plaintext in `odoo.conf`** → store a PBKDF2 hash.
8. **SSH keys are shared** → individual keys per admin, or AWS SSM Session Manager with IAM.
9. **No WAF / rate limiting** → AWS WAF on the ALB.
10. **No automated misconfiguration scan in CI yet** → add Trivy or Checkov on `terraform/` once HTTPS is in place (they flag the deliberately public ALB listener and the outbound rules).
