# OpenSearch Migration Assistant — Live Demo Kit

Everything needed to run a **live, end-to-end Elasticsearch → OpenSearch
migration demo** on a laptop, using the real
[OpenSearch Migration Assistant](https://github.com/opensearch-project/opensearch-migrations)
(Argo Workflows + Kafka/Strimzi + Migration Console + Reindex-from-Snapshot)
on a local [Kind](https://kind.sigs.k8s.io/) cluster.

Built for my talk **"Getting Started with OpenSearch Migration Assistant"**
at the OpenSearch User Group Pune meetup (2026).

## What the demo shows

1. A source **Elasticsearch 7.10** and target **OpenSearch** cluster, plus the
   full Migration Assistant control/data plane, running as pods in Kind
2. 1000 documents seeded on the source with the console's built-in generator
3. **One command** — `workflow submit` — that snapshots the source (to
   localstack S3), migrates metadata, and backfills all documents via RFS
4. Verification that the target has the same docs and mappings
   (~6 minutes end to end on a laptop)

## Files

| File | Purpose |
|------|---------|
| `demo.sh` | **Single entry point.** Menu-driven demo driver: `s` = one-time environment setup, `0–8` = the live demo steps, `r` = reset between rehearsals, `f` = fix image pulls after a Docker restart |
| `DEMO-RUNBOOK.md` | Presenter runbook: full command reference, verified outputs, and recovery procedures for every failure mode I actually hit |
| `demo-workflow-config.yaml` | Verified Migration Assistant workflow config (source/target/snapshot/backfill) for the Kind test clusters |
| `ollama-k8s.yaml` | Optional: in-cluster Ollama (small `qwen2.5:3b` model) powering a [kagent](https://kagent.dev) `k8s-doctor` agent for AI-assisted cluster debugging |

## Quickstart

```bash
# Prereqs: Docker Desktop (running), kind, kubectl, helm@3, Java 11+
./demo.sh s     # one-time setup (~30 min first run — builds all images)
./demo.sh 2     # pre-stage workflow config + credentials
./demo.sh       # interactive menu for the demo flow (steps 0-8)
```

## Hard-won gotchas (see DEMO-RUNBOOK.md for details)

- **Use Helm 3, not Helm 4** — Helm v4.2.x hangs forever installing the
  migration-assistant chart (waits on deletion of a hook resource that never
  existed). `demo.sh s` forces Helm 3 automatically.
- **Local registry port** — the build scripts default to port 5001; anything
  squatting on 5000–5002 (Datadog agent, AirPlay…) breaks it. `demo.sh`
  uses `EXTERNAL_REGISTRY_PORT=5010`.
- **Docker restarts break image pulls** — Kind nodes lose their `/etc/hosts`
  entry for the local registry. `./demo.sh f` repairs it.
- **Disk headroom** — first build needs ~25 GB free in the Docker VM.

## Links

- Migration Assistant repo: <https://github.com/opensearch-project/opensearch-migrations>
- Docs: <https://docs.opensearch.org/latest/migration-assistant/>
- ES 6.8 → OS 3 playbook: <https://docs.opensearch.org/latest/migration-assistant/playbook-elasticsearch-6-8-to-opensearch-3/>
- kagent: <https://kagent.dev>

## Author

**Sagar Utekar** — SRE @ Omnissa · Kubestronaut · CNCF Ambassador

## License

[Apache 2.0](LICENSE)
