<h1 align="center">gitops-template</h1>

<p align="center">
  A GitOps repo for a Kubernetes cluster. Argo CD deploys the manifests, and Jenkins tests, builds and releases the apps.
</p>

## Deployment

Argo CD deploys production from the `prod` branch and the dev environment from the `dev` branch. A push to an app repo starts this flow:

```mermaid
%%{init: {'theme': 'neutral'}}%%
flowchart LR
  App[App repo] --> Queue --> Jenkins --> Repo[This repo] --> Argo[Argo CD] --> Cluster
```

Jenkins pushes the image to ECR and writes its version and digest to this repo, and Argo CD then deploys the image. To release to production, edit the version file of the app on `prod`, for example `versions/example-api/version.yaml`. Jenkins waits for approval before it updates the deployed image.

`example-api` and `example-web` are example apps without app code.

## Setup

The cluster must have Argo CD and the Sealed Secrets controller, and the Traefik and storage files in `platform/` need k3s. The Jenkins jobs call steps from a shared library in a separate repo, which `platform/jenkins/values.yaml` sets as `your-org/ci-library`.

Replace `your-org`, `example.com`, the AWS account `123456789012`, the values marked `# change this:` and all zero digests. To set up the repo, run:

```sh
# create the prod branch if the repo has only dev
git push origin dev:prod

# set BUCKET and REGION in the script, then create the state bucket
infra/aws/bootstrap.sh

# fetch the sealing certificate of the cluster
kubeseal --fetch-cert > /tmp/sealed-cert.pem

# create the key that signs the Jenkins tokens for AWS, then commit infra/aws/account/oidc/jwks.json
platform/jenkins/manifests/create-oidc-signing-key.sh

# apply the three stacks, account first
for stack in account registry ci-requests; do
  terraform -chdir=infra/aws/$stack init
  terraform -chdir=infra/aws/$stack apply
done

# set the values that each secret.example.yaml lists, then seal them
modules/example-api/components/production/seal-secrets.sh
platform/jenkins/manifests/seal-secrets.sh <values folder>
platform/jenkins-hook/seal-secrets.sh <certificate> <private key> <token file>
platform/cloudflared/seal-secrets.sh <credentials file>

# store the dev settings of example-api in Parameter Store
uv run --with boto3 --with pyyaml python3 scripts/seed_config.py example-api dev --from-env <file>

# start Argo CD on the repo
kubectl apply -f platform/argocd/root-application.yaml
kubectl apply -f environments/dev/argocd/application.yaml
```

In GitHub, set the repository variables `AWS_DEPLOY_ROLE_ARN` and `AWS_VERIFY_ROLE_ARN` from the Terraform outputs `deploy_hook_gitops_role_arn` and `verify_role_arn`.

## License

MIT. See [LICENSE](LICENSE).
