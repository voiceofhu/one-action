#!/usr/bin/env bash
# A shared macOS job signs and verifies each target before building the next.
set -Eeuo pipefail

: "${BUNDLES:?BUNDLES is required}"

if [[ "${SIGN_MACOS:-}" == true ]]; then
  export APPLE_CERTIFICATE="${MAC_CERTIFICATE:?Missing APPLE_CERTIFICATE}"
  export APPLE_CERTIFICATE_PASSWORD="${MAC_CERTIFICATE_PASSWORD:?Missing APPLE_CERTIFICATE_PASSWORD}"
  export APPLE_ID="${NOTARY_APPLE_ID:?Missing APPLE_ID}"
  export APPLE_PASSWORD="${NOTARY_PASSWORD:?Missing app-specific APPLE_PASSWORD}"
  export APPLE_TEAM_ID=9B6A64W7XJ
  export APPLE_SIGNING_IDENTITY="Developer ID Application: Nanchang Tangwali Network Technology Co., Ltd. ($APPLE_TEAM_ID)"
fi

build_bundle() {
  local args=(--bundles "$BUNDLES" --ci)
  [[ -z "${RUST_TARGET:-}" ]] || args+=(--target "$RUST_TARGET")
  [[ -z "${CONFIG:-}" ]] || args+=(--config "$CONFIG")
  [[ -z "${UPDATER_CONFIG:-}" ]] || args+=(--config "$UPDATER_CONFIG")

  printf '::group::Build and verify %s\n' "${RUST_TARGET:-$BUNDLES}"
  pnpm --dir app tauri:build "${args[@]}" "$@"
  if [[ "${SIGN_MACOS:-}" == true ]]; then
    bash action/scripts/release/tauri-macos-notarize.sh
  fi
  echo '::endgroup::'
}

build_bundle
if [[ -n "${SECOND_RUST_TARGET:-}" ]]; then
  export RUST_TARGET="$SECOND_RUST_TARGET"
  # Only the Go sidecar is architecture-specific in One Node's preparation hook.
  if [[ "$APP_KEY" == node && -z "${CONFIG:-}" && -s web/dist/index.html && -s web/dist/one-node-ui.json ]] &&
    jq -e '.build.frontendDist == "../../web/dist" and .build.beforeBuildCommand == "node scripts/prepare-bundle.mjs"' \
      app/src-tauri/tauri.conf.json >/dev/null; then
    build_bundle --config '{"build":{"beforeBuildCommand":"node scripts/prepare-bundle.mjs client"}}'
  else
    build_bundle
  fi
fi
