{{- define "spendle-keycloak.labels" -}}
app.kubernetes.io/name: spendle-keycloak
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/version: {{ .Values.image.tag | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/part-of: spendle
{{- end -}}

{{- define "spendle-keycloak.selectorLabels" -}}
app.kubernetes.io/name: spendle-keycloak
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{- define "spendle-keycloak.host" -}}
{{- required "hostname is required" .Values.hostname | trimPrefix "https://" | trimPrefix "http://" | trimSuffix "/" -}}
{{- end -}}
