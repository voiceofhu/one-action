#!/usr/bin/env bash
set -Eeuo pipefail

PROJECT_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
scope=${1:-all}
test_args=()
cache_file=
component=

case "$scope" in
  all)
    active_tests=(
      "$PROJECT_ROOT/tests/products_test.sh"
      "$PROJECT_ROOT/tests/release-server_test.sh"
      "$PROJECT_ROOT/tests/release-web_test.sh"
      "$PROJECT_ROOT/tests/deploy-server_test.sh"
      "$PROJECT_ROOT/tests/deploy-web_test.sh"
      "$PROJECT_ROOT/tests/deploy-web-image_test.sh"
      "$PROJECT_ROOT/tests/workflow-naming_test.sh"
      "$PROJECT_ROOT/tests/dry-run-make_test.sh"
      "$PROJECT_ROOT/tests/app-release_test.sh"
      "$PROJECT_ROOT/tests/app-stamp-source_test.sh"
      "$PROJECT_ROOT/tests/checksum-helper_test.sh"
      "$PROJECT_ROOT/tests/ghcr-publish-workflows_test.sh"
      "$PROJECT_ROOT/tests/node-migration-contract_test.sh"
      "$PROJECT_ROOT/tests/browser-runtime_test.sh"
    )
    shell_files=(
      "$PROJECT_ROOT/scripts/lib/product.sh"
      "$PROJECT_ROOT/scripts/product-entries.sh"
      "$PROJECT_ROOT/scripts/release/deploy-many.sh"
      "$PROJECT_ROOT/scripts/lib/git-remote.sh"
      "$PROJECT_ROOT/scripts/release/release-server.sh"
      "$PROJECT_ROOT/scripts/release/release-web.sh"
      "$PROJECT_ROOT/scripts/deploy/deploy-server.sh"
      "$PROJECT_ROOT/scripts/deploy/deploy-web.sh"
      "$PROJECT_ROOT/scripts/deploy/deploy-web-image.sh"
      "$PROJECT_ROOT/node/install.sh"
      "$PROJECT_ROOT/node/scripts/install/firewall.sh"
      "$PROJECT_ROOT/node/scripts/install/tuning.sh"
      "$PROJECT_ROOT/node/upgrade.sh"
      "$PROJECT_ROOT/node/uninstall.sh"
      "$PROJECT_ROOT/scripts/deploy/configure-ssh.sh"
      "$PROJECT_ROOT/scripts/github/read-trigger.sh"
      "$PROJECT_ROOT/scripts/release/trigger.sh"
      "$PROJECT_ROOT/scripts/deploy/registry-auth.sh"
      "$PROJECT_ROOT/scripts/release/deploy-node-release.sh"
      "$PROJECT_ROOT/scripts/github/validate-app-source.sh"
      "$PROJECT_ROOT/scripts/github/compiler-cache.sh"
      "$PROJECT_ROOT/scripts/github/tauri-build-matrix.sh"
      "$PROJECT_ROOT/scripts/release/tauri-build-bundle.sh"
      "$PROJECT_ROOT/scripts/lib/app.sh"
      "$PROJECT_ROOT/scripts/release/release-app.sh"
      "$PROJECT_ROOT/scripts/release/release-android.sh"
      "$PROJECT_ROOT/scripts/release/resume-mirror.sh"
      "$PROJECT_ROOT/scripts/release/write-checksums.sh"
      "$PROJECT_ROOT/scripts/release/release-browser-runtime.sh"
      "$PROJECT_ROOT/scripts/release/browser-runtime-assets.sh"
      "${active_tests[@]}"
      "$PROJECT_ROOT/scripts/validate.sh"
      "$PROJECT_ROOT/node/tests/firewall_test.sh"
      "$PROJECT_ROOT/node/tests/tuning_test.sh"
    )
    active_workflows=()
    for workflow_path in "$PROJECT_ROOT"/.github/workflows/*.yml; do
      active_workflows+=("${workflow_path##*/}")
    done
    run_node_check=true
    ;;
  node-runtime)
    active_tests=(
      "$PROJECT_ROOT/tests/node-migration-contract_test.sh"
    )
    shell_files=(
      "$PROJECT_ROOT/node/tests/firewall_test.sh"
      "$PROJECT_ROOT/node/tests/tuning_test.sh"
      "$PROJECT_ROOT/node/scripts/install/firewall.sh"
      "$PROJECT_ROOT/node/scripts/install/tuning.sh"
      "$PROJECT_ROOT/scripts/github/read-trigger.sh"
      "$PROJECT_ROOT/scripts/release/trigger.sh"
      "$PROJECT_ROOT/scripts/release/deploy-node-release.sh"
      "${active_tests[@]}"
      "$PROJECT_ROOT/scripts/validate.sh"
    )
    active_workflows=(
      node-runtime.yml
    )
    run_node_check=true
    ;;
  browser-runtime)
    active_tests=(
      "$PROJECT_ROOT/tests/browser-runtime_test.sh"
      "$PROJECT_ROOT/tests/checksum-helper_test.sh"
    )
    shell_files=(
      "$PROJECT_ROOT/scripts/lib/git-remote.sh"
      "$PROJECT_ROOT/scripts/github/read-trigger.sh"
      "$PROJECT_ROOT/scripts/release/trigger.sh"
      "$PROJECT_ROOT/scripts/release/release-browser-runtime.sh"
      "$PROJECT_ROOT/scripts/release/browser-runtime-assets.sh"
      "$PROJECT_ROOT/scripts/release/resume-mirror.sh"
      "$PROJECT_ROOT/scripts/release/write-checksums.sh"
      "${active_tests[@]}"
      "$PROJECT_ROOT/scripts/validate.sh"
    )
    active_workflows=(browser-runtime.yml)
    run_node_check=false
    ;;
  browser-app|mail-app|node-app)
    active_tests=("$PROJECT_ROOT/tests/app-release_test.sh")
    shell_files=(
      "$PROJECT_ROOT/scripts/github/validate-app-source.sh"
      "$PROJECT_ROOT/scripts/github/compiler-cache.sh"
      "$PROJECT_ROOT/scripts/github/tauri-build-matrix.sh"
      "$PROJECT_ROOT/scripts/release/tauri-build-bundle.sh"
      "$PROJECT_ROOT/scripts/lib/app.sh"
      "$PROJECT_ROOT/scripts/release/release-app.sh"
      "$PROJECT_ROOT/scripts/release/release-android.sh"
      "$PROJECT_ROOT/scripts/release/resume-mirror.sh"
      "$PROJECT_ROOT/scripts/lib/checkout.sh"
      "${active_tests[@]}"
    )
    active_workflows=(reusable-publish-tauri-app.yml node-app-android.yml)
    for app in $(jq -r 'keys[]' "$PROJECT_ROOT/apps.json"); do
      active_workflows+=("$app-app.yml")
    done
    run_node_check=false
    ;;
  *)
    # Every remaining validation scope must be a known manifest product,
    # optionally suffixed by -web. Keep the special app/runtime paths above.
    [[ "$scope" =~ ^[a-z][a-z0-9]*(-web)?$ ]] || {
      printf 'Unknown validation scope: %s\n' "$scope" >&2
      exit 1
    }
    product_key=${scope%-web}
    test_args=("$product_key")
    # shellcheck source=scripts/lib/product.sh
    source "$PROJECT_ROOT/scripts/lib/product.sh"
    load_product "$product_key"
    component=server
    deploy=server
    reusable=server
    if [[ "$scope" == *-web ]]; then
      component=web
      deploy=web
      [[ "$PRODUCT_WEB_RUNTIME" != next ]] || deploy=web-image
      reusable=$deploy
    elif [[ "$PRODUCT_WEB_RUNTIME" == next ]]; then
      reusable=server-next
    fi
    active_tests=(
      "$PROJECT_ROOT/tests/products_test.sh"
      "$PROJECT_ROOT/tests/release-${component}_test.sh"
      "$PROJECT_ROOT/tests/deploy-${deploy}_test.sh"
    )
    shell_files=(
      "$PROJECT_ROOT/scripts/deploy/configure-ssh.sh"
      "$PROJECT_ROOT/scripts/lib/product.sh"
      "$PROJECT_ROOT/scripts/lib/git-remote.sh"
      "$PROJECT_ROOT/scripts/release/release-$component.sh"
      "$PROJECT_ROOT/scripts/deploy/deploy-$deploy.sh"
      "$PROJECT_ROOT/scripts/github/read-trigger.sh"
      "$PROJECT_ROOT/scripts/release/trigger.sh"
      "${active_tests[@]}"
      "$PROJECT_ROOT/scripts/validate.sh"
    )
    active_workflows=("$product_key-$component.yml" "reusable-deploy-$reusable.yml")
    if [[ "$deploy" != web ]]; then
      shell_files+=("$PROJECT_ROOT/scripts/deploy/registry-auth.sh")
      active_workflows+=(reusable-publish-server-image.yml)
    fi
    if [[ "$component" == server ]]; then
      shell_files+=("$PROJECT_ROOT/scripts/lib/checkout.sh")
      if [[ "$product_key" == mail ]]; then
        shell_files+=("$PROJECT_ROOT/scripts/github/compiler-cache.sh")
      fi
    fi
    # Only release callers reuse results. Manual validation always runs in full.
    if [[ "${REUSE_RELEASE_CONTRACTS:-}" == true && "$PRODUCT_MANIFEST" == "$PROJECT_ROOT/products.json" ]]; then
      action_sha="$(git -C "$PROJECT_ROOT" rev-parse HEAD)"
      worktree="$(git -C "$PROJECT_ROOT" status --porcelain --untracked-files=all)"
      if [[ -z "$worktree" ]]; then
        versions="$(
          set -e
          uname -smr
          for tool in bash git make python3 node ruby jq shellcheck zizmor; do
            command -v "$tool"
            "$tool" --version
          done
          actionlint -version 2>&1
        )"
        cache_file="$(git -C "$PROJECT_ROOT" rev-parse --absolute-git-dir)/release-contract-$scope"
        cache_key="$(printf '%s\n' "$action_sha" "$versions" | git hash-object --stdin)"
        if [[ -f "$cache_file" && "$(<"$cache_file")" == "$cache_key" ]]; then
          printf 'Reusing %s release contract checks for %s.\n' "$scope" "$action_sha"
          exit 0
        fi
      fi
    fi
    run_node_check=false
    ;;
esac

for file in "${shell_files[@]}"; do
  [[ -f "$file" ]] || {
    printf 'Missing active shell file: %s\n' "$file" >&2
    exit 1
  }
done

bash -n "${shell_files[@]}"
shellcheck --severity=warning "${shell_files[@]}"

for workflow in "${active_workflows[@]}"; do
  [[ -f "$PROJECT_ROOT/.github/workflows/$workflow" ]] || {
    printf 'Missing required workflow: %s\n' "$workflow" >&2
    exit 1
  }
done

ruby -ryaml -e '
  required = %w[name on jobs]
  ARGV.each do |file|
    document = YAML.safe_load(File.read(file), aliases: true)
    abort("#{file}: workflow must be a mapping") unless document.is_a?(Hash)
    missing = required.reject { |key| document.key?(key) }
    abort("#{file}: missing keys: #{missing.join(", ")}") unless missing.empty?
    abort("#{file}: name must be a non-empty string") unless
      document["name"].is_a?(String) && !document["name"].empty?
    abort("#{file}: on must be a mapping") unless document["on"].is_a?(Hash)
    abort("#{file}: jobs must be a non-empty mapping") unless
      document["jobs"].is_a?(Hash) && !document["jobs"].empty?
  end
' "${active_workflows[@]/#/$PROJECT_ROOT/.github/workflows/}"

for tool in actionlint zizmor; do
  command -v "$tool" >/dev/null || {
    printf '%s is required for workflow checks: brew install actionlint zizmor\n' "$tool" >&2
    exit 1
  }
done
active_workflow_paths=("${active_workflows[@]/#/$PROJECT_ROOT/.github/workflows/}")
actionlint -config-file "$PROJECT_ROOT/.github/actionlint.yaml" "${active_workflow_paths[@]}"
env -u GH_TOKEN -u GITHUB_TOKEN -u ZIZMOR_GITHUB_TOKEN zizmor --offline --quiet --config "$PROJECT_ROOT/.github/zizmor.yml" "${active_workflow_paths[@]}"

legacy_name='aic''be'
# Canonical public origins: every products.json product, One Browser and the release CDN.
canonical_origins=("https://browser.${legacy_name}.com" "https://download.${legacy_name}.com")
while IFS= read -r origin; do
  canonical_origins+=("$origin")
done < <(jq -r '.[].public_url' "$PROJECT_ROOT/products.json")
legacy_matches="$(
  grep -RniE "$legacy_name" \
    "$PROJECT_ROOT/.github" \
    "$PROJECT_ROOT/make" \
    "$PROJECT_ROOT/scripts" \
    "$PROJECT_ROOT/tests" \
    "$PROJECT_ROOT/Makefile" \
    "$PROJECT_ROOT/README.md" || true
)"
for origin in "${canonical_origins[@]}"; do
  legacy_matches="${legacy_matches//"$origin"/}"
done
unexpected_legacy_matches="$(printf '%s\n' "$legacy_matches" | grep -iE "$legacy_name" || true)"
if [[ -n "$unexpected_legacy_matches" ]]; then
  printf '%s\n' "$unexpected_legacy_matches"
  printf '%s\n' \
    'Legacy product naming is allowed only in MIGRATION-SOURCES.md or the canonical origins in products.json (plus One Browser and the release CDN).' >&2
  exit 1
fi

while IFS= read -r workflow; do
  line_count="$(wc -l < "$workflow")"
  if ((line_count >= 500)); then
    printf 'Workflow must stay below 500 lines: %s (%s lines)\n' \
      "$workflow" "$line_count" >&2
    exit 1
  fi
done < <(printf '%s\n' "${active_workflows[@]/#/$PROJECT_ROOT/.github/workflows/}")

for test_script in "${active_tests[@]}"; do
  PRODUCT_CONTRACT_COMPONENT="$component" bash "$test_script" ${test_args[@]+"${test_args[@]}"}
done
if [[ "$run_node_check" == true ]]; then
  make --no-print-directory -C "$PROJECT_ROOT" node-check
fi

if [[ -n "$cache_file" ]]; then
  current_sha="$(git -C "$PROJECT_ROOT" rev-parse HEAD)"
  worktree="$(git -C "$PROJECT_ROOT" status --porcelain --untracked-files=all)"
  if [[ "$current_sha" == "$action_sha" && -z "$worktree" ]]; then
    stamp="$(mktemp "$cache_file.XXXXXX")"
    printf '%s\n' "$cache_key" >"$stamp"
    mv -f "$stamp" "$cache_file"
  fi
fi

printf 'Shell syntax and %s workflow contracts are valid.\n' "$scope"
