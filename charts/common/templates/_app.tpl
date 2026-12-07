{{/*
common.app: renders an app chart's whole release from its values. An app chart's only template is
  {{ include "common.app" . }}
Values contract: charts/common/README.md.
*/}}
{{- define "common.app" -}}
{{- $_ := merge .Values (fromYaml (include "common.defaults" .)) -}}  {{/* fill keys the app chart left out */}}
{{- $root := . -}}
{{- $v := .Values -}}
{{- $name := include "common.name" . -}}
{{- /* processes: a list, or a map keyed by process name. A map lets an environment's values override
  one field of one process (Helm merges maps but replaces lists). A one-entry map is named after the
  release, like an unnamed list entry. */ -}}
{{- $procs := $v.processes | default list -}}
{{- if kindIs "map" $procs -}}
{{- $list := list -}}
{{- range $k := keys $procs | sortAlpha -}}
{{- $p := deepCopy (index $procs $k | default dict) -}}
{{- $_ := set $p "name" (ternary $k "" (gt (len $procs) 1)) -}}
{{- $list = append $list $p -}}
{{- end -}}
{{- $procs = $list -}}
{{- end -}}
{{- if eq (len $procs) 0 | and (not $v.job) -}}
{{- fail "set processes (a service or web app) or job (a run-to-completion job)" -}}
{{- end -}}
{{- if and $procs $v.job -}}
{{- fail "set processes or job, not both" -}}
{{- end -}}
{{- range $path, $_ := $v.configFiles -}}
{{- if hasSuffix ".py" $path -}}
{{- fail (printf "configFiles: %s is code; code reaches a container only through its image (STANDARD.md)" $path) -}}
{{- end -}}
{{- end -}}
{{- if $v.persistence.enabled -}}
{{- if or (gt (len $procs) 1) (gt (int (dig "replicas" 1 (first ($procs | default (list dict))))) 1) -}}
{{- fail "persistence uses one ReadWriteOnce volume: only one process with one replica can mount it" -}}
{{- end -}}
{{- end -}}
{{- $checksum := toYaml ($v.configFiles | default dict) | sha256sum -}}

{{- if $v.configFiles }}
---
apiVersion: v1
kind: ConfigMap
metadata:
  name: {{ $name }}-config
  labels:
    {{- include "common.labels" $root | nindent 4 }}
data:
  {{- range $path, $content := $v.configFiles }}
  {{ include "common.configKey" $path }}: {{ $content | quote }}
  {{- end }}
{{- end }}

{{- if and $v.persistence.enabled (not $v.persistence.existingClaim) }}
---
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: {{ $name }}-data
  labels:
    {{- include "common.labels" $root | nindent 4 }}
  annotations:
    helm.sh/resource-policy: keep  # deleting a release must not delete its data
spec:
  accessModes: [ReadWriteOnce]
  {{- with $v.persistence.storageClass }}
  storageClassName: {{ . }}
  {{- end }}
  resources:
    requests:
      storage: {{ $v.persistence.size }}
{{- end }}

{{- range $p := $procs }}
{{- $pname := include "common.procName" (list $root $p) }}
{{- $component := $p.name | default "app" }}
{{- $port := required (printf "processes[%s].port is required" $component) $p.port | int }}
{{- $health := required (printf "processes[%s].health (a health endpoint path) is required" $component) $p.health }}
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: {{ $pname }}
  labels:
    {{- include "common.labels" $root | nindent 4 }}
    app.kubernetes.io/component: {{ $component | quote }}
spec:
  replicas: {{ $p.replicas | default 1 }}
  {{- if $v.persistence.enabled }}
  strategy:
    type: Recreate  # one RWO volume, one process at a time
  {{- end }}
  selector:
    matchLabels:
      {{- include "common.selector" (list $root $component) | nindent 6 }}
  template:
    metadata:
      labels:
        {{- include "common.selector" (list $root $component) | nindent 8 }}
      annotations:
        checksum/config: {{ $checksum }}  # a config change restarts the pods (subPath mounts never update)
    spec:
      {{- include "common.podCommon" $root | nindent 6 }}
      containers:
        - name: {{ $component }}
          image: {{ include "common.image" $root }}
          {{- with $p.command }}
          command: {{ toJson . }}
          {{- end }}
          {{- with $p.args }}
          args: {{ toJson . }}
          {{- end }}
          ports:
            - name: http
              containerPort: {{ $port }}
          env:
            {{- include "common.env" (list $root $p.env (list (dict "name" "PORT" "value" (toString $port))) $p.secretEnv) | nindent 12 }}
          readinessProbe:
            httpGet: {path: {{ $health }}, port: http}
            periodSeconds: 10
          livenessProbe:
            httpGet: {path: {{ $health }}, port: http}
            periodSeconds: 20
            failureThreshold: 6
          resources:
            {{- include "common.resources" (list $p.resources (printf "processes[%s]" $component)) | nindent 12 }}
          securityContext:
            {{- include "common.containerSecurity" $root | nindent 12 }}
          volumeMounts:
            {{- include "common.volumeMounts" $root | nindent 12 }}
---
apiVersion: v1
kind: Service
metadata:
  name: {{ $pname }}
  labels:
    {{- include "common.labels" $root | nindent 4 }}
    app.kubernetes.io/component: {{ $component | quote }}
spec:
  selector:
    {{- include "common.selector" (list $root $component) | nindent 4 }}
  ports:
    - name: http
      port: {{ $port }}
      targetPort: http
{{- with $p.ingress }}{{ if .host }}
{{- $path := .path | default "/" }}
{{- $strip := and .stripPath (ne $path "/") }}
---
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: {{ $pname }}
  labels:
    {{- include "common.labels" $root | nindent 4 }}
    app.kubernetes.io/component: {{ $component | quote }}
  annotations:
    {{- if ne (toString .tls) "false" }}
    cert-manager.io/cluster-issuer: {{ $v.ingress.clusterIssuer | quote }}
    {{- end }}
    {{- if $strip }}
    nginx.ingress.kubernetes.io/use-regex: "true"
    nginx.ingress.kubernetes.io/rewrite-target: /$2
    {{- end }}
    {{- range $k, $val := merge (deepCopy (.annotations | default dict)) ($v.ingress.annotations | default dict) }}
    {{ $k }}: {{ $val | toString | quote }}
    {{- end }}
spec:
  ingressClassName: {{ $v.ingress.className }}
  {{- if ne (toString .tls) "false" }}
  tls:
    - hosts: [{{ .host | quote }}]
      secretName: {{ .host }}-tls
  {{- end }}
  rules:
    - host: {{ .host | quote }}
      http:
        paths:
          - path: {{ if $strip }}{{ trimSuffix "/" $path }}(/|$)(.*){{ else }}{{ $path }}{{ end }}
            pathType: {{ if $strip }}ImplementationSpecific{{ else }}Prefix{{ end }}
            backend:
              service:
                name: {{ $pname }}
                port:
                  name: http
{{- end }}{{ end }}
{{- end }}

{{- if $v.networkPolicy.enabled }}
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: {{ $name }}
  labels:
    {{- include "common.labels" $root | nindent 4 }}
spec:
  podSelector:
    matchLabels:
      app.kubernetes.io/instance: {{ $root.Release.Name }}
  policyTypes: [Ingress]
  ingress:
    - from:
        - podSelector:
            matchLabels:
              app.kubernetes.io/instance: {{ $root.Release.Name }}
        {{- range $p := $procs }}{{ if dig "ingress" "host" "" $p }}
        - namespaceSelector:
            matchLabels:
              kubernetes.io/metadata.name: {{ $v.networkPolicy.ingressControllerNamespace }}
        {{- break }}{{ end }}{{ end }}
        {{- with $v.networkPolicy.allowFrom }}
        {{- toYaml . | nindent 8 }}
        {{- end }}
{{- end }}

{{- with $v.job }}
{{- $j := . }}
{{- $podSpec := include "common.jobPod" (list $root $j $checksum) }}
{{- if $j.schedule }}
---
apiVersion: batch/v1
kind: CronJob
metadata:
  name: {{ $name }}
  labels:
    {{- include "common.labels" $root | nindent 4 }}
spec:
  schedule: {{ $j.schedule | quote }}
  concurrencyPolicy: Forbid
  jobTemplate:
    spec:
      {{- include "common.jobSpec" (list $root $j) | nindent 6 }}
      template:
        {{- $podSpec | nindent 8 }}
{{- else }}
{{- $runId := required "job.runId is required for a one-off Job (deploy.sh sets it)" $j.runId | toString }}
{{- if not (regexMatch "^[a-z0-9]([-a-z0-9]*[a-z0-9])?$" $runId) }}
{{- fail (printf "job.runId %q must be lowercase letters, digits and dashes" $runId) }}
{{- end }}
---
apiVersion: batch/v1
kind: Job
metadata:
  name: {{ printf "%s-%s" $name $runId | trunc 63 | trimSuffix "-" }}
  labels:
    {{- include "common.labels" $root | nindent 4 }}
spec:
  {{- include "common.jobSpec" (list $root $j) | nindent 2 }}
  template:
    {{- $podSpec | nindent 4 }}
{{- end }}
{{- end }}
{{- end -}}

{{/* Job spec fields shared by Job and CronJob: retry exit 75, fail at once on any other non-zero. */}}
{{- define "common.jobSpec" -}}
{{- $j := index . 1 -}}
backoffLimit: {{ $j.backoffLimit | default 3 }}
activeDeadlineSeconds: {{ $j.activeDeadlineSeconds | default 14400 }}
ttlSecondsAfterFinished: {{ $j.ttlSecondsAfterFinished | default 86400 }}
podFailurePolicy:
  rules:
    - action: Ignore  # node drain or preemption: not the step's fault
      onPodConditions:
        - type: DisruptionTarget
          status: "True"
    - action: FailJob  # 75 = worth retrying; any other non-zero exit fails the Job at once
      onExitCodes:
        containerName: job
        operator: NotIn
        values: [75]
{{- end -}}

{{- define "common.jobPod" -}}
{{- $root := index . 0 -}}{{- $j := index . 1 -}}{{- $checksum := index . 2 -}}
metadata:
  labels:
    {{- include "common.selector" (list $root "job") | nindent 4 }}
  annotations:
    checksum/config: {{ $checksum }}
spec:
  restartPolicy: Never
  {{- include "common.podCommon" $root | nindent 2 }}
  containers:
    - name: job
      image: {{ include "common.image" $root }}
      command: {{ required "job.command is required" $j.command | toJson }}
      env:
        {{- include "common.env" (list $root $j.env (list (dict "name" "RUN_ID" "valueFrom" (dict "fieldRef" (dict "fieldPath" "metadata.labels['batch.kubernetes.io/job-name']")))) $j.secretEnv) | nindent 8 }}
      resources:
        {{- include "common.resources" (list $j.resources "job") | nindent 8 }}
      securityContext:
        {{- include "common.containerSecurity" $root | nindent 8 }}
      volumeMounts:
        {{- include "common.volumeMounts" $root | nindent 8 }}
{{- end -}}

{{/* Defaults for every key common.app reads; an app chart's values.yaml and the env values override them. */}}
{{- define "common.defaults" -}}
nameOverride: ""
imagePullSecrets: []
processes: []
job: {}
env: {}
secretEnv: []
configFiles: {}
persistence:
  enabled: false
  mountPath: /data
  size: 1Gi
  storageClass: ""
  existingClaim: ""
ingress:
  className: nginx
  clusterIssuer: letsencrypt
  annotations: {}
networkPolicy:
  enabled: false  # RENCI already isolates each namespace; turn on to limit traffic inside it
  ingressControllerNamespace: ingress-nginx
  allowFrom: []
{{- end -}}
