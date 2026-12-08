{{/* Helpers for common.app (see _app.tpl and README.md). */}}

{{- define "common.name" -}}
{{- default .Release.Name .Values.nameOverride | trunc 52 | trimSuffix "-" -}}
{{- end -}}

{{/* <name> for an unnamed process, <name>-<process> otherwise. */}}
{{- define "common.procName" -}}
{{- $root := index . 0 -}}{{- $p := index . 1 -}}
{{- if $p.name }}{{ include "common.name" $root }}-{{ $p.name }}{{ else }}{{ include "common.name" $root }}{{ end -}}
{{- end -}}

{{- define "common.labels" -}}
app.kubernetes.io/name: {{ .Chart.Name }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/version: {{ .Chart.AppVersion | default .Chart.Version | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version }}
{{- end -}}

{{- define "common.selector" -}}
{{- $root := index . 0 -}}{{- $component := index . 1 -}}
app.kubernetes.io/name: {{ $root.Chart.Name }}
app.kubernetes.io/instance: {{ $root.Release.Name }}
app.kubernetes.io/component: {{ $component | quote }}
{{- end -}}

{{/* repository@digest. A tag, a missing digest or a non-sha256 digest fails the render. */}}
{{- define "common.image" -}}
{{- $repo := required "image.repository is required" .Values.image.repository -}}
{{- if regexMatch "[:@][^/]*$" $repo -}}
{{- fail (printf "image.repository %q must not carry a tag or digest; set image.digest" $repo) -}}
{{- end -}}
{{- $digest := .Values.image.digest | default "" -}}
{{- if not (regexMatch "^sha256:[0-9a-f]{64}$" $digest) -}}
{{- fail (printf "image.digest must be sha256:<64 hex characters> (images are deployed by digest only), got %q" $digest) -}}
{{- end -}}
{{- printf "%s@%s" $repo $digest -}}
{{- end -}}

{{/* Every container needs resource requests and a memory limit. */}}
{{- define "common.resources" -}}
{{- $r := index . 0 -}}{{- $where := index . 1 -}}
{{- if or (not $r) (not $r.requests) (not (dig "limits" "memory" "" $r)) -}}
{{- fail (printf "%s: resources.requests and resources.limits.memory are required" $where) -}}
{{- end -}}
{{- toYaml $r -}}
{{- end -}}

{{- define "common.podSecurity" -}}
runAsNonRoot: true
runAsUser: 10001
runAsGroup: 10001
fsGroup: 10001
seccompProfile:
  type: RuntimeDefault
{{- end -}}

{{- define "common.containerSecurity" -}}
allowPrivilegeEscalation: false
readOnlyRootFilesystem: true
capabilities:
  drop: [ALL]
{{- end -}}

{{/* env (map) + secretEnv (list), each release-wide plus the process's (or job's) own, plus the fixed entries. */}}
{{- define "common.env" -}}
{{- $root := index . 0 -}}{{- $extra := index . 1 -}}{{- $fixed := index . 2 -}}{{- $ownSecrets := index . 3 -}}
{{- $env := merge (deepCopy ($extra | default dict)) ($root.Values.env | default dict) -}}
{{- range $fixed }}
- {{ toYaml . | nindent 2 | trim }}
{{- end }}
{{- range $k := keys $env | sortAlpha }}
- name: {{ $k }}
  value: {{ tpl (index $env $k | toString) $root | quote }}  {{- /* tpl: a default may use {{ .Release.Name }} */}}
{{- end }}
{{- range concat ($root.Values.secretEnv | default list) ($ownSecrets | default list) }}
- name: {{ required "secretEnv[].name is required" .name }}
  valueFrom:
    secretKeyRef:
      name: {{ required (printf "secretEnv %s: secret (the Secret's name) is required" .name) .secret }}
      key: {{ required (printf "secretEnv %s: key is required" .name) .key }}
{{- end }}
{{- end -}}

{{/* ConfigMap key for a mounted file path: /app/examples/bdc/mcp_servers.yaml -> app_examples_bdc_mcp_servers.yaml */}}
{{- define "common.configKey" -}}
{{- trimPrefix "_" (regexReplaceAll "[^A-Za-z0-9._-]" . "_") -}}
{{- end -}}

{{- define "common.volumeMounts" -}}
- name: tmp
  mountPath: /tmp
{{- if .Values.persistence.enabled }}
- name: data
  mountPath: {{ .Values.persistence.mountPath }}
{{- end }}
{{- range $path, $_ := .Values.configFiles }}
- name: config
  mountPath: {{ $path }}
  subPath: {{ include "common.configKey" $path }}
  readOnly: true
{{- end }}
{{- end -}}

{{- define "common.volumes" -}}
- name: tmp
  emptyDir: {}
{{- if .Values.persistence.enabled }}
- name: data
  persistentVolumeClaim:
    claimName: {{ .Values.persistence.existingClaim | default (printf "%s-data" (include "common.name" .)) }}
{{- end }}
{{- if .Values.configFiles }}
- name: config
  configMap:
    name: {{ include "common.name" . }}-config
{{- end }}
{{- end -}}

{{/* Pod-level fields shared by Deployments, Jobs and CronJobs. */}}
{{- define "common.podCommon" -}}
automountServiceAccountToken: false
securityContext:
  {{- include "common.podSecurity" . | nindent 2 }}
{{- with .Values.imagePullSecrets }}
imagePullSecrets:
  {{- range . }}
  - name: {{ . }}
  {{- end }}
{{- end }}
volumes:
  {{- include "common.volumes" . | nindent 2 }}
{{- end -}}
