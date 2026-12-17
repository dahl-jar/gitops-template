#!/usr/bin/env bash
set -euo pipefail
set +x

CREDENTIALS_FILE="${1:-}"
DIR="$(cd "$(dirname "$0")" && pwd)"
NAMESPACE="cloudflared"
SECRET="cloudflared-creds"
OUT="$DIR/sealedsecret.yaml"
PARTIAL="$OUT.partial"

if [ "$#" -ne 1 ] || [ -z "${SEALED_CERT:-}" ]; then
  echo "usage: SEALED_CERT=<certificate path> seal-secrets.sh <credentials file>" >&2
  exit 2
fi

if [ ! -f "$CREDENTIALS_FILE" ]; then
  echo "ERROR: $CREDENTIALS_FILE not found" >&2
  exit 1
fi

if [ ! -f "$SEALED_CERT" ]; then
  echo "ERROR: sealing certificate $SEALED_CERT not found" >&2
  exit 1
fi

trap 'rm -f "$PARTIAL"' EXIT

kubectl create secret generic "$SECRET" -n "$NAMESPACE" \
  --from-file=credentials.json="$CREDENTIALS_FILE" \
  --dry-run=client -o yaml \
  | kubeseal --cert "$SEALED_CERT" --format=yaml > "$PARTIAL"

yq -p yaml -o yaml -i '.metadata.annotations["argocd.argoproj.io/sync-wave"] = "-1"' "$PARTIAL"
grep -q -F "credentials.json:" "$PARTIAL"
mv "$PARTIAL" "$OUT"
echo "sealed ok"
