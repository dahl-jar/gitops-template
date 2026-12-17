terraform {
  required_version = ">= 1.11"

  required_providers {
    vault = {
      source  = "hashicorp/vault"
      version = "~> 5.14.0"
    }
  }

  backend "s3" {
    # change this: Terraform state bucket
    bucket = "your-tfstate-bucket"
    key    = "vault/terraform.tfstate"
    # change this: AWS region of the state bucket
    region       = "eu-west-1"
    encrypt      = true
    use_lockfile = true
  }
}
