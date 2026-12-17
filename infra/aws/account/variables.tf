variable "region" {
  type = string
  # change this: the AWS region of every stack
  default = "eu-west-1"
}

variable "name_prefix" {
  type = string
  # change this: the prefix of resource names and paths
  default = "gitops"
}

variable "project_tag" {
  type = string
  # change this: the project tag for this stack
  default = "gitops-account"
}

variable "stage" {
  type = string
  # change this: the stage in AWS resource names
  default = "prod"
}

variable "environments_path" {
  type = string
  # change this: the folder with app entries
  default     = "../../../environments"
  description = "Folder with one <service>.yaml per app, relative to the account stack."
}

variable "images_path" {
  type = string
  # change this: the folder with CI image entries
  default     = "../../../environments/images"
  description = "Folder with one <name>.yaml per image Jenkins builds, relative to the account stack."
}

variable "ca_certificate" {
  type = string
  # change this: the PEM certificate of the CA that signs the node and job starter certificates
  default = <<-EOT
    -----BEGIN CERTIFICATE-----
    CHANGE_ME
    -----END CERTIFICATE-----
  EOT

  validation {
    condition     = startswith(var.ca_certificate, "-----BEGIN CERTIFICATE-----")
    error_message = "ca_certificate must be a PEM certificate that starts with -----BEGIN CERTIFICATE-----."
  }
}

variable "terraform_job_name" {
  type = string
  # change this: the Jenkins job that plans Terraform changes
  default     = "infra-aws"
  description = "Jenkins job whose token may assume the Terraform plan role."
}

variable "terraform_apply_job_name" {
  type = string
  # change this: the Jenkins job that applies approved changes
  default     = "infra-aws-apply"
  description = "Jenkins job that runs Terraform after approval."
}

variable "jenkins_jwks_file" {
  type = string
  # change this: the public Jenkins JWKS path relative to this stack
  default     = "oidc/jwks.json"
  description = "JWKS file, relative to the account stack, with the public key that platform/jenkins/scripts/create-signing-key.sh writes."
}
