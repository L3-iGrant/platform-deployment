{{/*
Common helpers: names, labels, images, scheduling and the exposure of the
public services.

Object names are "<fullname>-<component>", where fullname is
fullnameOverride, else the release name.
*/}}

{{- define "ow.fullname" -}}
{{- .Values.fullnameOverride | default .Release.Name | trunc 40 | trimSuffix "-" -}}
{{- end }}

{{/* Name of a component object. Call with (list $ "component"). */}}
{{- define "ow.name" -}}
{{- $root := index . 0 -}}
{{- printf "%s-%s" (include "ow.fullname" $root) (index . 1) | trunc 63 | trimSuffix "-" -}}
{{- end }}

{{/*
Value of the app.kubernetes.io/name label: nameOverride, else the chart
name. The selectors use this label and an upgrade cannot change a selector.
*/}}
{{- define "ow.chartName" -}}
{{- .Values.nameOverride | default .Chart.Name -}}
{{- end }}

{{/* Selector labels. Call with (list $ "component"). */}}
{{- define "ow.selectorLabels" -}}
{{- $root := index . 0 -}}
app.kubernetes.io/name: {{ include "ow.chartName" $root }}
app.kubernetes.io/instance: {{ $root.Release.Name }}
app.kubernetes.io/component: {{ index . 1 }}
{{- end }}

{{/* All labels. Call with (list $ "component"). */}}
{{- define "ow.labels" -}}
{{- $root := index . 0 -}}
{{ include "ow.selectorLabels" . }}
app.kubernetes.io/part-of: organisation-wallet-suite
app.kubernetes.io/managed-by: {{ $root.Release.Service }}
helm.sh/chart: {{ printf "%s-%s" $root.Chart.Name $root.Chart.Version | replace "+" "_" }}
{{- with $root.Values.global.labels }}
{{ toYaml . }}
{{- end }}
{{- end }}

{{/*
Container image. Call with (list $ .Values.<component>.image).
Registry: image.registry, else global.imageRegistry. Tag: image.tag, else
global.imageTag (the release tag of the iGrant.io images). An empty registry
gives "repository:tag". The render fails when an image has neither a tag
nor a digest.
*/}}
{{- define "ow.image" -}}
{{- $root := index . 0 -}}
{{- $image := index . 1 -}}
{{- $registry := $image.registry | default $root.Values.global.imageRegistry -}}
{{- $tag := $image.tag | toString | default ($root.Values.global.imageTag | toString) -}}
{{- if and (not $tag) (not $image.digest) -}}
{{- fail "global.imageTag is required: the release tag of your version" -}}
{{- end -}}
{{- $reference := printf "%s:%s" $image.repository $tag -}}
{{- if $image.digest }}{{- $reference = printf "%s@%s" $image.repository $image.digest -}}{{- end -}}
{{- if $registry -}}
{{ printf "%s/%s" (trimSuffix "/" $registry) $reference }}
{{- else -}}
{{ $reference }}
{{- end -}}
{{- end }}

{{/* imagePullPolicy. Call with (list $ .Values.<component>.image). */}}
{{- define "ow.imagePullPolicy" -}}
{{- $root := index . 0 -}}
{{- (index . 1).pullPolicy | default $root.Values.global.imagePullPolicy | default "IfNotPresent" -}}
{{- end }}

{{/*
Pod fields that every workload shares: image pull secrets, priority class,
scheduling, and the pod security context (the component's
podSecurityContext over global.podSecurityContext, see ow.securityContext).
Call with (list $ .Values.<component>). Output starts at the pod spec
indentation.
*/}}
{{- define "ow.podSpecCommon" -}}
{{- $root := index . 0 -}}
{{- $component := index . 1 -}}
{{- $pullSecrets := concat ($root.Values.global.imagePullSecrets | default list) ($component.imagePullSecrets | default list) | uniq -}}
{{- with $pullSecrets }}
imagePullSecrets:
{{- range . }}
  - name: {{ . }}
{{- end }}
{{- end }}
{{- with ($component.priorityClassName | default $root.Values.global.priorityClassName) }}
priorityClassName: {{ . }}
{{- end }}
{{- with (include "ow.securityContext" (list $root.Values.global.podSecurityContext $component.podSecurityContext) | fromJson) }}
securityContext:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with ($component.nodeSelector | default $root.Values.global.nodeSelector) }}
nodeSelector:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with ($component.tolerations | default $root.Values.global.tolerations) }}
tolerations:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with ($component.affinity | default $root.Values.global.affinity) }}
affinity:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{/*
Container security context: the component's containerSecurityContext over
global.containerSecurityContext (see ow.securityContext). Call with
(list $ .Values.<component>).
*/}}
{{- define "ow.containerSecurityContext" -}}
{{- $root := index . 0 -}}
{{- $component := index . 1 -}}
{{- with (include "ow.securityContext" (list $root.Values.global.containerSecurityContext $component.containerSecurityContext) | fromJson) }}
securityContext:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{/*
Merges a pod or container security context: the component's keys over the
global value (global.podSecurityContext, global.containerSecurityContext).
A component key replaces the same global key as a whole (a map such as
seccompProfile, or a list such as sysctls). A key that only the global value
has stays, for example the seLinuxOptions or supplementalGroups of your
cluster. A component default that you set to null drops out of the values,
so the global key applies. Call with (list <global value> <component value>).
Output: JSON.
*/}}
{{- define "ow.securityContext" -}}
{{- $context := deepCopy ((index . 0) | default dict) -}}
{{- range $key, $value := ((index . 1) | default dict) -}}
{{- $_ := set $context $key (deepCopy $value) -}}
{{- end -}}
{{- toJson $context -}}
{{- end }}

{{/* Storage class line of a volume claim. Call with (list $ "<component storageClass>"). */}}
{{- define "ow.storageClass" -}}
{{- $root := index . 0 -}}
{{- $storageClass := (index . 1) | default $root.Values.global.storageClass -}}
{{- if $storageClass }}
{{- if eq $storageClass "-" }}
storageClassName: ""
{{- else }}
storageClassName: {{ $storageClass }}
{{- end }}
{{- end }}
{{- end }}

{{/* Public base URL of a public component: "https://<host>". Call with (list $ "api"|"organisationWallet"|"enterpriseDashboard"). */}}
{{- define "ow.publicUrlOf" -}}
{{- include "ow.publicUrl" (list (index . 0) (include "ow.host" .)) -}}
{{- end }}

{{/* Public base URL of a host: "https://<host>". Call with (list $ "<host>"). */}}
{{- define "ow.publicUrl" -}}
{{- $root := index . 0 -}}
{{- printf "%s://%s" ($root.Values.global.publicScheme | default "https") (index . 1) -}}
{{- end }}

{{/*
Public host name of one public component (required). Call with (list $
"api"|"organisationWallet"|"enterpriseDashboard").
*/}}
{{- define "ow.host" -}}
{{- $root := index . 0 -}}
{{- $key := index . 1 -}}
{{- $host := (index $root.Values $key).host | default "" -}}
{{- if not $host -}}
{{- fail (printf "%s.host is required: the public host name of the %s (for example %s.example.org)" $key $key (get (dict "api" "api" "organisationWallet" "wallet" "enterpriseDashboard" "dashboard") $key)) -}}
{{- end -}}
{{- if not (regexMatch "^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$" $host) -}}
{{- fail (printf "%s.host %q is not a host name (lower-case DNS name, no scheme, no port, no path)" $key $host) -}}
{{- end -}}
{{ $host }}
{{- end }}

{{/*
Exposure of one public component (exposure.type, or
<component>.exposure.type): "ingress" renders a networking.k8s.io/v1
Ingress, "gatewayAPI" a gateway.networking.k8s.io/v1 HTTPRoute to the
admin's Gateway, and "none" renders nothing (only the Service). The chart
never renders controller-specific settings: annotations are free form. Call
with (dict "root" $ "key" "<values key>" "component" "<name suffix>"
"service" "<Service name>" "port" <Service port>), and optional
"extraRoutes" (dict "service" "<Service name>" "port" <Service port>
"gatewayAPI" <rules> "ingress" <paths>): more rules of the same host to
another Service, after the rule of the component (ow.verifierApp.routes).
*/}}
{{- define "ow.exposure" -}}
{{- $root := .root -}}
{{- $extra := .extraRoutes | default dict -}}
{{- $global := $root.Values.exposure -}}
{{- $values := index $root.Values .key -}}
{{- $exposure := $values.exposure | default dict -}}
{{- $type := $exposure.type | default $global.type -}}
{{- if not (has $type (list "ingress" "gatewayAPI" "none")) -}}
{{- fail (printf "%s.exposure.type (or exposure.type) %q is not supported: use ingress, gatewayAPI or none" .key $type) -}}
{{- end -}}
{{- $host := include "ow.host" (list $root .key) -}}
{{- $path := $exposure.path | default "/" -}}
{{- $pathType := $exposure.pathType | default "Prefix" -}}
{{- if not (has $pathType (list "Prefix" "Exact")) -}}
{{- fail (printf "%s.exposure.pathType %q is not supported: use Prefix or Exact" .key $pathType) -}}
{{- end -}}
{{- if eq $type "ingress" }}
{{- $annotations := merge (dict) ($exposure.annotations | default dict) ($global.ingress.annotations | default dict) }}
{{- $className := $exposure.className | default $global.ingress.className }}
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: {{ include "ow.name" (list $root .component) }}
  namespace: {{ $root.Release.Namespace }}
  labels:
    {{- include "ow.labels" (list $root .component) | nindent 4 }}
  {{- with $annotations }}
  annotations:
    {{- toYaml . | nindent 4 }}
  {{- end }}
spec:
  {{- with $className }}
  ingressClassName: {{ . }}
  {{- end }}
  {{- with ($exposure.tls | default dict).secretName }}
  tls:
    - hosts:
        - {{ $host | quote }}
      secretName: {{ . }}
  {{- end }}
  rules:
    - host: {{ $host | quote }}
      http:
        paths:
          - path: {{ $path }}
            pathType: {{ $pathType }}
            backend:
              service:
                name: {{ .service }}
                port:
                  number: {{ .port }}
          {{- range ($extra.ingress | default list) }}
          - path: {{ .path }}
            pathType: {{ .pathType }}
            backend:
              service:
                name: {{ $extra.service }}
                port:
                  number: {{ $extra.port }}
          {{- end }}
{{- else if eq $type "gatewayAPI" }}
{{- $annotations := merge (dict) ($exposure.annotations | default dict) ($global.gatewayAPI.annotations | default dict) }}
{{- $parentRefs := $exposure.parentRefs | default $global.gatewayAPI.parentRefs }}
{{- if not $parentRefs }}
{{- fail (printf "%s.exposure.parentRefs (or exposure.gatewayAPI.parentRefs) is required for gatewayAPI: the Gateway of the route, for example [{name: platform, namespace: gateway-system, sectionName: https}]" .key) }}
{{- end }}
{{- $timeouts := $exposure.timeouts | default $global.gatewayAPI.timeouts }}
apiVersion: gateway.networking.k8s.io/v1
kind: HTTPRoute
metadata:
  name: {{ include "ow.name" (list $root .component) }}
  namespace: {{ $root.Release.Namespace }}
  labels:
    {{- include "ow.labels" (list $root .component) | nindent 4 }}
  {{- with $annotations }}
  annotations:
    {{- toYaml . | nindent 4 }}
  {{- end }}
spec:
  parentRefs:
    {{- toYaml $parentRefs | nindent 4 }}
  hostnames:
    - {{ $host | quote }}
  rules:
    - matches:
        - path:
            type: {{ ternary "PathPrefix" "Exact" (eq $pathType "Prefix") }}
            value: {{ $path }}
      backendRefs:
        - name: {{ .service }}
          port: {{ .port }}
      {{- with $timeouts }}
      timeouts:
        {{- toYaml . | nindent 8 }}
      {{- end }}
    {{- range ($extra.gatewayAPI | default list) }}
    - matches:
        - method: {{ .method }}
          path:
            type: {{ .type }}
            value: {{ .value | quote }}
      backendRefs:
        - name: {{ $extra.service }}
          port: {{ $extra.port }}
      {{- with $timeouts }}
      timeouts:
        {{- toYaml . | nindent 8 }}
      {{- end }}
    {{- end }}
{{- end }}
{{- end }}

{{/*
The paths of the Data Verifier app on the wallet host (api.verifierApp.enabled,
docs/exposure.md, "The Data Verifier app"): the matches that go to the
gateway Service. Every other path of the wallet host stays on the wallet
service. Call with the exposure type: "gatewayAPI" or "ingress". Output:
JSON list.
- gatewayAPI: the nine rules {method, type, value}: a method match and a
  whole-path match, Exact for a fixed path, RegularExpression of one path
  segment for a path with an id. They win over the PathPrefix "/" of the
  wallet service: the Gateway API puts Exact first, and Envoy Gateway puts
  RegularExpression before PathPrefix (internal/gatewayapi/sort.go: Exact >
  RegularExpression > PathPrefix). Envoy matches a regular expression with
  the whole path, without the query string.
- ingress: {path, pathType}. The Ingress API has no method match and no
  match of one path segment, so a path with an id is a Prefix (path
  elements). ingress-nginx writes an Exact path as "location =" and a
  Prefix /a as "location /a/" and "location = /a": an exact location and a
  longer prefix win over "/" in nginx.
*/}}
{{- define "ow.verifierApp.routes" -}}
{{- $login := "/v4/onboard/platform/verifier-app/login" -}}
{{- $verifications := "/v4/config/ows/verifier/verifications" -}}
{{- if eq . "gatewayAPI" -}}
{{- $segment := "^%s/[^/]+$" -}}
{{- toJson (list
  (dict "method" "GET" "type" "Exact" "value" "/.well-known/assetlinks.json")
  (dict "method" "GET" "type" "Exact" "value" "/.well-known/apple-app-site-association")
  (dict "method" "GET" "type" "RegularExpression" "value" (printf $segment $login))
  (dict "method" "POST" "type" "RegularExpression" "value" (printf $segment $login))
  (dict "method" "DELETE" "type" "Exact" "value" "/v4/onboard/platform/verifier-app/session")
  (dict "method" "GET" "type" "Exact" "value" "/v4/service/platform/organisation")
  (dict "method" "GET" "type" "Exact" "value" "/v4/config/ows/verifier/presentation-definitions")
  (dict "method" "POST" "type" "Exact" "value" $verifications)
  (dict "method" "GET" "type" "RegularExpression" "value" (printf $segment $verifications))) -}}
{{- else if eq . "ingress" -}}
{{- toJson (list
  (dict "path" "/.well-known/assetlinks.json" "pathType" "Exact")
  (dict "path" "/.well-known/apple-app-site-association" "pathType" "Exact")
  (dict "path" $login "pathType" "Prefix")
  (dict "path" "/v4/onboard/platform/verifier-app/session" "pathType" "Exact")
  (dict "path" "/v4/service/platform/organisation" "pathType" "Exact")
  (dict "path" "/v4/config/ows/verifier/presentation-definitions" "pathType" "Exact")
  (dict "path" $verifications "pathType" "Prefix")) -}}
{{- else -}}
{{- fail (printf "ow.verifierApp.routes: the exposure type %q has no routes" .) -}}
{{- end -}}
{{- end }}

{{/*
The log level of one component: <component>.logLevel, else
global.logLevel. One vocabulary for all components: debug, info, warn or
error (OpenBao also trace). Call with (list $ "<values key>"). Output: the
word of the chart; the wallet gets its own word from ow.logLevelUpper.
*/}}
{{- define "ow.logLevel" -}}
{{- $root := index . 0 -}}
{{- $key := index . 1 -}}
{{- $own := (index $root.Values $key).logLevel | default "" | toString -}}
{{- $level := $own | default ($root.Values.global.logLevel | default "info" | toString) -}}
{{- $words := list "debug" "info" "warn" "error" -}}
{{- if eq $key "openbao" -}}{{- $words = prepend $words "trace" -}}{{- end -}}
{{- if not (has $level $words) -}}
{{- fail (printf "%s %q is not a log level: use %s" (ternary (printf "%s.logLevel" $key) "global.logLevel" (ne $own "")) $level (join ", " $words)) -}}
{{- end -}}
{{- $level -}}
{{- end }}

{{/*
The log level of the wallet in its own words (Python): DEBUG, INFO,
WARNING or ERROR. Call with (list $ "<values key>").
*/}}
{{- define "ow.logLevelUpper" -}}
{{- get (dict "debug" "DEBUG" "info" "INFO" "warn" "WARNING" "error" "ERROR") (include "ow.logLevel" .) -}}
{{- end }}

{{/* Checksum annotation for a values block. Call with (list "<name>" <value>). */}}
{{- define "ow.checksum" -}}
checksum/{{ index . 0 }}: {{ index . 1 | toYaml | sha256sum }}
{{- end }}

{{/*
Security contexts of the components that run pods, for the notes: each
values path with its podSecurityContext and containerSecurityContext (an
empty Jobs value means the component's value). Call with the root context.
Output: JSON.
*/}}
{{- define "ow.securityContextsOfComponents" -}}
{{- $v := .Values -}}
{{- $out := dict -}}
{{- range $path, $values := dict "api" $v.api "gateway" $v.gateway "enterpriseDashboard" $v.enterpriseDashboard "organisationWallet" $v.organisationWallet "database" $v.database "nats" $v.nats "openbao" $v.openbao "redis" $v.redis -}}
{{- $_ := set $out $path (dict "pod" ($values.podSecurityContext | default dict) "container" ($values.containerSecurityContext | default dict)) -}}
{{- end -}}
{{- range $path, $values := dict "api" $v.api "organisationWallet" $v.organisationWallet -}}
{{- $jobs := $values.jobs | default dict -}}
{{- $_ := set $out (printf "%s.jobs" $path) (dict "pod" ($jobs.podSecurityContext | default $values.podSecurityContext | default dict) "container" ($jobs.containerSecurityContext | default $values.containerSecurityContext | default dict)) -}}
{{- end -}}
{{- toJson $out -}}
{{- end }}

{{/*
Keys of global.podSecurityContext and global.containerSecurityContext that
do not apply to a component, because the component's own security context
sets the same key (see ow.securityContext). Call with the root context.
Output: a JSON list of texts.
*/}}
{{- define "ow.securityContextShadowed" -}}
{{- $root := . -}}
{{- $components := include "ow.securityContextsOfComponents" $root | fromJson -}}
{{- $lines := list -}}
{{- range $kind := list "pod" "container" -}}
{{- $global := (index $root.Values.global (printf "%sSecurityContext" $kind)) | default dict -}}
{{- range $key := keys $global | sortAlpha -}}
{{- $where := list -}}
{{- range $path := keys $components | sortAlpha -}}
{{- if hasKey (index (index $components $path) $kind) $key -}}
{{- $where = append $where $path -}}
{{- end -}}
{{- end -}}
{{- if $where -}}
{{- $lines = append $lines (printf "global.%sSecurityContext.%s does not apply to %s: the %sSecurityContext of each sets %s" $kind $key (join ", " $where) $kind $key) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- toJson $lines -}}
{{- end }}

{{/*
Render guard: the chart never writes log files. In Kubernetes every process
logs to stdout and stderr; the kubelet rotates that container log
(containerLogMaxSize, containerLogMaxFiles) and your log agent collects it.
A log file in a pod has no reader, is lost with the pod, and a full volume
gets the pod evicted (a rotating log file defaults to 100 MB x 6 files).
Call with (list "<values key>" "<config key>" <path>). Output: nothing; the
render fails when the path is not empty.
*/}}
{{- define "ow.noLogFile" -}}
{{- $path := (index . 2) | default "" | toString -}}
{{- if $path -}}
{{- fail (printf "%s sets %s %q: the chart writes no log file in Kubernetes. Each process logs to stdout and stderr: the container log, which the kubelet rotates and your log agent collects. Remove %s from %s" (index . 0) (index . 1) $path (index . 1) (index . 0)) -}}
{{- end -}}
{{- end }}

{{/*
Bytes in a Kubernetes quantity, for example 64Mi, 1.5Gi, 500M or 1048576.
Call with the quantity. Output: the number of bytes (an integer).
*/}}
{{- define "ow.quantityBytes" -}}
{{- $text := toString . -}}
{{- if not (regexMatch "^[0-9]+(\\.[0-9]+)?(Ki|Mi|Gi|Ti|Pi|k|M|G|T|P)?$" $text) -}}
{{- fail (printf "%q is not a quantity such as 64Mi, 1Gi or 500M" $text) -}}
{{- end -}}
{{- $number := regexFind "^[0-9]+(\\.[0-9]+)?" $text -}}
{{- $unit := trimPrefix $number $text -}}
{{- $factor := get (dict "" 1 "k" 1000 "M" 1000000 "G" 1000000000 "T" 1000000000000 "P" 1000000000000000 "Ki" 1024 "Mi" 1048576 "Gi" 1073741824 "Ti" 1099511627776 "Pi" 1125899906842624) $unit -}}
{{- mulf (float64 $number) (float64 $factor) | ceil | int64 -}}
{{- end }}

{{/*
Rollout settings for the Deployment of an HTTP component
(docs/security-context.md, "The stop of a pod"): minReadySeconds and the
strategy from its values (default RollingUpdate, maxSurge 25 %,
maxUnavailable 0). Call with the component's values. Output at the
Deployment spec indentation.
*/}}
{{- define "ow.rollout" -}}
minReadySeconds: {{ .minReadySeconds | int }}
{{- with .strategy }}
strategy:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{/*
preStop of an HTTP component's container: the Kubernetes sleep action (1.30
or later; the image has no shell or sleep program). The pod keeps serving
for these seconds while Kubernetes removes it from the endpoints, Services
and proxies; then the container gets its stop signal. Call with the seconds
(1 or more). Output at the container indentation.
*/}}
{{- define "ow.preStopSleep" -}}
{{- if lt (. | int) 1 -}}
{{- fail (printf "a preStopSeconds of %v: give 1 or more seconds (the pod must serve on while Kubernetes removes it from the endpoints)" .) -}}
{{- end -}}
lifecycle:
  preStop:
    sleep:
      seconds: {{ . | int }}
{{- end }}
