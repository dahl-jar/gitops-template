#!/usr/bin/env bash
set -euo pipefail
umask 077

if [ -z "${SEALED_CERT:-}" ]; then
  echo "usage: SEALED_CERT=<certificate-path> create-signing-key.sh" >&2
  exit 2
fi

if ! command -v pkg-config >/dev/null 2>&1; then
  echo "pkg-config is required" >&2
  exit 2
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
SEAL_SCRIPT="$ROOT/platform/jenkins/manifests/seal-secrets.sh"
JWKS_FILE="${JWKS_OUT:-$ROOT/infra/aws/account/oidc/jwks.json}"
SECRET=jenkins-oidc-signing-key
KEY_IDS="aws-infra aws-config-read aws-image-signing aws-image-push aws-image-pull aws-deploy-request aws-deploy-pin aws-dependency-fetch aws-start-secrets aws-dev-deploy-request aws-dev-deploy-decision aws-approval-read"
KEY_BITS=2048

WORK="$(mktemp -d "${TMPDIR:-/tmp}/oidc-signing-key.XXXXXX")"
cleanup() {
  rm -f "$WORK/$SECRET/private-key" "$WORK/key.der" "$WORK/public.pem" "$WORK/write_public_keys"
  rmdir "$WORK/$SECRET" "$WORK" 2>/dev/null || true
}
trap cleanup EXIT
libraries=(jansson libcrypto)
for library in "${libraries[@]}"; do
  if ! pkg-config --exists "$library"; then
    echo "pkg-config cannot find $library" >&2
    exit 2
  fi
done
flags="$(pkg-config --cflags --libs "${libraries[@]}")"
read -ra compiler_flags <<< "$flags"
cc -std=c17 -O2 -Wall -Wextra -Werror "$ROOT/platform/jenkins/scripts/write_public_keys.c" "${compiler_flags[@]}" -o "$WORK/write_public_keys"
mkdir "$WORK/$SECRET"

openssl genpkey -algorithm RSA -pkeyopt "rsa_keygen_bits:$KEY_BITS" -outform DER \
  | openssl pkcs8 -topk8 -nocrypt -inform DER -outform DER > "$WORK/key.der"
if [ "$(openssl asn1parse -inform DER -in "$WORK/key.der" | grep -c rsaEncryption)" -ne 1 ]; then
  echo "generated key is not PKCS#8 rsaEncryption" >&2
  exit 1
fi
base64 < "$WORK/key.der" | tr -d '\n' > "$WORK/$SECRET/private-key"
openssl pkey -inform DER -in "$WORK/key.der" -pubout -out "$WORK/public.pem"
rm -f "$WORK/key.der"
MODULUS="$(openssl rsa -pubin -in "$WORK/public.pem" -noout -modulus | cut -d= -f2)"
EXPONENT="$(openssl rsa -pubin -in "$WORK/public.pem" -noout -text | sed -n 's/^Exponent: \([0-9]*\) .*/\1/p')"

SEALED_CERT="$SEALED_CERT" "$SEAL_SCRIPT" "$WORK" "$SECRET"
read -ra ids <<< "$KEY_IDS"
"$WORK/write_public_keys" "$MODULUS" "$EXPONENT" "${ids[@]}" > "$JWKS_FILE"
chmod 0644 "$JWKS_FILE"
echo "wrote $JWKS_FILE"
echo "after Argo CD applies the new jenkins-oidc-signing-key, run infra/openbao/jenkins-terraform-login.sh again with the plan job and apply job names"
