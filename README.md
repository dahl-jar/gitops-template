<h1 align="center">gitops-template</h1>

<p align="center">
  A GitOps repo for a Kubernetes cluster. Argo CD deploys the manifests, and Jenkins tests, builds and releases the apps.
</p>

## Stack

Kubernetes · Argo CD · Jenkins · Terraform · AWS · OpenBao (optional)

## Apps

`example-api` is a backend with Postgres that runs in the cluster for production and dev. `example-web` is a frontend that runs in the cluster for dev and on Cloudflare Pages for production. Both are examples without app code.

Each app has a production definition in `environments/<service>.yaml` and dev settings in `environments/dev/<service>.yaml`. Jenkins and Terraform join them by filename. Keep both files on both branches.

## Deployment

Argo CD uses two roots. Both branches contain the same folder layout.

- `root` reads `deploy/*/application.yaml` and `platform/*/application.yaml` on `prod`, except the two dev Applications.
- `root-dev` reads the dev API and dev cluster Applications on `dev`. The latter manages the dev namespace and AppProject. Protect both branches.

A push to an app repo starts this flow:

```mermaid
%%{init: {'theme': 'neutral'}}%%
flowchart LR
  App[App repo] --> Queue --> Jenkins --> Repo[This repo] --> Argo[Argo CD] --> Cluster
```

A workflow in the app repo sends the queue a request with the repo, ref and commit, using the role from the Terraform output `deploy_hook_app_role_arn`. The hook listener in the cluster reads the request and starts the Jenkins job of the app. For cluster deployments, Jenkins pushes the image to ECR and writes the version and digest to the overlay file named by `pin`. Kustomize reads that file locally and puts the digest on the container image. Argo CD deploys the result.

To release to production, edit the version file of the app on `prod`, for example `versions/example-api/version.yaml`. This file requests a release. Jenkins waits for approval before updating the deployed pin. Pin changes alone do not trigger the request workflow. The `ci-requests` stack has a DynamoDB table for approval requests and a table for decisions, and a Lambda function sends each approved request to the queue.

A separate terminal client lists the approval requests and records the decisions:

![Terminal client with the list of approval requests](.github/requests.png)

![Terminal client with a Terraform apply that waits for approval](.github/approval.png)

## Pipeline library

The Jenkins jobs call steps from a shared library in a separate repo, which `platform/jenkins/values.yaml` sets as `your-org/ci-library`. The library must have these steps:

- `dispatch` starts the job that a request names.
- `testCommit` runs the tests of a commit.
- `deployImage` uses the `build` label for dev and `build-production` for approved releases. Both run on `kubernetes-build`, one at a time, with separate BuildKit caches. After building, scanning, pushing and signing, update only `version` and `digest` in the registry entry’s `pin` file.
- `deployPages` builds the site and publishes it to Cloudflare Pages.
- `applyTerraform` applies the stacks in `infra/aws`.
- `checkCertificates`, `scanImages` and `refreshTrivyDb` run on a schedule.

The tools image of the Jenkins agents and the hook listener image also come from outside this repo. Replace their placeholder digests of all zeros in `platform/jenkins/values.yaml` and `platform/jenkins-hook/deployment.yaml`.

## Setup

Replace `your-org`, `example.com`, the AWS account `123456789012` and the values marked `# change this:`. Replace all zero digests before deploying. The cluster must have Argo CD and the Sealed Secrets controller, and the Traefik and storage files in `platform/` need k3s. To set up the repo, run:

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

## OpenBao

The `vault` Application requires a manual sync. The example apps still use Sealed Secrets. To try OpenBao:

1. Apply `platform/vault/manifests/namespace.yaml`. Supply a TLS Secret named `openbao-tls` in `vault` for `openbao.vault.svc`. Keep the private key out of Git.
2. Sync `vault`, initialize and unseal OpenBao, then configure Kubernetes authentication and a policy for the workload’s service account.
3. Allow the workload to reach OpenBao on TCP 8200. Configure CA trust and injection on the pod, then verify it can read its secret before removing the old secret reference.

The injector selects annotated pods in `example` and `example-dev` only. The server uses one retained volume. Back it up separately.

## Upgrading from the apps directory

Pause automated sync on the old root before changing branches. Update the shared library to read the split registry and write overlay pins. Carry over the deployed versions and digests, then publish both branches. Apply both root manifests and check ownership in Argo CD before pruning anything. The renamed `ci-requests` stack still uses `deploy-hook/terraform.tfstate` so existing installations keep their state.

## License

MIT. See [LICENSE](LICENSE).
