# --- Images --------------------------------------------------------------------------------
# Bastion and Odoo come from the Packer-built AMIs (newest one wins).
data "aws_ami" "bastion" {
  most_recent = true
  owners      = ["self"]

  filter {
    name   = "name"
    values = [var.bastion_ami_name_pattern]
  }
}

data "aws_ami" "odoo" {
  most_recent = true
  owners      = ["self"]

  filter {
    name   = "name"
    values = [var.odoo_ami_name_pattern]
  }
}

# The DB and monitoring hosts use stock Ubuntu; Ansible configures them after launch.
data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"] # Canonical

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd/ubuntu-jammy-22.04-amd64-server-*"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

# --- Bastion (public subnet, fixed public IP) -------------------------------------------------
resource "aws_instance" "bastion" {
  ami                         = data.aws_ami.bastion.id
  instance_type               = var.bastion_instance_type
  subnet_id                   = aws_subnet.public[0].id
  vpc_security_group_ids      = [aws_security_group.bastion.id]
  key_name                    = var.key_name
  associate_public_ip_address = true

  metadata_options {
    http_tokens   = "required" # IMDSv2 only: blocks SSRF-style credential theft
    http_endpoint = "enabled"
  }

  root_block_device {
    volume_type = "gp3"
    volume_size = 10
    encrypted   = true
  }

  tags = { Name = "${var.project}-bastion", Role = "bastion" }
}

resource "aws_eip" "bastion" {
  domain   = "vpc"
  instance = aws_instance.bastion.id
  tags     = { Name = "${var.project}-bastion-eip" }

  depends_on = [aws_internet_gateway.main]
}

# --- Odoo application nodes (private app subnets, spread across AZs) ----------------------------
resource "aws_instance" "odoo" {
  count                  = var.odoo_instance_count
  ami                    = data.aws_ami.odoo.id
  instance_type          = var.odoo_instance_type
  subnet_id              = aws_subnet.app[count.index % var.az_count].id
  vpc_security_group_ids = [aws_security_group.odoo.id]
  key_name               = var.key_name

  metadata_options {
    http_tokens   = "required"
    http_endpoint = "enabled"
  }

  root_block_device {
    volume_type = "gp3"
    volume_size = 30
    encrypted   = true
  }

  tags = { Name = "${var.project}-odoo-${count.index + 1}", Role = "odoo" }
}

# --- Database (private DB subnet, no public IP) ---------------------------------------------------
resource "aws_instance" "db" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = var.db_instance_type
  subnet_id              = aws_subnet.db[0].id
  vpc_security_group_ids = [aws_security_group.db.id]
  key_name               = var.key_name

  metadata_options {
    http_tokens   = "required"
    http_endpoint = "enabled"
  }

  root_block_device {
    volume_type = "gp3"
    volume_size = var.db_volume_size_gb
    encrypted   = true
  }

  tags = { Name = "${var.project}-db", Role = "db" }

  lifecycle {
    ignore_changes = [ami] # a newer Ubuntu AMI must never replace the database host
  }
}

# --- Monitoring (private app subnet) -----------------------------------------------------------------
resource "aws_instance" "monitoring" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = var.monitoring_instance_type
  subnet_id              = aws_subnet.app[0].id
  vpc_security_group_ids = [aws_security_group.monitoring.id]
  key_name               = var.key_name

  metadata_options {
    http_tokens   = "required"
    http_endpoint = "enabled"
  }

  root_block_device {
    volume_type = "gp3"
    volume_size = var.monitoring_volume_size_gb
    encrypted   = true
  }

  tags = { Name = "${var.project}-monitoring", Role = "monitoring" }

  lifecycle {
    ignore_changes = [ami]
  }
}
