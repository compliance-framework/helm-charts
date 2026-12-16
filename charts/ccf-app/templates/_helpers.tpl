{{/*
Expand the name of the chart.
*/}}
{{- define "ccf-app.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
If release name contains chart name it will be used as a full name.
*/}}
{{- define "ccf-app.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Create chart name and version as used by the chart label.
*/}}
{{- define "ccf-app.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels
*/}}
{{- define "ccf-app.labels" -}}
helm.sh/chart: {{ include "ccf-app.chart" . }}
{{ include "ccf-app.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- with .Values.commonLabels }}
{{ toYaml . }}
{{- end }}
{{- end }}

{{/*
Selector labels
*/}}
{{- define "ccf-app.selectorLabels" -}}
app.kubernetes.io/name: {{ include "ccf-app.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
Create the name of the service account to use
*/}}
{{- define "ccf-app.serviceAccountName" -}}
{{- if .Values.serviceAccount.create }}
{{- default (include "ccf-app.fullname" .) .Values.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.serviceAccount.name }}
{{- end }}
{{- end }}

{{/*
Return the database password secret name and key based on configuration.
This function centralizes the logic for determining which secret and key to use
for database password authentication across all containers and init containers.
*/}}
{{- define "ccf-app.databasePasswordSecret" -}}
{{- if .Values.database.local.enabled -}}
  {{- if eq (include "ccf-app.psqlPasswordSource" .) "existingSecret" -}}
    {{- .Values.database.local.existingSecret -}}
  {{- else -}}
    {{- printf "%s-psql" (include "ccf-app.fullname" .) -}}
  {{- end -}}
{{- else -}}
  {{- if .Values.database.external.existingSecret -}}
    {{- .Values.database.external.existingSecret -}}
  {{- else -}}
    {{- fail "database.local.enabled is false but database.external.existingSecret is not set" -}}
  {{- end -}}
{{- end -}}
{{- end -}}

{{/*
Return the database password secret key based on configuration.
*/}}
{{- define "ccf-app.databasePasswordKey" -}}
{{- if .Values.database.local.enabled -}}
  {{- print "POSTGRES_PASSWORD" -}}
{{- else -}}
  {{- print .Values.database.external.passwordKey -}}
{{- end -}}
{{- end -}}

{{/*
Resolve and validate JWT runtime configuration once for reuse across templates.
*/}}
{{- define "ccf-app.jwtRuntimeConfig" -}}
{{- $jwtValues := default (dict) .Values.api.jwt -}}
{{- $jwtExistingSecretValues := default (dict) $jwtValues.existingSecret -}}
{{- $jwtPublicKeyGenerationValues := default (dict) $jwtValues.publicKeyGeneration -}}
{{- $jwtGenerationInitContainerValues := default (dict) $jwtPublicKeyGenerationValues.initContainer -}}
{{- $jwtGenerationImageValues := default (dict) $jwtGenerationInitContainerValues.image -}}
{{- $jwtSource := default "" $jwtValues.source -}}
{{- if not $jwtSource -}}
{{- fail "api.jwt.source is not set. Set it to 'existingSecret' (with api.jwt.existingSecret.name), 'externalSecret' (External Secrets Operator generates the key), 'inMemory' (development only: a new key on every API start, single replica), or the deprecated 'generated' (a new key on every helm upgrade and GitOps sync)" -}}
{{- end -}}
{{- if not (has $jwtSource (list "existingSecret" "externalSecret" "inMemory" "generated")) -}}
{{- fail "api.jwt.source must be one of 'existingSecret', 'externalSecret', 'inMemory', or the deprecated 'generated'" -}}
{{- end -}}
{{- $jwtUseExistingSecret := eq $jwtSource "existingSecret" -}}
{{- if and $jwtUseExistingSecret (empty $jwtExistingSecretValues.name) -}}
{{- fail "api.jwt.existingSecret.name is required when api.jwt.source is 'existingSecret'" -}}
{{- end -}}
{{- $jwtPublicGenerationEnabledValue := ternary $jwtPublicKeyGenerationValues.enabled true (hasKey $jwtPublicKeyGenerationValues "enabled") -}}
{{- /* The public key is derived by the init container from the private key when the chart
does not get it from a Secret: generated, externalSecret, or existingSecret without a publicKey. */ -}}
{{- $jwtPublicFromSecret := and $jwtUseExistingSecret (not (empty $jwtExistingSecretValues.publicKey)) -}}
{{- $jwtPublicGenerationEnabled := and (ne $jwtSource "inMemory") (not $jwtPublicFromSecret) $jwtPublicGenerationEnabledValue -}}
{{- $jwtFileMountsEnabled := ne $jwtSource "inMemory" -}}
source: {{ $jwtSource | quote }}
inMemory: {{ eq $jwtSource "inMemory" }}
useExistingSecret: {{ $jwtUseExistingSecret }}
publicKeyFromSecret: {{ $jwtPublicFromSecret }}
existingSecretName: {{ default "" $jwtExistingSecretValues.name | quote }}
existingPrivateKey: {{ default "private_key.pem" $jwtExistingSecretValues.privateKey | quote }}
existingPublicKey: {{ default "public_key.pem" $jwtExistingSecretValues.publicKey | quote }}
publicGenerationEnabled: {{ $jwtPublicGenerationEnabled }}
fileMountsEnabled: {{ $jwtFileMountsEnabled }}
generationContainerName: {{ default "generate-public-key" $jwtGenerationInitContainerValues.name | quote }}
generationImageRepository: {{ default "alpine/openssl" $jwtGenerationImageValues.repository | quote }}
generationImageTag: {{ default "3.5.9" $jwtGenerationImageValues.tag | quote }}
generationImagePullPolicy: {{ default "IfNotPresent" $jwtGenerationImageValues.pullPolicy | quote }}
generationCommand:
{{- toYaml (default (list "openssl") $jwtGenerationInitContainerValues.command) | nindent 2 }}
generationArgs:
{{- toYaml (default (list "rsa" "-in" "/var/ccf/private_key/private_key.pem" "-pubout" "-out" "/var/ccf/public_key/public_key.pem") $jwtGenerationInitContainerValues.args) | nindent 2 }}
{{- end -}}

{{/*
Mount of the authz role-assignment file. Every container that runs the API binary needs it:
`migrate up` reconciles the file into the database, and a missing file removes every
config-owned grant (api internal/authz/reconcile.go).
*/}}
{{- define "ccf-app.apiAuthzVolumeMount" -}}
- mountPath: /etc/ccf/authz-roles.yaml
  name: api-authz-config
  subPath: authz-roles.yaml
  readOnly: true
{{- end }}

{{/*
checksum/* pod annotations for the API: a change to any API ConfigMap or the chart-managed
API config Secret rolls the API pods, so new settings (including authz-roles.yaml, which the
API reconciles only at boot) take effect. Only templates that render something are listed.
The JWT and initial-user secrets are left out: they are generated, and a fresh value on every
`helm template` would roll the pods on every GitOps sync.
*/}}
{{- define "ccf-app.apiChecksumAnnotations" -}}
{{- $files := dict
  "checksum/config" "/configmap_api.yaml"
  "checksum/authz" "/configmap_api_authz.yaml"
  "checksum/authz-policies" "/configmap_api_authz_policies.yaml"
  "checksum/sso" "/configmap_api_sso.yaml"
  "checksum/email" "/configmap_api_email.yaml"
  "checksum/slack" "/configmap_api_slack.yaml"
  "checksum/workflow" "/configmap_api_workflow.yaml"
  "checksum/secret-config" "/secrets_api_config.yaml" -}}
{{- $out := dict -}}
{{- range $key, $file := $files -}}
{{- $rendered := include (print $.Template.BasePath $file) $ -}}
{{- if trim $rendered -}}
{{- $_ := set $out $key ($rendered | sha256sum) -}}
{{- end -}}
{{- end -}}
{{- toYaml $out -}}
{{- end }}

{{/*
Writable /tmp for containers that run /api with a read-only root filesystem (JWT bootstrap
lock file, multipart uploads over 32 MiB).
*/}}
{{- define "ccf-app.apiTmpVolumeMount" -}}
- mountPath: /tmp
  name: tmp
{{- end }}

{{/*
Operator cedar policy directory. When the chart mounts the policies (authz.cedar.policies or
existingConfigMap) it defaults to /etc/ccf/cedar-policies; otherwise it is policyDir as given
(possibly empty: no operator policies).
*/}}
{{- define "ccf-app.cedarPolicyDir" -}}
{{- $cedar := default (dict) .Values.api.authz.cedar -}}
{{- if or $cedar.policies $cedar.existingConfigMap -}}
{{- default "/etc/ccf/cedar-policies" $cedar.policyDir -}}
{{- else -}}
{{- default "" $cedar.policyDir -}}
{{- end -}}
{{- end }}

{{/*
Name of the ConfigMap holding the operator cedar policies the chart mounts, or empty.
*/}}
{{- define "ccf-app.cedarPoliciesConfigMap" -}}
{{- $cedar := default (dict) .Values.api.authz.cedar -}}
{{- if and $cedar.policies $cedar.existingConfigMap -}}
{{- fail "api.authz.cedar: set either policies or existingConfigMap, not both" -}}
{{- end -}}
{{- if $cedar.existingConfigMap -}}
{{- $cedar.existingConfigMap -}}
{{- else if $cedar.policies -}}
{{- printf "%s-api-authz-policies" (include "ccf-app.fullname" .) -}}
{{- end -}}
{{- end }}

{{/*
First-class API settings (agents, worker, playback, artifacts, evidence and evidence batches,
SSP scope and templates, lineage cache, database pool, effectors) as an env map for the API
ConfigMap. Only set values are included, except CCF_STRICT_DISABLE_PUBLIC_AGENT_ENDPOINTS, which
defaults to "false". The effector settings are included only with api.effectors.enabled. A key
that api.extraConfig also sets is left to extraConfig, so existing installs that configured it
there render unchanged.
*/}}
{{- define "ccf-app.apiSettingsEnv" -}}
{{- $api := .Values.api -}}
{{- $agents := default (dict) $api.agents -}}
{{- $worker := default (dict) $api.worker -}}
{{- $playback := default (dict) $api.playback -}}
{{- $artifacts := default (dict) $api.artifacts -}}
{{- $evidence := default (dict) $api.evidence -}}
{{- $evidenceBatch := default (dict) $evidence.batch -}}
{{- $sspScope := default (dict) $api.sspScope -}}
{{- $sspTemplates := default (dict) $api.sspTemplates -}}
{{- $lineage := default (dict) $api.lineage -}}
{{- $dbPool := default (dict) $api.dbPool -}}
{{- $effectors := dict -}}
{{- if include "ccf-app.effectorsEnabled" . -}}
{{- $effectors = $api.effectors -}}
{{- end -}}
{{- $env := dict -}}
{{- if $effectors -}}
{{- $_ := set $env "CCF_EFFECTOR_SIGNING_KEY" (include "ccf-app.effectorSigningKeyPath" .) -}}
{{- if include "ccf-app.effectorSigningKeyNextKey" . -}}
{{- $_ := set $env "CCF_EFFECTOR_SIGNING_KEY_NEXT" (include "ccf-app.effectorSigningKeyNextPath" .) -}}
{{- end -}}
{{- end -}}
{{- $_ := set $env "CCF_STRICT_DISABLE_PUBLIC_AGENT_ENDPOINTS" (toString (default false $agents.strictDisablePublicEndpoints)) -}}
{{- $strings := dict
  "CCF_AGENT_INSTANCE_STALE_AFTER" $agents.instanceStaleAfter
  "CCF_AGENT_INSTANCE_RETENTION" $agents.instanceRetention
  "CCF_AGENT_INSTANCE_ONESHOT_RETENTION" $agents.oneShotInstanceRetention
  "CCF_AGENT_INSTANCE_PRUNE_SCHEDULE" $agents.instancePruneSchedule
  "CCF_PLAYBACK_TIMEOUT" $playback.timeout
  "CCF_EVIDENCE_REQUIRE_SUBJECT" $evidence.requireSubject
  "CCF_EVIDENCE_BATCH_RETENTION" $evidenceBatch.retention
  "CCF_EVIDENCE_BATCH_PRUNE_SCHEDULE" $evidenceBatch.pruneSchedule
  "CCF_SSP_SCOPE_AUTO_FILTERS_SCHEDULE" $sspScope.autoFiltersSchedule
  "CCF_SSP_TEMPLATE_DISCOVERY_SCHEDULE" $sspTemplates.discoverySchedule
  "CCF_SSP_TEMPLATE_STALE_AFTER" $sspTemplates.staleAfter
  "CCF_LINEAGE_CACHE_TTL" $lineage.cacheTtl
  "CCF_EFFECTOR_DELIVERY_TIMEOUT" $effectors.deliveryTimeout
  "CCF_EFFECTOR_UPDATE_DEBOUNCE" $effectors.updateDebounce -}}
{{- range $key, $val := $strings -}}
{{- if $val -}}
{{- $_ := set $env $key (toString $val) -}}
{{- end -}}
{{- end -}}
{{- $bools := dict
  "CCF_AGENT_INSTANCE_PRUNE_ENABLED" $agents.instancePruneEnabled
  "CCF_WORKER_ENABLED" $worker.enabled
  "CCF_PLAYBACK_ENABLED" $playback.enabled
  "CCF_MANUAL_EVIDENCE_REQUIRE_SUBJECT" $evidence.manualRequireSubject
  "CCF_EFFECTOR_ALLOW_INSECURE_WEBHOOKS" $effectors.allowInsecureWebhooks -}}
{{- range $key, $val := $bools -}}
{{- if not (kindIs "invalid" $val) -}}
{{- $_ := set $env $key (toString $val) -}}
{{- end -}}
{{- end -}}
{{- $ints := dict
  "CCF_AGENT_MAX_INSTANCES" $agents.maxInstances
  "CCF_PLAYBACK_MAX_BYTES" $playback.maxBytes
  "CCF_PLAYBACK_MAX_CONCURRENT" $playback.maxConcurrent
  "CCF_ARTIFACT_MAX_BYTES" $artifacts.maxBytes
  "CCF_ARTIFACT_MAX_CONCURRENT" $artifacts.maxConcurrent
  "CCF_EVIDENCE_BATCH_MAX_ITEMS" $evidenceBatch.maxItems
  "CCF_EVIDENCE_BATCH_CHUNK_SIZE" $evidenceBatch.chunkSize
  "CCF_EVIDENCE_BATCH_WORKERS" $evidenceBatch.workers
  "CCF_LINEAGE_CACHE_MAX_ENTRIES" $lineage.cacheMaxEntries
  "CCF_DB_MAX_OPEN_CONNS" $dbPool.maxOpenConns
  "CCF_DB_MAX_IDLE_CONNS" $dbPool.maxIdleConns
  "CCF_EFFECTOR_CEL_COST_LIMIT" $effectors.celCostLimit
  "CCF_EFFECTOR_RULES_WORKERS" $effectors.rulesWorkers
  "CCF_EFFECTOR_BACKFILL_WORKERS" $effectors.backfillWorkers
  "CCF_EFFECTOR_DELIVERY_WORKERS" $effectors.deliveryWorkers -}}
{{- range $key, $val := $ints -}}
{{- if not (kindIs "invalid" $val) -}}
{{- $_ := set $env $key (toString (int64 $val)) -}}
{{- end -}}
{{- end -}}
{{- range $key, $_ := (default (dict) $api.extraConfig) -}}
{{- $_ := unset $env $key -}}
{{- end -}}
{{- toYaml $env -}}
{{- end }}

{{/*
Effectors (api.effectors). "true" when enabled, else empty.
*/}}
{{- define "ccf-app.effectorsEnabled" -}}
{{- $effectors := default (dict) .Values.api.effectors -}}
{{- if and .Values.api.enabled $effectors.enabled -}}true{{- end -}}
{{- end -}}

{{/*
Where the effector signing key comes from: existingSecret or externalSecret.
*/}}
{{- define "ccf-app.effectorSigningKeySource" -}}
{{- $signingKey := default (dict) (default (dict) .Values.api.effectors).signingKey -}}
{{- default "existingSecret" $signingKey.source -}}
{{- end -}}

{{/*
Name of the Secret the effector signing key is mounted from.
*/}}
{{- define "ccf-app.effectorSigningKeySecret" -}}
{{- if eq (include "ccf-app.effectorSigningKeySource" .) "externalSecret" -}}
{{- printf "%s-effector-signing-key" (include "ccf-app.fullname" .) -}}
{{- else -}}
{{- (default (dict) .Values.api.effectors.signingKey.existingSecret).name -}}
{{- end -}}
{{- end -}}

{{/*
Key of the current signing key in that Secret (externalSecret writes signing_key.pem).
*/}}
{{- define "ccf-app.effectorSigningKeyKey" -}}
{{- if eq (include "ccf-app.effectorSigningKeySource" .) "externalSecret" -}}
signing_key.pem
{{- else -}}
{{- default "signing_key.pem" (default (dict) .Values.api.effectors.signingKey.existingSecret).key -}}
{{- end -}}
{{- end -}}

{{/*
Key of the next signing key (rotation) in that Secret, or empty. existingSecret only.
*/}}
{{- define "ccf-app.effectorSigningKeyNextKey" -}}
{{- if eq (include "ccf-app.effectorSigningKeySource" .) "existingSecret" -}}
{{- (default (dict) .Values.api.effectors.signingKey.existingSecret).nextKey -}}
{{- end -}}
{{- end -}}

{{- define "ccf-app.effectorSigningKeyPath" -}}/var/ccf/effector/signing_key.pem{{- end -}}
{{- define "ccf-app.effectorSigningKeyNextPath" -}}/var/ccf/effector/signing_key_next.pem{{- end -}}

{{/*
Fails the render on an effector or database pool configuration the API would refuse, or one
where rule writes could never work.
*/}}
{{- define "ccf-app.validateEffectors" -}}
{{- $api := .Values.api -}}
{{- $dbPool := default (dict) $api.dbPool -}}
{{- if not (kindIs "invalid" $dbPool.maxIdleConns) -}}
{{- $open := 50 -}}
{{- if not (kindIs "invalid" $dbPool.maxOpenConns) -}}{{- $open = int64 $dbPool.maxOpenConns -}}{{- end -}}
{{- if gt (int64 $dbPool.maxIdleConns) (int64 $open) -}}
{{- fail (printf "api.dbPool.maxIdleConns (%v) must not be above api.dbPool.maxOpenConns (%v, the API default when unset): the API refuses to start" $dbPool.maxIdleConns $open) -}}
{{- end -}}
{{- end -}}
{{- if include "ccf-app.effectorsEnabled" . -}}
{{- $worker := default (dict) $api.worker -}}
{{- if and (kindIs "bool" $worker.enabled) (not $worker.enabled) -}}
{{- fail "api.effectors.enabled needs the worker: the rule engine runs on it, and without it every rule write answers 503. Unset api.worker.enabled or set it to true" -}}
{{- end -}}
{{- $source := include "ccf-app.effectorSigningKeySource" . -}}
{{- if not (has $source (list "existingSecret" "externalSecret")) -}}
{{- fail (printf "api.effectors.signingKey.source must be existingSecret or externalSecret, got %q" $source) -}}
{{- end -}}
{{- if and (eq $source "existingSecret") (not (include "ccf-app.effectorSigningKeySecret" .)) -}}
{{- fail "api.effectors.enabled needs an Ed25519 signing key: set api.effectors.signingKey.existingSecret.name to a Secret holding one (openssl genpkey -algorithm ed25519 -out signing_key.pem; kubectl create secret generic ccf-effector-signing-key --from-file=signing_key.pem), or use api.effectors.signingKey.source=externalSecret" -}}
{{- end -}}
{{- if and (eq $source "externalSecret") (default (dict) .Values.api.effectors.signingKey.existingSecret).nextKey -}}
{{- fail "api.effectors.signingKey.existingSecret.nextKey only applies to source existingSecret: the externalSecret key is created once and never rotated. To rotate, move the key to a Secret of your own (source existingSecret) and set nextKey there" -}}
{{- end -}}
{{- $nextKey := include "ccf-app.effectorSigningKeyNextKey" . -}}
{{- if and $nextKey (eq $nextKey (include "ccf-app.effectorSigningKeyKey" .)) -}}
{{- fail "api.effectors.signingKey.existingSecret.nextKey must name a different key than existingSecret.key" -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
"true" when the rule engine's rules and backfill workers (plus the sweep) could take the whole
database pool of a replica, with the API defaults for unset values; the API only logs a warning.
*/}}
{{- define "ccf-app.effectorsPoolWarning" -}}
{{- if include "ccf-app.effectorsEnabled" . -}}
{{- $effectors := .Values.api.effectors -}}
{{- $dbPool := default (dict) .Values.api.dbPool -}}
{{- $open := 50 -}}
{{- if not (kindIs "invalid" $dbPool.maxOpenConns) -}}{{- $open = int64 $dbPool.maxOpenConns -}}{{- end -}}
{{- $rules := 20 -}}
{{- if not (kindIs "invalid" $effectors.rulesWorkers) -}}{{- $rules = int64 $effectors.rulesWorkers -}}{{- end -}}
{{- $backfill := 2 -}}
{{- if not (kindIs "invalid" $effectors.backfillWorkers) -}}{{- $backfill = int64 $effectors.backfillWorkers -}}{{- end -}}
{{- if ge (add $rules $backfill 1) (int64 $open) -}}true{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Return the base selector labels for a component.
*/}}
{{- define "ccf-app.componentBaseLabels" -}}
{{- $root := index . "root" -}}
{{- $name := index . "name" -}}
{{ include "ccf-app.selectorLabels" $root }}
app.kubernetes.io/component: {{ printf "%s-%s" (include "ccf-app.name" $root) $name }}
{{- end }}

{{/*
Merge helper for component metadata labels.
*/}}
{{- define "ccf-app.componentMetadataLabels" -}}
{{- $root := index . "root" -}}
{{- $name := index . "name" -}}
{{- $component := index . "component" -}}
{{- $labels := merge (dict) (include "ccf-app.componentBaseLabels" (dict "root" $root "name" $name) | fromYaml) -}}
{{- $labels = merge $labels (default (dict) $root.Values.commonLabels) -}}
{{- $labels = merge $labels (default (dict) (index $component "labels")) -}}
{{- toYaml $labels -}}
{{- end }}

{{/*
Merge helper for component pod template labels.
*/}}
{{- define "ccf-app.componentPodLabels" -}}
{{- $root := index . "root" -}}
{{- $name := index . "name" -}}
{{- $component := index . "component" -}}
{{- $labels := merge (dict) (include "ccf-app.componentBaseLabels" (dict "root" $root "name" $name) | fromYaml) -}}
{{- $labels = merge $labels (default (dict) $root.Values.commonLabels) -}}
{{- $labels = merge $labels (default (dict) $root.Values.podLabels) -}}
{{- $labels = merge $labels (default (dict) (index $component "podLabels")) -}}
{{- toYaml $labels -}}
{{- end }}

{{/*
Merge helper for component service labels.
*/}}
{{- define "ccf-app.componentServiceLabels" -}}
{{- $root := index . "root" -}}
{{- $name := index . "name" -}}
{{- $component := index . "component" -}}
{{- $labels := merge (dict) (include "ccf-app.componentBaseLabels" (dict "root" $root "name" $name) | fromYaml) -}}
{{- $labels = merge $labels (default (dict) $root.Values.commonLabels) -}}
{{- if and $component (index $component "service") -}}
{{- $labels = merge $labels (default (dict) (index (index $component "service") "labels")) -}}
{{- end -}}
{{- toYaml $labels -}}
{{- end }}

{{/*
webBaseUrl and URL/ingress helper functions
*/}}

{{- define "ccf-app.webBaseUrl" -}}
{{- $baseUrl := default "" .Values.webBaseUrl | trimSuffix "/" -}}
{{- if and $baseUrl (not (regexMatch "^https?://" $baseUrl)) -}}
{{- fail "webBaseUrl must be an absolute HTTP(S) URL (e.g., https://example.com) when non-empty" -}}
{{- end -}}
{{- $baseUrl -}}
{{- end -}}

{{- define "ccf-app.webBaseHost" -}}
{{- $base := include "ccf-app.webBaseUrl" . -}}
{{- include "ccf-app.urlHost" $base -}}
{{- end -}}

{{- define "ccf-app.apiWebBaseUrl" -}}
{{- $apiBaseUrl := default (include "ccf-app.webBaseUrl" .) .Values.api.webBaseUrl | trimSuffix "/" -}}
{{- if and $apiBaseUrl (not (regexMatch "^https?://" $apiBaseUrl)) -}}
{{- fail "api.webBaseUrl must be an absolute HTTP(S) URL (e.g., https://example.com) when non-empty" -}}
{{- end -}}
{{- $apiBaseUrl -}}
{{- end -}}

{{- define "ccf-app.apiCorsOrigins" -}}
{{- if .Values.api.corsOrigins -}}
{{- join "," .Values.api.corsOrigins -}}
{{- else -}}
{{- default "http://localhost:3000" (include "ccf-app.urlOrigin" (include "ccf-app.apiWebBaseUrl" .)) -}}
{{- end -}}
{{- end -}}

{{- define "ccf-app.urlOrigin" -}}
{{- $url := . | trimSuffix "/" -}}
{{- regexReplaceAll "^([^?#]*://[^/?#]*).*$" $url "${1}" -}}
{{- end -}}

{{- define "ccf-app.urlHost" -}}
{{- $withoutScheme := regexReplaceAll "^[A-Za-z][A-Za-z0-9+.-]*://" . "" -}}
{{- $hostPort := regexReplaceAll "[/?#].*$" $withoutScheme "" -}}
{{- regexReplaceAll ":[0-9]+$" $hostPort "" -}}
{{- end -}}

{{- define "ccf-app.urlPath" -}}
{{- $withoutScheme := regexReplaceAll "^[A-Za-z][A-Za-z0-9+.-]*://[^/]*" . "" -}}
{{- $path := regexReplaceAll "[?#].*$" $withoutScheme "" | trimSuffix "/" -}}
{{- if and $path (ne $path "/") -}}
{{- $path -}}
{{- end -}}
{{- end -}}

{{- define "ccf-app.apiIngressDefaultPath" -}}
{{- printf "%s/api/" (include "ccf-app.urlPath" (include "ccf-app.apiWebBaseUrl" .)) -}}
{{- end -}}

{{- define "ccf-app.uiIngressDefaultPath" -}}
{{- default "/" (include "ccf-app.urlPath" (include "ccf-app.webBaseUrl" .)) -}}
{{- end -}}

{{- define "ccf-app.dexIngressDefaultPath" -}}
{{- default "/" (include "ccf-app.urlPath" (include "ccf-app.dexIssuerUrl" .)) -}}
{{- end -}}

{{- define "ccf-app.apiSSOBaseUrl" -}}
{{- default (include "ccf-app.apiWebBaseUrl" .) .Values.api.sso.baseUrl | trimSuffix "/" -}}
{{- end -}}

{{- define "ccf-app.apiSSOCallbackUrl" -}}
{{- $url := default (printf "%s/api/auth/sso/callback" (include "ccf-app.apiWebBaseUrl" .)) .Values.api.sso.callbackUrl | trimSuffix "/" -}}
{{- if not (regexMatch "^https?://" $url) -}}
{{- fail "api.sso.callbackUrl, api.webBaseUrl, or webBaseUrl must resolve to an absolute HTTP(S) URL when SSO or Dex is enabled" -}}
{{- end -}}
{{- $url -}}
{{- end -}}

{{/*
ccf-app.apiSSOPublicClient: "true" when an api.sso.providers entry is a public OIDC client
(publicClient: true), else "". A public client has no client secret, so the chart renders no
CLIENT_SECRET env var or secret key for it. Like the API's own validation, it fails when
publicClient is not a boolean (or the string "true"/"false"), and when a public client also
sets clientSecret or uses a protocol other than oidc (compared trimmed and lowercased; empty
means oidc).
Call with (dict "key" $key "provider" $val).
*/}}
{{- define "ccf-app.apiSSOPublicClient" -}}
{{- $p := .provider -}}
{{- $public := "" -}}
{{- if not (kindIs "invalid" $p.publicClient) -}}
{{- $public = toString $p.publicClient -}}
{{- if not (or (kindIs "bool" $p.publicClient) (and (kindIs "string" $p.publicClient) (has $public (list "true" "false")))) -}}
{{- fail (printf "api.sso.providers.%s: publicClient must be true or false, got %q" .key $public) -}}
{{- end -}}
{{- end -}}
{{- if eq $public "true" -}}
{{- if $p.clientSecret -}}
{{- fail (printf "api.sso.providers.%s: publicClient is true but clientSecret is set; a public client has no client secret, so remove clientSecret or set publicClient: false" .key) -}}
{{- end -}}
{{- $protocol := default "" $p.protocol | toString | trim | lower -}}
{{- if not (has $protocol (list "" "oidc")) -}}
{{- fail (printf "api.sso.providers.%s: publicClient requires protocol oidc, got %q" .key $protocol) -}}
{{- end -}}
true
{{- end -}}
{{- end -}}

{{- define "ccf-app.apiSlackRedirectUrl" -}}
{{- $apiWebBaseUrl := include "ccf-app.apiWebBaseUrl" . -}}
{{- if .Values.api.slack.redirectUrl -}}
{{- .Values.api.slack.redirectUrl | trimSuffix "/" -}}
{{- else if $apiWebBaseUrl -}}
{{- printf "%s/api/auth/slack/link/callback" $apiWebBaseUrl -}}
{{- end -}}
{{- end -}}

{{- define "ccf-app.uiApiUrl" -}}
{{- default (include "ccf-app.webBaseUrl" .) .Values.ui.apiUrl | trimSuffix "/" -}}
{{- end -}}

{{- define "ccf-app.dexIssuerUrl" -}}
{{- $url := default (printf "%s/dex" (include "ccf-app.webBaseUrl" .)) .Values.dex.issuerUrl | trimSuffix "/" -}}
{{- if not (regexMatch "^https?://" $url) -}}
{{- fail "dex.issuerUrl or webBaseUrl must resolve to an absolute HTTP(S) URL when dex.enabled is true" -}}
{{- end -}}
{{- $url -}}
{{- end -}}

{{- define "ccf-app.dexWellKnownUrl" -}}
{{- if not .Values.dex.service.enabled -}}
{{- fail "dex.service.enabled must be true when dex.enabled is true" -}}
{{- end -}}
{{- $issuerUrl := include "ccf-app.dexIssuerUrl" . -}}
{{- $issuerPath := regexReplaceAll "^[A-Za-z][A-Za-z0-9+.-]*://[^/]*" $issuerUrl "" | trimSuffix "/" -}}
{{- printf "http://%s-dex:%v%s/.well-known/openid-configuration" (include "ccf-app.fullname" .) .Values.dex.service.port $issuerPath -}}
{{- end -}}

{{- define "ccf-app.dexSSOProviderName" -}}
{{- $name := required "dex.sso.name is required when dex.enabled is true" .Values.dex.sso.name -}}
{{- if not (regexMatch "^[A-Za-z_][A-Za-z0-9_]*$" $name) -}}
{{- fail "dex.sso.name must contain only letters, numbers, and underscores, and must not start with a number" -}}
{{- end -}}
{{- $name -}}
{{- end -}}

{{- define "ccf-app.dexSSOProviderEnvPrefix" -}}
{{- include "ccf-app.dexSSOProviderName" . | upper -}}
{{- end -}}

{{- define "ccf-app.dexClientSecretName" -}}
{{- if eq (include "ccf-app.dexClientSecretSource" .) "existingSecret" -}}
{{- .Values.dex.clientSecret.existingSecret -}}
{{- else -}}
{{- printf "%s-dex" (include "ccf-app.fullname" .) -}}
{{- end -}}
{{- end -}}

{{- define "ccf-app.dexClientSecretKey" -}}
{{- default "CCF_SSO_PROVIDERS_DEX_CLIENT_SECRET" .Values.dex.clientSecret.secretKey -}}
{{- end -}}

{{- define "ccf-app.dexClientSecretEnvName" -}}
{{- default "CCF_SSO_PROVIDERS_DEX_CLIENT_SECRET" .Values.dex.clientSecret.envName -}}
{{- end -}}
