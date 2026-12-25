#!/usr/bin/env bash
# Local only. Preview by default and never overwrite an existing entry.
set -Eeuo pipefail

PROJECT_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/lib/product.sh
source "$PROJECT_ROOT/scripts/lib/product.sh"

[[ $# -eq 1 || ( $# -eq 2 && ${2:-} == --write ) ]] ||
  product_die 'usage: bash scripts/product-entries.sh PRODUCT [--write]'
[[ "$PRODUCT_MANIFEST" == "$PROJECT_ROOT/products.json" ]] ||
  product_die 'Workflow entries must use the repository products.json'
product_keys >/dev/null
load_product "$1"
case "$PRODUCT_KEY" in
  all|reusable|node|browser) product_die "$PRODUCT_KEY is reserved or needs a dedicated workflow" ;;
esac
[[ "$PRODUCT_BACKEND_LANGUAGE" == rust && -z "$PRODUCT_CORE_REPOSITORY" ]] ||
  product_die 'Only standard Rust Server + Web entries can be generated'
check_product_registration

workflows="$PROJECT_ROOT/.github/workflows"
[[ -d "$workflows" && ! -L "$workflows" ]] || product_die 'Unsafe workflows directory'
template=template
if [[ "$PRODUCT_WEB_RUNTIME" == next ]]; then template=user; fi

render_entry() {
  local component=$1 label=$2 source_file="$workflows/$template-$1.yml"
  [[ -f "$source_file" && ! -L "$source_file" ]] ||
    product_die "Missing $template $component template"
  # Only substitute the product-specific fields. The reviewed templates
  # retain all permissions, secrets, tag patterns and reusable-workflow calls.
  sed -e "1s/^name: .*/name: $PRODUCT_TITLE $label/" \
    -e "s|deploy/$template-$component/|deploy/$PRODUCT_KEY-$component/|g" \
    -e "s|deploy-$template-$component|deploy-$PRODUCT_KEY-$component|g" \
    -e "s|one-$template-publish-|one-$PRODUCT_KEY-publish-|g" \
    -e "s|^      product: $template$|      product: \"$PRODUCT_KEY\"|" "$source_file"
}

server="$(render_entry server Server)"
web="$(render_entry web Web)"
if [[ ${2:-} != --write ]]; then
  printf '# %s\n%s\n\n# %s\n%s\n' "$PRODUCT_SERVER_WORKFLOW" "$server" "$PRODUCT_WEB_WORKFLOW" "$web"
  exit 0
fi
for file in "$PRODUCT_SERVER_WORKFLOW" "$PRODUCT_WEB_WORKFLOW"; do
  [[ ! -e "$workflows/$file" && ! -L "$workflows/$file" ]] ||
    product_die "Refusing to overwrite $file"
done
set -C
printf '%s\n' "$server" >"$workflows/$PRODUCT_SERVER_WORKFLOW"
printf '%s\n' "$web" >"$workflows/$PRODUCT_WEB_WORKFLOW"
printf 'Created %s and %s locally. Review both before committing.\n' "$PRODUCT_SERVER_WORKFLOW" "$PRODUCT_WEB_WORKFLOW"
