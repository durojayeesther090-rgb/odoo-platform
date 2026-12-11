# Terraform is the single source of truth for "which servers exist and where".
# It writes the Ansible inventory so the two tools can never drift apart.
resource "local_file" "ansible_inventory" {
  filename        = "${path.module}/../ansible/inventory/hosts.ini"
  file_permission = "0644"

  content = templatefile("${path.module}/templates/inventory.tpl", {
    bastion_public_ip     = aws_eip.bastion.public_ip
    bastion_private_ip    = aws_instance.bastion.private_ip
    odoo_private_ips      = aws_instance.odoo[*].private_ip
    db_private_ip         = aws_instance.db.private_ip
    monitoring_private_ip = aws_instance.monitoring.private_ip
    ssh_private_key_path  = var.ssh_private_key_path
    vpc_cidr              = var.vpc_cidr
    app_subnet_cidrs      = jsonencode(local.app_subnet_cidrs)
    alb_dns_name          = aws_lb.odoo.dns_name
  })
}
