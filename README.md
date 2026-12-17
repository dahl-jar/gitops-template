# GitOps template

Argo CD deploys production from `prod` and development from the default branch `dev`. The repo contains manifests for `example-api` and `example-web`.

When an app changes on GitHub, the webhook starts this deployment:

```mermaid
flowchart LR
  GitHub --> Lambda --> SQS --> Starter[Job starter] --> Jenkins --> Repo[This repo] --> Argo[Argo CD] --> k3s
```

## Setup

The template needs k3s with Argo CD and the Sealed Secrets controller, and an AWS account. The user supplies a tools image, a job starter image and a pipeline library for Jenkins.

1. Set the values marked `change this:` that are known before the first apply.
2. Seal the Jenkins and tunnel secrets, then store the webhook secret and the GitHub App keys in Parameter Store.
3. Build the Lambda packages, then apply the AWS stacks `account`, `registry` and `ci-requests`.
4. Push `dev`, then create `prod` without the development folders.
5. Start OpenBao, then apply its stack and write the Jenkins and app secrets.
6. Apply the root Application, which starts production, then the development Application.

[docs/setup.md](docs/setup.md) has each requirement and every command in order.
