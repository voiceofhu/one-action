#!/usr/bin/env bash
# Tauri's Linux bundle links WebKitGTK, AppIndicator and librsvg.
set -Eeuo pipefail

sudo apt-get update
sudo apt-get install --yes --no-install-recommends \
  libwebkit2gtk-4.1-dev libappindicator3-dev librsvg2-dev patchelf
