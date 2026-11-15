#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT_DIR"
export CI_COMMIT_TAG='v9.8.7'

failures=0
for target in test podman-build; do
  output="$(
    make --no-print-directory --dry-run \
      DEV_REGISTRY=registry.drycc.cc \
      "$target" 2>&1
  )" || {
    printf 'not ok - %s dry-run failed\n%s\n' "$target" "$output" >&2
    failures=$((failures + 1))
    continue
  }

  if [[ "$output" == *'podman build --build-arg VERSION=v9.8.7 '* ]]; then
    printf 'ok - %s uses CI_COMMIT_TAG as the base image version\n' "$target"
  else
    printf 'not ok - %s does not use CI_COMMIT_TAG as the base image version\n%s\n' "$target" "$output" >&2
    failures=$((failures + 1))
  fi
done

if [[ "$failures" -ne 0 ]]; then
  exit 1
fi
