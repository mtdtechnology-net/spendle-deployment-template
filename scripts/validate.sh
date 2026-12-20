#!/usr/bin/env bash
# Renders the whole deployment for your spendle.yaml and for each example: the app-of-apps, then
# every chart of this repository with the values Argo CD would pass it, through helm lint and
# helm template. Requires helm 3 and yq 4 (https://github.com/mikefarah/yq).
set -euo pipefail
cd "$(dirname "$0")/.."

OUT="$(mktemp -d)"; trap 'rm -rf "$OUT"' EXIT

render() { # $1 label, then extra helm args for spendle-platform
  local label="$1"; shift
  echo "== $label"
  helm template spendle charts/spendle-platform "$@" > "$OUT/apps.yaml"
  # Child Applications that use a chart of this repository (upstream charts are left to Argo CD).
  yq -N 'select(.kind == "Application" and .spec.source.path != null)
         | [.metadata.name, .spec.source.path, .spec.source.helm.releaseName, .spec.destination.namespace] | join(" ")' \
     "$OUT/apps.yaml" | sed '/^$/d' > "$OUT/children"
  while read -r name path release ns; do
    yq "select(.kind == \"Application\" and .metadata.name == \"$name\") | .spec.source.helm.valuesObject" \
       "$OUT/apps.yaml" > "$OUT/$name.values.yaml"
    helm lint "$path" -f "$OUT/$name.values.yaml" > "$OUT/lint.log" || { cat "$OUT/lint.log"; exit 1; }
    helm template "$release" "$path" -n "$ns" -f "$OUT/$name.values.yaml" > "$OUT/$name.yaml"
    echo "   $name ($path): ok, $(grep -c '^kind:' "$OUT/$name.yaml") resources"
  done < "$OUT/children"
}

for example in examples/*.yaml; do
  render "$example" -f "$example"
done
# --examples-only: skip spendle.yaml (used by the template repository itself, where it is empty).
[ "${1:-}" = "--examples-only" ] && exit 0
if helm template spendle charts/spendle-platform -f spendle.yaml >/dev/null 2>&1; then
  render "spendle.yaml" -f spendle.yaml
else
  echo "== spendle.yaml: not complete yet. Missing:"
  helm template spendle charts/spendle-platform -f spendle.yaml 2>&1 >/dev/null | sed 's/^/   /'
  exit 1
fi
