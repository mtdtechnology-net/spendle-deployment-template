#!/usr/bin/env bash
# Creates the Kubernetes secrets Spendle needs, for clusters without External Secrets
# (secrets.externalSecrets: false). Values are read from environment variables; nothing is
# printed. Generated values (client secrets, NEXTAUTH_SECRET...) are created only when the
# secret does not exist yet, so running it again never changes them.
#
#   SPENDLE_DB_PASSWORD=... KEYCLOAK_DB_PASSWORD=... REGISTRY_USERNAME=... REGISTRY_PASSWORD=... \
#   FX_API_TOKEN=... PROVISIONING_SIGNING_PRIVATE_KEY=... \
#   S3_ACCESS_KEY_ID=... S3_SECRET_ACCESS_KEY=...   (or GCS_CREDENTIALS_FILE=./key.json) \
#   ./scripts/create-secrets.sh
#
# Optional: NAMESPACE (spendle), REGISTRY (ghcr.io), PULL_SECRET (spendle-registry),
# KEYCLOAK=false when you use your own Keycloak (then also set SPENDLE_CLIENT_SECRET,
# SPENDLE_ADMIN_CLIENT_SECRET and SPENDLE_SERVICE_CLIENT_SECRET from that Keycloak).
set -euo pipefail

NS="${NAMESPACE:-spendle}"
need() { for v in "$@"; do [ -n "${!v:-}" ] || { echo "Set $v." >&2; exit 1; }; done; }
gen() { openssl rand -hex 32; }
exists() { kubectl -n "$NS" get secret "$1" >/dev/null 2>&1; }
current() { kubectl -n "$NS" get secret "$1" -o "jsonpath={.data.$2}" 2>/dev/null | base64 -d; }
apply() { kubectl -n "$NS" create secret "$@" --dry-run=client -o yaml | kubectl apply -f - >/dev/null; }

need SPENDLE_DB_PASSWORD REGISTRY_USERNAME REGISTRY_PASSWORD FX_API_TOKEN PROVISIONING_SIGNING_PRIVATE_KEY
kubectl get namespace "$NS" >/dev/null 2>&1 || kubectl create namespace "$NS" >/dev/null

# Keep the shared client secrets stable: reuse what the cluster already has.
CLIENT="${SPENDLE_CLIENT_SECRET:-$(current spendle-web-runtime-env KEYCLOAK_SECRET || true)}"
ADMIN="${SPENDLE_ADMIN_CLIENT_SECRET:-$(current spendle-bk-runtime-env KEYCLOAK_ADMIN_CLIENT_SECRET || true)}"
SERVICE="${SPENDLE_SERVICE_CLIENT_SECRET:-$(current spendle-bk-runtime-env SPENDLE_KEYCLOAK_CLIENT_SECRET || true)}"
NEXTAUTH="$(current spendle-web-runtime-env NEXTAUTH_SECRET || true)"
CLIENT="${CLIENT:-$(gen)}"; ADMIN="${ADMIN:-$(gen)}"; SERVICE="${SERVICE:-$(gen)}"; NEXTAUTH="${NEXTAUTH:-$(gen)}"

apply generic spendle-bk-runtime-env \
  --from-literal=DB_PASSWORD="$SPENDLE_DB_PASSWORD" \
  --from-literal=KEYCLOAK_CLIENT_SECRET="$CLIENT" \
  --from-literal=KEYCLOAK_ADMIN_CLIENT_SECRET="$ADMIN" \
  --from-literal=SPENDLE_KEYCLOAK_CLIENT_SECRET="$SERVICE" \
  --from-literal=FX_API_TOKEN="$FX_API_TOKEN"
echo "spendle-bk-runtime-env"

apply generic spendle-web-runtime-env \
  --from-literal=NEXTAUTH_SECRET="$NEXTAUTH" \
  --from-literal=KEYCLOAK_SECRET="$CLIENT" \
  --from-literal=PROVISIONING_SIGNING_PRIVATE_KEY="$PROVISIONING_SIGNING_PRIVATE_KEY"
echo "spendle-web-runtime-env"

if [ -n "${S3_ACCESS_KEY_ID:-}" ]; then
  need S3_SECRET_ACCESS_KEY
  apply generic spendle-bk-s3 \
    --from-literal=S3_ACCESS_KEY_ID="$S3_ACCESS_KEY_ID" \
    --from-literal=S3_SECRET_ACCESS_KEY="$S3_SECRET_ACCESS_KEY"
  echo "spendle-bk-s3"
fi
if [ -n "${GCS_CREDENTIALS_FILE:-}" ]; then
  apply generic spendle-bk-gcp-credentials --from-file=latest="$GCS_CREDENTIALS_FILE"
  echo "spendle-bk-gcp-credentials"
fi

apply docker-registry "${PULL_SECRET:-spendle-registry}" \
  --docker-server="${REGISTRY:-ghcr.io}" \
  --docker-username="$REGISTRY_USERNAME" \
  --docker-password="$REGISTRY_PASSWORD"
echo "${PULL_SECRET:-spendle-registry}"

if [ "${KEYCLOAK:-true}" = "true" ]; then
  need KEYCLOAK_DB_PASSWORD
  KC_ADMIN="$(current keycloak-env KC_BOOTSTRAP_ADMIN_PASSWORD || true)"
  apply generic keycloak-env \
    --from-literal=KC_DB_PASSWORD="$KEYCLOAK_DB_PASSWORD" \
    --from-literal=KC_BOOTSTRAP_ADMIN_PASSWORD="${KEYCLOAK_ADMIN_PASSWORD:-${KC_ADMIN:-$(gen)}}" \
    --from-literal=SPENDLE_CLIENT_SECRET="$CLIENT" \
    --from-literal=SPENDLE_ADMIN_CLIENT_SECRET="$ADMIN" \
    --from-literal=SPENDLE_SERVICE_CLIENT_SECRET="$SERVICE"
  echo "keycloak-env"
  echo "Keycloak admin (user kc-admin) password: kubectl -n $NS get secret keycloak-env -o jsonpath='{.data.KC_BOOTSTRAP_ADMIN_PASSWORD}' | base64 -d"
fi
echo "Secrets are in namespace $NS. TLS secrets are separate (cert-manager or your own)."
