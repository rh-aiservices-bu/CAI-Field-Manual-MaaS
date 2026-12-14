---
title: "Post-Upgrade Troubleshooting (3.5 → 3.6)"
description: Known issues and workarounds for customers who upgraded Red Hat OpenShift AI from 3.5 to 3.6 with Models as a Service enabled.
weight: 40
---

This page covers known issues and workarounds for customers who upgraded Red Hat OpenShift AI from 3.5 to 3.6 with Models as a Service enabled. Every issue here was reproduced on a live cluster during a 3.5.4 to 3.6.0 upgrade, and every workaround was verified on the same cluster.

> [!IMPORTANT]
> This guide is not a replacement for the official Red Hat OpenShift AI release notes. Always check them for the latest updates. There is no 3.6 product tree on the Red Hat documentation site yet: the 3.6 notes are published under 3.5 as [3.6 Early Access - Known Issues](https://docs.redhat.com/en/documentation/red_hat_openshift_ai_self-managed/3.5/html/3.6_early_access_release_notes/release-notes-3-6-ea2_release-notes-3-6-ea2#known-issues-3-6-ea2_release-notes-3-6-ea2), and the [3.5 Known Issues](https://docs.redhat.com/en/documentation/red_hat_openshift_ai_self-managed/3.5/html/release_notes/known-issues_relnotes) still apply to most of the stack.

> [!TIP]
> For step-by-step migration instructions, see [Platform Upgrade (3.5 -> 3.6)]({{< relref "/maas/upgrade/platform-upgrade-36" >}}). That page lists what changes between the two releases. This page is for when something is already broken.

> [!NOTE]
> The good news first: the Models as a Service **data plane is not disturbed** by this upgrade. The gateway, the `LLMInferenceService`, the `MaaSModelRef`, the subscriptions and the auth policy all keep their original objects, and inference keeps working while the control plane sorts itself out. On the test cluster `ModelsAsAServiceReady` stayed `True` for the whole upgrade, including the 12 minutes the DataScienceCluster spent unhealthy from [Issue 1](#issue-1).

## Issue 1: aipipelines Module Never Reports Ready, DSC Stuck Not Ready {#issue-1}

**Jira:** [RHAI-135889](https://issues.redhat.com/browse/RHAI-135889)

This is the one issue every 3.5 to 3.6 upgrade hits. The pipelines component was renamed between the releases: 3.5 owns `datasciencepipelines.components.platform.opendatahub.io`, 3.6 drops it and uses `aipipelines.components.platform.opendatahub.io` instead. The 3.6 operator creates `AIPipelines/default-aipipelines` and then loops forever trying to provision it, because the pipelines objects it inherits from 3.5 are never adopted:

- the old `DataSciencePipelines/default-datasciencepipelines` CR is still there, and nothing in 3.6 watches that kind any more
- the pipelines operator Deployment still carries `platform.opendatahub.io/part-of: datasciencepipelines`, where 3.6 expects `platform`

> [!NOTE]
> RHAI-135889 was filed against 3.6.0-ea.2, where the module reported the blocking link explicitly: `ProvisioningSucceeded=False MonitoringReconcileFailed`, because the old CR still owned the DSPO ServiceMonitor with `controller: true`. On 3.6.0 GA the module reported **no conditions at all**, so that message is not there to find. The ServiceMonitor owner was not captured during the GA stall, so whether it is the same blocking link is unconfirmed. Both workarounds below clear it.

Models as a Service is not affected. The damage is that the DataScienceCluster never reaches `Ready`, so anything that gates on DSC Ready waits forever (including `setup-maas.sh` phase 4), and a cluster admin is left looking at a permanently unhealthy DSC.

### Symptoms

- DSC `Ready=False` with `Some modules are not ready: aipipelines`, and it does not clear on its own
- `AIPipelines/default-aipipelines` has no status conditions at all
- The operator logs `provisioning module operator` for `aipipelines` every 10 to 60 seconds, forever
- `DataSciencePipelines/default-datasciencepipelines` is still present and `Ready=True`, under a CRD 3.6 no longer owns
- Every other module is fine: Kserve, Dashboard, AIGateway, Ray and TrustyAI all reach `observedGeneration: 2` and `Ready=True`

### Diagnosis

```sh
oc get dsc default-dsc \
  -o jsonpath='{.status.conditions[?(@.type=="Ready")].status} {.status.conditions[?(@.type=="Ready")].message}{"\n"}'
oc get aipipelines.components.platform.opendatahub.io default-aipipelines \
  -o jsonpath='gen={.metadata.generation} observedGen={.status.observedGeneration} conditions={.status.conditions}{"\n"}'
```

Output:

```text
False Some modules are not ready: aipipelines
gen=1 observedGen= conditions=
```

Check the two leftovers. The Deployment still carries the old module label:

```sh
oc get deploy data-science-pipelines-operator-controller-manager \
  -n redhat-ods-applications \
  -o jsonpath='{.metadata.labels.platform\.opendatahub\.io/part-of}{"\n"}'
```

Output (3.6 expects `platform`, not the module name):

```text
datasciencepipelines
```

And the old CR is still there, possibly still owning the DSPO ServiceMonitor:

```sh
oc get datasciencepipelines.components.platform.opendatahub.io
oc get servicemonitor data-science-pipelines-operator-service-monitor \
  -n redhat-ods-applications \
  -o jsonpath='{range .metadata.ownerReferences[*]}{.kind}/{.name} controller={.controller}{"\n"}{end}'
```

Output while the upgrade is stuck:

```text
NAME                       READY   REASON
default-datasciencepipelines   True
DataSciencePipelines/default-datasciencepipelines controller=true
```

Confirm the operator is stuck in the provisioning loop:

```sh
oc logs -n redhat-ods-operator deploy/rhods-operator --tail=200 \
  | grep aipipelines | tail -3
```

Output:

```text
{"level":"info","msg":"provisioning module operator","module":"aipipelines","runlevel":"20"}
{"level":"info","msg":"provisioning module operator","module":"aipipelines","runlevel":"20"}
{"level":"info","msg":"provisioning module operator","module":"aipipelines","runlevel":"20"}
```

### Workaround

Two things to clear, and either one may be enough on your build. Start with the old CR, which is what RHAI-135889 documents:

```sh
oc delete datasciencepipelines.components.platform.opendatahub.io \
  default-datasciencepipelines --ignore-not-found
```

Nothing in 3.6 watches that kind, so if the CR has a finalizer the delete hangs in `Terminating`. Clear it by hand:

```sh
oc patch datasciencepipelines.components.platform.opendatahub.io \
  default-datasciencepipelines --type=merge \
  -p '{"metadata":{"finalizers":null}}'
```

If the module still reports nothing, delete the stale Deployment too. The 3.6 operator recreates it with the right labels. This is what cleared it on 3.6.0 GA:

```sh
oc delete deploy data-science-pipelines-operator-controller-manager \
  -n redhat-ods-applications
```

Verify (about two minutes end to end on the test cluster):

```sh
oc get deploy data-science-pipelines-operator-controller-manager \
  -n redhat-ods-applications \
  -o jsonpath='{.metadata.labels.platform\.opendatahub\.io/part-of}{"\n"}'
oc get aipipelines.components.platform.opendatahub.io default-aipipelines \
  -o jsonpath='{.status.conditions[?(@.type=="Ready")].status} {.status.conditions[?(@.type=="Ready")].message}{"\n"}'
oc get dsc default-dsc \
  -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}{"\n"}'
```

Expected output:

```text
platform
True AIPipelines is ready
True
```

Measured timeline on the test cluster:

| Time | Event |
| --- | --- |
| 12:14:28 | channel patched `stable-3.5` to `stable-3.6` |
| 12:18:30 | CSV `rhods-operator.3.6.0` reaches `Succeeded` |
| 12:17 to 12:29 | DSC `Ready=False`, `aipipelines` has no status |
| 12:28:00 | stale deployment deleted |
| 12:29:46 | deployment recreated with `part-of=platform` |
| 12:31:15 | `AIPipelines Ready=True`, DSC `Ready=True` |

> [!NOTE]
> On the GA cluster, deleting the Deployment also cleared the orphaned `default-datasciencepipelines` CR, so a separate delete was not needed. RHAI-135889 also notes that after clearing the leftovers the DSC condition can keep showing the old error, and that restarting `rhods-operator` makes it re-aggregate.

## Issue 2: TrainingOperator Is Silently Disabled but Keeps Running {#issue-2}

**Jira:** [RHAI-151063](https://issues.redhat.com/browse/RHAI-151063)

On a fresh 3.6 install the webhook refuses a DataScienceCluster that sets `trainingoperator: Managed` and tells you exactly what to do ("Set managementState to Removed, then delete the TrainingOperator CR to clean up. Use Trainer v2 instead."). On the upgrade path nobody says anything, and the cleanup half never happens: the component is turned off without asking, the field you would manage it through is gone from `v3` (the version 3.6 persists objects as), and the module CR keeps its pod running unmanaged.

### Symptoms

- `TrainingOperatorReady` has disappeared from the DSC conditions
- `spec.components.trainingoperator` is absent when you read the DSC normally
- `kubeflow-training-operator` is still running in `redhat-ods-applications`
- `TrainingOperator/default-trainingoperator` is still `Ready=True`, still annotated with the **3.5** version

### Diagnosis

```sh
# Not in the v3 schema at all; v2 is reconstructed by the conversion webhook and says Removed
oc get dsc default-dsc -o jsonpath='v3=[{.spec.components.trainingoperator}]{"\n"}'
oc get datasciencecluster.v2.datasciencecluster.opendatahub.io default-dsc \
  -o jsonpath='v2={.spec.components.trainingoperator.managementState}{"\n"}'

# But the CR and its workload are still there
oc get trainingoperators.components.platform.opendatahub.io \
  -o jsonpath='{range .items[*]}{.metadata.name} version={.metadata.annotations.platform\.opendatahub\.io/version} ready={.status.conditions[?(@.type=="Ready")].status}{"\n"}{end}'
oc get deploy kubeflow-training-operator -n redhat-ods-applications
```

Output:

```text
v3=[]
v2=Removed
default-trainingoperator version=3.5.4 ready=True
NAME                         READY   UP-TO-DATE   AVAILABLE   AGE
kubeflow-training-operator   1/1     1            1           45m
```

The CR's owner reference also still points at the deprecated API:

```sh
oc get trainingoperators.components.platform.opendatahub.io default-trainingoperator \
  -o jsonpath='{.metadata.ownerReferences[0].apiVersion} {.metadata.ownerReferences[0].kind}{"\n"}'
```

Output:

```text
datasciencecluster.opendatahub.io/v2 DataScienceCluster
```

### Workaround

Delete the module CR. Its deployment goes with it, and the DSC stays healthy:

```sh
oc delete trainingoperators.components.platform.opendatahub.io default-trainingoperator
```

Verify:

```sh
oc get trainingoperators.components.platform.opendatahub.io 2>&1 | tail -1
oc get deploy kubeflow-training-operator -n redhat-ods-applications 2>&1 | tail -1
oc get dsc default-dsc -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}{"\n"}'
```

Expected output:

```text
No resources found
Error from server (NotFound): deployments.apps "kubeflow-training-operator" not found
True
```

> [!WARNING]
> Do not try to re-enable `trainingoperator` on 3.6. It is not in the `v3` schema. Use the separate `trainer` component (Trainer v2) instead, which is unaffected by this.

## Issue 3: dashboardConfig.connectionTest Is Pruned on Upgrade {#issue-3}

**Jira:** [RHAI-150878](https://issues.redhat.com/browse/RHAI-150878)

`OdhDashboardConfig` keeps the same CRD version (`v1alpha`) across the upgrade, but the 3.6 schema drops the `connectionTest` property. Anyone who set it on 3.5 loses the value silently: the field is pruned, an `oc patch` putting it back is accepted and then reads back empty, and a GitOps manifest that still carries it drifts forever.

### Symptoms

- A field you set on 3.5 is simply not there after the upgrade
- `oc patch` reports `patched` but the value does not persist
- ArgoCD or another GitOps controller shows the dashboard config permanently `OutOfSync` and cannot fix it

### Diagnosis

```sh
oc get crd odhdashboardconfigs.opendatahub.io -o json \
  | jq '[.spec.versions[] | select(.name=="v1alpha")
         | .schema.openAPIV3Schema.properties.spec.properties.dashboardConfig.properties
         | {props: (keys|length), connectionTest: (has("connectionTest"))}]'
```

Output on 3.6 (on 3.5 this reads `"props": 67, "connectionTest": true`):

```json
[
  {
    "props": 78,
    "connectionTest": false
  }
]
```

So the 3.6 schema gained 11 properties overall and still dropped this one. There is no `x-kubernetes-preserve-unknown-fields` on `dashboardConfig`, which is why the value is pruned rather than kept as an unknown field.

### Workaround

There is no way to keep the field on 3.6. What you can do:

1. Record the value **before** upgrading, so you know what you had:

   ```sh
   oc get odhdashboardconfig odh-dashboard-config -n redhat-ods-applications \
     -o jsonpath='{.spec.dashboardConfig.connectionTest}{"\n"}'
   ```

2. Remove `connectionTest` from any GitOps manifest for 3.6 clusters, otherwise the application never reconciles clean.

3. If your application is already stuck, drop the field from the source manifest and let it re-sync:

   ```sh
   oc get application <your-rhoai-app> -n openshift-gitops \
     -o jsonpath='{.status.sync.status}{"\n"}'
   ```

   Expected output once the field is gone from the source:

   ```text
   Synced
   ```

## Issue 4: Reinstalling a Different Version Leaves Broken ai-gateway Objects Behind {#issue-4}

**Jira:** [RHAI-151062](https://issues.redhat.com/browse/RHAI-151062)

This one is not an upgrade problem, it is a **downgrade and reinstall** problem, and it is the practical reason you cannot step back to 3.5 once you are on 3.6.

The ai-gateway controller creates three objects in `openshift-ingress` that nothing garbage-collects on 3.6, because 3.6 creates them without an owner reference:

- `Deployment/payload-processing`
- `Deployment/payload-pre-processing`
- `ConfigMap/payload-processing-plugins`

They survive DSC deletion, operator uninstall, CRD deletion and a complete RHOAI uninstall. When a different RHOAI version then applies its own shape of those objects, the apply fails and Models as a Service never reaches Ready.

> [!NOTE]
> A normal 3.5 to 3.6 **upgrade does not hit this.** With the controller running, 3.6 replaces the 3.5-created Deployment correctly, across the immutable selector change, and rewrites the ConfigMap. This was tested explicitly. The failure only appears when you uninstall one version and install another.

> [!NOTE]
> An **operator-level** reinstall - subscription and CSV deleted, DSC kept - does report `PlatformReconcileFailed`, but it clears itself. The reason text is `cleanup IPP resources: IPP writer openshift-ingress/payload-processing is terminating; defer IPP-owned HTTPRoute cleanup`, and the controller deletes and recreates both Deployments on its own. On a 3.5.6 to 3.6.0 reinstall it took about two minutes from `rhods-operator.3.6.0` reaching `Succeeded`. Wait that long before reaching for the workaround below, otherwise you delete objects the controller is already replacing.

The two releases disagree about the implementation, which is what makes the leftovers fatal:

| | RHOAI 3.5.4 | RHOAI 3.6.0 |
| --- | --- | --- |
| image | `odh-ai-gateway-payload-processing-rhel9` (llm-d IPP) | `odh-praxis-extproc-rhel9` (Praxis extproc) |
| ConfigMap keys | `custom-ipp-config.yaml`, `custom-pre-processing-ipp-config.yaml` | `extproc.yaml`, `pre-extproc.yaml` |
| ports | grpc 9004, metrics 9005 | grpc 9004, health 50052, metrics 9090 |
| readiness probe | `tcpSocket` | `grpc` |
| `spec.selector` | `app`, `component`, `name`, `part-of` | `app` only |
| `payload-pre-processing` | not present | present |
| owner reference | `Config/default` | none |

`spec.selector` is immutable, so the old object can never be updated into the new shape.

### Symptoms

- `MaasTenantConfig` is `Ready=False` with `PlatformReconcileFailed`
- The failure propagates: `AITenant Ready=False TenantConfigNotReady`, `configs.maas/default Ready=False OperandNotReady`, DSC `ModelsAsAServiceReady=False`
- Traffic still works. On the test cluster 14 of 15 verification checks passed, inference returned 200, API keys and rate limiting were fine. It is a reconcile loop that never converges, not an outage.
- If you only delete the Deployment and leave the ConfigMap, the new pod CrashLoopBackOffs instead

### Diagnosis

```sh
oc get maastenantconfig -A \
  -o jsonpath='{range .items[*]}{.metadata.name} {.status.conditions[?(@.type=="Ready")].status} {.status.conditions[?(@.type=="Ready")].reason}{"\n"}{end}'
oc get maastenantconfig default-tenant -n models-as-a-service \
  -o jsonpath='{.status.conditions[?(@.type=="Ready")].message}{"\n"}'
```

Output:

```text
default-tenant False PlatformReconcileFailed
apply: apply Deployment openshift-ingress/payload-processing: Deployment.apps "payload-processing" is invalid: [spec.template.spec.containers[0].ports[3].name: Duplicate value: "metrics", spec.template.spec.containers[0].readinessProbe.grpc: Forbidden: may not specify more than 1 handler type, spec.selector: Invalid value: ...: field is immutable]
```

Check whether the leftovers are unowned:

```sh
oc get deploy payload-processing payload-pre-processing \
  -n openshift-ingress \
  -o jsonpath='{range .items[*]}{.metadata.name} created={.metadata.creationTimestamp} owners={.metadata.ownerReferences}{"\n"}{end}'
```

Output (no owners, and a creation timestamp from the previous install):

```text
payload-processing created=2026-12-09T23:29:59Z owners=
payload-pre-processing created=2026-12-09T23:29:59Z owners=
```

If you delete only the Deployment, the pod fails on the wrong ConfigMap keys:

```text
{"level":"error","logger":"setup","msg":"failed to load config from a file",
 "file":"/config/custom-ipp-config.yaml",
 "error":"open /config/custom-ipp-config.yaml: no such file or directory"}
```

### Workaround

Delete all three objects together and let the running controller recreate them:

```sh
oc delete deploy payload-processing payload-pre-processing -n openshift-ingress
oc delete cm payload-processing-plugins -n openshift-ingress
```

Verify both pods come back and the tenant reconciles:

```sh
oc get deploy payload-processing payload-pre-processing -n openshift-ingress
oc get cm payload-processing-plugins -n openshift-ingress -o jsonpath='{.data}' \
  | jq -r 'keys | join(", ")'
oc get maastenantconfig default-tenant -n models-as-a-service \
  -o jsonpath='{.status.conditions[?(@.type=="Ready")].status} {.status.conditions[?(@.type=="Ready")].reason}{"\n"}'
oc get dsc default-dsc \
  -o jsonpath='{.status.conditions[?(@.type=="ModelsAsAServiceReady")].status}{"\n"}'
```

Expected output on 3.6 (both pods back and the ConfigMap rewritten with the 3.6 keys; the AGE column reflects whenever the controller last recreated them, so right after the workaround it is seconds, not minutes):

```text
NAME                     READY   UP-TO-DATE   AVAILABLE   AGE
payload-processing       1/1     1            1           30m
payload-pre-processing   1/1     1            1           30m
extproc.yaml, pre-extproc.yaml
True Reconciled
True
```

> [!WARNING]
> Red Hat does not support downgrading Red Hat OpenShift AI. Beyond these leftovers, OLM itself refuses to install 3.5 over 3.6, because two CRDs would lose a stored API version: `datascienceclusters` (3.6 serves `v2`, `v3`; 3.5 serves `v1`, `v2`) and `platforms.config.opendatahub.io` (3.6 serves `v1alpha1`, `v1alpha2`; 3.5 serves `v1alpha1`). Treat the move to 3.6 as one-way and take a backup first.

## Issue 5: Tenant Objects Cannot Be Deleted After the DSC Is Gone {#issue-5}

**Jira:** [RHAI-151061](https://issues.redhat.com/browse/RHAI-151061)

A teardown-order trap that bites during any migration work where you delete the DataScienceCluster. `maas-controller` runs in `redhat-ods-applications` and owns the finalizers on the tenant objects. Deleting the DSC removes that controller, so the finalizers are never cleared and the objects can never be deleted. The namespaces holding them then stay `Terminating` forever.

Finalizers involved:

| Object | Finalizers |
| --- | --- |
| `AITenant` | `maas.opendatahub.io/aitenant-cleanup` |
| `MaasTenantConfig` | `maas.opendatahub.io/tenant-cleanup`, `ai-gateway-controller.opendatahub.io/praxis-cleanup` |
| `configs.maas` | none, deletes cleanly |

### Symptoms

- `oc delete aitenant ...` prints `deleted` and then hangs until it times out, exit code 1
- `ai-tenants` or `models-as-a-service` namespace stuck `Terminating`
- `maas-controller` is not in the deployment list any more, only `maas-api`

### Diagnosis

```sh
oc get deploy -A | grep -i maas
oc get aitenants.maas.opendatahub.io models-as-a-service -n ai-tenants \
  -o jsonpath='deletionTimestamp={.metadata.deletionTimestamp} finalizers={.metadata.finalizers}{"\n"}'
```

Output (note `maas-controller` is missing, and the object is wedged):

```text
redhat-ai-gateway-infra   maas-api   1/1   1   1   12h
deletionTimestamp=2026-12-10T11:40:53Z finalizers=["maas.opendatahub.io/aitenant-cleanup"]
```

### Workaround

The right fix is ordering: delete the tenant objects **before** the DataScienceCluster, while `maas-controller` is still alive to run its finalizers.

If you are already stuck, strip the finalizers by hand:

```sh
oc patch aitenants.maas.opendatahub.io models-as-a-service -n ai-tenants \
  --type merge -p '{"metadata":{"finalizers":[]}}'
oc patch maastenantconfigs.maas.opendatahub.io default-tenant -n models-as-a-service \
  --type merge -p '{"metadata":{"finalizers":[]}}'
```

Verify the objects and their namespaces go away:

```sh
oc get aitenants.maas.opendatahub.io -A 2>&1 | tail -1
oc get ns ai-tenants models-as-a-service 2>&1 | tail -2
```

Expected output:

```text
No resources found
Error from server (NotFound): namespaces "ai-tenants" not found
Error from server (NotFound): namespaces "models-as-a-service" not found
```

> [!NOTE]
> `cleanup-maas.sh --keep-operators` runs into this by design: it deletes the DSC in phase 4 but the tenant objects in phase 7, which `--keep-operators` skips. A full `cleanup-maas.sh` run (no `--keep-operators`) does not have the problem.

## Still Applies From the 3.4 to 3.5 Upgrade {#still-applies}

These issues are not specific to 3.6 but can still bite you after it. They are documented on the previous page:

| Issue | Where |
| --- | --- |
| MaaS gateway namespace label | [Issue 3]({{< relref "/maas/upgrade/post-upgrade-troubleshooting#issue-3" >}}) |
| Gateway hostname discovery (ClusterIP + Route) | [Issue 4]({{< relref "/maas/upgrade/post-upgrade-troubleshooting#issue-4" >}}) |
| Payload-processing OOMKill | [Issue 5]({{< relref "/maas/upgrade/post-upgrade-troubleshooting#issue-5" >}}) |
| RHCL 1.4.x rate limiting and gateway OOM | [Issue 6]({{< relref "/maas/upgrade/post-upgrade-troubleshooting#issue-6" >}}) |
| WASM auth timeout under load | [Issue 7]({{< relref "/maas/upgrade/post-upgrade-troubleshooting#issue-7" >}}) |
| Envoy ext_proc body corruption | [Issue 8]({{< relref "/maas/upgrade/post-upgrade-troubleshooting#issue-8" >}}) |
| Token rate limiting (HTTP 429) | [Issue 9]({{< relref "/maas/upgrade/post-upgrade-troubleshooting#issue-9" >}}) |
| Observability metrics zero behind an HTTP proxy | [Issue 11]({{< relref "/maas/upgrade/post-upgrade-troubleshooting#issue-11" >}}) |
| HTTPRoute rule name collision (multi-model gateway) | [Issue 12]({{< relref "/maas/upgrade/post-upgrade-troubleshooting#issue-12" >}}) |
| Stale DNSRecord after a gateway service type change | [Issue 13]({{< relref "/maas/upgrade/post-upgrade-troubleshooting#issue-13" >}}) |

Four of the fourteen on that page do not apply to a 3.5 to 3.6 hop, so you can skip them:

| Skipped | Why |
| --- | --- |
| Issue 1, MCP Lifecycle Operator OOM | fixed in RHOAI 3.5.1, so a cluster on 3.5 is already past it |
| Issue 2, ExternalModel migration | that API move was the 3.4 to 3.5 hop. On 3.5 you are already on `ExternalProvider` |
| Issue 10, duplicate Playground endpoints | the 3.6 deployment UI no longer lets a model be published to MaaS and added as an AI asset at the same time |
| Issue 14, LlamaStackOperator/OGX conflict | `llamastackoperator` is not in the 3.6 schema at all |

## Quick Reference: Triage Order

When you hit problems after upgrading from 3.5 to 3.6, check in this order:

| Step | Check | Fix |
| --- | --- | --- |
| 1 | Is DSC Ready? (`oc get dsc default-dsc -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}'`) | If the message says `aipipelines`, clear the 3.5 pipelines leftovers ([Issue 1](#issue-1)) |
| 2 | Is MaaS enabled? (`oc get dsc default-dsc -o jsonpath='{.status.conditions[?(@.type=="ModelsAsAServiceReady")].status}'`) | If `False`, check the tenant config message ([Issue 4](#issue-4)) |
| 3 | Is the tenant reconciling? (`oc get maastenantconfig -A`) | `PlatformReconcileFailed` means leftover `openshift-ingress` objects ([Issue 4](#issue-4)) |
| 4 | Is `kubeflow-training-operator` still running? (`oc get deploy -n redhat-ods-applications \| grep kubeflow`) | Delete the orphaned module CR ([Issue 2](#issue-2)) |
| 5 | Did a dashboard field disappear? | `connectionTest` is pruned by the 3.6 schema ([Issue 3](#issue-3)) |
| 6 | Namespace stuck `Terminating` after deleting the DSC? | Strip the tenant finalizers ([Issue 5](#issue-5)) |
| 7 | Still failing? | Check the [3.4 to 3.5 issues](#still-applies) that carry over |

## References

- [RHOAI 3.6 Early Access - Known Issues](https://docs.redhat.com/en/documentation/red_hat_openshift_ai_self-managed/3.5/html/3.6_early_access_release_notes/release-notes-3-6-ea2_release-notes-3-6-ea2#known-issues-3-6-ea2_release-notes-3-6-ea2) - there is no 3.6 GA release notes page yet, the 3.6 notes sit under the 3.5 documentation tree
- [RHOAI 3.5 Release Notes - Known Issues](https://docs.redhat.com/en/documentation/red_hat_openshift_ai_self-managed/3.5/html/release_notes/known-issues_relnotes) - still applies to most of the stack on 3.6
- [Platform Upgrade (3.5 -> 3.6)]({{< relref "/maas/upgrade/platform-upgrade-36" >}})
- [Post-Upgrade Troubleshooting (3.4 -> 3.5)]({{< relref "/maas/upgrade/post-upgrade-troubleshooting" >}})
- [RHAI-150878 - dashboardConfig.connectionTest pruned on 3.6](https://issues.redhat.com/browse/RHAI-150878)
- [RHAI-135889 - old DataSciencePipelines CR blocks AIPipelines on the 3.5 to 3.6 upgrade](https://issues.redhat.com/browse/RHAI-135889)
- [RHAI-151063 - upgrade disables TrainingOperator but leaves the CR and pod running](https://issues.redhat.com/browse/RHAI-151063)
- [RHAI-151062 - payload-processing objects survive an uninstall and break the next install](https://issues.redhat.com/browse/RHAI-151062)
- [RHAI-151061 - AITenant and MaasTenantConfig cannot be deleted once the DSC is gone](https://issues.redhat.com/browse/RHAI-151061)
