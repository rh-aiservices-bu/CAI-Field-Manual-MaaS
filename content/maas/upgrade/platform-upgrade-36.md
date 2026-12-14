---
title: "Platform Upgrade (3.5 → 3.6)"
description: Migrate your Models as a Service configuration after upgrading the Red Hat OpenShift AI operator from 3.5 to 3.6 - the DataScienceCluster v2 to v3 conversion, the fields that disappear, and the two modules that need manual cleanup.
weight: 30
---

This page walks through upgrading a working Models as a Service install from Red Hat OpenShift AI 3.5 to 3.6. The operator upgrade itself is handled by OLM (change the subscription channel from `stable-3.5` to `stable-3.6`). This guide covers everything else: the DataScienceCluster v2 to v3 conversion, the component fields that disappear, and the two leftovers that keep the DataScienceCluster from reaching `Ready`.

> [!IMPORTANT]
> This guide is not a replacement for the official Red Hat OpenShift AI release notes. Always check them for the latest updates. There is no 3.6 product tree on the Red Hat documentation site yet: the 3.6 notes are published under 3.5 as [3.6 Early Access - Known Issues](https://docs.redhat.com/en/documentation/red_hat_openshift_ai_self-managed/3.5/html/3.6_early_access_release_notes/release-notes-3-6-ea2_release-notes-3-6-ea2#known-issues-3-6-ea2_release-notes-3-6-ea2), and the [3.5 Known Issues](https://docs.redhat.com/en/documentation/red_hat_openshift_ai_self-managed/3.5/html/release_notes/known-issues_relnotes) still apply to most of the stack.

> [!NOTE]
> Validated end to end on RHOAI 3.5.4 to 3.6.0, OCP 4.21.45, RHCL 1.4.3, single-node OpenShift on AWS. The steps are the same for 3.5.5. At the time of testing 3.6 was only published in the pre-GA catalog fragment, so the channel switch below was done inside that catalog; once 3.6 is in the standard operator index it is a plain `stable-3.5` to `stable-3.6` switch with no source change.

## Prerequisites

- Models as a Service is working on 3.5 (if it is broken before the upgrade, fix that first)
- `cluster-admin` access
- The subscription channel is `stable-3.5`

Check where you are starting from:

```sh
oc get csv -n redhat-ods-operator | grep rhods-operator
oc get sub rhods-operator -n redhat-ods-operator \
  -o jsonpath='{.spec.channel}{"\n"}'
oc get dsc default-dsc \
  -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}{"\n"}'
```

Expected output:

```text
rhods-operator.3.5.4   Red Hat OpenShift AI   3.5.4   rhods-operator.3.5.3   Succeeded
stable-3.5
True
```

## What Changes

3.6 moves the DataScienceCluster to a new API version and reorganises the component tree. Nothing in the data plane moves: the gateway, the models, the subscriptions and the auth policies all survive the upgrade untouched.

| Area | 3.5 | 3.6 |
| --- | --- | --- |
| **DSC API versions** | `v1` served, `v2` storage | `v2` served and deprecated, `v3` storage |
| **Pipelines component** | module `datasciencepipelines` | module `aipipelines`, old CRD no longer watched, leftovers block the new module ([Issue 1]({{< relref "/maas/upgrade/post-upgrade-troubleshooting-36#issue-1" >}})) |
| **`trainingoperator`** | `Managed`, `TrainingOperatorReady=True` | absent from `v3`, forced to `Removed` in `v2`, CR and pod left behind ([RHAI-151063](https://issues.redhat.com/browse/RHAI-151063), [Issue 2]({{< relref "/maas/upgrade/post-upgrade-troubleshooting-36#issue-2" >}})) |
| **`kserve.modelsAsService`** | present, deprecated | absent from the `v3` schema |
| **`kserve.wva`** | present | gone |
| **`kserve.modelExpress`** | not present | new, defaults to `Removed` |
| **`feastoperator`** | top-level component | folded into `data.featureStore` |
| **`modelregistry`** | top-level component | folded into `aiHub` |
| **`llamastackoperator`** | present, must be `Removed` | gone from the schema |
| **`dashboard`** | one `managementState` | nested `standard` and `maasPortal` |
| **New components** | - | `aiHub`, `data`, `databaseservice`, `sparkoperator`, `mcplifecycleoperator`, `aigateway.aiGrid`, `aigateway.batchGateway`, `workbenches.workbenchesV2` |
| **New status conditions** | - | `AIHubReady`, `DataReady`, `AIGridReady`, `DatabaseServiceReady`, `MaaSPortalAvailable`, `WorkbenchesV2Ready`, `KserveConfidentialContainerDependencies` |
| **Removed status conditions** | `FeastOperatorReady`, `ModelRegistryReady`, `TrainingOperatorReady`, `ProvisioningProgress` | - |
| **payload-processing** | llm-d IPP image, config key `custom-ipp-config.yaml` | Praxis extproc image, config keys `extproc.yaml` and `pre-extproc.yaml` |
| **New CRD** | - | `aiguardrails.aigateway.opendatahub.io` |
| **New EnvoyFilters** | - | `maas-gateway-body-buffer-limit`, `maas-model-access-logs` |

The MaaS tenant layout does **not** change. `AITenant` in `ai-tenants`, `MaasTenantConfig` in `models-as-a-service` and the cluster-scoped `configs.maas` all exist in 3.5 already, and the upgrade carries them over. There is nothing to migrate there.

## Step 1: Back Up Current State

```sh
# The DSC through both API versions, because v3 hides fields that v2 still shows
oc get datasciencecluster.v2.datasciencecluster.opendatahub.io default-dsc -o yaml > dsc-v2-backup.yaml
oc get dsc default-dsc -o yaml > dsc-backup.yaml

# Dashboard config: connectionTest is dropped in 3.6, so record it before you lose it
oc get odhdashboardconfig odh-dashboard-config -n redhat-ods-applications -o yaml > dashboard-backup.yaml
```

Verify each backup caught the object you wanted:

```sh
grep -l 'kind: DataScienceCluster' dsc-v2-backup.yaml dsc-backup.yaml
grep -l 'kind: OdhDashboardConfig' dashboard-backup.yaml
```

Expected output (all three files listed):

```text
dsc-v2-backup.yaml
dsc-backup.yaml
dashboard-backup.yaml
```

> [!NOTE]
> Reading through `v2` prints `Warning: datasciencecluster.opendatahub.io/v2 DataScienceCluster is deprecated; use datasciencecluster.opendatahub.io/v3` on stderr once you are on 3.6. That is expected, and the read still returns the full object.

## Step 2: Switch the Subscription Channel

```sh
oc patch sub rhods-operator -n redhat-ods-operator --type=merge \
  -p '{"spec":{"channel":"stable-3.6"}}'
```

Verify:

```sh
oc get sub rhods-operator -n redhat-ods-operator \
  -o jsonpath='channel={.spec.channel} approval={.spec.installPlanApproval}{"\n"}'
```

Expected output:

```text
channel=stable-3.6 approval=Automatic
```

> [!NOTE]
> With `installPlanApproval: Manual` you also have to approve the InstallPlan:
> `oc patch installplan <name> -n redhat-ods-operator --type=merge -p '{"spec":{"approved":true}}'`.

> [!IMPORTANT]
> The channel switch alone is not always enough. The `rhods-operator.3.6.0` bundle declares `replaces: rhods-operator.3.5.5` and sets no `olm.skipRange`, so OLM has an edge into 3.6.0 from 3.5.5 only. Start from a newer 3.5 z-stream and the subscription just reports `state: AtLatestKnown`, no InstallPlan is generated and nothing happens:
>
> ```sh
> oc get sub rhods-operator -n redhat-ods-operator -o jsonpath='{.status.state}{"\n"}'
> ```
>
> When there is no path, delete the `rhods-operator` subscription and CSV and let the operator install fresh from the 3.6 channel. The DataScienceCluster, the CRDs and every MaaS object survive that - it is an operator-level reinstall, not a teardown. Do **not** delete the DSC or the CRDs as part of it ([Issue 5]({{< relref "/maas/upgrade/post-upgrade-troubleshooting-36#issue-5" >}})).

## Step 3: Watch the CSV Replacement and the CRD Conversion

The CRD is converted almost immediately, well before the new CSV finishes installing. On the test cluster the DataScienceCluster CRD moved to `v3` storage 25 seconds after the channel patch, and the new CSV reached `Succeeded` about four minutes in.

```sh
oc get csv -n redhat-ods-operator | grep rhods-operator
oc get crd datascienceclusters.datasciencecluster.opendatahub.io \
  -o jsonpath='{range .spec.versions[*]}{.name}={.storage}{" "}{end}{"\n"}'
```

Expected output once the replacement is done:

```text
rhods-operator.3.6.0   Red Hat OpenShift AI   3.6.0   rhods-operator.3.5.4   Succeeded
v2=false v3=true
```

While both CSVs are present you will see `Replacing` and `Installing` side by side, and the DSC conditions flap. That is normal.

## Step 4: Unblock the aipipelines Module

**Do this step.** Without it the DataScienceCluster never reaches `Ready` again. The pipelines module was renamed from `datasciencepipelines` to `aipipelines`, and the pipelines objects inherited from 3.5 are never adopted, so nothing ever reports status on the new module CR. Tracked as [RHAI-135889](https://issues.redhat.com/browse/RHAI-135889).

Check first:

```sh
oc get dsc default-dsc \
  -o jsonpath='{.status.conditions[?(@.type=="Ready")].status} {.status.conditions[?(@.type=="Ready")].message}{"\n"}'
```

Output when you are hitting it:

```text
False Some modules are not ready: aipipelines
```

Clear the two leftovers: the old module CR, then the stale operator deployment, which the 3.6 operator recreates with the right labels.

```sh
oc delete datasciencepipelines.components.platform.opendatahub.io \
  default-datasciencepipelines --ignore-not-found
oc delete deploy data-science-pipelines-operator-controller-manager \
  -n redhat-ods-applications
```

Verify (takes about two minutes end to end):

```sh
oc get aipipelines.components.platform.opendatahub.io default-aipipelines \
  -o jsonpath='{.status.conditions[?(@.type=="Ready")].status} {.status.conditions[?(@.type=="Ready")].message}{"\n"}'
oc get dsc default-dsc \
  -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}{"\n"}'
```

Expected output:

```text
True AIPipelines is ready
True
```

See [Issue 1]({{< relref "/maas/upgrade/post-upgrade-troubleshooting-36#issue-1" >}}) for the full diagnosis.

## Step 5: Clean Up the TrainingOperator Leftovers

The upgrade removes `trainingoperator` from the DSC schema and sets it to `Removed` in `v2`, but it leaves the module CR and its pod running, unmanaged. Tracked as [RHAI-151063](https://issues.redhat.com/browse/RHAI-151063).

```sh
oc get trainingoperators.components.platform.opendatahub.io
oc get deploy kubeflow-training-operator -n redhat-ods-applications
```

Output after the upgrade, before cleanup:

```text
NAME                       READY   REASON
default-trainingoperator   True

NAME                         READY   UP-TO-DATE   AVAILABLE   AGE
kubeflow-training-operator   1/1     1            1           45m
```

Delete the CR. Its deployment goes with it:

```sh
oc delete trainingoperators.components.platform.opendatahub.io default-trainingoperator
```

Verify both are gone and the DSC is still healthy:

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

> [!NOTE]
> Use Trainer v2 instead if you need training. `trainer` is a separate component in the DSC and is unaffected by this.

## Step 6: Check What the v3 Conversion Did to Your DSC

A CRD can serve several API versions, but exactly one of them is marked `storage: true`. That one is the **storage version**: the single representation Kubernetes actually persists in etcd. Everything else is a view converted on the way in and out. On 3.6 the storage version is `v3`.

```sh
oc get crd datascienceclusters.datasciencecluster.opendatahub.io \
  -o jsonpath='{range .spec.versions[*]}{.name} served={.served} storage={.storage}{"\n"}{end}'
oc get crd datascienceclusters.datasciencecluster.opendatahub.io \
  -o jsonpath='storedVersions={.status.storedVersions} conversion={.spec.conversion.strategy}{"\n"}'
```

Expected output:

```text
v2 served=true storage=false
v3 served=true storage=true
storedVersions=["v3"] conversion=Webhook
```

Both versions are still served, so you can read either one, and a plain `oc get dsc` gives you `v3`. `storedVersions` confirms every stored object is now `v3`, which is also why you cannot install 3.5 over 3.6: OLM will not drop a version that still holds objects.

The consequence for `trainingoperator` is that `v3` does not define the field at all, so there is nowhere left to persist your old setting:

```sh
# v3 (storage): the field is simply not in the schema
oc get dsc default-dsc -o jsonpath='{.spec.components.trainingoperator}{"\n"}'
# v2 (deprecated, still served): reconstructed by the conversion webhook
oc get datasciencecluster.v2.datasciencecluster.opendatahub.io default-dsc \
  -o jsonpath='{.spec.components.trainingoperator.managementState}{"\n"}'
```

Expected output (empty through v3, `Removed` through v2):

```text

Removed
```

> [!WARNING]
> The `Removed` that `v2` reports is **not** your old value. Nothing stores it: `v3` has no such field, `storedVersions` is `["v3"]`, and the `v2` schema defines no default for it. The value is synthesized by the operator's conversion webhook, which reports the component as `Removed` whether you had it `Managed` before the upgrade or not. Read it as the operator saying the component is off, not as a record of what you had configured. For that, use the `v2` backup from [Step 1](#step-1-back-up-current-state).

> [!WARNING]
> Do not try to put `kserve.modelsAsService` back. It is absent from the `v3` schema, and on `v2` a CEL rule only tolerates `Managed` if it was already `Managed`, so re-enabling fails with `modelsAsService is deprecated; cannot re-enable once Removed`. `aigateway.modelsAsAService` is the only path on 3.6.

## Step 7: Verify Models as a Service Survived

MaaS is not disturbed by the upgrade. The gateway, the `LLMInferenceService`, the `MaaSModelRef`, the subscriptions and the auth policy all keep their original creation timestamps.

```sh
oc get dsc default-dsc \
  -o jsonpath='{.status.conditions[?(@.type=="ModelsAsAServiceReady")].status}{"\n"}'
oc get aitenants.maas.opendatahub.io -A
oc get configs.maas.opendatahub.io
oc get deploy maas-api -n redhat-ai-gateway-infra
```

Expected output:

```text
True
NAMESPACE    NAME                  READY   TENANT NAMESPACE      GATEWAY                AGE
ai-tenants   models-as-a-service   True    models-as-a-service   maas-default-gateway   44m

NAME      READY   AGE
default   True    42m

NAME       READY   UP-TO-DATE   AVAILABLE   AGE
maas-api   1/1     1            1           43m
```

## Step 8: Verification Checklist {#verification}

| Check | Command | Expected |
| --- | --- | --- |
| Operator is 3.6 | `oc get csv -n redhat-ods-operator \| grep rhods` | `rhods-operator.3.6.0 ... Succeeded` |
| CRD converted | `oc get crd datascienceclusters.datasciencecluster.opendatahub.io -o jsonpath='{.status.storedVersions}'` | `["v3"]` |
| DSC healthy | `oc get dsc default-dsc -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}'` | `True` |
| MaaS enabled | `oc get dsc default-dsc -o jsonpath='{.status.conditions[?(@.type=="ModelsAsAServiceReady")].status}'` | `True` |
| Tenant healthy | `oc get aitenants.maas.opendatahub.io -A` | `READY True` |
| No TrainingOperator leftovers | `oc get trainingoperators.components.platform.opendatahub.io` | `No resources found` |
| End to end | `./manifests/06-verification/verify.sh` | `Passed: 15  Failed: 0` |

## Troubleshooting

| Symptom | Where to look |
| --- | --- |
| DSC stuck `Ready=False`, `Some modules are not ready: aipipelines` | [Issue 1]({{< relref "/maas/upgrade/post-upgrade-troubleshooting-36#issue-1" >}}) |
| `kubeflow-training-operator` still running after the upgrade | [Issue 2]({{< relref "/maas/upgrade/post-upgrade-troubleshooting-36#issue-2" >}}) |
| `dashboardConfig.connectionTest` disappeared from your manifest | [Issue 3]({{< relref "/maas/upgrade/post-upgrade-troubleshooting-36#issue-3" >}}) |
| Reinstalling a different RHOAI version leaves MaaS stuck `PlatformReconcileFailed` | [Issue 4]({{< relref "/maas/upgrade/post-upgrade-troubleshooting-36#issue-4" >}}) |
| `ai-tenants` or `models-as-a-service` namespace stuck Terminating | [Issue 5]({{< relref "/maas/upgrade/post-upgrade-troubleshooting-36#issue-5" >}}) |
| Issues that carry over from the 3.4 to 3.5 upgrade | [Post-Upgrade Troubleshooting (3.4 → 3.5)]({{< relref "/maas/upgrade/post-upgrade-troubleshooting" >}}) |

## References

- [RHOAI 3.6 Early Access - Known Issues](https://docs.redhat.com/en/documentation/red_hat_openshift_ai_self-managed/3.5/html/3.6_early_access_release_notes/release-notes-3-6-ea2_release-notes-3-6-ea2#known-issues-3-6-ea2_release-notes-3-6-ea2) - there is no 3.6 GA release notes page yet, the 3.6 notes sit under the 3.5 documentation tree
- [RHOAI 3.5 Release Notes - Known Issues](https://docs.redhat.com/en/documentation/red_hat_openshift_ai_self-managed/3.5/html/release_notes/known-issues_relnotes) - still applies to most of the stack on 3.6
- [RHAI-135889 - leftover pipelines objects block AIPipelines after the upgrade](https://issues.redhat.com/browse/RHAI-135889)
- [RHAI-151063 - TrainingOperator left running after the upgrade](https://issues.redhat.com/browse/RHAI-151063)
- [Platform Upgrade (3.4 → 3.5)]({{< relref "/maas/upgrade/platform-upgrade" >}}) - the previous hop
- [Post-Upgrade Troubleshooting (3.5 → 3.6)]({{< relref "/maas/upgrade/post-upgrade-troubleshooting-36" >}})
