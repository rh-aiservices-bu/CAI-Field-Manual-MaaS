---
title: Guide Changelog
description: Changes to the Red Hat OpenShift AI Models as a Service companion guide since the project started in June 2026.
weight: 130
---

Changes to the Red Hat OpenShift AI Models as a Service companion guide since the project started in June 2026. Covers new guide phases, automation improvements, bug fixes, and community contributions.

Each entry links to its pull request for full details.

## December 2026

### New Pages

- **Phase 10: Guardrails** - New optional page for RHOAI 3.6, written from a live run on a single-node cluster with `qwen3-06b` on CPU. It deploys a TrustyAI NeMo Guardrails server with the three built-in configurations (PII masking, prompt injection, HAP) and attaches the checks at the three scopes: the `AITenant` masks personal data for everyone, the `MaaSTenantConfig` blocks hateful prompts, and a new `qwen3-06b-guarded` subscription blocks the prompt injection that still leaks a secret on premium. An optional output check needs API translation off and disables streaming for that subscription. The page shows what the client sees in every case (403 text, 200 with an `error` object, 422, 500 fail closed) and lists eight known issues, like PII masking on output failing on vLLM answers, the first request after a NeMo start failing with 500, requests not checked for up to 35 seconds after a change, and blocked requests that take 60 seconds and come back empty on all subscriptions but one. Includes setup and test scripts and an Excalidraw diagram of the components. Verified 8/8 with the test script and 15/15 with `verify-maas.sh`, with and without guardrails. ([#18](https://github.com/rh-aiservices-bu/CAI-Field-Manual-MaaS/pull/18))

- **Upgrade 3.5 to 3.6** - The upgrade section now covers two paths, so it is called just **Upgrade**. Two new pages walk the 3.5 to 3.6 hop, written from a live 3.5.4 to 3.6.0 run on a single-node cluster: the DataScienceCluster `v2` to `v3` conversion and the component tree it reorganises, the one blocker every upgrade hits (the pipelines module is renamed from `datasciencepipelines` to `aipipelines` and the leftovers from 3.5 are never adopted, so the DSC never reaches Ready again until you clear them, [RHAI-135889](https://issues.redhat.com/browse/RHAI-135889)), the TrainingOperator that is silently disabled but keeps its pod running, `dashboardConfig.connectionTest` pruned by the 3.6 schema ([RHAI-150878](https://issues.redhat.com/browse/RHAI-150878)), the unowned `openshift-ingress` payload-processing objects that make a reinstall of a different version fail, and the tenant finalizers that wedge if you delete the DSC first. Models as a Service itself is not disturbed by the upgrade: verified 15/15 plus real inference before and after. The installer also pinned the RHOAI subscription channel only for 3.4, so asking for 3.5 on a cluster whose catalog heads `stable-3.x` at 3.6 silently installed 3.6 instead; it now pins `stable-<version>` when a catalog publishes it and falls back cleanly when none does. ([#10](https://github.com/rh-aiservices-bu/CAI-Field-Manual-MaaS/pull/10))

### Fixes

- **OpenShift 5 with RHOAI 3.6** - The OpenShift 5 page is rewritten from a full MaaS run with RHOAI 3.6.0 on OpenShift 5.0.6, from the official catalog (15/15 `verify.sh`, 8/8 blind-spot checks). It now says that only RHOAI 3.6 is supported and tested on OpenShift 5, and drops the old 3.4.2 and 3.5 notes. Two new issues hit any 3.6 install: the `externalModels` dashboard flag makes the whole `OdhDashboardConfig` invalid ([RHAI-151180](https://redhat.atlassian.net/browse/RHAI-151180)), fixed with a new `odh-dashboard-config-36.yaml`, and the COO 1.5.8 admission policy blocks the Perses dashboards and ServiceMonitors RHOAI creates, so KServe never gets Ready ([RHAI-156909](https://redhat.atlassian.net/browse/RHAI-156909)), fixed with a new `coo-write-authorization.yaml`. `setup-maas.sh` applies both, and warns when a RHOAI older than 3.6 is asked for on OpenShift 5. The RHOAI config page now uses the 3.6 DSC and dashboard manifests in the 3.6 variant. ([#24](https://github.com/rh-aiservices-bu/CAI-Field-Manual-MaaS/pull/24))
- **OpenShift 5 Update** - The OpenShift 5 page now records a RHOAI 3.6.0 install on OpenShift 5.0.4 (DSC Ready, MaaS not installed). The OpenShift 5 index now carries RHOAI up to 3.5.5, but 3.6 only as `3.6.0-ea.2` on `beta` ([RHAI-135704](https://redhat.atlassian.net/browse/RHAI-135704)). RHCL is still only on `stable-1.5`, now 1.5.1, and a Subscription on `stable` also blocks every other operator in `openshift-operators` ([RHAI-151181](https://redhat.atlassian.net/browse/RHAI-151181)). ([#15](https://github.com/rh-aiservices-bu/CAI-Field-Manual-MaaS/pull/15))
- **Envoy Backport Caveat and Gate Fix** - Issue 8 on the post-upgrade troubleshooting page now says that one related ext_proc fix (envoy#45355) could not be backported to Envoy 1.36 or older, so only OSSM 3.4 and later carry the complete set; its impact on MaaS was not tested. The publication gate in AGENTS.md now checks the hugo exit code, so a failed build no longer looks clean. ([#11](https://github.com/rh-aiservices-bu/CAI-Field-Manual-MaaS/pull/11))
- **No Names in PRs** - AGENTS.md and the audit-jira skill now say to never copy people or customer names from Jira comments into pages, commits, PR text or the changelog. Cite the ticket instead. ([#12](https://github.com/rh-aiservices-bu/CAI-Field-Manual-MaaS/pull/12))
- **No Names in Any Skill** - The no names rule now covers Jira issues and Jira comments too, says to use "a colleague" or "a customer" instead, and is in all three skills, not only audit-jira. ([#13](https://github.com/rh-aiservices-bu/CAI-Field-Manual-MaaS/pull/13))

- **Jira Status Audit** - Every Jira ticket cited in the guide (35 keys) was re-checked against live status and eleven stale mentions reworded: OSSM-15498 is fixed in OSSM 3.4.3, 3.3.8, 3.2.10 and 3.1.13; RHOAIENG-93709 in OSSM 3.3.8 (OpenShift 4.22.z), with an opt-in `serving.kserve.io/route-rule-naming: unique` escape hatch in RHOAI 3.5.3; RHOAIENG-82694 in RHOAI 3.5.1; RHOAIENG-89784 was split into RHOAIENG-91822 and RHOAIENG-89628, both fixed in RHOAI 3.5.1, and Issue 2 no longer says ExternalModels are never auto-migrated; RHOAIENG-88898 in RHOAI 3.5.1 (target fix marked shipped); RHOAIENG-89786 through the RHOAI 3.6 deployment UI, which no longer allows publish to MaaS and add as AI asset together; RHOAIENG-71755 moved from open to review; CONNLINK-1878 memory fixes ship in RHCL 1.5.1 (override kept until validated); RHOAIENG-98735 shipped with RHOAI 3.6; the selective mirroring initiative now points to RHAISTRAT-3810 / OCPSTRAT-3755; the RHOAIENG-80360 reference is labeled as a known issue, not a fix. Jira links and historical workarounds are kept, and claims that stayed true (RHOAIENG-68589, 76586, 103137, 71638, 83207, 91640 and the still open tickets) were left as-is. Adds the `audit-jira` skill that produced the audit. ([#9](https://github.com/rh-aiservices-bu/CAI-Field-Manual-MaaS/pull/9))

- **RHOAI 3.6 Support** - The 3.5 DataScienceCluster manifest sets `trainingoperator: Managed`, which the 3.6 validating webhook rejects, and since `oc apply` is atomic that rejection also stopped `aigateway.modelsAsAService` from being set, so MaaS was never enabled. `setup-maas.sh` now gates on 3.6 and applies a new `datasciencecluster-36.yaml` with `trainingoperator: Removed`, reports the AITenant that 3.6 creates in the `ai-tenants` namespace, and `cleanup-maas.sh` removes the 3.6 tenant resources so a second run on the same cluster cannot adopt a half deleted tenant. The upgrade page also said the old and the new DSC field both coexist through 3.6, which is wrong: a CEL rule only tolerates `kserve.modelsAsService` if it was already `Managed`, and DSC `v3` drops the field. Verified 15/15 end to end on RHOAI 3.6.0 GA. ([#5](https://github.com/rh-aiservices-bu/CAI-Field-Manual-MaaS/pull/5))

## November 2026

### New Pages

- **Running MaaS with RHCL 1.5** - Validation of Red Hat OpenShift AI 3.5.2 MaaS on RHCL 1.5.0, side by side with the GA MCP Gateway that ships inside RHCL 1.5. Verified 15/15 end to end, plus an MCP `tools/call` and an `AuthPolicy` on the MCP gateway enforced by the shared Authorino. Covers the consolidated RHCL 1.5 operator (one CSV, components deployed through `KuadrantControlPlane`), the Authorino Service losing its serving-cert annotation (Kuadrant stuck on `AuthorinoNotReady`, API keys return 500), the Kuadrant operator near its 500Mi limit and how to raise it through the Subscription, `Kuadrant` being a silent singleton, pointing the MCP auth EnvoyFilter at `kuadrant-system`, and the single MetalLB address the MCP gateway can take first. ([#205](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/205)) Each issue now links its Jira: [RHOAIENG-103136](https://redhat.atlassian.net/browse/RHOAIENG-103136), [CONNLINK-1976](https://redhat.atlassian.net/browse/CONNLINK-1976), [RHOAIENG-103137](https://redhat.atlassian.net/browse/RHOAIENG-103137), plus the existing CONNLINK-1878, CONNLINK-1713 and CONNLINK-1973.

- **Running MaaS on OpenShift 5** - First walkthrough of MaaS on OpenShift 5.0, covering what carries over unchanged (OLM v0, Gateway API v1, the Istio-backed `openshift-default` GatewayClass, Kuadrant policy attachment) and seven issues with workarounds: RHOAI missing from the OpenShift 5 operator index, the RHCL `stable` channel renamed to `stable-1.5`, the installer assuming 3.5 while the catalog serves 3.4.2, a second Kuadrant instance on a cluster that already runs RHCL, the MetalLB pool landing on a node address, `verify.sh` using a 3.5-only inference URL, and the gateway HPA pinned at maximum replicas. Verified 15/15 end to end on RHOAI 3.4.2. ([#203](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/203))

### Fixes

- **Single-Phase Runs and Missing Flags** - Phase 3 said `--from-phase 3` runs only that phase, but `--to-phase` defaults to 8, so it ran all the later phases too. It now uses `--from-phase 3 --to-phase 3`. The `--to-phase` and `--catalog-source` flags are now documented in Automated Setup and the README. ([#214](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/214))

- **Keycloak DB Password Out of Git** - The Keycloak PostgreSQL password was committed as `keycloak`. `setup-keycloak.sh` now creates `keycloak-db-secret` with a random password, only if it does not exist yet, and the External OIDC page has the manual `oc create secret` step. ([#214](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/214))

- **Multi-arch PostgreSQL Image** - The PostgreSQL image was pinned to an amd64-only digest, so the guide could not run on ARM64 clusters. Now pinned to the multi-arch manifest list digest of the same image (amd64, arm64, s390x, ppc64le), and the disconnected mirror lists are updated too. ([#212](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/212))

- **OpenShift Gateway Setup README** - The optional bare-metal gateway setup README pointed at `manifests/04-maas-platform`, a directory that does not exist since the renumbering, listed the wrong envsubst placeholders, and never exported `MAAS_HOSTNAME` before rendering `route.yaml.tmpl`, so following it produced a Route with an empty host. The `03-maas-platform` README also linked to a dead docs page. ([#211](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/211))

- **Gateway Hostname DNS Troubleshooting** - New entry in the verification page for `maas.<cluster-domain>` not resolving to the gateway LoadBalancer IP, common on clusters with private or CI managed DNS. Explains why TLS SNI needs the hostname, documents the `curl --resolve` and `/etc/hosts` workarounds, the stale `dnsrecord` variant ([RHOAIENG-93962](https://redhat.atlassian.net/browse/RHOAIENG-93962)) and the upstream `ocproute` mode API Keys 503 ([RHOAIENG-97516](https://redhat.atlassian.net/browse/RHOAIENG-97516)). ([#211](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/211))

- **Authorino Serving-Cert Annotation on RHCL 1.5** - `setup-maas.sh` Phase 3 now checks that the `authorino-authorino-authorization` Service still has its serving-cert annotation, re-applies it if the RHCL 1.5 Authorino operator dropped it, waits for the `authorino-server-cert` Secret and restarts Authorino. Phase 1 also no longer re-applies the checked-in Subscription over an operator that is already installed, so an RHCL on `stable-1.5` is not moved back to `stable`. ([#205](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/205))

- **Operator Catalog and Channel Resolution** - `setup-maas.sh` now looks up which CatalogSource actually publishes each operator and which channels it offers, instead of assuming `redhat-operators` and a fixed channel. It prefers a catalog that carries the channel the manifest asks for, so a snapshot catalog cannot silently move you to an untested release, and `redhat-operators` wins ties. Adds `--catalog-source` to prefer a specific catalog, warning and falling back when that catalog does not carry the package, and `--to-phase` to stop after a given phase. Also skips creating a duplicate Subscription when an operator is already installed from another namespace, leaves an already-resolved Subscription untouched, and waits for the CSV where the operator really lives. ([#203](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/203))

- **RHOAI Version Re-detection** - The installer read the RHOAI version once during preflight, before the operator existed, so a run that asked for 3.5 against a catalog serving 3.4.2 applied the 3.5 DSC layout. The API server prunes the unknown `aigateway` field without an error, leaving MaaS silently disabled. The version is now re-read from the CSV after the operator installs and again at Phase 4. ([#203](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/203))

- **Gateway CPU Request Raised to 500m** - The Sail Operator gives the MaaS gateway Deployment an HPA that targets 80% CPU of the container *request*, and a gateway running the RHCL Wasm filters idles at 145-271m. With the old `100m` request the HPA sat permanently at `maxReplicas: 10`, each pod holding a 2Gi limit. `gateway-resources.yaml` now requests `500m`, which brought a live cluster back to `minReplicas: 2` in ten seconds with no loss of health. The 2Gi memory limit is unchanged, since that is still the [RHOAIENG-68589](https://redhat.atlassian.net/browse/RHOAIENG-68589) workaround. ([#203](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/203))

- **MetalLB Pool Collision** - The pool address was derived as "first node IP plus one", which lands on a second node whenever node addresses are consecutive. The resulting collision on port 443 takes down the console and OAuth. Node addresses are now excluded when choosing the pool. ([#203](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/203))

- **verify.sh Inference URL on RHOAI 3.4** - The inference, auth-enforcement and rate-limit checks posted to `/v1/chat/completions` at the gateway root, which only exists on 3.5 with body-based routing. On 3.4 every request returned 404 and looked like an auth failure. The checks now use the per-model URL from the models listing. ([#203](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/203))

## October 2026

### New Pages

- **MaaS:PAL Automated Verification** - A new section to explain the MaaS:PAL community plugin to help with MaaS configuration verification ([#192](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/192))

### Features

- **HTTP Proxy for External Models** - New section in the external models page for clusters that can only reach provider APIs through a corporate HTTP proxy, with Azure OpenAI as the worked example. Explains why there is no proxy setting to turn on (Envoy ignores `HTTP_PROXY`, Istio `tunnel` does not apply to HTTP routes, `http_11_proxy` EnvoyFilters cannot attach to the reconciler-generated cluster on Envoy 1.35, and the `tls`/`port` annotations are 3.4 only), then documents the egress tunnel pattern that keeps TLS end-to-end to the provider. Includes Kustomize manifests with a lab proxy for testing. ([#194](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/194))

### Fixes

- **Version Notes in Phase 1** - Added an orientation-only table of the OCP / RHOAI / RHCL versions the guide is exercised against, pointing at the supported configurations matrix as the authoritative source, plus a note on how the Red Hat AI subscription guide describes RHCL entitlement for MaaS. Dropped the stale "pin to 1.3.4" suggestion from the troubleshooting checklist. ([#189](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/189))

- **WASM Auth Timeout in External Models Guide** - Added Known Issue entry for the WASM auth timeout (RHOAIENG-71638) to the external models page so users hitting HTTP 500 under load can find the fix directly. Also bumped the recommended AUTH_SERVICE_TIMEOUT from 2s to 10s based on field feedback. ([#186](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/186))

- **CORS Undo Status Code** - Fixed expected status code in the CORS guide undo section: stock gateway returns 404 on OPTIONS (no HTTPRoute match), not 401 as originally documented. ([#185](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/185))

## September 2026

### New Pages

- **Multi-Tenancy Reference** - What RHOAI 3.5 MaaS multi-tenancy covers: tenants vs instances, dedicated vs shared resources, isolation boundaries, AITenant provisioning walkthrough, and quick answers for the common questions. ([#170](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/170))

- **API Key Security Reference** - Deep dive into MaaS API key internals: key anatomy, hash derivation, ValidateAPIKey flow, IDOR protection, lifecycle management, and 8-threat model. ([#129](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/129))

- **Model Swap Reference** - How to swap a model backend without customer-facing changes. Covers MaaSModelRef hierarchy, 6-step migration procedure, BBR endpoint routing, and concrete Qwen 3.6→3.8 swap templates. ([#113](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/113), [#134](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/134))

- **Platform Upgrade Guide (3.4 → 3.5)** - End-to-end 10-step MaaS migration guide covering DSC fields, namespace migration, ExternalModel API changes, and dashboard config. ([#119](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/119))

- **Demos Page** - 5 presenter-ready demos for subscription tiering, priority resolution, OIDC authentication, service account access, and JWKS cache validation. Contributed by deewhyweb. Grouped by parent phase with inline TIP pointers from Phase 5 and Phase 9. ([#152](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/152), [#153](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/153))

### Features

- **Admin Key Management FAQ** - New section in the API Key Security page: why keys cannot be created on behalf of another user (and what works instead: self-service, IdP tokens with external OIDC, ServiceAccount tokens), and why there is no per-user key cap (quota is per subscription, not per key). ([#172](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/172))

- **Site Search** - Search box in the top navbar, powered by the official Antora Lunr extension. Client-side index built at build time, results grouped by page with section deep links and snippets. ([#171](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/171))

- **Verify Guide Skill Documentation** - Added `/verify-guide` skill to the Claude Code guide page with usage, arguments, phases table, and description of all 6 verification phases. ([#166](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/166))

- **Azure OpenAI External Model Provider** - Added Azure OpenAI as fifth external model provider with Kustomize manifests, setup/cleanup script support, and gpt-4.1-mini as default model. Uses the `azure-openai` BBR provider type. ([#168](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/168))

- **Anthropic External Model Provider** - Added Anthropic (Claude Haiku 4.5) as fourth external model provider with Kustomize manifests, setup/cleanup script support, and RHOAIENG-93984 known issue documentation for /v1/messages token counting gap. ([#164](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/164))

- **Phase 9: External OIDC Authentication** - Full Keycloak integration with PostgreSQL backend, realm import, automation script, and 6-check test suite. Supports corporate SSO with JWT claim-based authorization. ([#98](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/98))

- **Loki-based Usage Dashboards** - Added Loki Operator, MinIO, and LokiStack manifests to Phase 7. When usage logging is enabled, operator auto-creates EnvoyFilter, OTEL Collector, Tenancy Proxy, and Perses dashboards. RHOAI 3.5+ only. ([#96](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/96))

- **Qwen3-0.6B CPU-only Model** - First model in the guide that does not need a GPU. Runs on vLLM CPU runtime with 4-8 CPU and 16Gi memory. ([#133](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/133))

- **Limitador Persistence with Redis** - Added dev Redis deployment and Limitador CR patch so rate-limit counters survive pod restarts. New `--with-redis` flag for setup-maas.sh. ([#142](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/142))

- **External Models Dual 3.4/3.5 Support** - Added ExternalProvider + ExternalModel manifests for RHOAI 3.5 new `inference.opendatahub.io/v1alpha1` API. Tabs blocks in docs and version branching in setup script. ([#88](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/88))

- **Gateway Proxy Workaround** - On OCP < 4.22 behind corporate proxy, gateway pod does not get cluster-wide proxy settings. Added Step 5f with ConfigMap template for HTTP_PROXY/HTTPS_PROXY/NO_PROXY env vars. ([#137](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/137))

- **Gateway Telemetry Auto-Creation** - Replaced manual `oc apply -k` telemetry step with MaasTenantConfig/Tenant CR patch. The RHOAI operator (`maas-controller`) auto-creates TelemetryPolicy and Istio Telemetry when `spec.telemetry.enabled: true` is set. Added 3.4/3.5 tabs and optional per-user metrics toggle. ([#146](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/146))

- **Governance Pairing Documentation** - Both MaaSAuthPolicy AND MaaSSubscription must reference the same model for Ready state. Day 2 patch commands included. ([#117](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/117))

- **ServiceAccount-Scoped Subscriptions** - New section in Phase 5 showing how to scope a MaaSSubscription to a specific ServiceAccount via `spec.owner.users`. Useful for CI/CD pipelines and batch jobs that need their own rate limits. ([#150](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/150))

- **External Models Dashboard Documentation** - Added Technology Preview callout for the External models tab in the RHOAI Dashboard (AI hub > Models > Deployments). New section in Phase 8 with screenshot showing the model listing and provider details. ([#156](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/156))

### Fixes

- **Broken Official Docs Links** - The RHOAI 3.5 docs renamed the MaaS chapter chunk and retired two anchors, breaking five deep links in Phases 2, 7, and 8. All links now point at the correct per-version chunk and anchors, verified against the live docs. ([#170](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/170))

- **Live Install Review Fixes** - Docs, script, and demo fixes from a full manual install review: Phase 3 namespace pre-create for 3.5+, Phase 9 Keycloak hostname patch, verify.sh now keeps pre-existing models at cleanup, demo subscription priorities raised above the generic model tiers, and gpt-oss-20b VRAM corrected to ~16 GiB (runs quantized on a 24 GB L4). ([#169](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/169))

- **UWM No Longer Required in RHOAI 3.5** - Marked User Workload Monitoring as optional in Phase 2. RHOAI 3.5 uses COO's MonitoringStack for metrics collection. UWM is still useful for forwarding metrics to external tools. ([#167](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/167))

- **Phase 4 CRD Race Condition** - DSC triggers async CRD registration. Script was applying HardwareProfile before CRD existed. Added wait_for_crd() helper. ([#108](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/108))

- **OGX Rename for RHOAI 3.5** - RHOAI 3.5 renamed llamastackoperator to ogx. Old key was silently ignored, blocking Playground from appearing. ([#110](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/110))

- **IPP-managed Label for External Models** - RHOAI 3.5 changed secret label from `bbr-managed` to `ipp-managed`. Without correct label, apikey-injection watcher never picks up the secret and inference returns 500. ([#90](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/90))

- **Stale DNSRecord After Gateway Service Type Change** - When gateway switches from LoadBalancer to ClusterIP, stale dnsrecord pointing to defunct AWS ELB is not cleaned up. Added troubleshooting entry with diagnosis and workaround. Filed RHOAIENG-93962. ([#140](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/140))

- **HTTPRoute Rule Name Collision** - RHOAI 3.5 hardcoded HTTPRoute rule names. Multiple models on the same gateway cause Istio to merge duplicate rules, sending all traffic to one EPP. Documented as known issue. ([#139](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/139))

- **Body-Based Routing Curl Examples** - All inference curl examples across 5 guide pages, verify.sh, and setup-maas.sh now use body-based routing at `/v1/chat/completions` with the correct model ID from `/v1/models`. Local models require the canonical `publishers/{namespace}/models/{model-name}` format - short names return 404. Also added `qwen3-06b` to VALID_MODELS. ([#147](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/147))

- **13 Documentation Fixes from Full Guide Review** - Broken xref anchor, wrong Roo Code URL, missing namespace in oc patch, stale llamastackoperator ref, missing externalModels flag, wrong OCP version, and more across 10 files. ([#124](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/124))

- **Gateway-access Namespace Labeling for RHOAI 3.5** - Phase 2 tried to label `redhat-ai-gateway-infra` before it exists. Moved labeling to Phase 4 with safety-net re-label. ([#101](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/101))

- **OperatorGroup Skip for Pre-installed Operators** - OLM only allows one OperatorGroup per namespace. Script now checks for existing groups and skips if present. ([#104](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/104))

- **Authorino Patch Race on Fresh Install** - Script tried to patch Authorino CR before it exists. Added existence check with Phase 3 retry logic. ([#114](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/114))

- **3.4 to 3.5 Upgrade Path Bugs** - Channel not restored on cluster after `--rhoai-version 3.4`, and DSC not updated during upgrade with `--from-phase 4`. ([#84](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/84))

- **OTEL Collector Proxy Interception** - On proxied clusters, OTEL collector routes TargetAllocator request through corporate proxy. Root cause: short hostname without .svc suffix. Workaround patches OTel CR spec.env. Filed RHOAIENG-91640. ([#105](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/105))

## August 2026

### New Pages

- **Post-Upgrade Troubleshooting** - 10 most common 3.4→3.5 upgrade issues with symptoms, diagnosis commands, and workarounds. Covers MCP OOM, ExternalModel migration, gateway label mismatch, hostname discovery, and more. All issues linked to Jira. ([#79](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/79))

- **Cleanup and Teardown Guide** - New Phase 9 cleanup page with `cleanup-maas.sh` script. Reverses setup in 7 phases, supports `--dry-run`, `--keep-operators`, `--from-phase`, `--yes`. ([#56](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/56))

### Features

- **RHOAI 3.4/3.5 Dual-Version Support** - Auto-detects RHOAI version from CSV. AI Gateway modularization (`kserve.modelsAsService` -> `aigateway.modelsAsAService`), dual DSC manifests, version tabs in docs. Validated across 10 walkthroughs. ([#76](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/76))

- **Disconnected/Air-gapped Full Support** - Phase 0 docs, ImageSetConfiguration, ITMS manifests, GPU MachineSet template. Added Gemma 2 9B IT FP8 model for single A10G GPU. Fixed internal LB annotation for AWS disconnected. ([#57](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/57), [#58](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/58), [#59](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/59))

- **WASM Shim for Disconnected Clusters** - Kuadrant WASM shim is fetched via OCI at runtime, bypassing CRI-O/IDMS. Added RELATED_IMAGE_WASMSHIM patch and WASM shim to ImageSetConfiguration/ITMS. ([#59](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/59))

- **GPU HardwareProfile and Model Cleanup** - Added HardwareProfile CR to Phase 4 for proper GPU scheduling. Removed T4 (compute capability 75 too low for FP8) and A10G (tensor tile size error with current vLLM) from supported GPUs. ([#72](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/72))

### Fixes

- **Custom Hostname Support** - Added `--maas-hostname` flag and `MAAS_HOSTNAME` env var. Fixed CSV wait on fresh clusters. Commented out TelemetryPolicy fields that crash Wasm shim before RHOAI 3.4.4. ([#71](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/71))

- **Istiod/Proxyv2 Images for Disconnected OCP >= 4.20.32** - Ingress operator embeds Istio (sail library) instead of standalone OSSM. Images are not in any catalog, causing ImagePullBackOff. Added discovery commands. ([#75](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/75))

- **RHCL Pin Removed** - Removed v1.3.4 pin since RHCL v1.4.2 fixes the WASM bugs. ([#56](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/56))

- **Skip ModelControllerReady on RHOAI 3.5+** - DSC condition was removed in 3.5, causing setup script to wait 300s for nothing on every fresh install. ([#78](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/78))

- **GPU Driver DTK Kernel Check** - Made the kernel check the gate for GPU driver builds on disconnected clusters. Driver builds only needed when DTK image kernel does not match the node. Contributed by deewhyweb. ([#69](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/69))

## July 2026

### Changes

- **OSSM3 Removal** - On OCP 4.20+, openshift-ingress manages OSSM internally. Pre-installing servicemeshoperator3 blocked the gateway controller. Removed OSSM subscription and all manual OSSM references. ([#45](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/45), [#46](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/46))

- **Verify-guide Claude Code Skill** - New automation skill that runs a full naive-user walkthrough on a live cluster. Covers 6 phases: cluster login, setup-maas.sh, verify.sh E2E (15 checks), 8 blind-spot regression checks, guide content verification, and report. ([#49](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/49))

- **Pipefail and RHCL Install Plan Fixes** - Fixed Phase 5 crash when all model pods are healthy (grep exit 1 under pipefail). Fixed RHCL install plan approval to use subscription status lookup. ([#50](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/50))

## June 2026

### Initial Release

- **Guide Launch** - Antora documentation site deployed on GitHub Pages. Phases 1-7 covering prerequisites, platform config, MaaS platform, RHOAI config, model deployment, verification, and observability. Includes `setup-maas.sh` automation script and Kustomize manifests for each phase.

- **Alpha Testing** - Initial alpha-test feedback from bryonbaker and nueda-rh covering content accuracy, missing steps, typo fixes, and redundant verification removal. ([#2](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/2), [#3](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/3), [#4](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/4), [#8](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/8))

### Features

- **Architecture and Request Flow Reference** - New reference page with 4-layer component overview, 8-step request flow walkthrough, Mermaid diagrams, and FlowStory interactive visualizer link. ([#12](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/12))

- **Phase 8: External Models** - Added ExternalModel support for OpenAI (gpt-4o-mini), Google Gemini (gemini-2.5-flash), and AWS Bedrock. Kustomize manifests, `--external-model-provider` flag, and full documentation. ([#20](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/20), [#21](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/21))

- **Gateway OOMKill Persistent Fix** - Replaced temporary `oc patch deployment` workaround with persistent ConfigMap + `spec.infrastructure.parametersRef` approach. Survives Istio reconciliation. ([#26](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/26))

- **Gateway Namespace Binding Restriction** - Switched gateway from `allowedRoutes.namespaces.from: All` to `from: Selector` with `maas.opendatahub.io/gateway-access=true` label. Only labeled namespaces can attach HTTPRoutes. ([#36](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/36))

- **DSCI Monitoring Configuration** - Phase 7 installed observability operators but never configured the DSCI to use them. Added DSCI patch with metrics and traces configuration. ([#37](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/37))

### Fixes

- **End-to-End Testing Fixes** - Fixed 5 script bugs (CSV timeout, Kuadrant pod restart label, ODH namespace label, RHOAI version parsing, OdhDashboardConfig race) and 2 doc inaccuracies from first live cluster testing. ([#14](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/14))

- **Expected Outputs Update for RHOAI 3.4.0** - Updated CSV versions, route/TLS output, CSV column names, API key creation command, verification pass count, and replaced static placeholders with shell variables. ([#16](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/16))

- **RHCL Pinned to v1.3.4** - RHCL 1.4.0 had WASM plugin loading issues causing gateway errors and breaking the RHOAI model UI. Added startingCSV + Manual install plan approval. ([#32](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/32))

- **GPU Operand Instances** - Added ClusterPolicy and NodeFeatureDiscovery CRs to Phase 1 manifests. Without these, GPU operator does not install drivers. ([#33](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/33))

- **MetalLB IP Collision on SNO** - Using node's own InternalIP for MetalLB caused kube-proxy iptables to hijack port 443 traffic, breaking OAuth callbacks, console access, and in-cluster `*.apps` routes. Now derives MetalLB IP as node IP + 1. ([#40](https://github.com/rh-aiservices-bu/rhoai-maas-guide/pull/40))

## Contributors

| Contributor | Contributions |
| --- | --- |
| rcarrata | Primary author - guide content, automation scripts, Kustomize manifests |
| bryonbaker | Alpha testing review and documentation feedback |
| deewhyweb | MaaS entitlement and authentication demos, GPU driver DTK kernel check |
| nueda-rh | Platform configuration fixes |
| rafpcloud | Dashboard namespace labeling |
| skoussou | README link fixes |
| Surote | Custom hostname support and dashboard feature flags |
| stefan-bergstein | OperatorGroup pre-install bug report |

Issue reporters: hupiper, guimou, svalluru, erwangranger.
