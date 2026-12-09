---
title: "Phase 3: MaaS Platform Infrastructure"
description: "Deploys the PostgreSQL database required by the MaaS API for key lifecycle management."
weight: 30
---

Deploy the PostgreSQL database required by the MaaS API for key lifecycle management.

> [!TIP]
> All file paths and `oc apply` commands in this guide are relative to the [CAI-Field-Manual-MaaS](https://github.com/rh-aiservices-bu/CAI-Field-Manual-MaaS) repository root. Make sure you have cloned it and are working from its root directory (see [Getting Started]({{< relref "/maas#getting-started" >}})).

> [!IMPORTANT]
> This guide is not a replacement for the official Red Hat OpenShift AI Models as a Service documentation ([3.5](https://docs.redhat.com/en/documentation/red_hat_openshift_ai_self-managed/3.5/html/govern_llm_access_with_models-as-a-service/index) | [3.4](https://docs.redhat.com/en/documentation/red_hat_openshift_ai_self-managed/3.4/html/govern_llm_access_with_models-as-a-service/index)). It is a companion resource with opinionated Kustomize manifests and automation scripts to accelerate deployment.

## Prerequisites

* [Phase 2]({{< relref "/maas/installation-guide/platform-config" >}}) (platform configuration) is completed
* Kuadrant, User Workload Monitoring, GatewayClass, and Gateway are configured
* `redhat-ods-applications` namespace exists (created by the RHOAI operator in Phase 1)

## Overview

The MaaS platform requires a PostgreSQL database before the RHOAI operator can fully enable Models-as-a-Service. Deploying PostgreSQL and creating the `maas-db-config` secret **before** enabling `modelsAsService` in the DataScienceCluster (Phase 4) ensures the `maas-api` deployment starts without crash-looping.

1. **PostgreSQL database** - stores API key metadata (hashed tokens, subscription bindings, expiration, revocation state).
2. **PostgreSQL secrets** - `postgres-creds` (DB credentials) and `maas-db-config` (connection URL consumed by maas-api).

> [!TIP]
> If you prefer the fully automated path, see [Automated Setup]({{< relref "/maas/quick-start" >}}). To run only this phase automatically: `./scripts/setup-maas.sh --from-phase 3 --to-phase 3`

## Manual setup

### Step 1: Create PostgreSQL secrets

These secrets cannot be stored in git. Create them imperatively:

```sh
# Generate a random password
POSTGRES_PASSWORD=$(openssl rand -base64 16 | tr -d '=+/')

# Create postgres-creds (consumed by the PostgreSQL deployment)
oc create secret generic postgres-creds \
  -n redhat-ods-applications \
  --from-literal=POSTGRES_USER=maas \
  --from-literal=POSTGRES_PASSWORD="${POSTGRES_PASSWORD}" \
  --from-literal=POSTGRES_DB=maas

# Create maas-db-config (consumed by maas-api)
oc create secret generic maas-db-config \
  -n redhat-ods-applications \
  --from-literal=DB_CONNECTION_URL="postgresql://maas:${POSTGRES_PASSWORD}@postgres:5432/maas?sslmode=disable"
```

> [!NOTE]
> On RHOAI 3.5+, the `maas-api` deployment runs in `redhat-ai-gateway-infra`, and the `maas-db-config` secret must also exist in that namespace. The namespace is only created by the RHOAI operator in Phase 4, so pre-create it now (this is safe - the operator adopts it later) and create the mirrored secret. Use the fully-qualified service hostname `postgres.redhat-ods-applications.svc:5432` in the `DB_CONNECTION_URL` instead of the short name `postgres:5432` (which won't resolve from a different namespace):
>
> ```sh
> oc create namespace redhat-ai-gateway-infra --dry-run=client -o yaml | oc apply -f -
>
> oc create secret generic maas-db-config \
>   -n redhat-ai-gateway-infra \
>   --from-literal=DB_CONNECTION_URL="postgresql://maas:${POSTGRES_PASSWORD}@postgres.redhat-ods-applications.svc:5432/maas?sslmode=disable"
> ```
>
> The `setup-maas.sh` script handles this mirroring automatically.

### Step 2: Deploy PostgreSQL

Apply the PostgreSQL manifests using Kustomize:

```sh
oc apply -k manifests/03-maas-platform/
```

Or apply individually:

```sh
oc apply -f manifests/03-maas-platform/postgres-pvc.yaml
oc apply -f manifests/03-maas-platform/postgres-service.yaml
oc apply -f manifests/03-maas-platform/postgres-deployment.yaml
```

## Verify

### PostgreSQL

```sh
# Wait for PostgreSQL pod to be ready
oc wait --for=condition=Available deployment/postgres \
  -n redhat-ods-applications --timeout=120s

# Confirm the pod is running
oc get pods -n redhat-ods-applications -l app=postgres
```

### PostgreSQL secrets

```sh
# Verify both secrets exist
oc get secret postgres-creds -n redhat-ods-applications
oc get secret maas-db-config -n redhat-ods-applications
```

### Gateway

```sh
oc wait --for=condition=Programmed gateway/maas-default-gateway \
  -n openshift-ingress --timeout=60s
```

## What this creates

| Resource | Namespace | Purpose |
| --- | --- | --- |
| `PVC/postgres-data` | redhat-ods-applications | 20Gi storage for PostgreSQL data |
| `Service/postgres` | redhat-ods-applications | ClusterIP service for PostgreSQL |
| `Deployment/postgres` | redhat-ods-applications | PostgreSQL 16 instance (RHEL 9 based) |
| `Secret/postgres-creds` | redhat-ods-applications | DB user, password, database name (imperative) |
| `Secret/maas-db-config` | redhat-ods-applications | Connection URL for maas-api (imperative) |

## Troubleshooting

### PostgreSQL pod not starting

```sh
oc describe pod -n redhat-ods-applications -l app=postgres
oc logs -n redhat-ods-applications -l app=postgres
```

Common causes:

* `postgres-creds` secret does not exist (create it per Step 1)
* PVC cannot be bound (check StorageClass availability)

### Gateway stuck in Pending

On baremetal/OpenStack clusters without a cloud LB controller:

* See `openshift-gateway-setup/` for MetalLB configuration
* On cloud clusters, the LB provisions automatically

## Appendix

### Directory Structure

```text
manifests/03-maas-platform/
  kustomization.yaml             # Aggregates PostgreSQL resources
  postgres-deployment.yaml       # PostgreSQL 16 Deployment
  postgres-pvc.yaml              # 20Gi PersistentVolumeClaim
  postgres-service.yaml          # ClusterIP Service
  openshift-gateway-setup/
    gateway.yaml.tmpl            # Gateway template (envsubst)
    route.yaml.tmpl              # Passthrough Route (non-cloud)
    metallb-config.yaml          # IPAddressPool + L2Advertisement
    cleanup.yaml                 # Cleanup resources
    kustomization.yaml
```

## References

* [MaaS Setup (upstream)](https://github.com/opendatahub-io/models-as-a-service/blob/main/docs/content/install/maas-setup.md)
* [RHOAI 3.5 MaaS Official Docs](https://docs.redhat.com/en/documentation/red_hat_openshift_ai_self-managed/3.5/html/govern_llm_access_with_models-as-a-service/index)
* [RHOAI 3.4 MaaS Official Docs](https://docs.redhat.com/en/documentation/red_hat_openshift_ai_self-managed/3.4/html/govern_llm_access_with_models-as-a-service/index)

## Next step

Proceed to [Phase 4: RHOAI Configuration]({{< relref "/maas/installation-guide/rhoai-config" >}}).
