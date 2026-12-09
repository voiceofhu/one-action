#!/usr/bin/env bash
# Installs the App's locked dependencies and, when bundled, the Web's.
set -Eeuo pipefail

pnpm --dir app install --frozen-lockfile
[[ -z "${WEB_REPOSITORY:-}" ]] || pnpm --dir web install --frozen-lockfile
