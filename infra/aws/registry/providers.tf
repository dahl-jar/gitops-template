provider "aws" {
  region = var.region

  default_tags {
    tags = {
      project    = var.project_tag
      managed-by = "terraform"
    }
  }
}
