{{/* Common labels applied to every resource in this chart. */}}
{{- define "ai-observability.labels" -}}
app.kubernetes.io/name: {{ .Chart.Name }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/part-of: ai-observability
app.kubernetes.io/managed-by: {{ .Release.Service }}
stage: {{ .Values.stage | quote }}
{{- end -}}

{{/* imagePullSecrets block (empty when none are configured). */}}
{{- define "ai-observability.imagePullSecrets" -}}
{{- with .Values.imagePullSecrets }}
imagePullSecrets:
{{- toYaml . | nindent 0 }}
{{- end }}
{{- end -}}
