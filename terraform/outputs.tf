output "alb_dns_name" {
  description = "Public URL of the Odoo application (http://<this>)."
  value       = aws_lb.odoo.dns_name
}

output "bastion_public_ip" {
  description = "SSH entry point: ssh -i <key> ubuntu@<this>"
  value       = aws_eip.bastion.public_ip
}

output "odoo_private_ips" {
  value = aws_instance.odoo[*].private_ip
}

output "db_private_ip" {
  value = aws_instance.db.private_ip
}

output "monitoring_private_ip" {
  value = aws_instance.monitoring.private_ip
}

output "grafana_tunnel_command" {
  description = "Run this, then open http://localhost:3000"
  value       = "ssh -i ${var.ssh_private_key_path} -J ubuntu@${aws_eip.bastion.public_ip} -L 3000:127.0.0.1:3000 -L 9090:127.0.0.1:9090 ubuntu@${aws_instance.monitoring.private_ip}"
}
