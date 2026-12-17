# GitOps template

Argo CD deploys production from `prod` and development from the default branch `dev`. The repo contains manifests for `example-api` and `example-web`.

When an app changes on GitHub, the webhook starts this deployment:

```mermaid
flowchart LR
  GitHub --> Lambda --> SQS --> Starter[Job starter] --> Jenkins --> Repo[This repo] --> Argo[Argo CD] --> k3s
```

After the first manual release, the Jenkins job `gitops-release` makes every later release with approval.

## Setup

Install Argo CD and the Sealed Secrets controller on k3s with `flannel-backend: wireguard-native` because OpenBao uses HTTP. Grant Argo CD read access to both branches of the repo.

The tunnel script needs Mike Farah's `yq` v4. The signing script needs a C17 compiler, `pkg-config` and the Jansson and OpenSSL headers.

Supply the pipeline steps in `platform/jenkins/values.yaml` through a separate library, including `releaseProd()`, `decideDevDeploy()`, `applyTerraform.approved()`, `imageScans()` and `imageScans.refreshDb()`. The library reads each job's role from the `AWS_ROLE_*` variables in `platform/jenkins/values.yaml`. It must stop any pull request from a fork. Before each Terraform plan for `ci-requests`, the library must run `package_lambdas`.

Build the tools image locally as `tools:tools-v1` from its own repo before publishing to ECR. The tools image must supply these commands: `app_jobs ci`, `package_lambdas`, `/usr/local/bin/post_config_reload` and `/usr/local/bin/fetch_start_secrets`. The job starter image must supply `/usr/local/bin/hook-listener check-heartbeat`.

Start at the repo root on `dev`. Set `P` to a fresh protected folder outside Git with one file per input key.
Set `JENKINS_VALUES` to `$P/jenkins-values` and put these files under `$JENKINS_VALUES`:

- `jenkins-admin/jenkins-admin-user` and `jenkins-admin/jenkins-admin-password` without a final newline
- `jenkins-tls/tls.crt` and `jenkins-tls/tls.key`

The commands use the default `name_prefix` of `gitops`. If you change `name_prefix` in `infra/aws/*/variables.tf`, replace `gitops` in the commands with the new prefix.

For a new cluster, run each step separately in Bash and stop on error:

```bash
# Set the marked values available now, including the state bucket, region, CA certificate, node CIDRs and repo IDs.
umask 077
git grep -n 'change this:' -- . ':(exclude)README.md'
# Create the state bucket with the matching BUCKET and REGION.
infra/aws/bootstrap.sh
# Fetch the cluster certificate for the sealing scripts.
kubeseal --fetch-cert --controller-namespace kube-system --controller-name sealed-secrets-controller > "$P/sealed-cert.pem"
export SEALED_CERT="$P/sealed-cert.pem"
# Seal the signing key and write the public keys for AWS.
platform/jenkins/scripts/create-signing-key.sh
# Seal the admin and TLS files in the Jenkins values folder.
JENKINS_VALUES="$P/jenkins-values"
platform/jenkins/manifests/seal-secrets.sh "$JENKINS_VALUES" jenkins-admin jenkins-tls
# Seal the credentials from the Cloudflare tunnel.
platform/cloudflared/seal-secrets.sh "$P/tunnel.json"
# Store 64 lowercase hexadecimal characters without a final newline for GitHub.
openssl rand -hex 32 | tr -d '\n' > "$P/webhook"
aws ssm put-parameter --type SecureString --name /gitops/deploy/github-webhook-secret --value "file://$P/webhook"
# Store the IDs and private keys of the read and release GitHub Apps for Jenkins.
for key in GITHUB_READ_APP_ID GITHUB_READ_APP_PRIVATE_KEY GITHUB_RELEASE_APP_PRIVATE_KEY GITHUB_RELEASE_APP_ID; do
  printf '%s\n' "$key"
  aws ssm put-parameter --type SecureString --name "/gitops/jenkins/prod/$key" --value "file://$P/start/$key" || break
done
# Build the two Lambda packages in the local tools image with this repo mounted.
docker run --rm -v "$PWD:/repo" -w /repo/infra/aws/ci-requests tools:tools-v1 package_lambdas
# Apply the AWS stacks in dependency order.
for stack in account registry ci-requests; do
  terraform -chdir="infra/aws/$stack" init || break
  terraform -chdir="infra/aws/$stack" apply || break
done
# Attach policies that grant gitops-terraform-plan read access and gitops-terraform-apply write access to the managed resources and state bucket.
# Also grant gitops-terraform-plan s3:GetObject, s3:PutObject and s3:DeleteObject on the .tflock object for each of the 4 state keys.
# Publish the tools, job starter and app images to ECR and replace all zero digests.
# Set each marked role ARN in platform/jenkins/values.yaml by variable name.
terraform -chdir=infra/aws/account output jenkins_role_arns
terraform -chdir=infra/aws/registry output jenkins_role_arns
terraform -chdir=infra/aws/ci-requests output jenkins_role_arns
# Set the Roles Anywhere IDs from the trust anchor and profile ARNs.
terraform -chdir=infra/aws/account output trust_anchor_arn
aws rolesanywhere list-profiles --query "profiles[?name=='gitops-job-starter'].profileArn"
# Use the trust anchor ARN above and the node pull profile ARN below for ECR pulls.
terraform -chdir=infra/aws/registry output node_pull_profile_arn
# Give each node a certificate from the Roles Anywhere CA with a common name in node_pull_certificate_names.
# On each node, configure a kubelet credential provider or a registries.yaml entry for the ECR host.
# Store each dev setting of the API from one file per key.
yq '.configKeys[]' deploy/example-api-dev/config.yaml | while IFS= read -r key; do
  printf '%s\n' "$key"
  aws ssm put-parameter --type String --name "/gitops/example-api/dev/$key" --value "file://$P/dev/$key" || break
done
# Review and commit the settings, sealed secrets and public keys.
git add -u
git add infra/aws/account/oidc/jwks.json platform/jenkins/manifests/sealedsecrets platform/cloudflared/sealedsecret.yaml
git diff --cached --stat
git commit -m "Configure the cluster"
git push origin dev
# Create the first production branch without the development folders.
git switch -c prod dev
git rm -r --pathspec-from-file=environments/dev/release/dev-only-folders.txt
git commit -m "Publish production manifests"
git push origin prod
git switch dev
# Install storage and wait for the OpenBao storage class.
kubectl apply -f platform/storage/application.yaml
kubectl wait --for=create storageclass/local-path-retain --timeout=5m
# Keep a secure copy of the 32 random bytes that seal OpenBao.
kubectl create namespace vault
openssl rand 32 > "$P/static.key"
kubectl -n vault create secret generic openbao-seal --from-file=static.key="$P/static.key"
# Deploy only the vault Application and wait for OpenBao to start.
kubectl apply -f platform/vault/application.yaml
kubectl -n vault wait --for=create pod/openbao-0 --timeout=5m
kubectl -n vault wait --for=jsonpath='{.status.phase}'=Running pod/openbao-0 --timeout=5m
# Initialize OpenBao once and save the recovery keys and root token securely.
kubectl -n vault exec openbao-0 -c openbao -- bao operator init
# Keep this connection open in a second terminal.
kubectl -n vault port-forward --address 127.0.0.1 pod/openbao-0 8200:8200
# Enter the root token in the original terminal for the first manual apply.
unset TF_VAR_vault_login_role TERRAFORM_VAULT_AUTH_JWT
read -rs BAO_TOKEN
export BAO_TOKEN BAO_ADDR=http://127.0.0.1:8200
export VAULT_ADDR="$BAO_ADDR"
terraform -chdir=infra/openbao/vault init
VAULT_TOKEN="$BAO_TOKEN" terraform -chdir=infra/openbao/vault apply -var="vault_address=$BAO_ADDR"
# Write the Jenkins credentials and a new random hook token.
openssl rand -hex 32 | tr -d '\n' > "$P/jenkins/production/GITHUB_HOOK_TOKEN"
for key in CASC_RELOAD_TOKEN GITHUB_APP_ID GITHUB_APP_PRIVATE_KEY GITOPS_DEPLOY_PRIVATE_KEY CLOUDFLARE_PAGES_API_TOKEN CLOUDFLARE_PAGES_ACCOUNT_ID CHAT_WEBHOOK_URL GITHUB_HOOK_TOKEN CI_BOT_PASSWORD; do
  printf '%s\n' "$key"
  bao kv put -mount=secret "jenkins/production/$key" value=@"$P/jenkins/production/$key" || break
done
# Store the job starter certificate with CN job-starter from the Roles Anywhere CA with its private key and the same token.
bao kv put -mount=secret job-starter tls.crt=@"$P/tls.crt" tls.key=@"$P/tls.key" trigger-token=@"$P/jenkins/production/GITHUB_HOOK_TOKEN"
# Use example for POSTGRES_DB and POSTGRES_USER in each environment.
for scope in dev production; do
  for key in DB_APP_PASSWORD DB_PASSWORD POSTGRES_DB POSTGRES_USER; do
    printf '%s\n' "$scope/$key"
    bao kv put -mount=secret "example/$scope/$key" value=@"$P/example/$scope/$key" || break 2
  done
done
# Create the projects and wait for all three before starting production.
kubectl apply -f platform/argocd/appproject-ci.yaml -f platform/argocd/appproject-example.yaml -f platform/example-dev-cluster/appproject.yaml
kubectl -n argocd get appproject ci example example-dev
# Start production.
kubectl apply -f platform/argocd/root-application.yaml
# Restart both servers after Argo CD updates its parameters.
kubectl -n argocd rollout restart deployment/argocd-server deployment/argocd-repo-server
kubectl -n argocd rollout status deployment/argocd-server --timeout=5m
kubectl -n argocd rollout status deployment/argocd-repo-server --timeout=5m
# Wait for all three Jenkins Secrets.
kubectl -n jenkins wait --for=create secret/jenkins-admin --timeout=5m
kubectl -n jenkins wait --for=create secret/jenkins-tls --timeout=5m
kubectl -n jenkins wait --for=create secret/jenkins-oidc-signing-key --timeout=5m
# Grant the Jenkins jobs access for later Terraform runs.
printf '%s\n' "$BAO_TOKEN" | infra/openbao/jenkins-terraform-login.sh infra-aws infra-aws-apply
# Revoke the root token before closing the second terminal.
bao token revoke -self
unset BAO_TOKEN BAO_ADDR VAULT_ADDR
# Start the development environment.
kubectl apply -f environments/dev/argocd/application.yaml
# Give each listed repo a JSON webhook for pushes and pull requests with this URL and the secret in $P/webhook.
terraform -chdir=infra/aws/ci-requests output webhook_repositories
terraform -chdir=infra/aws/ci-requests output -raw webhook_receiver_url
```
