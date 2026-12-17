# Setup

The steps set up a new cluster. Run each command separately in Bash from the repo root on `dev`, and stop on the first error.

## Requirements

- k3s with `flannel-backend: wireguard-native`, because OpenBao uses HTTP inside the cluster.
- Argo CD and the Sealed Secrets controller, with Argo CD read access to both branches of the repo.
- Mike Farah's `yq` v4, a C17 compiler, `pkg-config` and the Jansson and OpenSSL headers.
- A tools image, built locally as `tools:tools-v1`, with the commands `app_jobs ci`, `package_lambdas`, `/usr/local/bin/post_config_reload` and `/usr/local/bin/fetch_start_secrets`.
- A job starter image with `/usr/local/bin/hook-listener check-heartbeat`.
- A pipeline library for the steps that `platform/jenkins/values.yaml` calls, to include `releaseProd()`, `decideDevDeploy()`, `applyTerraform.approved()`, `imageScans()` and `imageScans.refreshDb()`.

The pipeline library must do three things:

- Read each job's role from the `AWS_ROLE_*` variables in `platform/jenkins/values.yaml`.
- Stop any pull request from a fork.
- Run `package_lambdas` before each Terraform plan for `ci-requests`.

## Input files

Set `P` to a new protected folder outside Git with one file per input key. Set `JENKINS_VALUES` to `$P/jenkins-values` and put these files in it:

- `jenkins-admin/jenkins-admin-user` and `jenkins-admin/jenkins-admin-password` without a final newline
- `jenkins-tls/tls.crt` and `jenkins-tls/tls.key`

The commands use the default `name_prefix` of `gitops`. If you change `name_prefix` in `infra/aws/*/variables.tf`, replace `gitops` in the commands with the new prefix.

## 1. Marked values

Set the marked values that exist before the first apply: the state bucket, region, CA certificate, node CIDRs and repo IDs. To keep the files under `$P` private and list every marked value, run:

```bash
umask 077
git grep -n 'change this:' -- . ':(exclude)README.md' ':(exclude)docs/setup.md'
```

## 2. Sealed secrets and parameters

To create the state bucket and seal the Jenkins and tunnel secrets, run:

```bash
# The script needs the matching BUCKET and REGION.
infra/aws/bootstrap.sh
kubeseal --fetch-cert --controller-namespace kube-system --controller-name sealed-secrets-controller > "$P/sealed-cert.pem"
export SEALED_CERT="$P/sealed-cert.pem"
# Seals the signing key and writes the public keys for AWS.
platform/jenkins/scripts/create-signing-key.sh
JENKINS_VALUES="$P/jenkins-values"
platform/jenkins/manifests/seal-secrets.sh "$JENKINS_VALUES" jenkins-admin jenkins-tls
platform/cloudflared/seal-secrets.sh "$P/tunnel.json"
```

The webhook secret is 64 lowercase hexadecimal characters without a final newline. To store it and the IDs and private keys of the read and release GitHub Apps, run:

```bash
openssl rand -hex 32 | tr -d '\n' > "$P/webhook"
aws ssm put-parameter --type SecureString --name /gitops/deploy/github-webhook-secret --value "file://$P/webhook"
for key in GITHUB_READ_APP_ID GITHUB_READ_APP_PRIVATE_KEY GITHUB_RELEASE_APP_PRIVATE_KEY GITHUB_RELEASE_APP_ID; do
  printf '%s\n' "$key"
  aws ssm put-parameter --type SecureString --name "/gitops/jenkins/prod/$key" --value "file://$P/start/$key" || break
done
```

## 3. AWS stacks

To build the two Lambda packages in the tools image and apply the stacks in dependency order, run:

```bash
docker run --rm -v "$PWD:/repo" -w /repo/infra/aws/ci-requests tools:tools-v1 package_lambdas
for stack in account registry ci-requests; do
  terraform -chdir="infra/aws/$stack" init || break
  terraform -chdir="infra/aws/$stack" apply || break
done
```

After the apply, do these by hand:

- Attach policies that grant `gitops-terraform-plan` read access and `gitops-terraform-apply` write access to the managed resources and the state bucket.
- Grant `gitops-terraform-plan` `s3:GetObject`, `s3:PutObject` and `s3:DeleteObject` on the `.tflock` object for each of the 4 state keys.
- Publish the tools, job starter and app images to ECR and replace all zero digests.

To print the role ARNs for the marked values in `platform/jenkins/values.yaml`, by variable name, run:

```bash
terraform -chdir=infra/aws/account output jenkins_role_arns
terraform -chdir=infra/aws/registry output jenkins_role_arns
terraform -chdir=infra/aws/ci-requests output jenkins_role_arns
```

To print the Roles Anywhere IDs for the job starter and for ECR pulls on the nodes, run:

```bash
terraform -chdir=infra/aws/account output trust_anchor_arn
aws rolesanywhere list-profiles --query "profiles[?name=='gitops-job-starter'].profileArn"
terraform -chdir=infra/aws/registry output node_pull_profile_arn
```

Each node needs a certificate from the Roles Anywhere CA with a common name in `node_pull_certificate_names`. Each node also needs a kubelet credential provider or a `registries.yaml` entry for the ECR host, because the images are in a private registry.

To store each dev setting of the API from one file per key, run:

```bash
yq '.configKeys[]' deploy/example-api-dev/config.yaml | while IFS= read -r key; do
  printf '%s\n' "$key"
  aws ssm put-parameter --type String --name "/gitops/example-api/dev/$key" --value "file://$P/dev/$key" || break
done
```

## 4. Branches

To commit the settings, sealed secrets and public keys, and create `prod` without the development folders, run:

```bash
git add -u
git add infra/aws/account/oidc/jwks.json platform/jenkins/manifests/sealedsecrets platform/cloudflared/sealedsecret.yaml
git diff --cached --stat
git commit -m "Configure the cluster"
git push origin dev
git switch -c prod dev
git rm -r --pathspec-from-file=environments/dev/release/dev-only-folders.txt
git commit -m "Publish production manifests"
git push origin prod
git switch dev
```

## 5. OpenBao

To install storage and start OpenBao with a new seal key, run:

```bash
kubectl apply -f platform/storage/application.yaml
kubectl wait --for=create storageclass/local-path-retain --timeout=5m
kubectl create namespace vault
# Keep a secure copy of these 32 bytes: they seal OpenBao.
openssl rand 32 > "$P/static.key"
kubectl -n vault create secret generic openbao-seal --from-file=static.key="$P/static.key"
kubectl apply -f platform/vault/application.yaml
kubectl -n vault wait --for=create pod/openbao-0 --timeout=5m
kubectl -n vault wait --for=jsonpath='{.status.phase}'=Running pod/openbao-0 --timeout=5m
```

Initialize OpenBao once, then save the recovery keys and the root token securely:

```bash
kubectl -n vault exec openbao-0 -c openbao -- bao operator init
```

Keep this connection open in a second terminal, because the next commands use it:

```bash
kubectl -n vault port-forward --address 127.0.0.1 pod/openbao-0 8200:8200
```

In the first terminal, enter the root token at the `read` prompt for the first manual apply:

```bash
unset TF_VAR_vault_login_role TERRAFORM_VAULT_AUTH_JWT
read -rs BAO_TOKEN
export BAO_TOKEN BAO_ADDR=http://127.0.0.1:8200
export VAULT_ADDR="$BAO_ADDR"
terraform -chdir=infra/openbao/vault init
VAULT_TOKEN="$BAO_TOKEN" terraform -chdir=infra/openbao/vault apply -var="vault_address=$BAO_ADDR"
```

To write the Jenkins credentials with a new hook token, run:

```bash
openssl rand -hex 32 | tr -d '\n' > "$P/jenkins/production/GITHUB_HOOK_TOKEN"
for key in CASC_RELOAD_TOKEN GITHUB_APP_ID GITHUB_APP_PRIVATE_KEY GITOPS_DEPLOY_PRIVATE_KEY CLOUDFLARE_PAGES_API_TOKEN CLOUDFLARE_PAGES_ACCOUNT_ID CHAT_WEBHOOK_URL GITHUB_HOOK_TOKEN CI_BOT_PASSWORD; do
  printf '%s\n' "$key"
  bao kv put -mount=secret "jenkins/production/$key" value=@"$P/jenkins/production/$key" || break
done
```

The job starter certificate has the common name `job-starter` and comes from the Roles Anywhere CA. To store it with its private key and the same hook token, run:

```bash
bao kv put -mount=secret job-starter tls.crt=@"$P/tls.crt" tls.key=@"$P/tls.key" trigger-token=@"$P/jenkins/production/GITHUB_HOOK_TOKEN"
```

To write the app secrets, with `example` for `POSTGRES_DB` and `POSTGRES_USER` in each environment, run:

```bash
for scope in dev production; do
  for key in DB_APP_PASSWORD DB_PASSWORD POSTGRES_DB POSTGRES_USER; do
    printf '%s\n' "$scope/$key"
    bao kv put -mount=secret "example/$scope/$key" value=@"$P/example/$scope/$key" || break 2
  done
done
```

## 6. Applications

To create the three projects and start production, run:

```bash
kubectl apply -f platform/argocd/appproject-ci.yaml -f platform/argocd/appproject-example.yaml -f platform/example-dev-cluster/appproject.yaml
kubectl -n argocd get appproject ci example example-dev
kubectl apply -f platform/argocd/root-application.yaml
```

After Argo CD updates its parameters, restart both servers and wait for the Jenkins Secrets:

```bash
kubectl -n argocd rollout restart deployment/argocd-server deployment/argocd-repo-server
kubectl -n argocd rollout status deployment/argocd-server --timeout=5m
kubectl -n argocd rollout status deployment/argocd-repo-server --timeout=5m
kubectl -n jenkins wait --for=create secret/jenkins-admin --timeout=5m
kubectl -n jenkins wait --for=create secret/jenkins-tls --timeout=5m
kubectl -n jenkins wait --for=create secret/jenkins-oidc-signing-key --timeout=5m
```

To give the Jenkins jobs access for later Terraform runs and revoke the root token, run this before the second terminal closes:

```bash
printf '%s\n' "$BAO_TOKEN" | infra/openbao/jenkins-terraform-login.sh infra-aws infra-aws-apply
bao token revoke -self
unset BAO_TOKEN BAO_ADDR VAULT_ADDR
```

To start the development environment, run:

```bash
kubectl apply -f environments/dev/argocd/application.yaml
```

## 7. Webhooks

Give each listed repo a JSON webhook for pushes and pull requests, with the printed URL and the secret in `$P/webhook`:

```bash
terraform -chdir=infra/aws/ci-requests output webhook_repositories
terraform -chdir=infra/aws/ci-requests output -raw webhook_receiver_url
```

After the first manual release, the Jenkins job `gitops-release` makes every later release with approval.
