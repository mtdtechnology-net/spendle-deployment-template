#!/usr/bin/env bash
# Enables Application health checks in Argo CD and creates the root "spendle" Application from
# gitops.repoURL / gitops.targetRevision in spendle.yaml.
# Requires: kubectl pointed at the target cluster, with Argo CD installed.
set -euo pipefail
cd "$(dirname "$0")/.."

NS="${ARGOCD_NAMESPACE:-argocd}"
VALUES=spendle.yaml

value() { # tiny YAML lookup for two-level keys like gitops.repoURL
  awk -v section="$1:" -v key="$2:" '
    $1 == section { in_s = 1; next }
    in_s && /^[^ #]/ { in_s = 0 }
    in_s && $1 == key { $1 = ""; sub(/^ +/, ""); sub(/ +#.*/, ""); gsub(/"/, ""); print; exit }
  ' "$VALUES"
}

REPO_URL="$(value gitops repoURL)"
REVISION="$(value gitops targetRevision)"
[ -n "$REPO_URL" ] || { echo "Set gitops.repoURL in $VALUES first." >&2; exit 1; }

echo "Checking the configuration..."
helm template spendle charts/spendle-platform -f "$VALUES" >/dev/null || { echo "Fix $VALUES first (see above)." >&2; exit 1; }

echo "Enabling Application health assessment in argocd-cm..."
kubectl -n "$NS" patch configmap argocd-cm --type merge --patch-file bootstrap/argocd-app-health.yaml

echo "Creating the root Application from $REPO_URL@${REVISION:-main}..."
sed -e "s#https://github.com/YOUR-ORG/YOUR-SPENDLE-DEPLOYMENT.git#${REPO_URL}#" \
    -e "s#targetRevision: main#targetRevision: ${REVISION:-main}#" \
    -e "s#namespace: argocd#namespace: ${NS}#g" \
    bootstrap/root-app.yaml | kubectl apply -n "$NS" -f -

echo "Done. Watch progress with: kubectl -n $NS get applications -w"
