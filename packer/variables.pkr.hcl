variable "aws_region" {
  type        = string
  default     = "eu-west-1"
  description = "Region where the AMIs are built (must match terraform aws_region)."
}

variable "instance_type" {
  type        = string
  default     = "t3.small"
  description = "Temporary build instance size."
}

variable "ssh_username" {
  type    = string
  default = "ubuntu"
}

variable "vpc_cidr" {
  type        = string
  default     = "10.0.0.0/16"
  description = "Baked into the host firewall (ufw) rules on the bastion image."
}

variable "odoo_version" {
  type        = string
  default     = "17.0"
  description = "Odoo major version installed into the Odoo image."
}

variable "build_timestamp" {
  type        = string
  default     = ""
  description = "Optional override for the AMI name suffix (CI passes the git SHA)."
}

locals {
  suffix      = var.build_timestamp != "" ? var.build_timestamp : formatdate("YYYYMMDD-hhmmss", timestamp())
  common_tags = {
    ManagedBy = "packer"
    Project   = "odoo-platform"
    BaseImage = "ubuntu-22.04"
  }
}
