#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SYNC_RELEASE="$ROOT_DIR/_scripts/sync_release.sh"
export PATH="$ROOT_DIR/_scripts/tests/stubs:$PATH"

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  return 1
}

setup_sandbox() {
  SANDBOX="$(mktemp -d)"
  trap 'rm -rf "$SANDBOX"' EXIT
  export CURL_TEST_DIR="$SANDBOX"
  export GITHUB_TOKEN='test-github-token'
  export GITHUB_REPOSITORY='drycc/mountpoint-s3-csi-driver'
  export CI_COMMIT_SHA='0123456789abcdef0123456789abcdef01234567'
  export ECR_TOKEN_URL='https://public.ecr.test/token/?scope=aws'
  export ECR_TAGS_URL='https://public.ecr.test/v2/mountpoint-s3-csi-driver/aws-mountpoint-s3-csi-driver/tags/list?n=1000'
  export GITHUB_API_URL='https://api.github.test'
  export ECR_TAGS_BODY='{"name":"mountpoint-s3-csi-driver/aws-mountpoint-s3-csi-driver","tags":["latest","v2.9.9","v2.11.0-rc.1","v2.10.0","v1.12.0"]}'
  export GITHUB_RELEASE_STATUS='404'
  export GITHUB_RELEASE_BODY='{"message":"Not Found","documentation_url":"https://docs.github.com/rest/releases/releases#get-a-release-by-tag-name","status":"404"}'
  export GITHUB_CREATE_STATUS='201'
  export GITHUB_CREATE_BODY='{}'
}

run_sync_release() {
  set +e
  OUTPUT="$(bash "$SYNC_RELEASE" 2>&1)"
  STATUS=$?
  set -e
}

assert_success() {
  if [[ "$STATUS" -ne 0 ]]; then
    printf '%s\n' "$OUTPUT" >&2
    fail "expected success, got exit status $STATUS"
  fi
}

test_creates_release_for_latest_stable_ecr_version() {
  setup_sandbox

  run_sync_release

  assert_success || return
  [[ -f "$SANDBOX/post_body" ]] || fail 'expected a GitHub release creation request' || return
  jq -e '
    .tag_name == "v2.10.0" and
    .name == "v2.10.0" and
    .target_commitish == "0123456789abcdef0123456789abcdef01234567" and
    .draft == false and
    .prerelease == false
  ' "$SANDBOX/post_body" >/dev/null || fail 'release payload does not identify the latest stable ECR version and current commit'
}

test_skips_an_existing_release() {
  setup_sandbox
  export GITHUB_RELEASE_STATUS='200'
  export GITHUB_RELEASE_BODY='{}'

  run_sync_release

  assert_success || return
  [[ ! -e "$SANDBOX/post_body" ]] || fail 'an existing release must not be created again'
}

test_reports_release_creation_errors() {
  setup_sandbox
  export GITHUB_CREATE_STATUS='422'
  export GITHUB_CREATE_BODY='{"message":"Validation Failed","errors":[{"resource":"Release","code":"already_exists"}],"documentation_url":"https://docs.github.com/rest/releases/releases#create-a-release","status":"422"}'

  run_sync_release

  [[ "$STATUS" -ne 0 ]] || fail 'a rejected release creation must fail' || return
  [[ "$OUTPUT" == *'HTTP 422'* ]] || fail 'release creation error must include the HTTP status' || return
  [[ "$OUTPUT" == *'Validation Failed'* ]] || fail 'release creation error must include the GitHub response'
}

main() {
  local failures=0
  local test_name

  for test_name in \
    test_creates_release_for_latest_stable_ecr_version \
    test_skips_an_existing_release \
    test_reports_release_creation_errors; do
    if ("$test_name"); then
      printf 'ok - %s\n' "$test_name"
    else
      printf 'not ok - %s\n' "$test_name" >&2
      failures=$((failures + 1))
    fi
  done

  if [[ "$failures" -ne 0 ]]; then
    exit 1
  fi
}

main "$@"
