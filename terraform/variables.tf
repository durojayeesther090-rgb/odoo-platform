variable "project" {
  type        = string
  default     = "odoo-platform"
  description = "Name prefix for all resources."
}

variable "aws_region" {
  type        = string
  default     = "eu-west-1"
  description = "AWS region. Must match the region the AMIs were built in."
}

variable "vpc_cidr" {
  type        = string
  default     = "10.0.0.0/16"
  description = "CIDR block for the VPC."
}

variable "az_count" {
  type        = number
  default     = 2
  description = "Number of Availability Zones to span (the ALB needs at least 2)."

  validation {
    condition     = var.az_count >= 2 && var.az_count <= 3
    error_message = "az_count must be 2 or 3."
  }
}

variable "key_name" {
  type        = string
  description = "Name of an EXISTING EC2 key pair used for SSH to every instance."
}

variable "ssh_private_key_path" {
  type        = string
  default     = "~/.ssh/odoo-platform.pem"
  description = "Local path of the private key; written into the generated Ansible inventory."
}

variable "admin_cidr" {
  type        = string
  description = "Your public IP in CIDR form (e.g. 203.0.113.7/32). The ONLY source allowed to SSH to the bastion."

  validation {
    condition     = can(cidrhost(var.admin_cidr, 0)) && var.admin_cidr != "0.0.0.0/0"
    error_message = "admin_cidr must be a valid CIDR and must not be 0.0.0.0/0."
  }
}

# --- Image lookup -------------------------------------------------------------
variable "bastion_ami_name_pattern" {
  type        = string
  default     = "bastion-*"
  description = "Name pattern of the Packer-built bastion AMI (newest match is used)."
}

variable "odoo_ami_name_pattern" {
  type        = string
  default     = "odoo-erp-*"
  description = "Name pattern of the Packer-built Odoo AMI (newest match is used)."
}

# --- Sizing ---------------------------------------------------------------------
variable "bastion_instance_type" {
  type    = string
  default = "t3.micro"
}

variable "odoo_instance_type" {
  type    = string
  default = "t3.medium"
}

variable "odoo_instance_count" {
  type        = number
  default     = 2
  description = "Odoo nodes, spread across AZs behind the load balancer."
}

variable "db_instance_type" {
  type    = string
  default = "t3.medium"
}

variable "db_volume_size_gb" {
  type    = number
  default = 50
}

variable "monitoring_instance_type" {
  type    = string
  default = "t3.small"
}

variable "monitoring_volume_size_gb" {
  type    = number
  default = 30
}
