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
  default = "gitops-registry"
}

variable "stage" {
  type = string
  # change this: the stage in AWS resource names
  default = "prod"
}

variable "state_bucket" {
  type = string
  # change this: the S3 bucket that stores the Terraform state
  default     = "your-tfstate-bucket"
  description = "S3 bucket containing account state."
}

variable "environments_path" {
  type = string
  # change this: the folder with app entries
  default = "../../../environments"
}

variable "images_path" {
  type = string
  # change this: the folder with CI image entries
  default = "../../../environments/images"
}

variable "mutable_tag_filter" {
  type = string
  # change this: the pattern for mutable image tags
  default = "sha256-*"
}

variable "node_pull_certificate_names" {
  type = list(string)
  # change this: the certificate names of the nodes that pull images
  default = ["node1"]
}

variable "credential_duration_seconds" {
  type = number
  # change this: the node credential lifetime in seconds
  default = 3600
}

variable "jenkins_scan_job_name" {
  type = string
  # change this: the Jenkins job that scans production images
  default     = "scan-production-images"
  description = "Jenkins job that pulls the production images to scan them."
}

variable "job_requests_job_name" {
  type = string
  # change this: the Jenkins job that reads image digests
  default     = "gitops-job-requests"
  description = "Jenkins job that reads the registry digest of each requested version."
}

variable "release_images_kept" {
  type = number
  # change this: the number of release images to keep
  default = 1000
}

variable "main_images_kept" {
  type = number
  # change this: the number of main images to keep
  default = 30
}

variable "tag_kind_images_kept" {
  type = number
  # change this: the number of images to keep per tag prefix
  default = 5

  validation {
    condition     = var.tag_kind_images_kept >= 1 && floor(var.tag_kind_images_kept) == var.tag_kind_images_kept
    error_message = "tag_kind_images_kept must be a whole number of at least 1"
  }
}

variable "untagged_expiry_days" {
  type = number
  # change this: the lifetime of untagged images in days
  default = 1
}
