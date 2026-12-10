#!/usr/bin/env bash
# Builds one Tauri platform bundle. The workflow supplies BUNDLES, the optional
# RUST_TARGET/CONFIG/UPDATER_CONFIG, and (for signed macOS apps) SIGN_MACOS with
# the Apple credentials; signing and notarization stay in one place.
set -Eeuo pipefail

: "${BUNDLES:?BUNDLES is required}"

args=(--bundles "$BUNDLES" --ci)
[[ -z "${RUST_TARGET:-}" ]] || args+=(--target "$RUST_TARGET")
[[ -z "${CONFIG:-}" ]] || args+=(--config "$CONFIG")
[[ -z "${UPDATER_CONFIG:-}" ]] || args+=(--config "$UPDATER_CONFIG")

if [[ "${SIGN_MACOS:-}" == true ]]; then
  export APPLE_CERTIFICATE="${MAC_CERTIFICATE:?Missing APPLE_CERTIFICATE}"
  export APPLE_CERTIFICATE_PASSWORD="${MAC_CERTIFICATE_PASSWORD:?Missing APPLE_CERTIFICATE_PASSWORD}"
  export APPLE_ID="${NOTARY_APPLE_ID:?Missing APPLE_ID}"
  export APPLE_PASSWORD="${NOTARY_PASSWORD:?Missing app-specific APPLE_PASSWORD}"
  export APPLE_TEAM_ID=9B6A64W7XJ
  export APPLE_SIGNING_IDENTITY="Developer ID Application: Nanchang Tangwali Network Technology Co., Ltd. ($APPLE_TEAM_ID)"
fi

pnpm --dir app tauri:build "${args[@]}"

if [[ "${SIGN_MACOS:-}" == true ]]; then
  bash action/scripts/release/tauri-macos-notarize.sh
fi
