---
title: "Running MaaS on OpenShift 5"
description: Field notes from an end-to-end MaaS install with RHOAI 3.6 on OpenShift 5.0 - what carries over unchanged and the six issues with workarounds.
weight: 95
---

What happens when you install Red Hat OpenShift AI MaaS on OpenShift 5, which blocks, and what to change. The guide's other phases are written against OpenShift 4.19+, and this page records an end-to-end walkthrough on a 5.0 cluster.

> [!IMPORTANT]
> **Only RHOAI 3.6 is supported and tested on OpenShift 5.** RHOAI 3.4 and 3.5 are not supported on OpenShift 5. The OpenShift 5 operator index still lists `stable-3.4` and `stable-3.5` channels, so do not pick them. `scripts/setup-maas.sh` installs 3.6 by default and warns if you ask for an older version on OpenShift 5.

> [!IMPORTANT]
> This guide is not a replacement for the official [Red Hat OpenShift AI documentation](https://docs.redhat.com/en/documentation/red_hat_openshift_ai_self-managed). Check the [RHOAI 3.x supported configurations matrix](https://access.redhat.com/articles/rhoai-supported-configs-3.x) for the support statement, and treat this page as field notes.

> [!TIP]
> All file paths and `oc apply` commands in this guide are relative to the [CAI-Field-Manual-MaaS](https://github.com/rh-aiservices-bu/CAI-Field-Manual-MaaS) repository root. Make sure you have cloned it and are working from its root directory (see [Getting Started]({{< relref "maas#getting-started" >}})).

## Test Cluster

| Property | Value |
| --- | --- |
| OpenShift | 5.0.6 (Kubernetes v1.36.7, RHCOS 10.2, cri-o 1.36.9) |
| Platform | None, single node (`control-plane,master,worker`) |
| Node IP | `10.10.10.10` |
| GPU | None, so the CPU-only `simulator` model |
| Storage | ODF, default StorageClass `ocs-external-storagecluster-ceph-rbd` |
| Pre-installed | cert-manager 1.21.1, Cluster Observability Operator 1.5.8, OpenShift Virtualization, ODF, Lightspeed |
| Catalog | Only the official `redhat-operator-index:v5.0`, no snapshot catalogs |

> [!NOTE]
> A single node allows 250 pods by default, and this cluster was already at 232 before the install. RHOAI 3.6 with MaaS adds about 75 more. Raise the limit with a `KubeletConfig` before you start. The node reboots once to apply it (about 8 minutes here):
>
> ```bash
> cat <<'EOF' | oc apply -f -
> apiVersion: machineconfiguration.openshift.io/v1
> kind: KubeletConfig
> metadata:
>   name: set-max-pods-500
> spec:
>   machineConfigPoolSelector:
>     matchLabels:
>       pools.operator.machineconfiguration.openshift.io/master: ""
>   kubeletConfig:
>     maxPods: 500
> EOF
> ```
>
> After the reboot, check the node capacity:
>
> ```bash
> oc get nodes -o jsonpath='{.items[0].status.capacity.pods}{"\n"}'
> # 500
> ```

## Outcome

MaaS runs on OpenShift 5 with RHOAI 3.6.0. After working around the issues below, the full verification suite passed: 15 of 15 end-to-end checks, including inference, authentication enforcement and rate limiting.

Nothing in the MaaS data path needed changing. Every problem was operator packaging ([Issue 1](#issue-1)), a RHOAI 3.6 or COO validation rule that is not specific to OpenShift 5 ([Issue 2](#issue-2), [Issue 3](#issue-3)), or the environment. `scripts/setup-maas.sh` handles all of them.

## What Works Unchanged

Verified on the cluster above before changing anything:

| Area | Result |
| --- | --- |
| RHOAI in the catalog | The official `redhat-operators` index carries `rhods-operator`. `stable-3.6` and `stable-3.x` resolve to `rhods-operator.3.6.0`, so no extra catalog is needed. |
| OLM v0 (`operators.coreos.com`) | Still present and working. `Subscription`, `CSV`, `InstallPlan` and `OperatorGroup` all behave as on 4.x, so every subscription manifest in `manifests/01-prerequisites/` stays valid. OLM v1 (`olm.operatorframework.io`) exists alongside it but is not needed. |
| Gateway API | `gateway.networking.k8s.io` v1 is the storage version. `v1beta1` is still served, and `ReferenceGrant` is still stored as `v1beta1`. The manifests in this repo use `v1` everywhere, so nothing had to change. |
| `openshift-default` GatewayClass | Still backed by Istio. The controller name `openshift.io/gateway-controller/v1` is unchanged, `istiod-openshift-gateway` (Istio 1.30.5) runs in `openshift-ingress`, and the gateway pod is still an `istio-proxy` container. There is no Service Mesh operator CSV: the ingress operator manages Istio itself. |
| Kuadrant policy attachment | Works. `AuthPolicy` and `RateLimitPolicy` produce the expected `kuadrant-auth-*`, `kuadrant-ratelimiting-*` and `kuadrant-*` EnvoyFilters in `openshift-ingress`. |
| SecurityContextConstraints | The default SCCs (`restricted-v2`, `restricted-v3`, `nonroot-v2`, `anyuid` and the rest) are present, and RHOAI 3.6 adds its own `openshift-ai-*` SCCs. Nothing in this guide needed an SCC change. |
| Deprecated APIs | `oc get apirequestcounts` reports no in-use API with a `removedInRelease` set, so nothing this guide applies is on a removal path. |
| Operator installs | RHOAI 3.6.0, Red Hat Connectivity Link 1.5.3, Leader Worker Set 1.0.1 and cert-manager 1.21.1 all reach `Succeeded`. |

## Issue 1: The RHCL Channel `stable` Does Not Exist {#issue-1}

Tracked as [RHAI-151181](https://redhat.atlassian.net/browse/RHAI-151181). First reported in [RHOAIENG-102811](https://redhat.atlassian.net/browse/RHOAIENG-102811), now [RHAI-135704](https://redhat.atlassian.net/browse/RHAI-135704). Worked around automatically, see below.

### Symptoms

The Red Hat Connectivity Link `Subscription` never resolves: no `InstallPlan`, no CSV. Worse, OLM resolves all Subscriptions in a namespace together, so an RHCL Subscription on `stable` in `openshift-operators` also blocks every other operator there, and their conditions show only the RHCL error.

### Diagnosis

The guide and the official docs subscribe RHCL with `channel: stable`. The OpenShift 5 index renamed it:

```bash
oc get packagemanifest -n openshift-marketplace -l catalog=redhat-operators \
  --field-selector metadata.name=rhcl-operator \
  -o jsonpath='{.status.defaultChannel}{" | "}{range .status.channels[*]}{.name}{"="}{.currentCSV}{" "}{end}{"\n"}'
# stable-1.5 | stable-1.5=rhcl-operator.v1.5.3
```

Only `stable-1.5` is published, pointing at RHCL 1.5.3.

### Workaround

Use the channel the cluster publishes:

```bash
oc patch subscription rhcl-operator -n openshift-operators --type=merge \
  -p '{"spec":{"channel":"stable-1.5"}}'
```

`scripts/setup-maas.sh` does this automatically. It looks for a catalog that publishes the channel the manifest asks for, and when no catalog offers it, it falls back to the default channel and warns:

```text
[WARN]   rhcl-operator: redhat-operators/stable is not published here - repointing to redhat-operators/stable-1.5
```

RHCL 1.5 is a single operator that also runs Authorino and Limitador. See [Running MaaS with RHCL 1.5]({{< relref "maas/rhcl-15" >}}) for what changes. One of those changes showed up here: after RHCL 1.5 adopts the Authorino Service, the `service.beta.openshift.io/serving-cert-secret-name` annotation is gone, the TLS Secret is never created, and `Kuadrant` stays `Ready=False` with `AuthorinoNotReady` ([RHOAIENG-103136](https://redhat.atlassian.net/browse/RHOAIENG-103136)). `setup-maas.sh` re-applies the annotation in Phase 3, and `Kuadrant` then reaches `Ready=True`.

## Issue 2: The OdhDashboardConfig Is Rejected on RHOAI 3.6 {#issue-2}

Tracked as [RHAI-151180](https://redhat.atlassian.net/browse/RHAI-151180). Not specific to OpenShift 5: it hits any RHOAI 3.6 install. Fixed in this repo, see below.

### Symptoms

`setup-maas.sh` stops in Phase 4 when it applies the dashboard config:

```text
The OdhDashboardConfig "odh-dashboard-config" is invalid: spec.dashboardConfig: Invalid value: "object":
no such key: externalModels evaluating rule: DEPRECATED: spec.dashboardConfig.externalModels must be removed or left unchanged.
```

### Diagnosis

RHOAI 3.6 deprecates `dashboardConfig.externalModels` with this validation rule:

```text
!has(self.externalModels) || self.externalModels == oldSelf.externalModels
```

The rule does not check that `oldSelf` has the key. The operator creates the `OdhDashboardConfig` without `externalModels`, so any update that sets it fails to evaluate, and the API server rejects the whole object. None of the other flags (`modelAsService`, `genAiStudio`, `observabilityDashboard`) get applied either.

### Workaround

On RHOAI 3.6, apply the manifest without `externalModels`:

```bash
oc apply -f manifests/04-rhoai-config/odh-dashboard-config-36.yaml
```

Check that the flags are stored:

```bash
oc get odhdashboardconfig odh-dashboard-config -n redhat-ods-applications \
  -o jsonpath='{.spec.dashboardConfig.modelAsService}{" "}{.spec.dashboardConfig.genAiStudio}{" "}{.spec.dashboardConfig.observabilityDashboard}{"\n"}'
# true true true
```

`setup-maas.sh` picks that manifest automatically on 3.6, also when it re-runs Phase 4 on a cluster where MaaS is already enabled.

## Issue 3: The Cluster Observability Operator Blocks RHOAI Monitoring Objects {#issue-3}

Tracked as [RHAI-156909](https://redhat.atlassian.net/browse/RHAI-156909). Not specific to OpenShift 5: it follows the COO version. Worked around in this repo, see below.

### Symptoms

The `DataScienceCluster` never becomes Ready. `KserveReady` stays `False` with `DeployFailed`, and `AIPipelinesReady` reports `MonitoringReconcileFailed`. The operator log shows denials for the `dashboard-2-llm-d-traffic-admin` PersesDashboard and the `data-science-pipelines-operator-rhoai-service-monitor` ServiceMonitor, like this one:

```text
servicemonitors.monitoring.rhobs "..." is forbidden: ValidatingAdmissionPolicy 'authorize-cr-writes.observability.openshift.io'
with binding 'authorize-cr-writes.observability.openshift.io' denied request: COO requires create permission on
servicemonitors.authorization.observability.openshift.io in namespace "redhat-ods-monitoring"
```

### Diagnosis

COO 1.5.8 ships a `ValidatingAdmissionPolicy` named `authorize-cr-writes.observability.openshift.io` in `Deny` mode. It gates every write to Perses objects (`perses`, `persesdatasources`, `persesdashboards`) and to `monitoring.rhobs` objects such as `servicemonitors` and `monitoringstacks`. The writer needs `create`, `update` or `delete` on a matching virtual resource in the `authorization.observability.openshift.io` API group. That group is not discoverable, so `oc auth can-i` warns and says no even when the permission is there.

The RHOAI 3.6.0 operator does not have that permission. KServe fails on its `PersesDashboard` and never applies its serving config, and AI Pipelines fails on its `ServiceMonitor`. OpenShift Virtualization's own `PersesDashboard` is denied the same way on this cluster, so this is not a RHOAI-only problem.

```bash
oc get validatingadmissionpolicybinding authorize-cr-writes.observability.openshift.io \
  -o jsonpath='{.spec.validationActions}{"\n"}'
# ["Deny"]
```

### Workaround

Grant the virtual permissions to the RHOAI service accounts:

```bash
oc apply -f manifests/04-rhoai-config/coo-write-authorization.yaml
```

The manifest is a `ClusterRole` with `create`, `update` and `delete` on `authorization.observability.openshift.io`, bound to the service account groups of `redhat-ods-operator` and `redhat-ods-applications`. The grant needs the policy's subresources too. The AI Pipelines ServiceMonitor selects another namespace and uses `bearerTokenFile`, so with only the plain `servicemonitors` permission it is still denied on `servicemonitors/crossnamespace`, then on `servicemonitors/bearertokenfile`. Several RHOAI controllers write these objects (`rhods-operator`, `kserve-module-controller-manager`, `maas-controller`), which is why the binding covers both namespaces. Check both objects exist:

```bash
oc get clusterrole,clusterrolebinding rhoai-coo-write-authorization -o name
# clusterrole.rbac.authorization.k8s.io/rhoai-coo-write-authorization
# clusterrolebinding.rbac.authorization.k8s.io/rhoai-coo-write-authorization
```

KServe reconciled within five minutes. AI Pipelines kept its old failed condition until it was nudged:

```bash
oc annotate aipipelines default-aipipelines reconcile-nudge="$(date +%s)" --overwrite
```

The DSC was `Ready=True` about 20 seconds later (`setup-maas.sh` does this nudge for you):

```bash
oc get datasciencecluster default-dsc \
  -o jsonpath='{.status.conditions[?(@.type=="KserveReady")].status}{" "}{.status.conditions[?(@.type=="Ready")].status}{"\n"}'
# True True
``` `setup-maas.sh` applies the manifest in Phase 4 and Phase 7 whenever the policy exists, so a fresh install does not hit this.

## Issue 4: An Existing Kuadrant Instance in Another Namespace {#issue-4}

This one is environmental rather than a product defect, and the installer handles it, see below.

Only applies to clusters that already run RHCL for something else. Skip on a clean cluster.

### Symptoms

MaaS expects `Kuadrant`, `Authorino` and `Limitador` in `kuadrant-system`. A cluster that already uses RHCL may have them somewhere else, and the install then creates a second set.

### Diagnosis

The RHCL operator supports `AllNamespaces` install mode only, and runs with an empty `OPERATOR_NAMESPACE`:

```bash
oc get csv rhcl-operator.v1.5.3 -n <operator-ns> \
  -o jsonpath='{range .spec.installModes[*]}{.type}={.supported}{" "}{end}{"\n"}'
# OwnNamespace=false SingleNamespace=false MultiNamespace=false AllNamespaces=true
```

So it watches every namespace and will reconcile a second `Kuadrant` CR as well. There is no validating webhook to stop you. Both instances then manage the same gateways' EnvoyFilters, which is why one instance per cluster is the only safe arrangement.

### Workaround

Keep one `Kuadrant` instance. Back up the existing one, remove its policies and CR, and let MaaS create its own in `kuadrant-system`. The operator itself stays installed:

```bash
oc get kuadrant,authorino,limitador,authpolicy,ratelimitpolicy -A -o yaml > kuadrant-backup.yaml

oc delete authpolicy,ratelimitpolicy --all -n <their-namespace>
oc delete kuadrant <name> -n <their-namespace>
```

> [!WARNING]
> If the existing instance is managed by GitOps, deletions get reverted. Argo CD applications with `syncPolicy.automated.selfHeal: true` restore the CR within minutes, and an app-of-apps pattern also restores any change you make to the child application. Suspend automated sync on the parent and the child first, then delete.

`setup-maas.sh` detects an operator already subscribed from a different namespace, skips creating a duplicate `Subscription`, and waits for the CSV in the namespace where the operator actually lives instead of the one the manifest expects.

## Issue 5: The MetalLB Pool Can Land on a Node IP {#issue-5}

Not a product issue: this was a bug in this repo's own installer, fixed in ([#203](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/203)).

### Symptoms

After MaaS installs on a non-cloud cluster, the OpenShift console and OAuth stop answering. `curl` against the console route returns nothing at all.

### Diagnosis

On a platform with no cloud load balancer, the gateway Service stays `Pending` and the installer brings up MetalLB. The address for the pool used to be derived as "first node IP plus one". On a cluster whose nodes have consecutive addresses, that formula lands the pool on another node:

```bash
oc get nodes -o jsonpath='{range .items[*]}{range .status.addresses[?(@.type=="InternalIP")]}{.address}{"\n"}{end}{end}'
# 10.10.10.10
# 10.10.10.11   <- nodeIP+1 would claim this
# 10.10.10.12
```

MetalLB then advertises an address that a node already owns, and the two compete for port 443.

### Workaround

Never give MetalLB an address that belongs to a node. `setup-maas.sh` collects every node `InternalIP` and skips all of them when choosing the pool address, failing with an explicit message if it cannot find a free one rather than picking a colliding address. On the single-node test cluster the pool got `10.10.10.11`.

To check an existing install:

```bash
GW=$(oc get gateway maas-default-gateway -n openshift-ingress -o jsonpath='{.status.addresses[0].value}')
oc get nodes -o jsonpath='{.items[*].status.addresses[?(@.type=="InternalIP")].address}' | grep -q "$GW" \
  && echo "COLLISION: gateway address is a node IP" || echo "OK"
```

## Issue 6: The Gateway HPA Sits at Maximum Replicas {#issue-6}

Tracked upstream as [RHOAIENG-71755](https://redhat.atlassian.net/browse/RHOAIENG-71755) (gateway resource workaround, now in review) and [RHOAIENG-68589](https://redhat.atlassian.net/browse/RHOAIENG-68589) (gateway OOMKill). Worked around in this repo, see below.

Not specific to OpenShift 5, but easy to miss and expensive on a small cluster.

### Symptoms

With a low CPU request, the MaaS gateway runs at its replica ceiling with no traffic to justify it:

```bash
oc get hpa maas-default-gateway-openshift-default -n openshift-ingress
# TARGETS         MINPODS   MAXPODS   REPLICAS
# cpu: 186%/80%   2         10        10
```

Ten gateway pods, each with a 2Gi memory limit.

### Diagnosis

The gateway HPA scales on CPU utilization measured against the container's CPU **request**. With a `100m` request the 80% target is 80 millicores, and a gateway running the Kuadrant Wasm filters can idle above that. The HPA then scales up until it hits `maxReplicas` and stays there.

### Workaround

Give the HPA a realistic baseline by raising the CPU **request**. `manifests/02-platform-config/gateway-resources.yaml` ships `cpu: 500m` instead of `100m`, so a fresh install gets this by default. The Gateway picks it up through `spec.infrastructure.parametersRef`, so no Deployment patch is needed.

For a cluster already installed, re-apply the ConfigMap:

```bash
oc apply -f manifests/02-platform-config/gateway-resources.yaml

# Istio merges it into the Deployment within seconds
oc get deployment maas-default-gateway-openshift-default -n openshift-ingress \
  -o jsonpath='{.spec.template.spec.containers[0].resources.requests.cpu}{"\n"}'
```

Measured on the test cluster with the shipped default: request `500m`, the HPA at `cpu: 1%/80%` with 1 replica, and the gateway using about 5m CPU and 350Mi memory.

> [!NOTE]
> The gateway still spikes above the threshold while it compiles the Wasm filters at startup, so you may briefly see it scale up after a rollout. That is the HPA doing its job. The problem being fixed here is it never scaling back *down*.

Keep the 2Gi memory limit. That is the [RHOAIENG-68589](https://redhat.atlassian.net/browse/RHOAIENG-68589) workaround and it is still required: the gateway container defaults to 1Gi.

## Verification Results

Measured on the cluster described above, RHOAI 3.6.0, after applying the workarounds.

| Check | Result | Detail |
| --- | --- | --- |
| `verify.sh` end-to-end | 15 / 15 | Includes inference HTTP 200, unauthenticated 401, invalid token 401, rate limiting 1 allowed and 15 limited out of 16 |
| Independent inference | PASS | API key on `simulator-free`, model `facebook/opt-125m` listed, chat completion HTTP 200 |
| Gateway address | PASS | MetalLB assigned `10.10.10.11`, which is not the node address |
| Gateway memory and restarts | PASS | 2Gi limit, 0 restarts, no OOMKill |
| Console and OAuth | PASS | HTTP 200, so no MetalLB collision |
| RHOAI dashboard | PASS | HTTP 301, then the OAuth login page |
| `llm` namespace labels | PASS | `dashboard`, `gateway-access` and `generated-namespace` all present |
| RHCL | PASS | 1.5.3, `Succeeded`, channel `stable-1.5` |
| Model storage init | PASS | No pods stuck in `Init` |
| MaaS CRDs | PASS | `maasmodelrefs`, `maasauthpolicies`, `maassubscriptions`, `externalmodels` and the tenant CRDs registered |
| Health endpoint | PASS | Returns `{"status":"healthy"}` |
| DSC readiness | PASS | `Ready=True`, `ModelsAsAServiceReady=True`, `postgres`, `maas-api` (in `redhat-ai-gateway-infra`), `maas-controller` and `authorino` each at 1 replica |

### Operator Versions

| Operator | Version |
| --- | --- |
| RHOAI | 3.6.0 (`stable-3.6`) |
| Red Hat Connectivity Link | 1.5.3 (`stable-1.5`) |
| cert-manager | 1.21.1 |
| Leader Worker Set | 1.0.1 |
| Cluster Observability Operator | 1.5.8 |
| Istio (ingress operator managed) | 1.30.5 |
| MetalLB | 5.0.0 |

## Troubleshooting Quick Reference

| Symptom | Cause |
| --- | --- |
| Subscription sits with no InstallPlan and no CSV, and other operators in `openshift-operators` stop installing | The RHCL `stable` channel does not exist on OpenShift 5. See [Issue 1](#issue-1). Run `oc get packagemanifest -n openshift-marketplace --field-selector metadata.name=<pkg>` to see which channels a package has. |
| `Kuadrant` stays `Ready=False` with `AuthorinoNotReady` | The Authorino Service lost its serving-cert annotation under RHCL 1.5. See [Issue 1](#issue-1). |
| `OdhDashboardConfig ... is invalid: no such key: externalModels` | The 3.6 rule for the deprecated flag. Use `odh-dashboard-config-36.yaml`, see [Issue 2](#issue-2). |
| `KserveReady=False` with `DeployFailed`, operator log shows `authorize-cr-writes.observability.openshift.io` denials | COO 1.5.8 admission policy. Apply `coo-write-authorization.yaml`, see [Issue 3](#issue-3). |
| Two sets of Authorino and Limitador pods | More than one `Kuadrant` CR on the cluster. See [Issue 4](#issue-4). |
| Console and OAuth stop answering after install | MetalLB is advertising an address that belongs to a node. See [Issue 5](#issue-5). |
| Gateway pods `CrashLoopBackOff` with exit code 137 | The 1Gi default memory limit. Apply the `maas-gateway-options` ConfigMap, see [Issue 6](#issue-6). |
| Pods stay `Pending` with `Too many pods` on a single node | The default 250-pod limit. Raise `maxPods`, see [Test Cluster](#test-cluster). |
