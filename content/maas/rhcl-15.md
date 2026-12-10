---
title: "Running MaaS with RHCL 1.5"
description: Field notes from installing Red Hat OpenShift AI 3.5.2 MaaS on Red Hat Connectivity Link (RHCL) 1.5.0, side by side with the MCP Gateway GA that ships inside RHCL 1.5.
weight: 96
---

Field notes from installing Red Hat OpenShift AI 3.5.2 MaaS on Red Hat Connectivity Link (RHCL) 1.5.0, side by side with the MCP Gateway GA that ships inside RHCL 1.5. The rest of this guide is written against RHCL 1.4.x.

> [!IMPORTANT]
> At the time of writing (November 2026) the [RHCL supported configurations article](https://access.redhat.com/articles/7092611) only lists releases up to 1.4, and the [Red Hat OpenShift AI 3.x supported configurations matrix](https://access.redhat.com/articles/rhoai-supported-configs-3.x) points to it for RHCL versions. So this page is a validation run, not a support statement. Check both articles before you go to production with this combination. A support statement is requested in [RHOAIENG-103137](https://redhat.atlassian.net/browse/RHOAIENG-103137).

> [!TIP]
> All file paths and `oc apply` commands in this guide are relative to the [CAI-Field-Manual-MaaS](https://github.com/rh-aiservices-bu/CAI-Field-Manual-MaaS) repository root.

## Why This Page Exists

The MCP Gateway went GA in RHCL 1.5 ([announcement](https://www.redhat.com/en/blog/model-context-protocol-gateway-red-hat-openshift-now-generally-available)). In the RHCL 1.4 timeframe it was a Technology Preview `mcp-gateway` operator (0.7.1, `preview` channel). Customers who deploy MaaS and also want the GA MCP Gateway are asking if they can run RHCL 1.5 under Red Hat OpenShift AI 3.5.2. This page records what was tested and what had to change.

## Test Cluster

| Property | Value |
| --- | --- |
| OpenShift | 4.21.36, single node (`control-plane,master,worker`), BareMetal, no GPU |
| Red Hat OpenShift AI | `rhods-operator.3.5.2` from `stable-3.x`, fresh install |
| RHCL | `rhcl-operator.v1.5.0` from `stable-1.5`, fresh install in `openshift-operators` |
| MCP Gateway | Bundled in RHCL 1.5 (chart 1.0.2, API `mcp.kuadrant.io/v1`), installed with the [MCP Gateway guide](https://github.com/rh-aiservices-bu/mcp-gateway-guide) |
| GatewayClass | `openshift-default` (Ingress Operator managed), shared by the MaaS and MCP gateways |
| Model | CPU-only `simulator` |

## Outcome

Both work on the same cluster, sharing one RHCL and one `Kuadrant` instance:

- `scripts/verify-maas.sh`: **15 of 15** checks passed (API keys, inference, 401 on missing and invalid tokens, token rate limiting).
- MCP Gateway guide `verify.sh`: 16 tools discovered across two servers, `tools/call` through the hairpin works.
- An `AuthPolicy` on the MCP gateway was enforced by the shared Authorino in `kuadrant-system` (403 without credentials, 200 with).
- No EnvoyFilter or Wasm reconcile loop. With both gateways idle the Kuadrant operator logged 0 Wasm config builds and 0 EnvoyFilter events in 4 minutes.

It needed two fixes on the MaaS side and one on the MCP side, all described below. [Multi-Tenancy]({{< relref "maas/reference/multi-tenancy" >}}), [Observability]({{< relref "maas/observability" >}}), [External Models]({{< relref "maas/external-models" >}}) and [External OIDC]({{< relref "maas/external-oidc" >}}) were **not** exercised on 1.5.

## What Changes in RHCL 1.5

RHCL 1.5 is a consolidated operator. In 1.4 the `rhcl-operator` pulled in Authorino, Limitador and DNS as separate OLM dependencies, and the MCP Gateway was one more operator on top. In 1.5 there is **one** CSV and **one** Subscription:

```bash
oc get csv -n openshift-operators -l '!olm.copiedFrom'
```

```text
NAME                   PHASE
rhcl-operator.v1.5.0   Succeeded
```

The operator then deploys the other components itself from bundled Helm charts, tracked by a cluster-scoped `KuadrantControlPlane` named `default`:

```bash
oc get kuadrantcontrolplane default \
  -o jsonpath='{range .status.components[*]}{.name}{"\t"}{.chartVersion}{"\t"}{.ready}{"\n"}{end}'
```

```text
dns-operator                  0.18.0   true
mcp-gateway                   1.0.2    true
authorino-operator            0.27.0   true
limitador-operator            0.19.0   true
developer-portal-controller   0.3.1    true
```

All of them run as plain Deployments in the operator namespace (`openshift-operators` here). The MCP Gateway controller is always deployed, even if you never create an `MCPGatewayExtension`, and its CRDs serve only `mcp.kuadrant.io/v1`. `v1alpha1` is no longer served.

## Installing RHCL 1.5 for MaaS

The checked-in Subscription in `manifests/01-prerequisites/operators/connectivity-link/` uses `channel: stable`, which is still RHCL 1.4.x on OpenShift 4.x. To get 1.5, subscribe to `stable-1.5`:

```bash
oc apply -f - <<'EOF'
apiVersion: operators.coreos.com/v1alpha1
kind: Subscription
metadata:
  name: rhcl-operator
  namespace: openshift-operators
spec:
  channel: stable-1.5
  installPlanApproval: Automatic
  name: rhcl-operator
  source: redhat-operators
  sourceNamespace: openshift-marketplace
EOF
```

Then install the other three operators one by one. Do not run `oc apply -k manifests/01-prerequisites/operators/` as a whole, because it also applies the checked-in RHCL Subscription and resets the channel to `stable`:

```bash
oc apply -k manifests/01-prerequisites/operators/rhoai-operator/
oc apply -k manifests/01-prerequisites/operators/cert-manager/
oc apply -k manifests/01-prerequisites/operators/leader-worker-set/
```

`scripts/setup-maas.sh` leaves an existing RHCL Subscription alone, installed or still pending, so it will not flip it back to `stable`.

## Issue 1: Kuadrant Stuck on AuthorinoNotReady, API Keys Return 500

This one breaks MaaS on a fresh RHCL 1.5 install if you follow the documented order.

Tracked as [RHOAIENG-103136](https://redhat.atlassian.net/browse/RHOAIENG-103136) (MaaS and docs) and [CONNLINK-1976](https://redhat.atlassian.net/browse/CONNLINK-1976) (Authorino operator).

### Symptoms

The install finishes, the model is `Ready`, but every call through the gateway that needs Authorino fails. `verify-maas.sh` reports `Failed to create API key` with `Internal Server Error`, and `maas-api` never logs the request:

```bash
oc get kuadrant kuadrant -n kuadrant-system \
  -o jsonpath='{.status.conditions[?(@.type=="Ready")].message}{"\n"}'
```

```text
listener secret name authorino-server-cert not found, err: Secret "authorino-server-cert" not found
```

### Diagnosis

[Phase 2]({{< relref "maas/installation-guide/platform-config" >}}) (and the Red Hat OpenShift AI docs) create the `authorino-authorino-authorization` Service with the `service.beta.openshift.io/serving-cert-secret-name` annotation **before** the `Kuadrant` CR, so service-ca issues the certificate. With RHCL 1.5 the Authorino operator takes that Service over when it reconciles the new `Authorino` CR and rewrites it without the annotation. Since authorino-operator 0.27.0 that Service is headless ([CONNLINK-1913](https://redhat.atlassian.net/browse/CONNLINK-1913)), and `clusterIP` cannot change in place, so the operator replaces the `ClusterIP` Service the manifest created. RHCL 1.4.4 ships the same operator change, so it is likely affected too (not tested). No annotation means no Secret, and Authorino's TLS listener never starts:

```bash
oc get svc authorino-authorino-authorization -n kuadrant-system \
  -o jsonpath='{.metadata.annotations.service\.beta\.openshift\.io/serving-cert-secret-name}{"\n"}'
```

Empty output confirms it.

It only happens once, at adoption. An annotation added after Authorino exists survives an operator restart and later changes to the `Authorino` CR.

### Workaround

Annotate the Service again once Authorino is running, then restart Authorino:

```bash
oc annotate svc authorino-authorino-authorization -n kuadrant-system \
  service.beta.openshift.io/serving-cert-secret-name=authorino-server-cert --overwrite

for i in $(seq 1 24); do
  oc get secret authorino-server-cert -n kuadrant-system &>/dev/null && break
  sleep 5
done
oc get secret authorino-server-cert -n kuadrant-system \
  || { echo "Secret not created after 120s, check the service-ca operator"; false; }

oc rollout restart deployment/authorino -n kuadrant-system
oc wait kuadrant/kuadrant -n kuadrant-system --for=condition=Ready --timeout=180s
```

`scripts/setup-maas.sh` now re-applies the annotation after it patches the `Authorino` CR and waits for the Secret, which is harmless on 1.4.

## Issue 2: The Kuadrant Operator Runs Close to Its Memory Limit

Filed as [CONNLINK-1878](https://redhat.atlassian.net/browse/CONNLINK-1878) (now closed, fixes in RHCL 1.5.1) on RHCL 1.4.3, where the limit was 300Mi and the memory growth came from repeated Wasm EnvoyFilter reconciles.

### Symptoms

The operator pod is OOM-killed or restarts after more gateways, policies or subscriptions are added. In the field this was reported after "a few subscriptions".

### Diagnosis

The CSV gives `kuadrant-operator-controller-manager` a 500Mi limit. On the test cluster it was already at 368Mi before any `Kuadrant` CR existed, and peaked at 481Mi with one MaaS gateway, one MCP gateway and their policies:

```bash
oc adm top pod -n openshift-operators | grep kuadrant-operator
oc get deploy kuadrant-operator-controller-manager -n openshift-operators \
  -o jsonpath='{.spec.template.spec.containers[0].resources}{"\n"}'
```

### Workaround

Raise it through the Subscription. The Deployment is owned by the CSV, so `oc patch deployment` is reverted by OLM:

```bash
oc patch subscription rhcl-operator -n openshift-operators --type=merge -p '{
  "spec": {"config": {"resources": {
    "requests": {"cpu": "100m", "memory": "512Mi"},
    "limits":   {"memory": "2Gi"}
  }}}
}'
```

The RHCL 1.5 CSV contains only this one Deployment, so the setting does not touch Authorino, Limitador or the MCP controller, which the operator deploys on its own.

RHCL 1.5.1 (December 2026) ships the kuadrant-operator memory fixes (upstream PRs #2398, EnvoyFilter determinism, and #2401, cache filtering). Upstream expects them to fix or at least reduce the problem, but this guide has not validated 1.5.1 yet. Keep the Subscription override on 1.4.x and 1.5.0, where the operator exceeds the 500Mi limit even on an idle cluster. On 1.5.1, check `oc adm top` under your normal load before you remove it.

## Running the MCP Gateway Next to MaaS

These apply when you also follow the [MCP Gateway guide](https://github.com/rh-aiservices-bu/mcp-gateway-guide) on the same cluster.

### One Kuadrant Instance

Tracked as [CONNLINK-1713](https://redhat.atlassian.net/browse/CONNLINK-1713) (reject a second instance instead of ignoring it) and [CONNLINK-1886](https://redhat.atlassian.net/browse/CONNLINK-1886) (RFE for several isolated instances).

RHCL 1.5 treats `Kuadrant` as a singleton. A second CR in another namespace gets no status, no event and no Authorino or Limitador. It is ignored without any message. The MCP Gateway guide creates its own `Kuadrant` in `mcp-gateway` for authentication, so:

- If MaaS is installed first, skip that step. The MaaS instance in `kuadrant-system` enforces `AuthPolicy` on the MCP gateway too.
- If the MCP Gateway guide ran first, delete its `Kuadrant` CR before [Phase 2]({{< relref "maas/installation-guide/platform-config" >}}). Otherwise the MaaS one is the instance that gets ignored, and MaaS never gets its Authorino in `kuadrant-system`.

```bash
oc get kuadrant -A
```

There should be exactly one row, in `kuadrant-system`.

### Point the MCP Auth EnvoyFilter at kuadrant-system

MaaS turns on Authorino's TLS listener, so every gateway that uses an `AuthPolicy` needs an EnvoyFilter that talks TLS to Authorino. The MCP guide ships one (`manifests/07-authentication/envoyfilter-auth-ssl.yaml`), but it assumes Authorino lives in `mcp-gateway`. Point it at `kuadrant-system`:

```bash
sed 's/authorino-authorino-authorization.mcp-gateway.svc/authorino-authorino-authorization.kuadrant-system.svc/g' \
  <path-to>/mcp-gateway-guide/manifests/07-authentication/envoyfilter-auth-ssl.yaml | oc apply -f -
```

Without it, every request to the MCP endpoint returns `500` once an `AuthPolicy` is attached, with or without valid credentials.

### Only One LoadBalancer IP

On clusters without a cloud load balancer, `setup-maas.sh` installs MetalLB with a single-address pool. Any gateway Service of type `LoadBalancer` competes for it. On the test cluster the MCP gateway, created first, took the address and `maas-default-gateway` stayed `Programmed=False` with `AddressNotAssigned`. The model reported `GatewaysNotReady`.

The MCP gateway is exposed through an OpenShift Route and does not need a load balancer. Switch its Service to `ClusterIP` (Phase 2 Step 4 of the MCP guide):

```bash
oc apply -f - <<EOF
apiVersion: v1
kind: ConfigMap
metadata:
  name: mcp-gateway-infra
  namespace: mcp-gateway
data:
  service: |
    spec:
      type: ClusterIP
EOF

oc patch gateway mcp-gateway -n mcp-gateway --type=merge -p '{
  "spec": {"infrastructure": {"parametersRef": {
    "group": "", "kind": "ConfigMap", "name": "mcp-gateway-infra"}}}
}'
```

MetalLB then hands the address to `maas-default-gateway` within seconds.

## Upgrading an Existing RHCL 1.4 Install

Upgrade guidance is requested in [CONNLINK-1973](https://redhat.atlassian.net/browse/CONNLINK-1973). Not tested here. Two things to know from the upstream code (`kuadrant-operator` v1.6.0, which is what RHCL 1.5.0 is built from):

- At startup the 1.5 operator removes the old Authorino, Limitador and DNS operator Subscriptions and CSVs, then deploys those components itself.
- It looks for the old `mcp-gateway` Subscription only in the `mcp-system` namespace. The MCP Gateway guide installs it in `mcp-gateway`, so the TP 0.7.1 operator would be left running next to the GA controller. Remove the `mcp-gateway` Subscription and CSV yourself before upgrading, and migrate your MCP manifests to `mcp.kuadrant.io/v1`.

Do this on a test cluster first.

## Related

- Field reports that triggered this validation: RHCL 1.5 with Red Hat OpenShift AI 3.5.2 MaaS for the GA MCP Gateway, with operator memory pressure and an EnvoyFilter/Wasm reconcile loop when using the MCP Gateway. The memory issue reproduced (Issue 2). The loop did not reproduce on this setup with one `Kuadrant` instance, nor after adding a second one.
- [Running MaaS on OpenShift 5, Issue 2]({{< relref "maas/openshift5#issue-2" >}}): on OpenShift 5 only `stable-1.5` is published.
- [RHOAIENG-103137](https://redhat.atlassian.net/browse/RHOAIENG-103137): docs request for an RHCL 1.5 support statement with Red Hat OpenShift AI 3.5.x and for MaaS and the MCP Gateway on one cluster.
- [RHOAIENG-98735](https://redhat.atlassian.net/browse/RHOAIENG-98735): MCP Gateway GA documentation, shipped with Red Hat OpenShift AI 3.6.
