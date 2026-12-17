locals {
  jenkins_image_jobs = data.terraform_remote_state.account.outputs.jenkins_image_jobs
  jenkins_pull_jobs  = sort(concat(local.jenkins_image_jobs, [for app in module.environments.apps : "${app.service}-pin"], [var.jenkins_scan_job_name]))
  jenkins_dependency_jobs = sort(flatten([
    for app in module.environments.apps : concat(
      ["${app.service}-ci", "${app.service}-dev"],
      app.environments.production.target == "cloudflare-pages" ? ["${app.service}-production"] : [],
    )
  ]))
  jenkins_trust = module.jenkins_trust.statements
}

module "jenkins_trust" {
  source       = "../modules/jenkins-trust"
  provider_arn = data.terraform_remote_state.account.outputs.jenkins_oidc_provider_arn
  issuer       = data.terraform_remote_state.account.outputs.jenkins_oidc_issuer
  roles = merge(
    {
      pull              = { audience = "aws-image-pull", jobs = local.jenkins_pull_jobs }
      image_digest_read = { audience = "aws-image-pull", jobs = [var.job_requests_job_name] }
      dependency_fetch  = { audience = "aws-dependency-fetch", jobs = local.jenkins_dependency_jobs }
    },
    {
      for app in module.environments.apps : "app_push_${app.service}" => {
        audience = "aws-image-push"
        jobs = [
          for name, environment in app.environments : "${app.service}-${name}"
          if lookup(environment, "image", "") != ""
        ]
      } if contains(keys(local.image_repositories), app.service)
    },
    { for name, image in module.images.images : "image_push_${name}" => { audience = "aws-image-push", jobs = [image.job] } },
  )
}
