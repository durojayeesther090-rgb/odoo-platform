# Remote state (recommended; required for CI so every run sees the same state).
# Create the bucket and lock table once (see docs/runbook.md, "Bootstrap"), then:
#   terraform init -backend-config="bucket=<your-bucket>" \
#                  -backend-config="dynamodb_table=<your-lock-table>" \
#                  -backend-config="region=eu-west-1"
#
# For a quick local trial, comment this block out to use local state instead.
terraform {
  backend "s3" {
    key     = "odoo-platform/terraform.tfstate"
    encrypt = true
  }
}
