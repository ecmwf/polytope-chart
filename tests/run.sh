#!/usr/bin/env bash
set -euo pipefail

CHART_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
FIXTURES="$CHART_DIR/tests/fixtures"
TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT

COMMON=(
	--set polytope.site=tst
	--set polytope.env=dev
	--set nats.enabled=false
	--set bobs.enabled=false
	--set auth-o-tron.enabled=false
)

fail() {
	printf 'FAIL: %s\n' "$*" >&2
	exit 1
}

assert_contains() {
	local file=$1 expected=$2
	grep -Fq -- "$expected" "$file" || fail "expected '$expected' in $file"
}

assert_not_contains() {
	local file=$1 unexpected=$2
	if grep -Fq -- "$unexpected" "$file"; then
		fail "did not expect '$unexpected' in $file"
	fi
}

expect_failure() {
	local expected=$1
	shift
	local output
	if output=$(helm template test "$CHART_DIR" "${COMMON[@]}" "$@" 2>&1); then
		fail "helm template unexpectedly succeeded (wanted: $expected)"
	fi
	grep -Fq -- "$expected" <<<"$output" || fail "failure did not contain '$expected': $output"
}

runtime="$TMP_DIR/runtime.yaml"
helm template test "$CHART_DIR" "${COMMON[@]}" -f "$FIXTURES/runtime.yaml" >"$runtime"

# Frontend default and configurable frontend/worker/pool Rust logging.
assert_contains "$runtime" 'image: "frontend:2.0.0"'
assert_contains "$runtime" 'completed_redirect_ttl_secs: 600'
assert_contains "$runtime" 'value: "debug"'
assert_contains "$runtime" 'value: "warn"'
assert_contains "$runtime" 'value: "trace"'

# Worker pools pass through pod scheduling and DNS settings.
assert_contains "$runtime" 'example.test/pool: dedicated'
assert_contains "$runtime" 'key: dedicated'
assert_contains "$runtime" 'key: example.test/fast'
assert_contains "$runtime" 'topologyKey: kubernetes.io/hostname'
assert_contains "$runtime" 'whenUnsatisfiable: ScheduleAnyway'
assert_contains "$runtime" 'priorityClassName: "example-workers"'
assert_contains "$runtime" '- example.test'

# Pools without them render no scheduling or DNS fields.
unscheduled="$TMP_DIR/unscheduled.yaml"
helm template test "$CHART_DIR" "${COMMON[@]}" -f "$FIXTURES/runtime.yaml" \
	--show-only templates/worker-pool.yaml |
	awk '/^---/ { if (doc !~ /worker-scheduled/) printf "%s", doc; doc = "" }
		{ doc = doc $0 "\n" }
		END { if (doc !~ /worker-scheduled/) printf "%s", doc }' >"$unscheduled"
assert_contains "$unscheduled" 'name: test-worker-empty-cache'
assert_not_contains "$unscheduled" 'name: test-worker-scheduled'
for field in nodeSelector: tolerations: affinity: topologySpreadConstraints: priorityClassName: dnsConfig:; do
	assert_not_contains "$unscheduled" "$field"
done

# Internal-poll permission is separate from frontend Service membership.
frontend_deployment="$TMP_DIR/frontend-deployment.yaml"
helm template test "$CHART_DIR" "${COMMON[@]}" -f "$FIXTURES/runtime.yaml" \
  --show-only templates/frontend-deployment.yaml >"$frontend_deployment"
assert_contains "$frontend_deployment" 'polytope.ecmwf.int/internal-poll-client: "true"'

frontend_networkpolicy="$TMP_DIR/frontend-networkpolicy.yaml"
helm template test "$CHART_DIR" "${COMMON[@]}" -f "$FIXTURES/runtime.yaml" \
  --show-only templates/frontend-networkpolicy.yaml >"$frontend_networkpolicy"
assert_contains "$frontend_networkpolicy" 'polytope.ecmwf.int/internal-poll-client: "true"'

frontend_service="$TMP_DIR/frontend-service.yaml"
helm template test "$CHART_DIR" "${COMMON[@]}" -f "$FIXTURES/runtime.yaml" \
  --show-only templates/frontend-service.yaml >"$frontend_service"
assert_not_contains "$frontend_service" 'polytope.ecmwf.int/internal-poll-client'

# Community ingress uses the controller-defined EODAG-aware map; NGINX Inc keeps
# the portable Authorization/client-address hash key.
community_ingress="$TMP_DIR/community-ingress.yaml"
helm template test "$CHART_DIR" "${COMMON[@]}" \
  --set global.ingress.controller=nginx-community \
  --set ingress.enabled=true --set ingress.domain=example.test >"$community_ingress"
assert_contains "$community_ingress" 'nginx.ingress.kubernetes.io/upstream-hash-by: $polytope_frontend_hash_key'

inc_ingress="$TMP_DIR/inc-ingress.yaml"
helm template test "$CHART_DIR" "${COMMON[@]}" \
  --set global.ingress.controller=nginx-inc \
  --set ingress.enabled=true --set ingress.domain=example.test >"$inc_ingress"
assert_contains "$inc_ingress" 'nginx.org/lb-method: "hash $http_authorization$proxy_protocol_addr consistent"'
assert_not_contains "$inc_ingress" '$polytope_frontend_hash_key'

# Traefik renders one plain Ingress without NGINX annotations; the host comes
# from global.ingress when its domain is set.
traefik_ingress="$TMP_DIR/traefik-ingress.yaml"
helm template test "$CHART_DIR" "${COMMON[@]}" --show-only templates/ingress.yaml \
  --set global.ingress.controller=traefik \
  --set global.ingress.hostPrefix=polytope --set global.ingress.domain=example.com \
  --set ingress.enabled=true --set ingress.className=traefik \
  --set ingress.domain=example.test \
  --set 'ingress.annotations.nginx\.org/client-max-body-size=0' \
  --set 'ingress.annotations.cert-manager\.io/cluster-issuer=letsencrypt' >"$traefik_ingress"
[[ $(grep -c '^kind: Ingress' "$traefik_ingress") == 1 ]] || fail "expected one Traefik Ingress"
assert_contains "$traefik_ingress" 'host: "polytope.example.com"'
assert_contains "$traefik_ingress" 'cert-manager.io/cluster-issuer: letsencrypt'
assert_contains "$traefik_ingress" 'secretName: polytope-example-com-tls'
assert_not_contains "$traefik_ingress" 'nginx'
assert_not_contains "$traefik_ingress" 'example.test'

# global.ingress.domain alone is enough to render the Ingress.
global_host="$TMP_DIR/global-host.yaml"
helm template test "$CHART_DIR" "${COMMON[@]}" --show-only templates/ingress.yaml \
  --set global.ingress.controller=nginx-community \
  --set global.ingress.hostPrefix=polytope --set global.ingress.domain=example.com \
  --set ingress.enabled=true >"$global_host"
assert_contains "$global_host" 'host: "polytope.example.com"'
expect_failure 'global.ingress.hostPrefix must be set with global.ingress.domain' \
  --set global.ingress.domain=example.com --set ingress.enabled=true

digest="$TMP_DIR/digest.yaml"
helm template test "$CHART_DIR" "${COMMON[@]}" -f "$FIXTURES/runtime.yaml" \
	--set-string frontend.image.digest=sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa \
	--set-string workerPools.empty-cache.image.digest=sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb \
	>"$digest"
assert_contains "$digest" 'image: "frontend@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"'
assert_contains "$digest" 'image: "example/worker@sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"'

# Bounded emptyDir, explicit hostPath, and the one-release cacheDir bridge.
assert_contains "$runtime" 'mountPath: "/cache/empty"'
assert_contains "$runtime" 'sizeLimit: "10Gi"'
assert_contains "$runtime" 'path: "/var/lib/polytope/cache"'
assert_contains "$runtime" 'type: Directory'
assert_contains "$runtime" 'path: "/var/lib/polytope/legacy-cache"'
assert_contains "$runtime" 'type: DirectoryOrCreate'
assert_not_contains "$runtime" 'worker-optional-tuning'

# A MARS ConfigMap input must contribute to the worker pod checksum.
checksum_before=$(grep -F 'checksum/worker-config:' "$runtime")
changed="$TMP_DIR/runtime-changed.yaml"
helm template test "$CHART_DIR" "${COMMON[@]}" -f "$FIXTURES/runtime.yaml" \
	--set-string 'workerPools.empty-cache.marsConfig.databases[0].name=second' >"$changed"
checksum_after=$(grep -F 'checksum/worker-config:' "$changed")
[[ "$checksum_before" != "$checksum_after" ]] || fail 'marsConfig did not change the worker checksum'
assert_contains "$runtime" 'verbs: ["create", "get", "delete", "patch"]'

# Missing pools fail consistently in both worker resource templates; override-only skips.
expect_failure 'workerPools.malformed.pool is required unless overrideOnly is true' \
	-f "$FIXTURES/missing-pool.yaml" --show-only templates/worker-pool.yaml
expect_failure 'workerPools.malformed.pool is required unless overrideOnly is true' \
	-f "$FIXTURES/missing-pool.yaml" --show-only templates/worker-configmaps.yaml
expect_failure 'workerPools.untagged.image.tag or image.digest is required for a rendered worker' \
	-f "$FIXTURES/missing-tag.yaml"
expect_failure 'workerPools.conflict.cache must configure exactly one of hostPath or emptyDir' \
	-f "$FIXTURES/cache-conflict.yaml"
expect_failure 'workerPools.host-cache.cache and deprecated cacheDir cannot both be set' \
	-f "$FIXTURES/runtime.yaml" --set-string workerPools.host-cache.cacheDir=/legacy
expect_failure 'image.tag or image.digest is required; Chart.AppVersion is not an image fallback' \
	-f "$FIXTURES/frontend-missing-tag.yaml"

# Explicit schedule state is authoritative; null/omitted retains legacy truthy maps.
schedule_enabled="$TMP_DIR/schedule-enabled.yaml"
helm template test "$CHART_DIR" "${COMMON[@]}" -f "$FIXTURES/schedule-enabled.yaml" >"$schedule_enabled"
assert_contains "$schedule_enabled" 'name: fetch-schedule'
assert_contains "$schedule_enabled" 'name: schedule-ssh'
assert_contains "$schedule_enabled" 'secretName: schedule-test-key'
assert_contains "$schedule_enabled" 'path: /etc/polytope/schedule.xml'

schedule_disabled="$TMP_DIR/schedule-disabled.yaml"
helm template test "$CHART_DIR" "${COMMON[@]}" -f "$FIXTURES/schedule-disabled.yaml" >"$schedule_disabled"
assert_not_contains "$schedule_disabled" 'name: fetch-schedule'
assert_not_contains "$schedule_disabled" 'name: schedule-ssh'
assert_not_contains "$schedule_disabled" '/etc/polytope/schedule.xml'

schedule_legacy="$TMP_DIR/schedule-legacy.yaml"
helm template test "$CHART_DIR" "${COMMON[@]}" -f "$FIXTURES/schedule-legacy-null.yaml" >"$schedule_legacy"
assert_contains "$schedule_legacy" 'name: fetch-schedule'

expect_failure 'schedule.repo is required when schedule is enabled' \
	-f "$FIXTURES/schedule-invalid.yaml"

schedule_token="$TMP_DIR/schedule-token.yaml"
helm template test "$CHART_DIR" "${COMMON[@]}" -f "$FIXTURES/schedule-token.yaml" >"$schedule_token"
assert_contains "$schedule_token" 'name: fetch-schedule'
assert_contains "$schedule_token" 'name: SCHEDULE_TOKEN'
assert_contains "$schedule_token" 'name: "schedule-test-token"'
assert_contains "$schedule_token" 'key: token'
assert_contains "$schedule_token" 'http.https://github.com/.extraheader'
assert_not_contains "$schedule_token" 'name: schedule-ssh'
assert_not_contains "$schedule_token" 'ssh-keyscan'
assert_contains "$schedule_enabled" 'ssh-keyscan'
assert_not_contains "$schedule_enabled" 'SCHEDULE_TOKEN'

expect_failure 'schedule.sshSecretName, schedule.tokenSecretName and schedule.content are mutually exclusive' \
	-f "$FIXTURES/schedule-both.yaml"
expect_failure 'schedule.sshSecretName, schedule.tokenSecretName and schedule.content are mutually exclusive' \
	-f "$FIXTURES/schedule-content-and-token.yaml"

schedule_content="$TMP_DIR/schedule-content.yaml"
helm template test "$CHART_DIR" "${COMMON[@]}" -f "$FIXTURES/schedule-content.yaml" >"$schedule_content"
assert_contains "$schedule_content" 'name: test-schedule'
assert_contains "$schedule_content" 'schedule.xml: "\u003cschedule\u003e\u003crelease id=\"demo\"/\u003e\u003c/schedule\u003e\n"'
assert_contains "$schedule_content" 'checksum/schedule:'
assert_contains "$schedule_content" 'path: /etc/polytope/schedule.xml'
assert_not_contains "$schedule_content" 'name: fetch-schedule'
assert_not_contains "$schedule_content" 'name: schedule-ssh'
assert_not_contains "$schedule_content" 'SCHEDULE_TOKEN'
assert_not_contains "$schedule_disabled" 'checksum/schedule:'
assert_not_contains "$schedule_enabled" 'name: test-schedule'
expect_failure 'one of schedule.sshSecretName, schedule.tokenSecretName or schedule.content is required when schedule is enabled' \
	-f "$FIXTURES/schedule-no-credential.yaml"

# Frontend auth timeout stays above auth-o-tron's provider timeout unless overridden.
auth_timeout="$TMP_DIR/auth-timeout.yaml"
helm template test "$CHART_DIR" "${COMMON[@]}" -f "$FIXTURES/runtime.yaml" \
	--set auth-o-tron.enabled=true --set auth-o-tron.config.auth.timeout_in_ms=3000 >"$auth_timeout"
assert_contains "$auth_timeout" 'timeout_ms: 4000'
auth_timeout_override="$TMP_DIR/auth-timeout-override.yaml"
helm template test "$CHART_DIR" "${COMMON[@]}" -f "$FIXTURES/runtime.yaml" \
	--set auth-o-tron.enabled=true --set auth-o-tron.config.auth.timeout_in_ms=3000 \
	--set authentication.timeout_ms=2500 >"$auth_timeout_override"
assert_contains "$auth_timeout_override" 'timeout_ms: 2500'

# Feature-extraction pools get limits.memory_budget_bytes from their memory limit.
show_configmap() {
	helm template test "$CHART_DIR" "${COMMON[@]}" -f "$FIXTURES/fe-memory-budget.yaml" "$@" \
		--show-only templates/worker-configmaps.yaml
}
fe_budget="$TMP_DIR/fe-budget.yaml"
show_configmap >"$fe_budget"
fe_config() {
	awk -v name="test-worker-$1-config" '
		/^  name: / { inside = ($2 == name) }
		inside { print }
	' "$fe_budget"
}
fe_config fe >"$TMP_DIR/fe.yaml"
assert_contains "$TMP_DIR/fe.yaml" 'memory_budget_bytes: 1610612736'
assert_contains "$TMP_DIR/fe.yaml" 'max_polygon_points: 3600'
fe_config fe-mebibytes >"$TMP_DIR/fe-mebibytes.yaml"
assert_contains "$TMP_DIR/fe-mebibytes.yaml" 'memory_budget_bytes: 805306368'
fe_config fe-explicit >"$TMP_DIR/fe-explicit.yaml"
assert_contains "$TMP_DIR/fe-explicit.yaml" 'memory_budget_bytes: 12345'
fe_config fe-unlimited >"$TMP_DIR/fe-unlimited.yaml"
assert_contains "$TMP_DIR/fe-unlimited.yaml" 'type: polytope'
assert_not_contains "$TMP_DIR/fe-unlimited.yaml" 'memory_budget_bytes'
fe_config mars >"$TMP_DIR/fe-mars.yaml"
assert_contains "$TMP_DIR/fe-mars.yaml" 'delivery_type: inline'
assert_not_contains "$TMP_DIR/fe-mars.yaml" 'memory_budget_bytes'

fe_quarter="$TMP_DIR/fe-quarter.yaml"
show_configmap --set feMemoryBudgetFraction=0.25 >"$fe_quarter"
assert_contains "$fe_quarter" 'memory_budget_bytes: 805306368'

# The injected budget rolls the pods: it is part of the worker checksum.
fe_pool() {
	helm template test "$CHART_DIR" "${COMMON[@]}" -f "$FIXTURES/fe-memory-budget.yaml" "$@" \
		--show-only templates/worker-pool.yaml | grep -F 'checksum/worker-config:'
}
[[ "$(fe_pool)" != "$(fe_pool --set feMemoryBudgetFraction=0.25)" ]] ||
	fail 'feMemoryBudgetFraction did not change the worker checksum'

# Pools that get no injected budget keep their checksum when the fraction changes.
fe_pool_checksum() {
	helm template test "$CHART_DIR" "${COMMON[@]}" -f "$FIXTURES/fe-memory-budget.yaml" "${@:2}" \
		--show-only templates/worker-pool.yaml |
		awk -v name="test-worker-$1" '/^  name: / { inside = ($2 == name) } inside && /checksum\/worker-config:/ { print }'
}
for pool in fe-explicit fe-unlimited mars; do
	[[ -n "$(fe_pool_checksum "$pool")" ]] || fail "no worker checksum for $pool"
	[[ "$(fe_pool_checksum "$pool")" == "$(fe_pool_checksum "$pool" --set feMemoryBudgetFraction=0.25)" ]] ||
		fail "feMemoryBudgetFraction changed the checksum of $pool, which gets no injected budget"
done

# A pool's own fraction overrides the global one.
fe_override="$TMP_DIR/fe-override.yaml"
show_configmap --set workerPools.fe.feMemoryBudgetFraction=0.25 >"$fe_override"
fe_budget="$fe_override" fe_config fe >"$TMP_DIR/fe-override-fe.yaml"
assert_contains "$TMP_DIR/fe-override-fe.yaml" 'memory_budget_bytes: 805306368'
fe_budget="$fe_override" fe_config fe-mebibytes >"$TMP_DIR/fe-override-mebibytes.yaml"
assert_contains "$TMP_DIR/fe-override-mebibytes.yaml" 'memory_budget_bytes: 805306368'
[[ "$(fe_pool_checksum fe)" != "$(fe_pool_checksum fe --set workerPools.fe.feMemoryBudgetFraction=0.25)" ]] ||
	fail 'workerPools.fe.feMemoryBudgetFraction did not change the worker checksum'

expect_failure 'unsupported memory unit "Gb"' \
	-f "$FIXTURES/fe-memory-budget.yaml" --set-string workerPools.fe.resources.limits.memory=3Gb
expect_failure 'feMemoryBudgetFraction must be in (0, 1], got 1.5' \
	-f "$FIXTURES/fe-memory-budget.yaml" --set feMemoryBudgetFraction=1.5
expect_failure 'feMemoryBudgetFraction must be in (0, 1], got 0' \
	-f "$FIXTURES/fe-memory-budget.yaml" --set feMemoryBudgetFraction=0
expect_failure 'feMemoryBudgetFraction must be in (0, 1], got -0.1' \
	-f "$FIXTURES/fe-memory-budget.yaml" --set feMemoryBudgetFraction=-0.1
expect_failure 'feMemoryBudgetFraction must be in (0, 1], got half' \
	-f "$FIXTURES/fe-memory-budget.yaml" --set feMemoryBudgetFraction=half
expect_failure 'workerPools.fe.feMemoryBudgetFraction must be in (0, 1], got 2' \
	-f "$FIXTURES/fe-memory-budget.yaml" --set workerPools.fe.feMemoryBudgetFraction=2
# Fractions are validated even when no pool would use them.
expect_failure 'feMemoryBudgetFraction must be in (0, 1], got 5' --set feMemoryBudgetFraction=5
expect_failure 'workerPools.mars.feMemoryBudgetFraction must be in (0, 1], got 0' \
	-f "$FIXTURES/fe-memory-budget.yaml" --set workerPools.mars.feMemoryBudgetFraction=0

# frontend.result_encoding is passed through verbatim, and absent by default.
result_encoding="$TMP_DIR/result-encoding.yaml"
helm template test "$CHART_DIR" "${COMMON[@]}" --show-only templates/configmap.yaml \
	--set frontend.result_encoding.enabled=false \
	--set-string frontend.result_encoding.min_polytope_client_version=0.7.11 >"$result_encoding"
assert_contains "$result_encoding" 'result_encoding:'
assert_contains "$result_encoding" 'enabled: false'
assert_contains "$result_encoding" 'min_polytope_client_version: 0.7.11'
no_result_encoding="$TMP_DIR/no-result-encoding.yaml"
helm template test "$CHART_DIR" "${COMMON[@]}" --show-only templates/configmap.yaml >"$no_result_encoding"
assert_not_contains "$no_result_encoding" 'result_encoding'

printf 'All polytope chart runtime tests passed.\n'
