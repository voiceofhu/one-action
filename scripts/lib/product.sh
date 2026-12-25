#!/usr/bin/env bash
# shellcheck disable=SC2034 # PRODUCT_* variables are consumed by the sourcing script.
# Loads one product from products.json into PRODUCT_* variables.
#
# Source it and call `load_product <key>`, or execute it as
# `product.sh <key>` to print the fields as GitHub output lines.
#
# Names that every product derives the same way (image, environment, remote
# directory, container, Compose service) are computed here rather than stored.

PRODUCT_MANIFEST="${PRODUCT_MANIFEST:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)/products.json}"

product_die() {
  printf '%s\n' "$*" >&2
  exit 1
}

# Validate the complete key set before printing any names. The result is used
# directly as Make targets and by the Bash 3.2 batch release entry.
product_keys() {
  command -v jq >/dev/null || product_die 'jq is required'
  [[ -f "$PRODUCT_MANIFEST" && ! -L "$PRODUCT_MANIFEST" ]] ||
    product_die 'Product manifest is missing or unsafe'
  jq -esr '
    if length == 1 and (.[0] |
      type == "object" and length > 0 and
      all(keys[]; test("^[a-z]") and (test("[^a-z0-9]") | not)
          and . != "all" and . != "reusable"))
    then .[0] | keys[] else error("invalid product keys") end
  ' "$PRODUCT_MANIFEST" || product_die 'Invalid product manifest'
}

product_field() {
  jq -er --arg key "$PRODUCT_KEY" --arg field "$1" '
    .[$key][$field] |
    if type == "string" or type == "number" then tostring
    else error("missing scalar field") end
  ' "$PRODUCT_MANIFEST" 2>/dev/null || product_die "products.json: $PRODUCT_KEY.$1 must be a string or number"
}

product_list() {
  jq -r --arg key "$PRODUCT_KEY" --arg field "$1" '
    .[$key][$field] |
    if type == "array" and all(type == "string") then .[]
    else error("missing list field") end
  ' "$PRODUCT_MANIFEST" 2>/dev/null || product_die "products.json: $PRODUCT_KEY.$1 must be a list of strings"
}

product_require() {
  local value=$1 pattern=$2 label=$3
  [[ "$value" =~ $pattern ]] || product_die "products.json: $PRODUCT_KEY.$label is invalid: $value"
}

# Compare HTTPS origins, including a non-default port. Do not echo input:
# a malformed value might contain credentials or a private URL path.
product_origin() {
  local origin=${1%/} port
  [[ "$origin" =~ ^https://[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?(:[0-9]{1,5})?$ &&
    "$origin" != *..* && "$origin" != *.-* && "$origin" != *-.* ]] ||
    product_die 'Expected a public HTTPS origin without a path, query or fragment'
  if [[ "$origin" =~ :([0-9]+)$ ]]; then
    port=$((10#${BASH_REMATCH[1]}))
    ((port > 0 && port <= 65535)) || product_die 'Invalid public HTTPS port'
    origin=${origin%:*}
    if ((port != 443)); then origin="$origin:$port"; fi
  fi
  printf '%s\n' "$origin" | LC_ALL=C tr '[:upper:]' '[:lower:]'
}

# The protected environment can override public_url via DEPLOY_URL. Its
# optional APP_PUBLIC_URL is the application's independently declared origin.
product_deploy_origin() {
  local target declared
  target="$(product_origin "${PUBLIC_URL:-$PRODUCT_PUBLIC_URL}")" || return 1
  if [[ -n "${APP_PUBLIC_URL:-}" ]]; then
    declared="$(product_origin "$APP_PUBLIC_URL")" || return 1
    [[ "$target" == "$declared" ]] ||
      product_die "$PRODUCT_KEY: APP_PUBLIC_URL does not match the effective deployment origin"
  fi
  printf '%s\n' "$target"
}

# Optional local One Web onboarding artifact. This never sources an application
# .env file or copies settings to the release tag, logs or public repository.
check_product_registration() {
  local prefix config_name override_name settings expected issuer
  prefix="ONE_$(printf '%s' "$PRODUCT_KEY" | tr '[:lower:]' '[:upper:]')"
  config_name="${prefix}_OA_CONFIG"
  override_name="${prefix}_DEPLOY_URL"
  settings=${!config_name:-}
  [[ -n "$settings" ]] || return 0
  [[ -f "$settings" && ! -L "$settings" ]] ||
    product_die "$config_name must point to a regular One Web settings file"
  expected="$(product_origin "${!override_name:-$PRODUCT_PUBLIC_URL}")" || return 1
  issuer=${ONE_USER_DEPLOY_URL:-}
  if [[ -z "$issuer" ]]; then
    issuer="$(jq -er '.user.public_url | select(type == "string")' "$PRODUCT_MANIFEST")" ||
      product_die 'Set ONE_USER_DEPLOY_URL or declare user.public_url in products.json'
  fi
  issuer="$(product_origin "$issuer")" || return 1
  jq -es --arg expected "$expected" --arg issuer "$issuer" '
    length == 1 and (.[0] |
      type == "object" and
      ((keys - ["app_id","application_type","environment","issuer","origin",
                "redirect_uri","scopes","resource","token_endpoint_auth_method",
                "code_challenge_method"]) | length == 0) and
      (.app_id | type == "string" and test("^[0-9]{18}$")) and
      .issuer == $issuer and
      .application_type == "web" and .environment == "production" and
      .origin == $expected and .redirect_uri == ($expected + "/callback") and
      .resource == "urn:one:user" and .code_challenge_method == "S256" and
      .token_endpoint_auth_method == "client_secret_basic" and
      ((.scopes | sort) == (["openid","profile","email","offline_access"] | sort)))
  ' "$settings" >/dev/null 2>&1 ||
    product_die "$PRODUCT_KEY: One Web settings do not match the expected origin, /callback or scope contract. Use the non-secret settings export."
}

load_product() {
  local item items

  PRODUCT_KEY=${1:-}
  [[ "$PRODUCT_KEY" =~ ^[a-z][a-z0-9]*$ ]] || product_die "Invalid product key: ${PRODUCT_KEY:-<empty>}"
  command -v jq >/dev/null || product_die 'jq is required'
  [[ -f "$PRODUCT_MANIFEST" && ! -L "$PRODUCT_MANIFEST" ]] || product_die "Product manifest is missing: $PRODUCT_MANIFEST"
  jq -e --arg key "$PRODUCT_KEY" 'has($key)' "$PRODUCT_MANIFEST" >/dev/null ||
    product_die "Unknown product: $PRODUCT_KEY"

  PRODUCT_TITLE="$(product_field title)"
  PRODUCT_BACKEND_REPOSITORY="$(product_field backend_repository)"
  PRODUCT_BACKEND_PACKAGE="$(product_field backend_package)"
  PRODUCT_WEB_REPOSITORY="$(product_field web_repository)"
  PRODUCT_WEB_PACKAGE="$(product_field web_package)"
  PRODUCT_PUBLIC_URL="$(product_field public_url)"
  PRODUCT_SERVICE_PORT="$(product_field service_port)"
  PRODUCT_READY_PATH="$(product_field ready_path)"
  PRODUCT_PNPM_VERSION="$(product_field pnpm_version)"
  # Optional: only the Go backend sets it.
  PRODUCT_BACKEND_LANGUAGE="$(jq -r --arg key "$PRODUCT_KEY" '.[$key].backend_language // "rust"' "$PRODUCT_MANIFEST")"
  # Optional: "static" Webs are built into the Server image and served from
  # web/current; "next" Webs are their own image (web/Dockerfile) and Compose
  # service `web` listening on web_port.
  PRODUCT_WEB_RUNTIME="$(jq -r --arg key "$PRODUCT_KEY" '.[$key].web_runtime // "static"' "$PRODUCT_MANIFEST")"
  PRODUCT_WEB_PORT="$(jq -r --arg key "$PRODUCT_KEY" '.[$key].web_port // ""' "$PRODUCT_MANIFEST")"
  # Optional: a shared Go module the backend replaces with ../core (One Node:
  # one-node-core). Releases check it out next to the backend, pinned as
  # core_ref, and the image build gets it as the named build context "core".
  PRODUCT_CORE_REPOSITORY="$(jq -r --arg key "$PRODUCT_KEY" '.[$key].core_repository // ""' "$PRODUCT_MANIFEST")"

  product_require "$PRODUCT_TITLE" '^One [A-Za-z0-9 ]+$' title
  product_require "$PRODUCT_BACKEND_REPOSITORY" '^voiceofhu/[a-z0-9-]+$' backend_repository
  product_require "$PRODUCT_WEB_REPOSITORY" '^voiceofhu/[a-z0-9-]+$' web_repository
  product_require "$PRODUCT_CORE_REPOSITORY" '^(voiceofhu/[a-z0-9-]+)?$' core_repository
  product_require "$PRODUCT_BACKEND_PACKAGE" '^[a-z0-9-]+$' backend_package
  product_require "$PRODUCT_WEB_PACKAGE" '^[a-z0-9-]+$' web_package
  product_require "$PRODUCT_PUBLIC_URL" '^https://[a-z0-9]([a-z0-9.-]*[a-z0-9])?$' public_url
  product_origin "$PRODUCT_PUBLIC_URL" >/dev/null
  product_require "$PRODUCT_SERVICE_PORT" '^[1-9][0-9]{0,4}$' service_port
  ((PRODUCT_SERVICE_PORT <= 65535)) || product_die 'Invalid service port'
  product_require "$PRODUCT_READY_PATH" '^(/[A-Za-z0-9._-]+)+$' ready_path
  product_require "$PRODUCT_PNPM_VERSION" '^[0-9]+\.[0-9]+\.[0-9]+$' pnpm_version
  product_require "$PRODUCT_BACKEND_LANGUAGE" '^(rust|go)$' backend_language
  product_require "$PRODUCT_WEB_RUNTIME" '^(static|next)$' web_runtime
  if [[ "$PRODUCT_WEB_RUNTIME" == next ]]; then
    product_require "$PRODUCT_WEB_PORT" '^[1-9][0-9]{0,4}$' web_port
    ((PRODUCT_WEB_PORT <= 65535 && PRODUCT_WEB_PORT != PRODUCT_SERVICE_PORT)) ||
      product_die 'Next Web needs a valid, separate port'
  else
    [[ -z "$PRODUCT_WEB_PORT" ]] || product_die "products.json: $PRODUCT_KEY.web_port needs web_runtime next"
  fi

  PRODUCT_REMOTE_REQUIRED_DIRS=()
  items="$(product_list remote_required_dirs)" || exit 1
  for item in $items; do
    product_require "$item" '^[A-Za-z0-9._-]+$' remote_required_dirs
    PRODUCT_REMOTE_REQUIRED_DIRS+=("$item")
  done

  PRODUCT_WEB_GATES=()
  items="$(product_list web_gates)" || exit 1
  for item in $items; do
    product_require "$item" '^[a-z][a-z:-]*$' web_gates
    PRODUCT_WEB_GATES+=("$item")
  done
  ((${#PRODUCT_WEB_GATES[@]} > 0)) || product_die "products.json: $PRODUCT_KEY.web_gates must not be empty"

  PRODUCT_NAME="one-$PRODUCT_KEY"
  PRODUCT_IMAGE="ghcr.io/voiceofhu/$PRODUCT_NAME"
  PRODUCT_ENVIRONMENT="$PRODUCT_NAME-prod"
  PRODUCT_REMOTE_DIR="/opt/$PRODUCT_NAME"
  PRODUCT_CONTAINER="$PRODUCT_NAME"
  PRODUCT_SERVICE="$PRODUCT_KEY"
  PRODUCT_WEB_DIST="/opt/$PRODUCT_NAME/web-dist"
  PRODUCT_WEB_HEALTH_PATH=/
  PRODUCT_WEB_IMAGE="$PRODUCT_IMAGE-web"
  PRODUCT_WEB_CONTAINER="$PRODUCT_NAME-web"
  PRODUCT_WEB_SERVICE=web
  PRODUCT_WEB_DOCKERFILE=Dockerfile
  PRODUCT_DOCKERFILE='deploy/docker/Dockerfile'
  PRODUCT_COMPOSE_FILE='deploy/docker/docker-compose.yml'
  if [[ "$PRODUCT_KEY" == node ]]; then
    PRODUCT_IMAGE='ghcr.io/voiceofhu/one-node-server'
    PRODUCT_CONTAINER='one-node-server'
    PRODUCT_SERVICE=server
    PRODUCT_WEB_DIST='/app/web-dist'
    PRODUCT_DOCKERFILE=Dockerfile
    PRODUCT_COMPOSE_FILE='deploy/docker-compose.yml'
  elif [[ "$PRODUCT_KEY" == browser ]]; then
    PRODUCT_IMAGE='ghcr.io/voiceofhu/one-browser-backend'
    PRODUCT_CONTAINER='one-browser-server'
    PRODUCT_SERVICE=server
    PRODUCT_DOCKERFILE=Dockerfile
    PRODUCT_COMPOSE_FILE='deploy/docker-compose.yml'
  elif [[ "$PRODUCT_KEY" == amz ]]; then
    PRODUCT_WEB_HEALTH_PATH=/login
  fi
  PRODUCT_SERVER_WORKFLOW="$PRODUCT_KEY-server.yml"
  PRODUCT_WEB_WORKFLOW="$PRODUCT_KEY-web.yml"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  set -Eeuo pipefail
  if [[ "${1:-}" == --keys ]]; then
    product_keys
    exit 0
  fi
  load_product "${1:-}"
  printf '%s=%s\n' \
    title "$PRODUCT_TITLE" \
    name "$PRODUCT_NAME" \
    backend_repository "$PRODUCT_BACKEND_REPOSITORY" \
    web_repository "$PRODUCT_WEB_REPOSITORY" \
    core_repository "$PRODUCT_CORE_REPOSITORY" \
    public_url "$PRODUCT_PUBLIC_URL" \
    image "$PRODUCT_IMAGE" \
    dockerfile "$PRODUCT_DOCKERFILE" \
    compose_file "$PRODUCT_COMPOSE_FILE" \
    environment "$PRODUCT_ENVIRONMENT" \
    remote_dir "$PRODUCT_REMOTE_DIR" \
    pnpm_version "$PRODUCT_PNPM_VERSION" \
    backend_language "$PRODUCT_BACKEND_LANGUAGE" \
    web_runtime "$PRODUCT_WEB_RUNTIME" \
    web_image "$PRODUCT_WEB_IMAGE" \
    web_dockerfile "$PRODUCT_WEB_DOCKERFILE"
fi
