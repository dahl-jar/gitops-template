variable "region" {
  type = string
  # change this: the AWS region of every stack
  default = "eu-west-1"
}

variable "name_prefix" {
  type = string
  # change this: the prefix of every resource name, role path and parameter path
  default = "gitops"
}

variable "state_bucket" {
  type = string
  # change this: the S3 bucket that stores the Terraform state
  default = "your-tfstate-bucket"
}

variable "environments_path" {
  type = string
  # change this: the app registry folder
  default     = "../../../environments"
  description = "Folder with one <service>.yaml per app, relative to this stack."
}

variable "images_path" {
  type = string
  # change this: the image registry folder
  default     = "../../../environments/images"
  description = "Folder with one <name>.yaml per image Jenkins builds, relative to this stack."
}

variable "message_retention_seconds" {
  type = number
  # change this: the request lifetime in seconds
  default     = 86400
  description = "Seconds a deploy request waits in the queue for the job starter."
}

variable "max_receive_count" {
  type = number
  # change this: the receive limit before dead-letter delivery
  default     = 5
  description = "Receives before a request moves to the dead-letter queue."
}

variable "terraform_job_name" {
  type = string
  # change this: the Jenkins job for planning
  default     = "infra-aws"
  description = "Jenkins job that plans the AWS stacks and writes terraform requests."
}

variable "terraform_apply_job_name" {
  type = string
  # change this: the Jenkins job for applying
  default     = "infra-aws-apply"
  description = "Jenkins job that applies an approved terraform request."
}

variable "release_job_name" {
  type = string
  # change this: the Jenkins job for releases
  default     = "gitops-release"
  description = "Jenkins job that writes a release request and commits the approved release of a dev commit on prod."
}

variable "job_requests_job_name" {
  type = string
  # change this: the Jenkins job for queue requests
  default     = "gitops-job-requests"
  description = "Jenkins job that takes queue requests."
}

variable "alert_email" {
  type = string
  # change this: the address for queue and receiver alarms
  default = "alerts@example.com"
}

variable "webhook_receiver_enabled" {
  type = bool
  # change this: whether to expose the webhook URL
  default     = true
  description = "Off switch of the webhook receiver: false removes its function URL and the 2 permissions of the URL."
}

variable "gitops_repo" {
  type = string
  # change this: the GitOps repository as owner/name
  default     = "your-org/gitops"
  description = "GitOps repository whose pushes the receiver accepts."

  validation {
    condition     = can(regex("^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$", var.gitops_repo))
    error_message = "gitops_repo must be owner/name"
  }
}

variable "gitops_repo_id" {
  type = string
  # change this: the numeric GitOps repository ID
  default     = "7654321"
  description = "Numeric GitHub ID of the GitOps repository."

  validation {
    condition     = can(regex("^[0-9]+$", var.gitops_repo_id))
    error_message = "gitops_repo_id must be a numeric GitHub ID"
  }
}

variable "approval_forwarder_runtime" {
  type = string
  # change this: the Lambda runtime
  default = "provided.al2023"
}

variable "approval_forwarder_memory_mb" {
  type = number
  # change this: the Lambda memory in MB
  default = 128
}

variable "approval_forwarder_timeout" {
  type = number
  # change this: the Lambda timeout in seconds
  default = 10
}

variable "approval_forwarder_log_days" {
  type = number
  # change this: the log retention in days
  default = 14
}

variable "webhook_receiver_runtime" {
  type = string
  # change this: the Lambda runtime
  default = "provided.al2023"
}

variable "webhook_receiver_memory_mb" {
  type = number
  # change this: the Lambda memory in MB
  default = 128
}

variable "webhook_receiver_timeout" {
  type = number
  # change this: the Lambda timeout in seconds
  default = 8
}

variable "webhook_receiver_log_days" {
  type = number
  # change this: the log retention in days
  default = 14
}

variable "webhook_receiver_reserved_concurrent_executions" {
  type = number
  # change this: the maximum concurrent webhook invocations
  default = 2

  validation {
    condition     = var.webhook_receiver_reserved_concurrent_executions >= 1 && floor(var.webhook_receiver_reserved_concurrent_executions) == var.webhook_receiver_reserved_concurrent_executions
    error_message = "Webhook concurrency must be a positive integer."
  }
}

variable "stage" {
  type = string
  # change this: the deployment stage
  default = "prod"
}

variable "dev_deploy_decision_job_name" {
  type = string
  # change this: the Jenkins job for dev deployment decisions
  default = "approve-dev-deploy"
}

variable "credential_duration_seconds" {
  type = number
  # change this: the job starter credential lifetime in seconds
  default = 3600
}

variable "approval_forwarder_stream_enabled" {
  type = bool
  # change this: whether to process approval decisions
  default = true
}

variable "approval_forwarder_stream_batch_size" {
  type = number
  # change this: the maximum number of decisions per batch
  default = 1
}

variable "approval_forwarder_stream_retries" {
  type = number
  # change this: the retry limit for failed batches
  default = 2
}

variable "approval_forwarder_stream_max_age" {
  type = number
  # change this: the maximum age of a decision record in seconds
  default = 3600
}
