# Security groups are stateful, instance-level firewalls. Rules reference OTHER security groups
# (not CIDR ranges) wherever possible, so access follows identity ("the Odoo tier") instead of
# IP addresses. Rules are separate resources to avoid circular dependencies between groups.

resource "aws_security_group" "bastion" {
  name_prefix = "${var.project}-bastion-"
  description = "Bastion: SSH from the admin IP only"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${var.project}-bastion-sg" }

  lifecycle { create_before_destroy = true }
}

resource "aws_security_group" "alb" {
  name_prefix = "${var.project}-alb-"
  description = "Load balancer: HTTP from the internet"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${var.project}-alb-sg" }

  lifecycle { create_before_destroy = true }
}

resource "aws_security_group" "odoo" {
  name_prefix = "${var.project}-odoo-"
  description = "Odoo app tier: only the ALB, the bastion and Prometheus"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${var.project}-odoo-sg" }

  lifecycle { create_before_destroy = true }
}

resource "aws_security_group" "db" {
  name_prefix = "${var.project}-db-"
  description = "PostgreSQL: only the Odoo tier, the bastion (SSH) and Prometheus"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${var.project}-db-sg" }

  lifecycle { create_before_destroy = true }
}

resource "aws_security_group" "monitoring" {
  name_prefix = "${var.project}-monitoring-"
  description = "Prometheus/Grafana host: SSH from the bastion only (UIs via SSH tunnel)"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${var.project}-monitoring-sg" }

  lifecycle { create_before_destroy = true }
}

# ---- Bastion -----------------------------------------------------------------------
resource "aws_vpc_security_group_ingress_rule" "bastion_ssh_admin" {
  security_group_id = aws_security_group.bastion.id
  description       = "SSH from the administrator IP only"
  ip_protocol       = "tcp"
  from_port         = 22
  to_port           = 22
  cidr_ipv4         = var.admin_cidr
}

resource "aws_vpc_security_group_ingress_rule" "bastion_node_exporter" {
  security_group_id            = aws_security_group.bastion.id
  description                  = "Prometheus scrapes node_exporter"
  ip_protocol                  = "tcp"
  from_port                    = 9100
  to_port                      = 9100
  referenced_security_group_id = aws_security_group.monitoring.id
}

resource "aws_vpc_security_group_egress_rule" "bastion_ssh_to_vpc" {
  security_group_id = aws_security_group.bastion.id
  description       = "SSH onward to private hosts"
  ip_protocol       = "tcp"
  from_port         = 22
  to_port           = 22
  cidr_ipv4         = var.vpc_cidr
}

resource "aws_vpc_security_group_egress_rule" "bastion_https_out" {
  security_group_id = aws_security_group.bastion.id
  description       = "OS updates"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_vpc_security_group_egress_rule" "bastion_http_out" {
  security_group_id = aws_security_group.bastion.id
  description       = "OS updates (apt mirrors use HTTP)"
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
  cidr_ipv4         = "0.0.0.0/0"
}

# ---- Load balancer ------------------------------------------------------------------
resource "aws_vpc_security_group_ingress_rule" "alb_http" {
  security_group_id = aws_security_group.alb.id
  description       = "HTTP from the internet (add 443 + ACM certificate for production)"
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_vpc_security_group_egress_rule" "alb_to_odoo" {
  security_group_id            = aws_security_group.alb.id
  description                  = "Forward to Odoo"
  ip_protocol                  = "tcp"
  from_port                    = 8069
  to_port                      = 8069
  referenced_security_group_id = aws_security_group.odoo.id
}

# ---- Odoo tier -------------------------------------------------------------------------
resource "aws_vpc_security_group_ingress_rule" "odoo_from_alb" {
  security_group_id            = aws_security_group.odoo.id
  description                  = "Odoo web traffic from the ALB only"
  ip_protocol                  = "tcp"
  from_port                    = 8069
  to_port                      = 8069
  referenced_security_group_id = aws_security_group.alb.id
}

resource "aws_vpc_security_group_ingress_rule" "odoo_ssh_from_bastion" {
  security_group_id            = aws_security_group.odoo.id
  description                  = "SSH via the bastion"
  ip_protocol                  = "tcp"
  from_port                    = 22
  to_port                      = 22
  referenced_security_group_id = aws_security_group.bastion.id
}

resource "aws_vpc_security_group_ingress_rule" "odoo_health_from_monitoring" {
  security_group_id            = aws_security_group.odoo.id
  description                  = "Blackbox exporter probes /web/health"
  ip_protocol                  = "tcp"
  from_port                    = 8069
  to_port                      = 8069
  referenced_security_group_id = aws_security_group.monitoring.id
}

resource "aws_vpc_security_group_ingress_rule" "odoo_node_exporter" {
  security_group_id            = aws_security_group.odoo.id
  description                  = "Prometheus scrapes node_exporter"
  ip_protocol                  = "tcp"
  from_port                    = 9100
  to_port                      = 9100
  referenced_security_group_id = aws_security_group.monitoring.id
}

resource "aws_vpc_security_group_egress_rule" "odoo_to_db" {
  security_group_id            = aws_security_group.odoo.id
  description                  = "PostgreSQL"
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
  referenced_security_group_id = aws_security_group.db.id
}

resource "aws_vpc_security_group_egress_rule" "odoo_https_out" {
  security_group_id = aws_security_group.odoo.id
  description       = "OS updates, Odoo app store, SMTP-over-API etc. via NAT"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_vpc_security_group_egress_rule" "odoo_http_out" {
  security_group_id = aws_security_group.odoo.id
  description       = "apt mirrors via NAT"
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
  cidr_ipv4         = "0.0.0.0/0"
}

# ---- Database tier ----------------------------------------------------------------------
resource "aws_vpc_security_group_ingress_rule" "db_from_odoo" {
  security_group_id            = aws_security_group.db.id
  description                  = "PostgreSQL from the Odoo tier ONLY"
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
  referenced_security_group_id = aws_security_group.odoo.id
}

resource "aws_vpc_security_group_ingress_rule" "db_ssh_from_bastion" {
  security_group_id            = aws_security_group.db.id
  description                  = "SSH via the bastion (Ansible)"
  ip_protocol                  = "tcp"
  from_port                    = 22
  to_port                      = 22
  referenced_security_group_id = aws_security_group.bastion.id
}

resource "aws_vpc_security_group_ingress_rule" "db_node_exporter" {
  security_group_id            = aws_security_group.db.id
  description                  = "Prometheus scrapes node_exporter"
  ip_protocol                  = "tcp"
  from_port                    = 9100
  to_port                      = 9100
  referenced_security_group_id = aws_security_group.monitoring.id
}

resource "aws_vpc_security_group_ingress_rule" "db_postgres_exporter" {
  security_group_id            = aws_security_group.db.id
  description                  = "Prometheus scrapes postgres_exporter"
  ip_protocol                  = "tcp"
  from_port                    = 9187
  to_port                      = 9187
  referenced_security_group_id = aws_security_group.monitoring.id
}

resource "aws_vpc_security_group_egress_rule" "db_https_out" {
  security_group_id = aws_security_group.db.id
  description       = "Package and exporter downloads via NAT"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_vpc_security_group_egress_rule" "db_http_out" {
  security_group_id = aws_security_group.db.id
  description       = "apt mirrors via NAT"
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
  cidr_ipv4         = "0.0.0.0/0"
}

# ---- Monitoring tier --------------------------------------------------------------------
resource "aws_vpc_security_group_ingress_rule" "monitoring_ssh_from_bastion" {
  security_group_id            = aws_security_group.monitoring.id
  description                  = "SSH via the bastion (also used for Grafana/Prometheus tunnels)"
  ip_protocol                  = "tcp"
  from_port                    = 22
  to_port                      = 22
  referenced_security_group_id = aws_security_group.bastion.id
}

resource "aws_vpc_security_group_ingress_rule" "monitoring_node_exporter_self" {
  security_group_id            = aws_security_group.monitoring.id
  description                  = "Prometheus scrapes the node_exporter on its own host via the private IP"
  ip_protocol                  = "tcp"
  from_port                    = 9100
  to_port                      = 9100
  referenced_security_group_id = aws_security_group.monitoring.id
}

resource "aws_vpc_security_group_egress_rule" "monitoring_to_vpc" {
  security_group_id = aws_security_group.monitoring.id
  description       = "Scrape exporters inside the VPC"
  ip_protocol       = "tcp"
  from_port         = 8069
  to_port           = 9187
  cidr_ipv4         = var.vpc_cidr
}

resource "aws_vpc_security_group_egress_rule" "monitoring_https_out" {
  security_group_id = aws_security_group.monitoring.id
  description       = "Downloads (Prometheus, Grafana repo) via NAT"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_vpc_security_group_egress_rule" "monitoring_http_out" {
  security_group_id = aws_security_group.monitoring.id
  description       = "apt mirrors via NAT"
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
  cidr_ipv4         = "0.0.0.0/0"
}
