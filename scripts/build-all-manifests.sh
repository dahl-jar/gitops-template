#!/usr/bin/env bash
set -euo pipefail

OUT="${OUT:-out}"
roots=("$@")
if [ "${#roots[@]}" -eq 0 ]; then
  roots=(deploy platform)
fi

if [ -n "$(ls -A "$OUT" 2>/dev/null)" ]; then
  echo "$OUT is not an empty folder. Move it away first" >&2
  exit 1
fi
mkdir -p "$OUT"

for root in "${roots[@]}"; do
  if [ ! -d "$root" ]; then
    echo "$root is not a folder" >&2
    exit 1
  fi
done

files="$(find "${roots[@]}" -name kustomization.yaml -not -path "*/base/*" | sort)" || exit 1
if [ -z "$files" ]; then
  echo "No kustomization.yaml files found" >&2
  exit 1
fi

status=0
while IFS= read -r file; do
  dir="$(dirname "$file")"
  target="$OUT/${dir//\//__}.yaml"
  if kustomize build "$dir" > "$target"; then
    echo "built $dir"
  else
    echo "FAILED  $dir" >&2
    status=1
  fi
done <<< "$files"

exit "$status"
