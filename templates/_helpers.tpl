{{- define "polytope-server.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Resolve and validate the ingress controller flavour. Reads from
`.Values.global.ingress.controller` (authoritative, also visible to the BOBS
subchart). Returns the string. Fails with a clear message when the value
is not one of the supported options.
*/}}
{{- define "polytope-server.ingressController" -}}
{{- $c := (((.Values.global).ingress).controller) | default "nginx-inc" -}}
{{- $supported := list "nginx-inc" "nginx-community" "traefik" -}}
{{- if not (has $c $supported) -}}
{{- fail (printf "global.ingress.controller=%q is not supported. Supported values: %v" $c $supported) -}}
{{- end -}}
{{- $c -}}
{{- end }}

{{- define "polytope-server.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}

{{- define "polytope-server.labels" -}}
helm.sh/chart: {{ include "polytope-server.chart" . }}
{{ include "polytope-server.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{- define "polytope-server.selectorLabels" -}}
app.kubernetes.io/name: {{ include "polytope-server.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{- define "polytope-server.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "polytope-server.natsUrl" -}}
{{- printf "nats://%s-nats:4222" .Release.Name }}
{{- end }}

{{- define "polytope-server.brokerUrl" -}}
{{- printf "http://%s-frontend.%s.svc:%d" (include "polytope-server.fullname" .) .Release.Namespace (.Values.frontend.brokerPort | int) }}
{{- end }}

{{- define "polytope-server.workerBrokerUrl" -}}
{{- $baseUrl := include "polytope-server.brokerUrl" .root -}}
{{- printf "%s/%s" $baseUrl .pool -}}
{{- end }}

{{- define "polytope-server.pollBaseUrl" -}}
{{- printf "http://%s-frontend.%s.svc:%d/internal/poll" (include "polytope-server.fullname" .) .Release.Namespace (.Values.frontend.internalPollPort | int) }}
{{- end }}

{{- define "polytope-server.validateFrontendServiceExposure" -}}
{{- $serviceType := "ClusterIP" -}}
{{- if and .Values.frontend (hasKey .Values.frontend "serviceType") -}}
{{- $serviceType = .Values.frontend.serviceType -}}
{{- end -}}
{{- if and .Values.frontend (hasKey .Values.frontend "service") (hasKey .Values.frontend.service "type") -}}
{{- $serviceType = .Values.frontend.service.type -}}
{{- end -}}
{{- if ne $serviceType "ClusterIP" -}}
{{- fail (printf "frontend Service must remain ClusterIP while exposing internal-poll; got %s" $serviceType) -}}
{{- end -}}
{{- end }}

{{- define "polytope-server.ingressBackendPortName" -}}
{{- $backendPort := (.Values.ingress.backendPortName | default "http") -}}
{{- $backendPortString := toString $backendPort -}}
{{- if or (eq $backendPortString "internal-poll") (eq $backendPortString (toString (.Values.frontend.internalPollPort | int))) (eq $backendPortString "broker") (eq $backendPortString (toString (.Values.frontend.brokerPort | int))) -}}
{{- fail (printf "ingress backend must use public service port name http, not %s" $backendPortString) -}}
{{- end -}}
{{- if ne $backendPortString "http" -}}
{{- fail (printf "ingress backend must use public service port name http, not %s" $backendPortString) -}}
{{- end -}}
{{- $backendPortString -}}
{{- end }}

{{- define "polytope-server.bobsUrl" -}}
{{- printf "http://%s-bobs:%v" .Release.Name (.Values.bobs.service.port | default 3000) }}
{{- end }}

{{/*
Collect imagePullSecrets from global + local values, and auto-append the
chart-managed secret when imageCredentials is provided.
*/}}
{{- define "polytope-server.imagePullSecrets" -}}
{{- $secrets := list -}}
{{- if .Values.global -}}
  {{- range .Values.global.imagePullSecrets | default list -}}
    {{- $secrets = append $secrets . -}}
  {{- end -}}
{{- end -}}
{{- range .Values.imagePullSecrets | default list -}}
  {{- $secrets = append $secrets . -}}
{{- end -}}
{{- if (.Values.global).imageCredentials -}}
  {{- $secrets = append $secrets (dict "name" (printf "%s-registry-cred" (include "polytope-server.fullname" .))) -}}
{{- end -}}
{{- if $secrets }}
imagePullSecrets:
  {{- toYaml $secrets | nindent 2 }}
{{- end -}}
{{- end }}

{{/* Domain of the ingress host; the Ingress renders only when it is set. */}}
{{- define "polytope-server.ingressDomain" -}}
{{- (((.Values.global).ingress).domain) | default .Values.ingress.domain -}}
{{- end }}

{{/*
Ingress host. global.ingress.hostPrefix and global.ingress.domain, when the
domain is set, so that the BOBS subchart, which reads the same keys, is served
on the same host; else ingress.hostPrefix and ingress.domain.
*/}}
{{- define "polytope-server.ingressHost" -}}
{{- $global := ((.Values.global).ingress) | default dict -}}
{{- if $global.domain -}}
{{- printf "%s.%s" (required "global.ingress.hostPrefix must be set with global.ingress.domain" $global.hostPrefix) $global.domain }}
{{- else -}}
{{- printf "%s.%s" .Values.ingress.hostPrefix .Values.ingress.domain }}
{{- end -}}
{{- end }}

{{/*
Return the image reference for a component. A digest takes precedence over a
tag so production can consume an immutable release while Chart.AppVersion remains
informational only.
*/}}
{{- define "polytope-server.image" -}}
{{- $registryName := default .imageRoot.registry ((.global).imageRegistry) -}}
{{- $repositoryName := required "image.repository is required" .imageRoot.repository -}}
{{- $image := $repositoryName -}}
{{- if $registryName -}}
  {{- $image = printf "%s/%s" $registryName $repositoryName -}}
{{- end -}}
{{- $digest := .imageRoot.digest | default "" -}}
{{- $tag := .imageRoot.tag | default "" | toString -}}
{{- if $digest -}}
  {{- printf "%s@%s" $image $digest -}}
{{- else if $tag -}}
  {{- printf "%s:%s" $image $tag -}}
{{- else -}}
  {{- fail "image.tag or image.digest is required; Chart.AppVersion is not an image fallback" -}}
{{- end -}}
{{- end -}}

{{/*
Resolve schedule.enabled. Explicit booleans are authoritative. An omitted or null
value preserves the legacy behaviour in which a non-empty schedule map is enabled.
Required source fields are checked only when the integration is enabled.
*/}}
{{- define "polytope-server.scheduleEnabled" -}}
{{- $schedule := .Values.schedule -}}
{{- if empty $schedule -}}
false
{{- else if not (kindIs "map" $schedule) -}}
{{- fail "schedule must be a map or null" -}}
{{- else -}}
  {{- $enabled := true -}}
  {{- if hasKey $schedule "enabled" -}}
    {{- $configured := get $schedule "enabled" -}}
    {{- if ne $configured nil -}}
      {{- if not (kindIs "bool" $configured) -}}
        {{- fail "schedule.enabled must be true, false, or null" -}}
      {{- end -}}
      {{- $enabled = $configured -}}
    {{- end -}}
  {{- end -}}
  {{- if $enabled -}}
    {{- $ssh := get $schedule "sshSecretName" -}}
    {{- $token := get $schedule "tokenSecretName" -}}
    {{- $content := get $schedule "content" -}}
    {{- if gt (len (without (list $ssh $token $content) nil "")) 1 -}}
      {{- fail "schedule.sshSecretName, schedule.tokenSecretName and schedule.content are mutually exclusive" -}}
    {{- end -}}
    {{- if not (or $ssh $token $content) -}}
      {{- fail "one of schedule.sshSecretName, schedule.tokenSecretName or schedule.content is required when schedule is enabled" -}}
    {{- end -}}
    {{- if not $content -}}
      {{- $_ := required "schedule.repo is required when schedule is enabled" (get $schedule "repo") -}}
      {{- $_ := required "schedule.path is required when schedule is enabled" (get $schedule "path") -}}
    {{- end -}}
true
  {{- else -}}
false
  {{- end -}}
{{- end -}}
{{- end -}}

{{/*
Validate one worker-pool entry and return true when it should render. A fragment
without a pool is accepted only when explicitly marked overrideOnly: true.
Image tags are mandatory for all rendered workers.
*/}}
{{- define "polytope-server.workerPoolEnabled" -}}
{{- $name := .name -}}
{{- $pool := .pool -}}
{{- if not (kindIs "map" $pool) -}}
  {{- fail (printf "workerPools.%s must be a map" $name) -}}
{{- end -}}
{{- $hasPool := and (hasKey $pool "pool") (not (empty (get $pool "pool"))) -}}
{{- if not $hasPool -}}
  {{- if hasKey $pool "overrideOnly" -}}
    {{- $overrideOnly := get $pool "overrideOnly" -}}
    {{- if not (kindIs "bool" $overrideOnly) -}}
      {{- fail (printf "workerPools.%s.overrideOnly must be a boolean" $name) -}}
    {{- end -}}
    {{- if $overrideOnly -}}
false
    {{- else -}}
      {{- fail (printf "workerPools.%s.pool is required unless overrideOnly is true" $name) -}}
    {{- end -}}
  {{- else -}}
    {{- fail (printf "workerPools.%s.pool is required unless overrideOnly is true" $name) -}}
  {{- end -}}
{{- else -}}
  {{- $image := get $pool "image" | default dict -}}
  {{- if and (empty (get $image "tag")) (empty (get $image "digest")) -}}
    {{- fail (printf "workerPools.%s.image.tag or image.digest is required for a rendered worker" $name) -}}
  {{- end -}}
true
{{- end -}}
{{- end -}}

{{/*
Resolve and validate a worker cache. `cache` defaults to a bounded 10Gi emptyDir;
cache.hostPath and cache.emptyDir are mutually exclusive. Legacy cacheDir maps to
a hostPath mounted at /tmp/cache for one release.
*/}}
{{- define "polytope-server.workerCache" -}}
{{- $name := .name -}}
{{- $pool := .pool -}}
{{- $hasCache := hasKey $pool "cache" -}}
{{- $hasLegacy := and (hasKey $pool "cacheDir") (not (empty (get $pool "cacheDir"))) -}}
{{- if and $hasCache $hasLegacy -}}
  {{- fail (printf "workerPools.%s.cache and deprecated cacheDir cannot both be set" $name) -}}
{{- end -}}
{{- if $hasLegacy -}}
enabled: true
mountPath: /tmp/cache
backend: hostPath
path: {{ get $pool "cacheDir" | quote }}
type: DirectoryOrCreate
{{- else if $hasCache -}}
  {{- $cache := get $pool "cache" -}}
  {{- if not (kindIs "map" $cache) -}}
    {{- fail (printf "workerPools.%s.cache must be a map" $name) -}}
  {{- end -}}
  {{- $hasHostPath := hasKey $cache "hostPath" -}}
  {{- $hasEmptyDir := hasKey $cache "emptyDir" -}}
  {{- if and $hasHostPath $hasEmptyDir -}}
    {{- fail (printf "workerPools.%s.cache must configure exactly one of hostPath or emptyDir" $name) -}}
  {{- end -}}
enabled: true
mountPath: {{ get $cache "mountPath" | default "/tmp/cache" | quote }}
{{ if $hasHostPath }}
  {{- $hostPath := get $cache "hostPath" -}}
  {{- if not (kindIs "map" $hostPath) -}}
    {{- fail (printf "workerPools.%s.cache.hostPath must be a map" $name) -}}
  {{- end }}
backend: hostPath
path: {{ required (printf "workerPools.%s.cache.hostPath.path is required" $name) (get $hostPath "path") | quote }}
type: {{ get $hostPath "type" | default "DirectoryOrCreate" }}
{{ else }}
  {{- $emptyDir := get $cache "emptyDir" | default dict -}}
  {{- if not (kindIs "map" $emptyDir) -}}
    {{- fail (printf "workerPools.%s.cache.emptyDir must be a map" $name) -}}
  {{- end }}
backend: emptyDir
sizeLimit: {{ get $emptyDir "sizeLimit" | default "10Gi" | quote }}
{{ end }}
{{- else -}}
enabled: false
{{- end -}}
{{- end -}}

{{/*
Convert a Kubernetes memory quantity (e.g. 2Gi, 1536Mi, 2G, 500M, 1073741824)
to an integer number of bytes. Binary (Ki, Mi, Gi, Ti) and decimal (k, K, M,
G, T) suffixes are accepted; anything else fails the render.
Usage: include "polytope-server.memoryBytes" (dict "name" "workerPools.fe.resources.limits.memory" "quantity" "2Gi")
*/}}
{{- define "polytope-server.memoryBytes" -}}
{{- $q := toString .quantity | trim -}}
{{- $m := regexFindAll "^([0-9]+(?:\\.[0-9]+)?)([A-Za-z]*)$" $q 1 -}}
{{- if not $m -}}
  {{- fail (printf "%s: cannot parse memory quantity %q" .name $q) -}}
{{- end -}}
{{- $number := regexReplaceAll "[A-Za-z]+$" $q "" -}}
{{- $suffix := trimPrefix $number $q -}}
{{- $units := dict "" 1 "k" 1000 "K" 1000 "M" 1000000 "G" 1000000000 "T" 1000000000000 "Ki" 1024 "Mi" 1048576 "Gi" 1073741824 "Ti" 1099511627776 -}}
{{- if not (hasKey $units $suffix) -}}
  {{- fail (printf "%s: unsupported memory unit %q in %q" .name $suffix $q) -}}
{{- end -}}
{{- mulf (float64 $number) (get $units $suffix) | floor | int64 -}}
{{- end -}}

{{/*
Fail unless .value is nil or a number in (0, 1]. --set passes non-integers as
strings, so numeric strings are accepted.
Usage: include "polytope-server.validateFraction" (dict "name" "feMemoryBudgetFraction" "value" .Values.feMemoryBudgetFraction)
*/}}
{{- define "polytope-server.validateFraction" -}}
{{- if not (kindIs "invalid" .value) -}}
{{- $s := toString .value | trim -}}
{{- if or (not (regexMatch "^([0-9]+(\\.[0-9]*)?|\\.[0-9]+)$" $s)) (le (float64 $s) 0.0) (gt (float64 $s) 1.0) -}}
  {{- fail (printf "%s must be in (0, 1], got %v" .name .value) -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Validate the global feMemoryBudgetFraction and every pool override, whether or
not any pool currently uses them.
*/}}
{{- define "polytope-server.validateFeMemoryBudgetFractions" -}}
{{- include "polytope-server.validateFraction" (dict "name" "feMemoryBudgetFraction" "value" .Values.feMemoryBudgetFraction) -}}
{{- range $name, $pool := .Values.workerPools -}}
{{- if and (kindIs "map" $pool) (hasKey $pool "feMemoryBudgetFraction") -}}
{{- include "polytope-server.validateFraction" (dict "name" (printf "workerPools.%s.feMemoryBudgetFraction" $name) "value" (get $pool "feMemoryBudgetFraction")) -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Feature-extraction memory budget in bytes that the chart injects into a pool's
worker config as polytope.limits.memory_budget_bytes: floor(limit bytes x
fraction), where fraction is the pool's feMemoryBudgetFraction, else the global
one, else 0.5. Empty when nothing is injected: the config has no polytope: map,
already sets memory_budget_bytes, or the pool has no memory limit.
Usage: include "polytope-server.feMemoryBudgetBytes" (dict "root" $ "name" $name "pool" $pool)
*/}}
{{- define "polytope-server.feMemoryBudgetBytes" -}}
{{- $pool := .pool -}}
{{- $config := get $pool "config" | default dict -}}
{{- $polytope := get $config "polytope" -}}
{{- if kindIs "map" $polytope -}}
{{- $configLimits := get $polytope "limits" | default dict -}}
{{- $resources := get $pool "resources" | default dict -}}
{{- $resourceLimits := get $resources "limits" | default dict -}}
{{- $limit := get $resourceLimits "memory" | default "" -}}
{{- if and $limit (not (hasKey $configLimits "memory_budget_bytes")) -}}
{{- $bytes := include "polytope-server.memoryBytes" (dict "name" (printf "workerPools.%s.resources.limits.memory" .name) "quantity" $limit) -}}
{{- $fraction := index $pool "feMemoryBudgetFraction" -}}
{{- if kindIs "invalid" $fraction -}}
{{- $fraction = .root.Values.feMemoryBudgetFraction -}}
{{- end -}}
{{- if kindIs "invalid" $fraction -}}
{{- $fraction = 0.5 -}}
{{- end -}}
{{- mulf (int64 $bytes) (float64 $fraction) | floor | int64 -}}
{{- end -}}
{{- end -}}
{{- end -}}
