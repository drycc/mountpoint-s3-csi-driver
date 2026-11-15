#!/usr/bin/env bash
set -euo pipefail

: "${GITHUB_TOKEN:?GITHUB_TOKEN is required}"

ECR_TOKEN_URL="${ECR_TOKEN_URL:-https://public.ecr.aws/token/?scope=aws}"
ECR_TAGS_URL="${ECR_TAGS_URL:-https://public.ecr.aws/v2/mountpoint-s3-csi-driver/aws-mountpoint-s3-csi-driver/tags/list?n=1000}"
GITHUB_API_URL="${GITHUB_API_URL:-https://api.github.com}"
GITHUB_REPOSITORY="${GITHUB_REPOSITORY:-${CI_REPO:?CI_REPO or GITHUB_REPOSITORY is required}}"
TARGET_COMMITISH="${CI_COMMIT_SHA:-main}"

ecr_token="$(
  curl --fail --silent --show-error --location --connect-timeout 10 --max-time 60 \
    "$ECR_TOKEN_URL" | jq --exit-status --raw-output '.token | select(type == "string" and length > 0)'
)"

version="$(
  curl --fail --silent --show-error --location --connect-timeout 10 --max-time 60 \
    --header "Authorization: Bearer $ecr_token" \
    "$ECR_TAGS_URL" | jq --exit-status --raw-output '
      [.tags[] | select(type == "string" and test("^v[0-9]+\\.[0-9]+\\.[0-9]+$"))]
      | if length == 0 then
          error("no stable ECR release tags found")
        else
          max_by(ltrimstr("v") | split(".") | map(tonumber))
        end
    '
)"

release_response="$(mktemp)"
trap 'rm -f "$release_response"' EXIT

release_status="$(
  curl --silent --show-error --location --connect-timeout 10 --max-time 60 \
    --header "Authorization: Bearer $GITHUB_TOKEN" \
    --header 'Accept: application/vnd.github+json' \
    --header 'X-GitHub-Api-Version: 2022-11-28' \
    --output "$release_response" \
    --write-out '%{http_code}' \
    "$GITHUB_API_URL/repos/$GITHUB_REPOSITORY/releases/tags/$version"
)"

case "$release_status" in
  200)
    printf 'GitHub release %s already exists; nothing to do\n' "$version"
    exit 0
    ;;
  404)
    ;;
  *)
    printf 'Failed to check GitHub release %s (HTTP %s):\n' "$version" "$release_status" >&2
    cat "$release_response" >&2
    printf '\n' >&2
    exit 1
    ;;
esac

payload="$(
  jq --null-input \
    --arg tag_name "$version" \
    --arg target_commitish "$TARGET_COMMITISH" \
    --arg body "Based on public.ecr.aws/mountpoint-s3-csi-driver/aws-mountpoint-s3-csi-driver:$version" \
    '{
      tag_name: $tag_name,
      target_commitish: $target_commitish,
      name: $tag_name,
      body: $body,
      draft: false,
      prerelease: false,
      generate_release_notes: false
    }'
)"

create_status="$(
  curl --silent --show-error --location --connect-timeout 10 --max-time 60 \
    --request POST \
    --header "Authorization: Bearer $GITHUB_TOKEN" \
    --header 'Accept: application/vnd.github+json' \
    --header 'Content-Type: application/json' \
    --header 'X-GitHub-Api-Version: 2022-11-28' \
    --data "$payload" \
    --output "$release_response" \
    --write-out '%{http_code}' \
    "$GITHUB_API_URL/repos/$GITHUB_REPOSITORY/releases"
)"

if [[ "$create_status" != '201' ]]; then
  printf 'Failed to create GitHub release %s (HTTP %s):\n' "$version" "$create_status" >&2
  cat "$release_response" >&2
  printf '\n' >&2
  exit 1
fi

printf 'Created GitHub release %s\n' "$version"
