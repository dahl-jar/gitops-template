module "environments" {
  source = "../modules/environments"

  environments_path = "${path.module}/${var.environments_path}"
}

locals {
  jenkins_image_jobs = sort(flatten([
    for app in module.environments.apps : [
      for name, environment in app.environments : "${app.service}-${name}"
      if lookup(environment, "image", "") != ""
    ]
  ]))

  jenkins_dev_environment = "dev"

  jenkins_signing_jobs = [
    for app in module.environments.apps : "${app.service}-${local.jenkins_dev_environment}"
    if lookup(app.environments[local.jenkins_dev_environment], "image", "") != ""
  ]

  jenkins_config_environments = {
    for app in module.environments.apps : app.service => [
      for name, environment in app.environments : name
      if lookup(environment, "config", "") != ""
    ]
  }

  jenkins_config_jobs = sort(flatten([
    for service, names in local.jenkins_config_environments : concat(
      [for name in names : "${service}-${name}"],
      length(names) > 0 ? ["${service}-pin"] : [],
    )
  ]))
}

module "images" {
  source = "../modules/images"

  images_path = "${path.module}/${var.images_path}"
}
