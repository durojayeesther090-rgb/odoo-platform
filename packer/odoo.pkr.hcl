# Odoo ERP application image.
# Bakes in Odoo + its OS dependencies + node_exporter. Environment-specific
# settings (DB host, passwords) are NOT baked in; they are applied at deploy time
# by the odoo_app Ansible role, so one image works for dev, staging and prod.

data "amazon-ami" "ubuntu_odoo" {
  region      = var.aws_region
  most_recent = true
  owners      = ["099720109477"]
  filters     = {
    name                = "ubuntu/images/hvm-ssd/ubuntu-jammy-22.04-amd64-server-*"
    root-device-type    = "ebs"
    virtualization-type = "hvm"
  }
}

source "amazon-ebs" "odoo" {
  region                      = var.aws_region
  source_ami                  = data.amazon-ami.ubuntu_odoo.id
  instance_type               = var.instance_type
  ssh_username                = var.ssh_username
  ami_name                    = "odoo-erp-${local.suffix}"
  ami_description             = "Odoo ${var.odoo_version} application server (Ubuntu 22.04)"
  associate_public_ip_address = true

  imds_support = "v2.0"

  launch_block_device_mappings {
    device_name           = "/dev/sda1"
    volume_size           = 30
    volume_type           = "gp3"
    encrypted             = true
    delete_on_termination = true
  }

  tags = merge(local.common_tags, {
    Name        = "odoo-erp-${local.suffix}"
    Role        = "odoo"
    OdooVersion = var.odoo_version
  })
  snapshot_tags = local.common_tags
}

build {
  name    = "odoo"
  sources = ["source.amazon-ebs.odoo"]

  provisioner "ansible" {
    playbook_file    = "${path.root}/../ansible/playbooks/packer-odoo.yml"
    user             = var.ssh_username
    use_proxy        = false
    extra_arguments  = ["--extra-vars", "odoo_image_version=${var.odoo_version}"]
    ansible_env_vars = [
      "ANSIBLE_CONFIG=${path.root}/../ansible/ansible.cfg",
      "ANSIBLE_ROLES_PATH=${path.root}/../ansible/roles",
      "ANSIBLE_HOST_KEY_CHECKING=False",
    ]
  }

  post-processor "manifest" {
    output     = "${path.root}/manifest-odoo.json"
    strip_path = true
  }
}
