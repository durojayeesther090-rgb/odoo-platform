# Reusable bastion (jump host) image.
# Everything slow or security-critical (hardening, fail2ban, auditd, node_exporter)
# is baked in at build time, so every bastion we launch is identical.

data "amazon-ami" "ubuntu_bastion" {
  region      = var.aws_region
  most_recent = true
  owners      = ["099720109477"] # Canonical
  filters     = {
    name                = "ubuntu/images/hvm-ssd/ubuntu-jammy-22.04-amd64-server-*"
    root-device-type    = "ebs"
    virtualization-type = "hvm"
  }
}

source "amazon-ebs" "bastion" {
  region                      = var.aws_region
  source_ami                  = data.amazon-ami.ubuntu_bastion.id
  instance_type               = var.instance_type
  ssh_username                = var.ssh_username
  ami_name                    = "bastion-${local.suffix}"
  ami_description             = "Hardened SSH bastion (Ubuntu 22.04)"
  associate_public_ip_address = true

  imds_support = "v2.0"

  launch_block_device_mappings {
    device_name           = "/dev/sda1"
    volume_size           = 10
    volume_type           = "gp3"
    encrypted             = true
    delete_on_termination = true
  }

  tags = merge(local.common_tags, {
    Name = "bastion-${local.suffix}"
    Role = "bastion"
  })
  snapshot_tags = local.common_tags
}

build {
  name    = "bastion"
  sources = ["source.amazon-ebs.bastion"]

  provisioner "ansible" {
    playbook_file    = "${path.root}/../ansible/playbooks/packer-bastion.yml"
    user             = var.ssh_username
    use_proxy        = false
    extra_arguments  = ["--extra-vars", "bastion_vpc_cidr=${var.vpc_cidr}"]
    ansible_env_vars = [
      "ANSIBLE_CONFIG=${path.root}/../ansible/ansible.cfg",
      "ANSIBLE_ROLES_PATH=${path.root}/../ansible/roles",
      "ANSIBLE_HOST_KEY_CHECKING=False",
    ]
  }

  post-processor "manifest" {
    output     = "${path.root}/manifest-bastion.json"
    strip_path = true
  }
}
