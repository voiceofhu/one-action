#!/usr/bin/env bash
# Only the failed publish job may reuse a completed archive. Normal runs
# and full reruns must still pass the immutable release guards in prepare.
set -Eeuo pipefail

if [[ ! "${GITHUB_RUN_ATTEMPT:-}" =~ ^[1-9][0-9]*$ ]] || ((GITHUB_RUN_ATTEMPT <= 1)); then
  echo 'An existing GitHub Release can only be mirrored on a job retry.' >&2
  exit 1
fi
[[ "$GITHUB_REPOSITORY" == voiceofhu/one-action && "$GITHUB_SHA" =~ ^[0-9a-f]{40}$ ]]
gh api "repos/$GITHUB_REPOSITORY/git/ref/tags/$RELEASE_TAG" |
  jq -e --arg sha "$GITHUB_SHA" '.object.type == "commit" and .object.sha == $sha' >/dev/null
gh api "repos/$GITHUB_REPOSITORY/releases/tags/$RELEASE_TAG" |
  jq -e --arg tag "$RELEASE_TAG" --arg notes "$1" '
    .tag_name == $tag and .draft == false and .prerelease == false
    and (.body | gsub("\r\n"; "\n") | sub("\n+$"; "")) == $notes
  ' >/dev/null

# Tauri regenerates pub_date on every run. Recover only the original
# metadata; mirror-release.py verifies all bytes against GitHub before upload.
if [[ -f release-assets/latest.json ]]; then
  archive="$(mktemp -d)"
  trap 'rm -rf -- "$archive"' EXIT
  gh release download "$RELEASE_TAG" --repo "$GITHUB_REPOSITORY" \
    --pattern latest.json --pattern SHA256SUMS --dir "$archive"
  jq -e --slurpfile fresh release-assets/latest.json \
    'del(.pub_date) == ($fresh[0] | del(.pub_date))' "$archive/latest.json" >/dev/null
  mv "$archive/latest.json" "$archive/SHA256SUMS" release-assets/
fi
printf 'Resuming One Object upload for the archived %s.\n' "$RELEASE_TAG"
