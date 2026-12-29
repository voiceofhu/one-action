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

notary_args=(--apple-id "$APPLE_ID" --team-id "$APPLE_TEAM_ID" --password "$APPLE_PASSWORD" --output-format json)
submission="$(xcrun notarytool submit "${dmg[@]}" "${notary_args[@]}" --no-wait)"
submission_id="$(jq -er '.id | strings | select(length > 0)' <<<"$submission")"
printf 'Waiting for DMG notarization of %s (id: %s)\n' "${dmg[0]}" "$submission_id"

# A request timeout during polling leaves the uploaded DMG with Apple.
# Resume that submission only. Never retry the upload or a rejection.
wait_error="$(mktemp "$RUNNER_TEMP/one-notary.XXXXXX")"
trap 'rm -f "$wait_error"' EXIT
for delay in 5 15 30 0; do
  if result="$(xcrun notarytool wait "$submission_id" "${notary_args[@]}" 2>"$wait_error")"; then
    break
  fi
  diagnostic="$(<"$wait_error")"
  printf '%s\n' "$diagnostic" "$result" >&2
  if ((delay == 0)) || [[ "$diagnostic$result" != *'NSURLErrorDomain Code=-1001'* ]]; then
    exit 1
  fi
  printf 'Notary status request timed out. Retrying %s in %ds.\n' "$submission_id" "$delay" >&2
  sleep "$delay"
done
printf '%s\n' "$result"
jq -es 'length == 1 and .[0].status == "Accepted"' <<<"$result" >/dev/null
xcrun stapler staple "${dmg[@]}"

spctl --assess --type open --context context:primary-signature --verbose=2 "${dmg[@]}"
extracted="$(mktemp -d "$RUNNER_TEMP/one-updater.XXXXXX")"
tar -xzf "$bundle_dir"/macos/*.app.tar.gz -C "$extracted"
syspolicy_check distribution "$extracted"/*.app
