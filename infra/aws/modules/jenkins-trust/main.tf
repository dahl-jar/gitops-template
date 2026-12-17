locals {
  statements = {
    for role, access in var.roles : role => {
      Sid       = "JenkinsJobToken"
      Effect    = "Allow"
      Principal = { Federated = var.provider_arn }
      Action    = "sts:AssumeRoleWithWebIdentity"
      Condition = {
        StringEquals = {
          "${var.issuer}:aud" = access.audience
          "${var.issuer}:sub" = access.jobs
        }
      }
    }
  }
}

output "statements" {
  value = local.statements
}

variable "provider_arn" {
  type        = string
  description = "ARN of the Jenkins OIDC provider."
}

variable "issuer" {
  type        = string
  description = "Jenkins OIDC issuer host and path, the prefix of the aud and sub condition keys."
}

variable "roles" {
  type = map(object({
    audience = string
    jobs     = list(string)
  }))
  description = "Token audience and Jenkins job names per role."
}
