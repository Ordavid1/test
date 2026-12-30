#!/usr/bin/env bash
# Format, validate and test every module and environment. Needs no cloud account: providers are mocked.
#   TERRAFORM=/path/to/terraform scripts/check.sh
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
tf="${TERRAFORM:-terraform}"
export TF_PLUGIN_CACHE_DIR="${TF_PLUGIN_CACHE_DIR:-${TMPDIR:-/tmp}/tf-plugin-cache}"
mkdir -p "$TF_PLUGIN_CACHE_DIR"

"$tf" fmt -check -recursive "$root"

for dir in "$root"/modules/* "$root"/envs/*; do
  echo "== ${dir#"$root"/}"
  "$tf" -chdir="$dir" init -backend=false -input=false >/dev/null
  "$tf" -chdir="$dir" validate
  if [ "$dir" = "$root/modules/brain-hosting" ]; then
    # Their tests only plan, and a plan does not show this line, so it is checked here.
    grep -Eq '^[[:space:]]*prevent_destroy[[:space:]]*=[[:space:]]*true' "$dir/main.tf" || {
      echo "modules/brain-hosting: the signing key has lost prevent_destroy" >&2
      exit 1
    }
  fi
  "$tf" -chdir="$dir" test
done

echo "All checks passed."
