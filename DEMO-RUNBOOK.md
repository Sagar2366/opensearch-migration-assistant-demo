# 🎬 Demo Runbook — OpenSearch Migration Assistant (Kind)

**Talk:** Getting Started with OpenSearch Migration Assistant — OpenSearch UG Pune
**Demo duration target:** 6–8 minutes live (environment pre-deployed before the talk)

> **Drive everything with `./demo.sh`** — a numbered menu of the steps
> below. Each option prints what it's doing, the command, then the output.
> `./demo.sh 7` re-runs the status watch; `r` resets between rehearsals;
> `f` fixes the registry after a Docker restart; `s` is the one-time
> environment setup. The manual commands below are the reference for what
> each step does under the hood.

> ⚠️ **Machine-specific gotchas (your Mac):**
> 1. The Datadog agent occupies ports 5000–5002, which collide with the local
>    registry the build scripts use. Always deploy with
>    `EXTERNAL_REGISTRY_PORT=5010`.
> 2. The image build needs real disk headroom. A first attempt died with
>    "No space left on device" inside the Docker VM. Before a rebuild, check
>    `docker system df` and clear stale buildkit builders / old cluster
>    volumes: `docker buildx ls`, `docker buildx rm <stale-builder>`,
>    `docker volume ls`. Keep ~25 GB free.
> 3. **Use Helm 3, not Helm 4.** With Helm v4.2.1 the chart install hangs
>    forever in `pending-install` with ZERO resources created: the chart's
>    pre-install hook deletes an old `ma-helm-installer` ClusterRole, and
>    Helm 4 then "waits for deletion" of a resource that never existed —
>    for the whole 10-min timeout. Deploy with:
>    `PATH="/opt/homebrew/opt/helm@3/bin:$PATH" EXTERNAL_REGISTRY_PORT=5010 bash kindTesting.sh`
>    (Great war-story material for the talk / audience Q&A.)

---

## Part 0 — Night before / morning of the talk (NOT live)

```bash
# 1. Make sure Docker Desktop is running (12 CPU / 24 GB works great)

# 2. Build the whole environment (one-time, ~30 min first run):
./demo.sh s
#    Clones the repo, creates the Kind cluster, builds images, and
#    helm-installs everything — with Helm 3 forced and the registry on
#    port 5010 (both required on this machine; see gotchas above).

# 3. Verify all pods are up
./demo.sh 0
# Expect: migration-console-0, argo-workflows server + controller,
#         strimzi-cluster-operator, elasticsearch-master-0 (source),
#         opensearch-cluster-master-0 (target), kyverno pods, etc.
```

**If the laptop (or Docker Desktop) was restarted before the talk:** the kind
containers come back automatically, BUT the nodes lose their `/etc/hosts`
entry for the local registry — any pod that needs an image pull will go
`ImagePullBackOff` with "no such host" / "connection refused". Fix it with:

```bash
for node in ma-control-plane ma-worker ma-worker2; do
  gw=$(docker exec $node sh -c "ip route show default | awk '/default/ {print \$3}'")
  docker exec $node sh -c "grep -q docker-registry /etc/hosts || echo \"$gw docker-registry\" >> /etc/hosts"
done
# then delete any stuck pods so they retry:
kubectl -n ma delete pod migration-console-0
```

Give pods ~3–5 min after that, then re-check `kubectl -n ma get pods`.
Running pods are unaffected — only new pulls break — so REHEARSE WITHOUT
RESTARTING DOCKER on talk day if you can.

**Reset between rehearsals** (wipe migrated data on target, keep deployment):
see "Reset the demo" at the bottom.

---

## Part 0.5 — Pre-stage the workflow config (do BEFORE the talk, not live)

⚠️ **Verified ordering gotcha:** every `console clusters ...` command needs a
workflow config session to exist first — running `connection-check` before
loading a config fails with "workflow config can't be found". Also,
`workflow configure sample --load` loads a BLANK template, not a working
config. Use the prepared config file instead:

```bash
# from the talk folder on the host:
kubectl -n ma cp demo-workflow-config.yaml migration-console-0:/tmp/demo-config.yaml

kubectl -n ma exec -it migration-console-0 -- /bin/bash
# inside the console:
workflow configure edit --stdin < /tmp/demo-config.yaml

# create the cluster credentials the config references (both clusters use admin:admin)
echo "admin:admin" | workflow configure credentials create --stdin source-creds
echo "admin:admin" | workflow configure credentials create --stdin target-creds
workflow configure credentials list   # shows: source-creds, target-creds
```

(You CAN do this live if you want to show the config — `workflow configure view`
prints it nicely — but pre-staging keeps the demo tight.)

## Part 1 — LIVE: show what's running (~1 min)

```bash
kubectl -n ma get pods
```

Talk track: "This is the whole Migration Assistant running on my laptop —
Argo Workflows for orchestration, Strimzi for Kafka, a source Elasticsearch
7.10, a target OpenSearch, localstack standing in for S3, and the migration
console."

## Part 2 — LIVE: enter the console + connectivity (~1 min)

```bash
kubectl -n ma exec -it migration-console-0 -- /bin/bash

# inside the console:
console clusters connection-check
```

Real output (verified):
```
SOURCE CLUSTER
Successfully connected!
TARGET CLUSTER
Successfully connected!
```
(Version numbers aren't printed here — if you want to show them live, use
`console clusters curl source /` and `console clusters curl target /`.)

## Part 3 — LIVE: seed data on the source (~1 min)

```bash
# built-in data generator — no hand-typed JSON on stage
console clusters generate-data --cluster source --index-name products --num-docs 1000
#   -> "Rate: ~1276 docs/sec"

# verify: source has data, target does not
console clusters cat-indices --refresh
```

Real output (verified) — SOURCE shows `products 1000` docs, TARGET shows only
system indices (`.opendistro_security` etc.). Perfect "before" shot.
(Always pass `--refresh` — without it a stale-cache warning prints.)

## Part 4 — LIVE: show config + submit the workflow (~3 min)

```bash
workflow configure view    # show the declared migration (source, target, snapshot cfg)

workflow submit            # 🚀 the one-command migration
# -> Workflow submitted successfully
#    Name: migration-workflow-run-<id>

workflow status            # tree view of Argo steps; re-run to watch progress
# (workflow manage gives an interactive view if you prefer)
```

What the audience sees in `workflow status` (verified, whole run ≈ 6 min):
```
├── ✓ Create Snapshot: source (Succeeded)          ~90s
├── ▶ Perform Snapshot Migration: source → target
│   ├── ✓ evaluateMetadata → migrateMetadata       ~1min
│   └── ✓ RFS coordinator + workers backfill       ~3min
├── ~ Create Kafka / Proxy / Replayer (Skipped)    ← backfill-only config
```

Talk track: "I DECLARED what I want migrated. Argo executes it: snapshot the
source, migrate the metadata, backfill the documents from the snapshot. The
Kafka/proxy/replayer steps are skipped because this config doesn't capture
live traffic — add a `traffic` section and those light up too."

## Part 5 — LIVE: verify the target (~1 min)

```bash
console clusters cat-indices --refresh
# TARGET now shows:  products  1000 docs  ✅ (same as source)

console clusters curl target /products/_count
# {"count":1000,...}

console clusters curl target /products/_search?size=1
console clusters curl target /products/_mapping
```

"Same docs. Same mappings. One command. That's the demo."

---

## Fallback plan (if live cluster misbehaves)

1. **Recording:** capture a full run with `asciinema rec` (or QuickTime) during
   rehearsal, keep it on the desktop.
2. **Screenshots:** of every step above, in `screenshots/` — worst case walk
   through the deck code slides, which mirror these commands exactly.

## Reset the demo (between rehearsals / before the talk) — VERIFIED

```bash
# inside migration-console:
workflow reset --all --cascade     # deletes migration resources (snapshot, migration CRDs)
console clusters clear-indices --cluster source --acknowledge-risk
console clusters clear-indices --cluster target --acknowledge-risk

# from the host — remove the finished Argo workflow object:
kubectl -n ma delete workflow migration-workflow
```

Then the live flow starts fresh: `generate-data` → `cat-indices` → `workflow
submit` → `workflow status` → verify. (Full loop re-verified end-to-end:
second run migrated 1000/1000 docs again.)

## kagent — in-cluster AI troubleshooter (bonus)

Installed in the same Kind cluster: **kagent** (ns `kagent`, minimal profile)
with a **k8s-doctor** agent, powered by an in-cluster **Ollama** pod
(ns `ollama`, model `qwen2.5:3b`, CPU-only, memory-capped 4Gi;
manifest: `ollama-k8s.yaml`).

```bash
# Use the web UI (best experience — streaming):
kagent dashboard           # or: kubectl -n kagent port-forward svc/kagent-ui 8082:80
# then chat with the "k8s-doctor" agent:
#   "why is pod X in namespace ma failing?"
```

Notes:
- First question after idle is slower (model reloads into RAM; keep_alive 5m).
- `kagent invoke` (CLI, non-streaming) can hit a client timeout on slow
  CPU inference — prefer the dashboard.
- It diagnoses and can restart/scale things, but it is NOT the talk-day
  primary — the reset/fix steps in this runbook are. kagent is the
  rehearsal-week debugging copilot and a nice Q&A flex.
- Teardown if RAM gets tight: `kagent uninstall` and
  `kubectl delete ns ollama` (frees ~2-3 GB in the Docker VM).

## Full teardown

```bash
kind delete cluster --name ma
docker rm -f docker-registry
```
