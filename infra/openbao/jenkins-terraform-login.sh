#!/usr/bin/env bash
set -euo pipefail
set +x

readonly MOUNT="jenkins"
# change this: Jenkins issuer URL
readonly ISSUER="https://gitops-jenkins-oidc-123456789012.s3.eu-west-1.amazonaws.com/jenkins"
readonly AUDIENCE="vault-infra"
readonly SIGNING_NAMESPACE="jenkins"
readonly SIGNING_SECRET="jenkins-oidc-signing-key"
readonly VAULT_NAMESPACE="vault"
readonly VAULT_POD="openbao-0"
readonly VAULT_CONTAINER="openbao"
readonly KUBERNETES_HOST="https://kubernetes.default.svc"
# change this: production namespace
readonly APPS=(example)
readonly CLIENTS=(job-starter jenkins-production-jenkins)
readonly ENVIRONMENTS=(dev production)
readonly WORKLOADS=(
  app:dev:production
  postgres:dev:production
)
APP_ROLES=()
for app in "${APPS[@]}"; do
  for environment in "${ENVIRONMENTS[@]}"; do
    for entry in "${WORKLOADS[@]}"; do
      case ":${entry#*:}:" in
        *":$environment:"*) APP_ROLES+=("$app-$environment-${entry%%:*}") ;;
      esac
    done
  done
done
readonly APP_ROLES
readonly ROLE_PREFIX="auth/kubernetes/role/"
readonly POLICY_PREFIX="sys/policies/acl/"
readonly BAO_WITH_TOKEN_LINE='IFS= read -r BAO_TOKEN; export BAO_TOKEN; exec bao "$@"'

if [[ $# -lt 2 || $# -gt 3 || -z ${1-} || -z ${2-} || ${1-} == "${2-}" || ( $# -eq 3 && -z ${3-} ) ]]; then
  echo "usage: jenkins-terraform-login.sh <plan job> <apply job> [public key PEM] < token" >&2
  echo "The apply policy writes policies named <app>-* for the apps in APPS, and only the roles in APP_ROLES and CLIENTS, each with its own policy." >&2
  echo "A new app needs its name in APPS and each new workload needs an entry in WORKLOADS with the environments it runs in, which builds its role name. The owner then runs this script once with an authorized admin token." >&2
  exit 2
fi
readonly PLAN_JOB="$1"
readonly APPLY_JOB="$2"
readonly PUBLIC_KEY="${3:-}"

declare +x BAO_TOKEN=""
IFS= read -r BAO_TOKEN || true
if [ -z "$BAO_TOKEN" ]; then
  echo "jenkins-terraform-login.sh: the first line of stdin must be the token" >&2
  exit 2
fi

bao_in_pod() {
  { printf '%s\n' "$BAO_TOKEN"; cat; } \
    | kubectl -n "$VAULT_NAMESPACE" exec -i "$VAULT_POD" -c "$VAULT_CONTAINER" -- sh -c "$BAO_WITH_TOKEN_LINE" sh "$@"
}

enable_jenkins_login() {
  local mounts
  mounts=$(bao_in_pod auth list -format=json </dev/null)
  if ! jq -e --arg path "$MOUNT/" 'has($path)' <<<"$mounts" >/dev/null; then
    bao_in_pod auth enable -path="$MOUNT" jwt </dev/null
  fi
}

jenkins_public_key() {
  if [ -n "$PUBLIC_KEY" ]; then
    cat "$PUBLIC_KEY"
  else
    kubectl -n "$SIGNING_NAMESPACE" get secret "$SIGNING_SECRET" -o jsonpath='{.data.private-key}' \
      | base64 -d | base64 -d \
      | openssl pkey -inform DER -pubout
  fi
}

trust_jenkins_key() {
  local key
  key=$(jenkins_public_key) || key=""
  if [ -z "$key" ]; then
    echo "jenkins-terraform-login.sh: the Jenkins public key is missing or empty" >&2
    exit 1
  fi
  printf '%s\n' "$key" | bao_in_pod write "auth/$MOUNT/config" bound_issuer="$ISSUER" jwt_validation_pubkeys=-
}

policy_path_lines() {
  local capabilities="$1" name
  for name in "${APPS[@]/%/-*}" "${CLIENTS[@]}"; do
    printf 'path "%s%s" { capabilities = [%s] }\n' "$POLICY_PREFIX" "$name" "$capabilities"
  done
}

role_read_lines() {
  local role
  for role in "${APP_ROLES[@]}" "${CLIENTS[@]}"; do
    printf 'path "%s%s" { capabilities = ["read"] }\n' "$ROLE_PREFIX" "$role"
  done
}

role_binding() {
  local role="$1" app rest environment
  case "$role" in
    job-starter) echo "job-starter job-starter"; return ;;
    jenkins-production-jenkins) echo "jenkins jenkins"; return ;;
  esac
  for app in "${APPS[@]}"; do
    case "$role" in
      "$app"-*)
        rest="${role#"$app"-}"
        environment="${rest%%-*}"
        case "$environment" in
          dev) echo "$app-$environment ${rest#*-}"; return ;;
          production) echo "$app ${rest#*-}"; return ;;
        esac
        ;;
    esac
  done
  echo "jenkins-terraform-login.sh: no namespace for role $role" >&2
  exit 1
}

role_write_blocks() {
  local role binding namespace account
  for role in "${APP_ROLES[@]}" "${CLIENTS[@]}"; do
    binding=$(role_binding "$role")
    read -r namespace account <<<"$binding"
    printf 'path "%s%s" {\n' "$ROLE_PREFIX" "$role"
    printf '  capabilities = ["create", "read", "update", "delete"]\n'
    printf '  allowed_parameters = { "token_policies" = [["%s"]], "bound_service_account_names" = [["%s"]], "bound_service_account_namespaces" = [["%s"]], "bound_service_account_namespace_selector" = [""], "audience" = ["openbao"], "*" = [] }\n' "$role" "$account" "$namespace"
    printf '  denied_parameters = { "policies" = [] }\n'
    printf '}\n'
  done
}

write_plan_policy() {
  {
    cat <<'HCL'
path "sys/mounts" { capabilities = ["read"] }
path "sys/mounts/secret" { capabilities = ["read"] }
path "sys/mounts/secret/tune" { capabilities = ["read"] }
path "sys/auth" { capabilities = ["read"] }
path "sys/auth/kubernetes" { capabilities = ["read", "sudo"] }
path "sys/auth/kubernetes/tune" { capabilities = ["read"] }
path "sys/mounts/auth/kubernetes" { capabilities = ["read"] }
path "sys/mounts/auth/kubernetes/tune" { capabilities = ["read"] }
path "auth/kubernetes/config" { capabilities = ["read"] }
HCL
    role_read_lines
    policy_path_lines '"read"'
  } | bao_in_pod policy write terraform-plan -
}

config_write_block() {
  printf 'path "auth/kubernetes/config" {\n'
  printf '  capabilities = ["create", "read", "update"]\n'
  printf '  allowed_parameters = { "kubernetes_host" = ["%s"], "disable_iss_validation" = [], "use_annotations_as_alias_metadata" = [], "pem_keys" = [""] }\n' "$KUBERNETES_HOST"
  printf '}\n'
}

write_apply_policy() {
  {
    cat <<'HCL'
path "sys/mounts" { capabilities = ["read"] }
path "sys/mounts/secret" { capabilities = ["create", "read", "update"] }
path "sys/mounts/secret/tune" { capabilities = ["read", "update"] }
path "sys/auth" { capabilities = ["read"] }
path "sys/auth/kubernetes" { capabilities = ["create", "read", "update", "sudo"] }
path "sys/auth/kubernetes/tune" { capabilities = ["read", "update"] }
path "sys/mounts/auth/kubernetes" { capabilities = ["read"] }
path "sys/mounts/auth/kubernetes/tune" { capabilities = ["read", "update"] }
HCL
    config_write_block
    role_write_blocks
    policy_path_lines '"create", "read", "update", "delete"'
  } | bao_in_pod policy write terraform-apply -
}

write_role() {
  local role="$1" job="$2"
  jq -n --arg role "$role" --arg job "$job" --arg audience "$AUDIENCE" \
    '{role_type: "jwt", user_claim: "sub", bound_audiences: [$audience], bound_claims: {sub: [$job]}, token_policies: [$role], token_ttl: "20m", token_max_ttl: "30m"}' \
    | bao_in_pod write "auth/$MOUNT/role/$role" -
}

enable_jenkins_login
trust_jenkins_key
write_plan_policy
write_apply_policy
write_role terraform-plan "$PLAN_JOB"
write_role terraform-apply "$APPLY_JOB"
