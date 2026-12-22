# Changelog

## Unreleased

- Add `traefik` to `global.ingress.controller`: a single plain frontend Ingress, with NGINX annotation keys dropped and no broker stickiness.
- Add `global.ingress.hostPrefix` and `global.ingress.domain`. When the domain is set, they replace `ingress.hostPrefix` and `ingress.domain`; the BOBS subchart reads the same keys, so the frontend and the downloads share one host without repeating it in `bobs.config`. BOBS needs a bobs-chart release with ecmwf/bobs#37 for both. Unset, existing releases render unchanged.

## 2.1.22

- Bump `bobs-chart` dependency from 0.1.13 to 0.1.14, which adds optional `bobs.nodeSelector`, `bobs.tolerations`, `bobs.topologySpreadConstraints` and `bobs.priorityClassName` for the BOBS StatefulSet. Unset, they render nothing, so existing releases are unchanged.

## 2.1.21

- Feature-extraction worker pools (a `polytope:` block in `config`) with `resources.limits.memory` get `polytope.limits.memory_budget_bytes = floor(limit x feMemoryBudgetFraction)` (new value, default 0.5) in their worker config unless it is set there; the budget is part of the pod config checksum. A pool can override the fraction with its own `workerPools.<name>.feMemoryBudgetFraction`. Fractions outside (0, 1] fail rendering whether or not a pool uses them. Other pools render unchanged.
- Pass `frontend.result_encoding` (e.g. `enabled`, `min_polytope_client_version`) through to the frontend config.

## 2.1.20

- Add per-pool `nodeSelector`, `tolerations`, `affinity`, `topologySpreadConstraints`, `priorityClassName` and `dnsConfig` passthroughs to worker pools so workers can be placed on tainted or dedicated nodes, spread across nodes, given a scheduling priority, and resolve site-local short host names. All are optional; pools that do not set them render unchanged.

## 2.1.19

- Add `schedule.tokenSecretName` so the schedule repository can be cloned over HTTPS with a GitHub personal access token (secret key `token`) instead of an SSH key. Exactly one of `schedule.sshSecretName`, `schedule.tokenSecretName` or `schedule.content` must be set; existing SSH configurations render unchanged.
- Add `schedule.content` to supply the schedule file inline (rendered into a `<release>-schedule` ConfigMap, no clone). It is mutually exclusive with the SSH and token sources, and changing it rolls the frontend pods.

## 2.1.18

- Bump `auth-o-tron-chart` dependency from 0.3.4 to 0.3.5, which defaults to auth-o-tron 0.3.8 (drops the distrusted emSign roots; dependency security updates), and remove the chart's own `auth-o-tron.image.tag` pin so the subchart default applies.
- Default the frontend's `authentication.timeout_ms` to auth-o-tron's `config.auth.timeout_in_ms` + 1000 ms (was a fixed 3000 ms, equal to auth-o-tron's), so a slow provider yields auth-o-tron's own response instead of a client-side timeout reported as service unavailable.

## 2.1.17

- Bump `bobs-chart` dependency from 0.1.10 to 0.1.13.

## 2.1.16

- Add `frontend.reconnect_buffer_secs` passthrough to the broker's `bits.reconnect_buffer_secs` config (grace period after a client disconnect before a job is eligible for sweep).

## 2.1.15

- Separate internal-poll NetworkPolicy permission from frontend Service membership.

## 2.1.12

- Allow frontend metrics scraping from any cluster namespace while retaining restrictions on broker and internal-poll traffic.
- Carry forward the 2.1.11 permission for MARS workers to reconcile existing per-Pod callback Services.

## 2.1.5

- Route community-ingress EODAG requests by User-Agent and other clients by Authorization, using a controller-defined NGINX map variable.
- Keep the Polytope server application version and image defaults unchanged.

## 2.1.4

- Add a configurable completed-redirect cache TTL and update for Polytope server 2.1.3.

## 2.1.3

- Update the chart application version for the Polytope server 2.1.2 patch release.

## 2.1.2

- Update the chart application version for the Polytope server 2.1.1 patch release.

## 2.1.1

- Update the chart application version for the Polytope server 2.1.0 release.

## 2.1.0

- Add explicit schedule enablement, validated worker-pool overrides, configurable Rust logging, and bounded or host-backed worker caches.
- Roll workers when MARS configuration changes and require explicit image tags for rendered workloads.
- Keep legacy truthy schedule maps and `cacheDir` host paths renderable for the transition release.
- Allow immutable digest image references and consume the BOBS 0.1.2 chart contract.
- Add chart CI and verify the vendored BOBS package against its pinned source revision.
