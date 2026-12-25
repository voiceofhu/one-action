#!/usr/bin/env bash
# Keep the platform descriptors intact for per-architecture artifact uploads.
set -Eeuo pipefail

: "${APP_KEY:?APP_KEY is required}"
: "${PLATFORM_MATRIX:?PLATFORM_MATRIX is required}"

matrix="$(jq -ce --arg app "$APP_KEY" '
  (.include | INDEX(.name)) as $platforms
  | $platforms["macos-arm64"] as $arm
  | $platforms["macos-amd64"] as $x64
  | if ($app == "node" or $app == "mail") and $arm and $x64
       and $arm.runner == $x64.runner and $arm.bundles == $x64.bundles then
      .include |= map(
        select(.name != $x64.name)
        | if .name == $arm.name then
            . + {job_name: "macos-arm64-amd64", second: $x64,
                 rust_targets: ([$arm.rust_target, $x64.rust_target] | join(","))}
          else . end
      )
    else . end
' <<<"$PLATFORM_MATRIX")"
printf 'matrix=%s\n' "$matrix" >>"$GITHUB_OUTPUT"
