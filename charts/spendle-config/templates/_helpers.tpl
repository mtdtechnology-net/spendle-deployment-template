{{/*
One ExternalSecret. Call with
(dict "root" $ "name" "k8s-secret" "namespace" "ns" "data" (dict "SECRET_KEY" "remote-key-id") "template" <optional dict>)
where remote-key-id is a key of secrets.keys (the logical secret names listed in the README).
*/}}
{{- define "spendle.externalSecret" -}}
apiVersion: external-secrets.io/v1
kind: ExternalSecret
metadata:
  name: {{ .name }}
  namespace: {{ .namespace }}
spec:
  refreshInterval: {{ .root.Values.secrets.refreshInterval }}
  secretStoreRef:
    kind: ClusterSecretStore
    name: {{ .root.Values.secrets.storeName }}
  target:
    name: {{ .name }}
    creationPolicy: Owner
    {{- with .template }}
    template:
      {{- toYaml . | nindent 6 }}
    {{- end }}
  data:
    {{- range $secretKey, $logical := .data }}
    - secretKey: {{ $secretKey }}
      remoteRef:
        key: {{ index $.root.Values.secrets.keys $logical | default $logical }}
    {{- end }}
{{- end -}}
