#!/usr/bin/env bash
set -Eeuo pipefail

PROJECT_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
WORKFLOW="$PROJECT_ROOT/.github/workflows/node-runtime.yml"
RELEASE_SCRIPT="$PROJECT_ROOT/scripts/release/deploy-node-release.sh"

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}

require_text() {
  local file=$1 text=$2
  grep -Fq -- "$text" "$file" || fail "missing contract in ${file##*/}: $text"
}

line_number() {
  local file=$1 text=$2 matches count
  matches="$(grep -nF -- "$text" "$file")" || fail "missing ordered contract: $text"
  count="$(printf '%s\n' "$matches" | wc -l | tr -d '[:space:]')"
  [[ "$count" == 1 ]] || fail "ordered contract must occur once: $text"
  printf '%s\n' "${matches%%:*}"
}

job_timeout() {
  local job=$1
  awk -v job="$job" '
    $0 == "  " job ":" { inside = 1; next }
    inside && /^  [[:alnum:]_-]+:/ { exit }
    inside && /timeout-minutes:/ { print $2; exit }
  ' "$WORKFLOW"
}

for entrypoint in install.sh upgrade.sh uninstall.sh; do
  [[ -f "$PROJECT_ROOT/node/$entrypoint" ]] ||
    fail "missing namespaced Node entrypoint: node/$entrypoint"
done

for entrypoint in install.sh upgrade.sh uninstall.sh; do
  [[ ! -e "$PROJECT_ROOT/$entrypoint" ]] ||
    fail "ambiguous root lifecycle entrypoint must not exist: $entrypoint"
done

require_text "$WORKFLOW" "'on':"
require_text "$WORKFLOW" 'tags: ["deploy/node-runtime/*"]'
require_text "$WORKFLOW" 'read-trigger.sh node-runtime node_ref'
require_text "$WORKFLOW" 'NODE_REPOSITORY: voiceofhu/one-node-node'
if grep -Fq 'workflow_dispatch' "$WORKFLOW"; then
  fail 'One Node Action must run only from its deploy tag'
fi
for forbidden in reusable-build-node node-check 'go test' 'make test' lint; do
  if grep -Fqi -- "$forbidden" "$WORKFLOW"; then
    fail "One Node Action retains non-build work: $forbidden"
  fi
done

[[ "$(job_timeout build)" == 15 ]] || fail 'One Node architecture builds must time out at 15 minutes'
[[ "$(job_timeout publish-image)" == 5 ]] || fail 'One Node image publication must time out at 5 minutes'
upload_timeout="$(job_timeout upload-release)"
[[ "$upload_timeout" =~ ^[0-9]+$ ]] && ((upload_timeout <= 8)) ||
  fail 'One Node Release publication must time out within 8 minutes'
grep -Eq '^  publish-release:' "$WORKFLOW" &&
  fail 'One Node Releases are published directly, without a draft finalizer job'
grep -Fq -- '--draft \' "$WORKFLOW" &&
  fail 'One Node Releases must not be created as drafts'

[[ "$(grep -Ec '^[[:space:]]+- arch: (amd64|arm64)$' "$WORKFLOW")" == 2 ]] ||
  fail 'One Node build matrix must contain exactly amd64 and arm64'
[[ "$(grep -Fc -- '- arch: amd64' "$WORKFLOW")" == 1 ]] || fail 'amd64 build is missing or duplicated'
[[ "$(grep -Fc -- '- arch: arm64' "$WORKFLOW")" == 1 ]] || fail 'arm64 build is missing or duplicated'
require_text "$WORKFLOW" 'runner: ubuntu-24.04-arm'
require_text "$WORKFLOW" 'make --no-print-directory "build-linux-$ARCH"'
require_text "$WORKFLOW" 'uses: actions/upload-artifact@'
require_text "$WORKFLOW" 'name: one-node-linux-${{ matrix.arch }}'
require_text "$WORKFLOW" 'uses: docker/build-push-action@'
require_text "$WORKFLOW" 'platforms: linux/${{ matrix.arch }}'
require_text "$WORKFLOW" 'push: true'
require_text "$WORKFLOW" 'ghcr.io/voiceofhu/one-node:build-${{ needs.prepare.outputs.node_sha }}-${{ github.run_id }}-${{ github.run_attempt }}-${{ matrix.arch }}'

# macOS and Windows binaries (monitor nodes) are cross-compiled on one runner.
require_text "$WORKFLOW" 'make --no-print-directory build-portable'
require_text "$WORKFLOW" 'name: one-node-portable'
require_text "$WORKFLOW" '- build-portable'
require_text "$WORKFLOW" 'binaries=(one-node-darwin-amd64 one-node-darwin-arm64 one-node-linux-amd64 one-node-linux-arm64'
require_text "$WORKFLOW" 'one-node-windows-amd64.exe one-node-windows-arm64.exe)'
require_text "$WORKFLOW" 'sha256sum "${binaries[@]}" one-node-licenses.tar.gz >SHA256SUMS'
require_text "$WORKFLOW" 'gzip -n >dist/one-node-licenses.tar.gz'
require_text "$WORKFLOW" 'io.one-node.anytls.version=${{ needs.prepare.outputs.anytls_version }}'
require_text "$WORKFLOW" 'SHA256SUMS SHA256SUMS.rsa.sig SHA256SUMS.sig'
require_text "$WORKFLOW" 'ONE_NODE_RELEASE_RSA_SIGNING_KEY: ${{ secrets.ONE_NODE_RELEASE_RSA_SIGNING_KEY }}'
require_text "$WORKFLOW" 'sh action/node/scripts/sign-release.sh dist "$key_file" "$rsa_key_file"'
require_text "$WORKFLOW" 'docker buildx imagetools create'
require_text "$WORKFLOW" 'inspect_raw() {'
require_text "$WORKFLOW" 'for attempt in 1 2 3 4 5; do'
require_text "$WORKFLOW" 'Could not read back OCI image %s after %s attempts:'
require_text "$WORKFLOW" 'inspect_raw "$1" |'
require_text "$WORKFLOW" 'candidate_fingerprint="$(fingerprint "$candidate")"'
require_text "$WORKFLOW" 'version_ref="$image:$VERSION"'
require_text "$WORKFLOW" 'verify_final "$version_ref"'
require_text "$WORKFLOW" '[[ "$(fingerprint "$version_ref")" == "$candidate_fingerprint" ]]'
if grep -Fq -- 'revision_ref=' "$WORKFLOW" ||
  grep -Fq -- 'index:org.opencontainers.image.revision=' "$WORKFLOW"; then
  fail 'One Node image publication must not restore the removed revision tag contract'
fi
require_text "$WORKFLOW" 'gh release create "$RELEASE_TAG"'
require_text "$WORKFLOW" 'gh release upload "$RELEASE_TAG"'
require_text "$WORKFLOW" 'gh release edit "$RELEASE_TAG"'
require_text "$WORKFLOW" '- publish-image'
require_text "$WORKFLOW" '"${assets[@]/#/dist/}"'
require_text "$WORKFLOW" '--repo voiceofhu/one-action'
require_text "$WORKFLOW" 'login=$(gh api user --jq .login)'
if grep -Fq -- '--repo voiceofhu/one-node-node' "$WORKFLOW"; then
  fail 'One Node Release assets must not be published to the private source repository'
fi

require_text "$RELEASE_SCRIPT" 'release_tag="one-node-v$VERSION"'
require_text "$RELEASE_SCRIPT" 'bash "$PROJECT_ROOT/scripts/release/trigger.sh"'
require_text "$RELEASE_SCRIPT" 'node-runtime.yml "$action_head" "$VERSION" "node_ref=$node_ref"'
require_text "$RELEASE_SCRIPT" 'make --no-print-directory -C "$PROJECT_ROOT" validate-node'
upgrade_line="$(line_number "$RELEASE_SCRIPT" 'make --no-print-directory -C "$ONE_NODE_DIR" fmt-check test-all test-e2e')"
trigger_line="$(line_number "$RELEASE_SCRIPT" 'bash "$PROJECT_ROOT/scripts/release/trigger.sh"')"
((upgrade_line < trigger_line)) ||
  fail 'Node source checks must finish before the deploy tag is pushed'
if grep -Fq -- 'git -C "$ONE_NODE_DIR" tag' "$RELEASE_SCRIPT" ||
  grep -Fq -- 'VERSION.tmp' "$RELEASE_SCRIPT"; then
  fail 'Local One Node release must not create source commits or tags'
fi
if grep -Fxq -- 'make --no-print-directory -C "$PROJECT_ROOT" validate' "$RELEASE_SCRIPT"; then
  fail 'One Node release must not run the unrelated One Action validation suite'
fi

trigger_output="$(
  DRY_RUN=true bash "$PROJECT_ROOT/scripts/release/trigger.sh" node-runtime.yml \
    aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa 26.824.1500 \
    node_ref=3333333333333333333333333333333333333333
)"
grep -Fq 'Trigger: push tag deploy/node-runtime/26.824.1500 at Action aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa' \
  <<<"$trigger_output" || fail 'Node trigger did not plan the deploy tag'
grep -Fxq 'node_ref=3333333333333333333333333333333333333333' <<<"$trigger_output" ||
  fail 'Node trigger did not pin the exact source commit'
if DRY_RUN=true bash "$PROJECT_ROOT/scripts/release/trigger.sh" node-runtime.yml \
  aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa 26.824.1500 node_ref=main >/dev/null 2>&1; then
  fail 'Node trigger accepted a branch name instead of an exact commit'
fi

printf '%s\n' 'One Node tag-triggered compile/upload contract tests passed.'
