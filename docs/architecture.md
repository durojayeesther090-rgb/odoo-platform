# Architecture

## 1. Components

| Component | Runs on | Built by | Configured by | Subnet |
|---|---|---|---|---|
| Bastion host | EC2 from **bastion AMI** | Packer + Ansible (`bastion`, `common`, `node_exporter`) | Baked in (no deploy-time config) | Public |
| Application Load Balancer | AWS managed | Terraform | Terraform | Public |
| NAT gateway | AWS managed | Terraform | Terraform | Public |
| Odoo nodes (×2) | EC2 from **Odoo AMI** | Packer + Ansible (`odoo_image`) | Ansible `odoo_app` at deploy | Private app |
| Monitoring server | EC2, stock Ubuntu 22.04 | Terraform | Ansible (`prometheus`, `blackbox_exporter`, `grafana`) | Private app |
| PostgreSQL server | EC2, stock Ubuntu 22.04 | Terraform | Ansible (`postgresql`, `postgres_exporter`) | Private DB |

## 2. Network design

One VPC (`10.0.0.0/16`) split into three tiers, one subnet per tier per Availability Zone (2 AZs):

| Tier | CIDRs | Internet inbound | Internet outbound | Holds |
|---|---|---|---|---|
| Public | `10.0.0.0/24`, `10.0.1.0/24` | Via IGW (restricted by security groups) | Direct | Bastion, ALB, NAT |
| Private app | `10.0.10.0/24`, `10.0.11.0/24` | **None** | Via NAT | Odoo, monitoring |
| Private DB | `10.0.20.0/24`, `10.0.21.0/24` | **None** | Via NAT (package installs only) | PostgreSQL |

"Private" means three things together: no public IP, a route table with no route *from* the internet, and security groups that only admit named neighbours.

## 3. Traffic flows (what is allowed, and nothing else)

| # | Flow | Port | Enforced by |
|---|---|---|---|
| 1 | Internet → ALB | 80 | ALB SG: `0.0.0.0/0` |
| 2 | ALB → Odoo | 8069 | Odoo SG: source = ALB SG |
| 3 | Odoo → PostgreSQL | 5432 | DB SG: source = Odoo SG; `pg_hba.conf`: user `odoo`, db `odoo`, app CIDRs, SCRAM |
| 4 | Admin → Bastion | 22 | Bastion SG: source = **your /32** only |
| 5 | Bastion → Odoo / DB / Monitoring | 22 | Each SG: source = Bastion SG |
| 6 | Prometheus → all hosts' node_exporter | 9100 | Each SG: source = Monitoring SG |
| 7 | Prometheus → postgres_exporter | 9187 | DB SG: source = Monitoring SG |
| 8 | Blackbox exporter → Odoo `/web/health` | 8069 | Odoo SG: source = Monitoring SG |
| 9 | Admin → Grafana / Prometheus | 3000 / 9090 | **Not exposed.** Services bind to `127.0.0.1`; reached by SSH tunnel through the bastion |

What is deliberately **not** allowed: bastion → database 5432 (proven by `verify.yml`), internet → anything except the ALB and bastion SSH, Odoo → bastion.

## 4. How the images are built and used

```
 Ubuntu 22.04 (Canonical AMI)
        │  packer build  (temporary EC2 instance)
        ▼
   Ansible runs inside the build  ──►  snapshot  ──►  AMI "bastion-<sha>" / "odoo-erp-<sha>"
                                                            │
                          terraform apply (data.aws_ami picks newest)
                                                            ▼
                                                  EC2 instances (identical every time)
```

* **Bastion AMI:** hardened SSH (keys only, no root, `AllowUsers`, 3 tries), fail2ban, auditd, ufw, banner, node_exporter.
* **Odoo AMI:** Odoo 17 from the official package, wkhtmltopdf for PDF reports, node_exporter. Service is **stopped and disabled**, and no database settings are baked in, so the same image serves any environment.
* The DB and monitoring servers are **configured, not imaged** (see design decision 3).

## 5. Deployment sequence

```
make images ─► make plan/apply ─► ansible site.yml
                   │                    │
                   │                    ├─ db.yml          PostgreSQL, role, database, exporter
                   │                    ├─ odoo.yml        odoo.conf, first-run init, start (rolling, 1 node at a time)
                   │                    ├─ monitoring.yml  Prometheus, blackbox, Grafana (targets built from inventory)
                   │                    └─ verify.yml      smoke tests
                   └─ writes ansible/inventory/hosts.ini (IPs, bastion ProxyCommand, subnet CIDRs, DB host, ALB DNS)
```

Order matters: the database must exist before Odoo initialises; Odoo must be running before the load balancer marks it healthy; monitoring comes last so every target exists to be scraped.

## 6. Observability

* **node_exporter** (every host, :9100): CPU, memory, disk, network.
* **postgres_exporter** (DB host, :9187): connections, transactions, locks, cache hits. Uses a dedicated `pg_monitor` role with no data access.
* **blackbox_exporter**: calls each Odoo node's `/web/health` and reports success and latency — the *application-level* signal, since Odoo has no native Prometheus endpoint.
* **Prometheus**: scrapes every 15 s, keeps 15 days, evaluates 7 alert rules (instance down, CPU, memory, disk, Odoo health, PostgreSQL down, connection count). Targets are generated from the Ansible inventory.
* **Grafana**: datasource and the *Odoo Platform Overview* dashboard are provisioned from files (no clicking), so a rebuilt server comes back identical.

## 7. Failure behaviour

| Failure | Result |
|---|---|
| One Odoo node dies | ALB health check removes it in ~45 s; the other node serves traffic |
| One AZ lost | One Odoo node survives. **DB and monitoring are single-instance** (known gap) |
| Bastion lost | Re-launch from the AMI (minutes). Running services are unaffected |
| DB lost | Odoo down. Recovery = rebuild + restore (backups are a known gap; see security.md) |
