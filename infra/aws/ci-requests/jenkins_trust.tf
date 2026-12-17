module "images" {
  source      = "../modules/images"
  images_path = "${path.module}/${var.images_path}"
}

locals {
  cluster_target = "cluster"

  cluster_jobs = flatten([
    for app in module.environments.apps : [
      for name, environment in app.environments : { job = "${app.service}-${name}", dev = name == "dev" }
      if lookup(environment, "target", "") == local.cluster_target
    ]
  ])

  pages_jobs = [
    for app in module.environments.apps : "${app.service}-production"
    if app.environments.production.target == "cloudflare-pages"
  ]

  rerun_jobs = sort(concat(module.images.jobs, local.pages_jobs))

  jenkins_dev_request_jobs = sort([for entry in local.cluster_jobs : entry.job if entry.dev])
  jenkins_request_jobs     = sort(concat([for entry in local.cluster_jobs : entry.job if !entry.dev], [var.terraform_job_name, var.terraform_apply_job_name, var.release_job_name], local.rerun_jobs))

  jenkins_run_jobs = sort(concat([
    for app in module.environments.apps : "${app.service}-pin"
    if app.environments.production.target == local.cluster_target
  ], [var.terraform_apply_job_name, var.release_job_name], local.rerun_jobs))

  jenkins_dev_pin_jobs = sort([
    for app in module.environments.apps : "${app.service}-pin"
    if lookup(app.environments.dev, "target", "") == local.cluster_target && app.environments.production.target != local.cluster_target
  ])
}

module "jenkins_trust" {
  source       = "../modules/jenkins-trust"
  provider_arn = data.terraform_remote_state.account.outputs.jenkins_oidc_provider_arn
  issuer       = data.terraform_remote_state.account.outputs.jenkins_oidc_issuer
  roles = {
    request             = { audience = "aws-deploy-request", jobs = local.jenkins_request_jobs }
    dev_request         = { audience = "aws-dev-deploy-request", jobs = local.jenkins_dev_request_jobs }
    pin                 = { audience = "aws-deploy-pin", jobs = local.jenkins_run_jobs }
    dev_pin             = { audience = "aws-deploy-pin", jobs = local.jenkins_dev_pin_jobs }
    approval_read       = { audience = "aws-approval-read", jobs = sort([var.job_requests_job_name, var.terraform_job_name]) }
    dev_deploy_decision = { audience = "aws-dev-deploy-decision", jobs = [var.dev_deploy_decision_job_name] }
  }
}
