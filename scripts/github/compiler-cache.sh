#!/usr/bin/env bash
# Called only by trusted deploy-tag jobs. Cache errors must not block releases.
set -Eeuo pipefail

package=one-action-build-cache
registry="ghcr.io/voiceofhu/$package"
auth="$(mktemp)"
trap 'rm -f "$auth"' EXIT
printf '{}\n' >"$auth"
login="$(gh api user --jq .login)"
printf '%s' "$GH_TOKEN" | oras login --registry-config "$auth" ghcr.io -u "$login" --password-stdin

# A new GHCR package starts private. Only publish an empty manifest until the
# package API confirms this; never put compiler outputs in a public package.
endpoint="orgs/voiceofhu/packages/container/$package"
if ! visibility="$(gh api "$endpoint" --jq .visibility 2>&1)"; then
  [[ "$visibility" == *'(HTTP 404)'* ]] || exit 1
  oras push --registry-config "$auth" "$registry:bootstrap" --artifact-type application/vnd.one.cache.v1
  visibility="$(gh api "$endpoint" --jq .visibility)"
fi
[[ "$visibility" == private ]] || { echo 'Compiler cache requires a private package.' >&2; exit 1; }

case "$1" in
  mail)
    printf 'ref=%s:mail-deps-%s\n' "$registry" "$CACHE_PLATFORM" >>"$GITHUB_OUTPUT"
    ;;
  restore|save)
    ref="$registry:app-$CACHE_APP-$CACHE_PLATFORM-$RUNNER_ARCH"
    cache_dir="$RUNNER_TEMP/one-compiler-cache"
    archive_dir="$RUNNER_TEMP/one-cache-transfer"
    mkdir -p "$cache_dir/rust" "$cache_dir/go" "$archive_dir"
    if [[ "$1" == save ]]; then
      sccache --stop-server
      cd "$archive_dir"
      tar -C "$cache_dir" -cf - rust go | zstd -q -T2 -1 -o cache.tar.zst
      oras push --registry-config "$auth" "$ref" cache.tar.zst:application/zstd \
        --annotation "one.dependencies=$CACHE_KEY"
      exit 0
    fi

    # Ignore application-only version stamps. rustc/sccache and Go also
    # fingerprint each compilation's inputs independently of this snapshot.
    key="$( {
      rustc -vV
      awk '/^(checksum|source) = /' app/src-tauri/Cargo.lock
      if [[ -n "$GO_VERSION_FILE" ]]; then
        go version
        cat "app/${GO_VERSION_FILE%.mod}.sum"
        if [[ -f core/go.sum ]]; then
          cat core/go.sum
        fi
      fi
    } | git hash-object --stdin )"
    printf 'key=%s\n' "$key" >>"$GITHUB_OUTPUT"
    digest="$(oras resolve --registry-config "$auth" "$ref" 2>/dev/null || true)"
    if [[ -n "$digest" ]]; then
      manifest="$(oras manifest fetch --registry-config "$auth" "$registry@$digest")"
      oras pull --registry-config "$auth" -o "$archive_dir" "$registry@$digest"
      zstd -qdc "$archive_dir/cache.tar.zst" | tar -C "$cache_dir" -xf -
      rm -f "$archive_dir/cache.tar.zst"
      if [[ "$(jq -r '.annotations["one.dependencies"]' <<<"$manifest")" == "$key" ]]; then
        echo 'hit=true' >>"$GITHUB_OUTPUT"
      fi
    fi
    printf 'SCCACHE_DIR=%s/rust\nSCCACHE_CACHE_SIZE=2G\nGOCACHE=%s/go\nRUSTC_WRAPPER=sccache\n' \
      "$cache_dir" "$cache_dir" >>"$GITHUB_ENV"
    ;;
  *) exit 2 ;;
esac
