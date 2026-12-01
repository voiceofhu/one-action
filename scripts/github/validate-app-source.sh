#!/usr/bin/env bash
set -Eeuo pipefail
[[ -z "$UPDATER_CONFIG" || "$UPDATER_KEY_SET" == true ]] || {
  echo "$APP_TITLE builds updater artifacts: set the TAURI_SIGNING_PRIVATE_KEY secret." >&2
  exit 1
}
[[ "$ACTION_REPOSITORY" == voiceofhu/one-action \
  && "$ACTION_SERVER_URL" == https://github.com \
  && "$CALLER_WORKFLOW" == "voiceofhu/one-action/.github/workflows/$APP_KEY-app.yml@"* \
  && "$ACTION_SHA" =~ ^[0-9a-f]{40}$ \
  && "$APP_SHA" =~ ^[0-9a-f]{40}$ \
  && ( -z "$WEB_REPOSITORY" || "$WEB_SHA" =~ ^[0-9a-f]{40}$ ) \
  && ( -z "$CORE_REPOSITORY" || "$CORE_SHA" =~ ^[0-9a-f]{40}$ ) \
  && "$VERSION" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ \
  && -n "$GH_TOKEN" ]] || {
  echo "Invalid $APP_TITLE deploy tag or Action trust root." >&2
  exit 1
}
release_tag="$RELEASE_PREFIX-v$VERSION"
release_file="$RUNNER_TEMP/$RELEASE_PREFIX-existing-release.json"
if gh api "repos/$ACTION_REPOSITORY/releases/tags/$release_tag" >"$release_file"; then
  echo "Release $release_tag already exists; choose a new VERSION." >&2
  exit 1
elif ! jq -e '.status == "404" or .status == 404' "$release_file" >/dev/null; then
  echo 'Unable to verify App release availability; refusing to build.' >&2
  exit 1
fi
commit_file="$RUNNER_TEMP/$RELEASE_PREFIX-commit.json"
gh api "repos/$APP_REPOSITORY/commits/$APP_SHA" >"$commit_file"
[[ "$(jq -er .sha "$commit_file")" == "$APP_SHA" ]]
if [[ -n "$WEB_REPOSITORY" ]]; then
  gh api "repos/$WEB_REPOSITORY/commits/$WEB_SHA" >"$commit_file"
  [[ "$(jq -er .sha "$commit_file")" == "$WEB_SHA" ]]
  printf 'web_sha=%s\n' "$WEB_SHA" >>"$GITHUB_OUTPUT"
fi
if [[ -n "$CORE_REPOSITORY" ]]; then
  gh api "repos/$CORE_REPOSITORY/commits/$CORE_SHA" >"$commit_file"
  [[ "$(jq -er .sha "$commit_file")" == "$CORE_SHA" ]]
  printf 'core_sha=%s\n' "$CORE_SHA" >>"$GITHUB_OUTPUT"
fi
printf 'app_sha=%s\n' "$APP_SHA" >>"$GITHUB_OUTPUT"
printf 'release_tag=%s\n' "$release_tag" >>"$GITHUB_OUTPUT"
