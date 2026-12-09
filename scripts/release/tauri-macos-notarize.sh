#!/usr/bin/env bash
# Notarizes and Gatekeeper-checks the DMG and updater bundle of a signed macOS
# Tauri build. Runs on the macOS runner after `tauri:build`; the caller decides
# whether signing applies (SIGN_MACOS).
set -Eeuo pipefail

: "${RUST_TARGET:?RUST_TARGET is required}"
: "${APPLE_ID:?APPLE_ID is required}"
: "${APPLE_TEAM_ID:?APPLE_TEAM_ID is required}"
: "${APPLE_PASSWORD:?APPLE_PASSWORD is required}"
: "${RUNNER_TEMP:?RUNNER_TEMP is required}"

bundle_dir="app/src-tauri/target/$RUST_TARGET/release/bundle"
dmg=("$bundle_dir"/dmg/*.dmg)

xcrun notarytool submit "${dmg[@]}" \
  --apple-id "$APPLE_ID" --team-id "$APPLE_TEAM_ID" --password "$APPLE_PASSWORD" --wait
xcrun stapler staple "${dmg[@]}"

spctl --assess --type open --context context:primary-signature --verbose=2 "${dmg[@]}"
extracted="$(mktemp -d "$RUNNER_TEMP/one-updater.XXXXXX")"
tar -xzf "$bundle_dir"/macos/*.app.tar.gz -C "$extracted"
syspolicy_check distribution "$extracted"/*.app
