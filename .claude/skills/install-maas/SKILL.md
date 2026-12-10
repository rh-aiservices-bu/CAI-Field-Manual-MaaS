---
name: install-maas
description: Install MaaS (Models as a Service) on a connected RHOAI cluster using this guide's Kustomize manifests and automation scripts.
argument-hint: "[--model simulator|granite-tiny-gpu|gemma|gpt-oss-20b|qwen3-06b|auto] [--rhoai-version 3.4|3.5|3.6] [--from-phase N] [--to-phase N] [--skip-models] [--skip-verify] [--with-observability] [--with-redis] [--with-external-models] [--disconnected]"
allowed-tools: Bash(oc *), Bash(./*), Bash(envsubst *), Bash(curl *), Bash(jq *), Bash(grep *), Bash(ls *), Bash(cat *), Bash(date *), Bash(mkdir *), Bash(echo *), Bash(bash *), AskUserQuestion
---

# Install MaaS on Connected RHOAI Cluster

Install Models as a Service on an OpenShift cluster with RHOAI using this guide's all-in-one script. No ArgoCD required.

## Primary Entry Point

**`./scripts/setup-maas.sh`** is the single orchestrator that handles the entire lifecycle  - from operator installation through model deployment and verification. Each phase is idempotent; re-running skips what's already done.

```bash
./scripts/setup-maas.sh [OPTIONS]
```

## Arguments

- `--model <name>` -- Model to deploy: `simulator` (CPU), `granite-tiny-gpu` (small GPU), `gemma` (mid GPU), `gpt-oss-20b` (large GPU), `qwen3-06b` (real CPU, no GPU), `auto` (auto-detect). Default: `auto`.
- `--rhoai-version <v>` -- RHOAI version: `3.4`, `3.5` or `3.6`. Default: `3.6`. Only used on a cluster with no RHOAI yet; once the CSV exists the script re-reads it and switches to that code path, because the DSC fields differ between the three.
- `--from-phase <N>` -- Start from phase N (0-8). Default: 0.
- `--to-phase <N>` -- Stop after phase N (0-8). Default: 8. Combine with `--from-phase` to run a single phase.
- `--skip-models` -- Skip Phase 5 (model deployment).
- `--skip-verify` -- Skip Phase 6 (verification).
- `--with-observability` -- Also run Phase 7 (Tempo + OpenTelemetry + COO + Gateway telemetry + Loki usage dashboards).
- `--with-redis` -- Deploy a dev Redis so Limitador persists its counters (runs in Phase 7, combines with `--with-observability`).
- `--with-external-models` -- Also run Phase 8 (ExternalModel + MaaS governance). Pick the provider with `--external-model-provider` and pass `--external-model-api-key`.
- `--disconnected` -- Disconnected/air-gapped mode: `oci://` model URIs, skips Phase 8.
- `--dry-run` -- Preview without applying.

## Phases

| Phase | What it does | Time |
|-------|-------------|------|
| 0 | Preflight  - detect cluster state, decide which phases to run | instant |
| 1 | Operators  - `oc apply -k manifests/01-prerequisites/operators/`, wait for CSVs | 2-5 min |
| 2 | Platform  - Kuadrant, UWM, GatewayClass, envsubst Gateway | 2-5 min |
| 3 | MaaS platform  - PostgreSQL secrets/deployment, Authorino TLS | 2-3 min |
| 4 | RHOAI config  - DSC with MaaS Managed, Dashboard flags, wait for the MaaS CRDs and maas-api | 3-5 min |
| 5 | Model  - auto-detect GPU, apply Kustomize, wait for Ready | 0.5-15 min |
| 6 | Verify  - 6-phase E2E (API, auth, rate limits, cleanup) | 3-5 min |
| 7 | Observability  - Tempo + OpenTelemetry + COO + Gateway TelemetryPolicy + Loki usage dashboards (only with `--with-observability`) | 2-5 min |
| 8 | External models  - ExternalModel + MaaS governance (only with `--with-external-models`) | 5-10 min |

## Instructions

Run from the repo root (`CAI-Field-Manual-MaaS/`).

### Full Installation (Recommended)

For a fresh cluster with no MaaS components:

```bash
./scripts/setup-maas.sh
```

This runs Phases 0-6 automatically. The script detects what's already installed and skips completed phases.

### With Observability

```bash
./scripts/setup-maas.sh --with-observability
```

### Resume from a Specific Phase

If a previous run failed at Phase 4:

```bash
./scripts/setup-maas.sh --from-phase 4
```

### Models Only

If the platform is already installed and you just want to deploy a model:

```bash
./scripts/setup-maas.sh --from-phase 5
```

Or use the standalone model script for more control:

```bash
./scripts/deploy-model.sh --model simulator
```

### Verify Only

```bash
./scripts/setup-maas.sh --from-phase 6
```

Or directly:

```bash
./manifests/06-verification/verify.sh
```

## Convenience Scripts

These wrap individual phases for standalone use:

| Script | What it does |
|--------|-------------|
| `scripts/deploy-model.sh` | Phase 5 only  - deploy model with GPU auto-detection |
| `scripts/verify-maas.sh` | Phase 6 only  - wrapper for `manifests/06-verification/verify.sh` |

## State Detection

Phase 0 inspects the cluster and reports what's installed. The script uses this to skip work it does not need to redo. The skips are per step, not per phase: the phase still runs and re-checks everything else.

- Operators installed? Skip Phase 1.
- Kuadrant + UWM + Gateway ready? Skip Phase 2.
- PostgreSQL already deployed? Phase 3 skips only the PostgreSQL deployment. It still creates the Gateway if Phase 2 did not, and checks Authorino TLS. The secret step keys off `postgres-creds` alone: when that secret is there, `maas-db-config` is left alone too, and on 3.5+ the operator is the one that copies it into `redhat-ai-gateway-infra`.
- DSC already has MaaS Managed (`aigateway.modelsAsAService` on 3.5+, `kserve.modelsAsService` on 3.4)? Phase 4 skips the DSC, DSCI, HardwareProfile and dashboard applies. maas-api is not part of that decision. Phase 4 then waits for the maas-api rollout only when Phase 0 did not find the deployment, and checks the tenant either way.
- Models deployed in llm namespace? Skip Phase 5.

Override with `--from-phase N` to force re-running from a specific phase.

## Troubleshooting

If a phase fails, the script reports what went wrong. Common fixes:

- **DSC apply rejected on 3.6**: `TrainingOperator v1 is obsolete in RHOAI 3.6` means the 3.4/3.5 manifest was used. On 3.6 Phase 4 applies `manifests/04-rhoai-config/datasciencecluster-36.yaml`, which sets `trainingoperator` to `Removed`. The apply is atomic, so that rejection also stops MaaS from being enabled at all.
- **Operator CSV stuck**: Check `oc get csv -A --no-headers | grep -v Succeeded`
- **Gateway not Programmed**: Check `oc get gateway -n openshift-ingress -o yaml`
- **maas-api not appearing**: Check `oc get datasciencecluster default-dsc -o jsonpath='{.status.conditions}'`
- **Health endpoint 000**: DNS propagation for LoadBalancer  - wait 2-5 minutes
- **Model pods CrashLoopBackOff**: Check GPU resources with `oc describe pod -n llm`

## Final Report

The script ends with a summary: RHOAI version, MaaS API URL, Gateway status, health check, deployed models, and suggested next steps.

## No names

Never write a colleague's or a customer's name (people, companies, partners, accounts, customer cluster names) in anything you produce: guide pages, findings, the final report, commit messages, PR titles and descriptions, PR or review comments, the changelog, Jira issues or Jira comments. Say "a colleague" or "a customer", very generic, and cite the ticket when there is one. Before you push or post anything, grep the text for names and remove them.
