#!/usr/bin/env bash
# pnpm 11 ships no working Intel macOS binary (pnpm/pnpm#11423): install its
# JavaScript build from npm on the Node.js the workflow set up first.
set -Eeuo pipefail

: "${PNPM_VERSION:?PNPM_VERSION is required}"
npm install --global "pnpm@$PNPM_VERSION"
[[ "$(pnpm --version)" == "$PNPM_VERSION" ]]
