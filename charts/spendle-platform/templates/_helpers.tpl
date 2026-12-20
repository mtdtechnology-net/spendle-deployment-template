{{/* Fail early, with a readable message, when a required setting is missing. */}}
{{- define "spendle.validate" -}}
{{- $_ := required "gitops.repoURL is required" .Values.gitops.repoURL -}}
{{- $_ := required "hosts.web is required" .Values.hosts.web -}}
{{- $_ := required "hosts.api is required" .Values.hosts.api -}}
{{- $_ := required "companyName is required" .Values.companyName -}}
{{- $_ := required "versions.spendleBk is required" .Values.versions.spendleBk -}}
{{- $_ := required "versions.spendleWeb is required" .Values.versions.spendleWeb -}}
{{- $_ := required "database.host is required" .Values.database.host -}}
{{- if .Values.keycloak.enabled }}
{{- $_ := required "hosts.auth is required when keycloak.enabled=true" .Values.hosts.auth -}}
{{- $_ := required "versions.keycloak is required when keycloak.enabled=true" .Values.versions.keycloak -}}
{{- else }}
{{- $_ := required "keycloak.externalIssuer is required when keycloak.enabled=false" .Values.keycloak.externalIssuer -}}
{{- end }}
{{- if eq .Values.storage.provider "s3" }}
{{- $_ := required "storage.s3.bucket is required when storage.provider=s3" .Values.storage.s3.bucket -}}
{{- else if eq .Values.storage.provider "gcs" }}
{{- $_ := required "storage.gcs.bucket is required when storage.provider=gcs" .Values.storage.gcs.bucket -}}
{{- else }}
{{- fail "storage.provider must be s3 or gcs" -}}
{{- end }}
{{- if and .Values.certManager.enabled .Values.tls.clusterIssuer .Values.tls.createAcmeIssuer }}
{{- $_ := required "tls.acmeEmail is required when cert-manager issues the certificates" .Values.tls.acmeEmail -}}
{{- end }}
{{- end -}}

{{/* Keycloak realm issuer, e.g. https://auth.acme.com/realms/spendle */}}
{{- define "spendle.issuer" -}}
{{- if .Values.keycloak.enabled -}}
{{- printf "https://%s/realms/%s" .Values.hosts.auth .Values.keycloak.realm -}}
{{- else -}}
{{- .Values.keycloak.externalIssuer | trimSuffix "/" -}}
{{- end -}}
{{- end -}}

{{/* Admin REST base of the realm: <base>/admin/realms/<realm> */}}
{{- define "spendle.adminBase" -}}
{{- $parts := splitList "/realms/" (include "spendle.issuer" .) -}}
{{- printf "%s/admin/realms/%s" (first $parts) (last $parts) -}}
{{- end -}}

{{/* Ingress annotations shared by the three ingresses. */}}
{{- define "spendle.ingressAnnotations" -}}
{{- $a := deepCopy .Values.ingress.annotations -}}
{{- with .Values.tls.clusterIssuer -}}
{{- $_ := set $a "cert-manager.io/cluster-issuer" . -}}
{{- end -}}
{{- toYaml $a -}}
{{- end -}}

{{/* Shared syncPolicy of the child Applications. */}}
{{- define "spendle.syncPolicy" -}}
syncPolicy:
  {{- with .Values.syncPolicy.automated }}
  automated:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- with .Values.syncPolicy.retry }}
  retry:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  syncOptions:
    - CreateNamespace=true
    - ServerSideApply=true
    # CRDs (ClusterIssuer, ExternalSecret...) arrive with the wave -3 Applications.
    - SkipDryRunOnMissingResource=true
{{- end -}}

{{/* Application metadata. Call with (dict "root" $ "name" "x" "wave" "0"). */}}
{{- define "spendle.appMeta" -}}
metadata:
  name: {{ .name }}
  namespace: {{ .root.Values.argocd.namespace }}
  annotations:
    argocd.argoproj.io/sync-wave: {{ .wave | quote }}
  finalizers:
    - resources-finalizer.argocd.argoproj.io
  labels:
    app.kubernetes.io/part-of: spendle
{{- end -}}

{{/* Source of a chart kept in this repository. */}}
{{- define "spendle.gitSource" -}}
repoURL: {{ .root.Values.gitops.repoURL | quote }}
targetRevision: {{ .root.Values.gitops.targetRevision | quote }}
path: {{ printf "charts/%s" .chart }}
{{- end -}}
