# Polytope Helm chart

Deploys the Polytope frontend, worker pools, NATS, BOBS, and Auth-o-tron.

## Validate

Dependencies are committed under `charts/`, so validation does not need registry
or cross-repository access:

```bash
sha256sum --check .bobs-chart-package.sha256
helm dependency list .
helm lint . --strict
helm template polytope . \
  --set polytope.site=tst \
  --set polytope.env=dev \
  --set bobs.config.host_prefix=polytope \
  --set bobs.config.domain=example.test \
  --set auth-o-tron.enabled=false
./tests/run.sh
```

## Images

Set `global.imageRegistry` once and use unqualified component repositories. Images
accept either `tag` or `digest`; `digest` takes precedence and should be used for
production releases. `Chart.appVersion` is informational and is never an image
fallback.

## Ingress affinity

NGINX Inc uses `ingress.stickyHashBy`. Community ingress-nginx uses
`ingress.communityStickyHashBy`, which defaults to `$polytope_frontend_hash_key`.
Define that variable in the ingress controller's `http-snippet` with an NGINX
`map` that selects User-Agent for EODAG and Authorization for other clients; see
the documented example in `values.yaml`.

## Worker pools

Every rendered `workerPools` entry needs a `pool` and a tagged or digest-pinned
image. A location-specific overlay may deliberately target a pool absent from
another location by setting `overrideOnly: true`; missing pools without that
explicit marker fail rendering.

Worker caches default to disabled. Configure a bounded `cache.emptyDir`, or an
explicit `cache.hostPath` when node-local persistence is required.

Feature-extraction pools (a `polytope:` block in `config`) with a
`resources.limits.memory` get `polytope.limits.memory_budget_bytes =
floor(limit x fraction)` in their worker config, unless the config sets it.
The fraction is the pool's `feMemoryBudgetFraction`, else the global
`feMemoryBudgetFraction` (default 0.5). Both must be in (0, 1]; any other value
fails rendering, even if no pool uses it. A change to the budget rolls the
pool's pods.

## Frontend result encoding

`frontend.result_encoding` is passed through to the frontend config and decides
which clients receive content-encoded results from the v1 API:

```yaml
frontend:
  result_encoding:
    enabled: true                         # false turns it off
    min_polytope_client_version: "0.7.11"
```

Unset renders nothing, and the frontend's defaults apply.

## Schedule check

The schedule init container is enabled only when `schedule.enabled: true`. It
requires exactly one source (and `schedule.repo` and `schedule.path`, except for `content`):

- `schedule.sshSecretName` — SSH key secret (key `ssh-privatekey`, normally
  `polytope-schedule-ssh`); `schedule.repo` is a `git@github.com:` URL.
- `schedule.tokenSecretName` — GitHub personal access token secret (key
  `token`); `schedule.repo` is an `https://github.com/` URL. A fine-grained
  PAT limited to the schedule repository with `Contents: Read-only` is enough.

- `schedule.content` — the schedule file itself, rendered into a ConfigMap and
  mounted at `/etc/polytope/schedule.xml`. No init container, `repo` or `path`
  is needed; the frontend pods roll when the content changes. Pass it from a
  file with helmfile `set: [{name: schedule.content, file: ...}]` or
  `helm --set-file schedule.content=schedule.xml`. The file is not refreshed
  automatically.

Set `schedule.enabled: false` in environments that do not use the schedule check.

## BOBS dependency source

`ecmwf/bobs` `chart/` is the sole editable source. `charts/bobs-*.tgz` is a
generated Helm dependency, not a second source tree. The revision and package
checksum are recorded for CI. Refresh all three together from sibling checkouts:

```bash
./scripts/update-bobs-dependency.sh ../bobs
```

Update `Chart.yaml` and `Chart.lock` when the BOBS chart version changes.
