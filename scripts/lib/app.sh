#!/usr/bin/env bash
# shellcheck disable=SC2034 # APP_* variables are consumed by the sourcing script.
# Loads one Tauri desktop client from apps.json into APP_* variables.
#
# Source it and call `load_app <key>`, or execute it as `app.sh <key>` to
# print the fields as GitHub output lines. The release tag prefix, artifact
# prefix and entry workflow are derived as one-<key>-app / <key>-app.yml.
#
# Optional fields: `platforms` (build matrix names, default every platform of
# the shared publisher), `web_repository` (a web checked out next to the App as
# ../web, pinned as web_ref), `core_repository` (a shared Go module checked
# out next to the App as ../core, pinned as core_ref, for a sidecar's Go
# `replace`), `go_version_file` (App-relative go.mod that
# selects the Go toolchain for a sidecar) and `runners` (platform name to
# runner label, replacing the publisher's default runner for that platform)
# and `updater_config` (App-relative Tauri config that turns on updater
# artifacts: the release then also carries each platform's minisign-signed
# updater bundle and a latest.json, signed with the TAURI_SIGNING_PRIVATE_KEY
# secret that the entry workflow passes) and `stamp_source` (true: releasing
# also commits the version to the App repository, scripts/lib/stamp-source.sh)
# and `android_apk` (App-relative path of the APK that the App's
# `make android-release-apk` signs: `make deploy-<key>-apk` builds it locally and
# publishes it as the one-<key>-android-v<version> release) and
# `android_updater_key` (App-relative minisign key of the in-app updater, its
# password next to it as <key without .key>.password: the APK is signed with
# it and the release carries android.json, the app's update manifest).

APP_MANIFEST="${APP_MANIFEST:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)/apps.json}"

app_die() {
  printf '%s\n' "$*" >&2
  exit 1
}

app_field() {
  jq -er --arg key "$APP_KEY" --arg field "$1" '
    .[$key][$field] | if type == "string" then . else error("missing string field") end
  ' "$APP_MANIFEST" 2>/dev/null || app_die "apps.json: $APP_KEY.$1 must be a string"
}

app_require() {
  local value=$1 pattern=$2 label=$3
  [[ "$value" =~ $pattern ]] || app_die "apps.json: $APP_KEY.$label is invalid: $value"
}

load_app() {
  APP_KEY=${1:-}
  [[ "$APP_KEY" =~ ^[a-z][a-z0-9]*$ ]] || app_die "Invalid app key: ${APP_KEY:-<empty>}"
  command -v jq >/dev/null || app_die 'jq is required'
  [[ -f "$APP_MANIFEST" && ! -L "$APP_MANIFEST" ]] || app_die "App manifest is missing: $APP_MANIFEST"
  jq -e --arg key "$APP_KEY" 'has($key)' "$APP_MANIFEST" >/dev/null || app_die "Unknown app: $APP_KEY"

  APP_TITLE="$(app_field title)"
  APP_REPOSITORY="$(app_field repository)"
  APP_SOURCE_DIR="$(app_field source_dir)"
  APP_CARGO_PACKAGE="$(app_field cargo_package)"
  APP_PNPM_VERSION="$(app_field pnpm_version)"
  APP_MACOS_CONFIG="$(jq -r --arg key "$APP_KEY" '.[$key].macos_config // ""' "$APP_MANIFEST")"
  APP_PLATFORMS="$(jq -c --arg key "$APP_KEY" '
    .[$key].platforms // null
    | if . == null or (type == "array" and length > 0 and all(.[]; type == "string")
        and (unique | length) == length) then . else error("invalid") end
  ' "$APP_MANIFEST" 2>/dev/null)" ||
    app_die "apps.json: $APP_KEY.platforms must be a non-empty list of unique names"
  APP_RUNNERS="$(jq -c --arg key "$APP_KEY" '
    .[$key].runners // {}
    | if type == "object" and all(.[]; type == "string") then . else error("invalid") end
  ' "$APP_MANIFEST" 2>/dev/null)" ||
    app_die "apps.json: $APP_KEY.runners must map platform names to runner labels"
  APP_WEB_REPOSITORY="$(jq -r --arg key "$APP_KEY" '.[$key].web_repository // ""' "$APP_MANIFEST")"
  APP_CORE_REPOSITORY="$(jq -r --arg key "$APP_KEY" '.[$key].core_repository // ""' "$APP_MANIFEST")"
  APP_GO_VERSION_FILE="$(jq -r --arg key "$APP_KEY" '.[$key].go_version_file // ""' "$APP_MANIFEST")"
  APP_UPDATER_CONFIG="$(jq -r --arg key "$APP_KEY" '.[$key].updater_config // ""' "$APP_MANIFEST")"
  APP_STAMP_SOURCE="$(jq -r --arg key "$APP_KEY" '.[$key].stamp_source // false' "$APP_MANIFEST")"
  APP_ANDROID_APK="$(jq -r --arg key "$APP_KEY" '.[$key].android_apk // ""' "$APP_MANIFEST")"
  APP_ANDROID_UPDATER_KEY="$(jq -r --arg key "$APP_KEY" '.[$key].android_updater_key // ""' "$APP_MANIFEST")"

  app_require "$APP_TITLE" '^One [A-Za-z0-9 ]+$' title
  app_require "$APP_REPOSITORY" '^voiceofhu/[a-z0-9-]+$' repository
  app_require "$APP_SOURCE_DIR" '^one-[a-z0-9-]+/[a-z0-9-]+$' source_dir
  app_require "$APP_CARGO_PACKAGE" '^[a-z0-9_-]+$' cargo_package
  app_require "$APP_PNPM_VERSION" '^[0-9]+\.[0-9]+\.[0-9]+$' pnpm_version
  app_require "$APP_MACOS_CONFIG" '^(src-tauri/[a-z0-9.-]+\.json)?$' macos_config
  app_require "$APP_PLATFORMS" '^(null|\["[a-z0-9]+-[a-z0-9]+"(,"[a-z0-9]+-[a-z0-9]+")*\])$' platforms
  app_require "$APP_RUNNERS" '^\{("[a-z0-9]+-[a-z0-9]+":"[a-z0-9][a-z0-9.-]*"(,"[a-z0-9]+-[a-z0-9]+":"[a-z0-9][a-z0-9.-]*")*)?\}$' runners
  app_require "$APP_WEB_REPOSITORY" '^(voiceofhu/[a-z0-9-]+)?$' web_repository
  app_require "$APP_CORE_REPOSITORY" '^(voiceofhu/[a-z0-9-]+)?$' core_repository
  app_require "$APP_GO_VERSION_FILE" '^(([a-z0-9_-]+/)*go\.mod)?$' go_version_file
  app_require "$APP_UPDATER_CONFIG" '^(src-tauri/[a-z0-9.-]+\.json)?$' updater_config
  app_require "$APP_STAMP_SOURCE" '^(true|false)$' stamp_source
  app_require "$APP_ANDROID_APK" '^(src-tauri/gen/android/([A-Za-z0-9_.-]+/)*[A-Za-z0-9_.-]+\.apk)?$' android_apk
  app_require "$APP_ANDROID_UPDATER_KEY" '^(([a-z0-9_-]+/)*[a-z0-9_-]+\.key)?$' android_updater_key

  APP_RELEASE_PREFIX="one-$APP_KEY-app"
  APP_WORKFLOW="$APP_KEY-app.yml"
  APP_ANDROID_RELEASE_PREFIX="one-$APP_KEY-android"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  set -Eeuo pipefail
  load_app "${1:-}"
  printf '%s=%s\n' \
    title "$APP_TITLE" \
    repository "$APP_REPOSITORY" \
    pnpm_version "$APP_PNPM_VERSION" \
    macos_config "$APP_MACOS_CONFIG" \
    platforms "$APP_PLATFORMS" \
    runners "$APP_RUNNERS" \
    web_repository "$APP_WEB_REPOSITORY" \
    core_repository "$APP_CORE_REPOSITORY" \
    go_version_file "$APP_GO_VERSION_FILE" \
    updater_config "$APP_UPDATER_CONFIG" \
    release_prefix "$APP_RELEASE_PREFIX"
fi
