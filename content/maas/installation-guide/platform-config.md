---
title: "Phase 2: Platform Configuration"
description: "Configures the platform prerequisites for MaaS: Kuadrant/Authorino (auth and rate limiting), the GatewayClass, and the MaaS Gateway."
weight: 20
---

This phase configures the platform prerequisites for MaaS: Kuadrant/Authorino (auth and rate limiting), the GatewayClass, and the MaaS Gateway.

Apply each step in order and wait for the status gates before proceeding to the next step. The ordering matters because later resources depend on earlier ones (e.g. the Authorino CR references the TLS cert created by the Service annotation, and the Gateway requires the GatewayClass to exist).

> [!TIP]
> All file paths and `oc apply` commands in this guide are relative to the [CAI-Field-Manual-MaaS](https://github.com/rh-aiservices-bu/CAI-Field-Manual-MaaS) repository root. Make sure you have cloned it and are working from its root directory (see [Getting Started]({{< relref "/maas#getting-started" >}})).

> [!IMPORTANT]
> This guide is not a replacement for the official Red Hat OpenShift AI Models as a Service documentation ([3.5](https://docs.redhat.com/en/documentation/red_hat_openshift_ai_self-managed/3.5/html/govern_llm_access_with_models-as-a-service/index) | [3.4](https://docs.redhat.com/en/documentation/red_hat_openshift_ai_self-managed/3.4/html/govern_llm_access_with_models-as-a-service/index)). It is a companion resource with opinionated Kustomize manifests and automation scripts to accelerate deployment.

## Prerequisites

* OpenShift 4.19+ cluster with `oc` CLI authenticated as cluster-admin
* Red Hat Connectivity Link (RHCL) operator already installed (see [RHCL docs](https://docs.redhat.com/en/documentation/red_hat_connectivity_link))
* [Phase 1]({{< relref "/maas/installation-guide/prerequisites" >}}) (operators) completed

## Step 1: Kuadrant and Authorino

Kuadrant provides authentication (Authorino) and rate limiting (Limitador) for MaaS API endpoints. These three configurations:

* Create the `kuadrant-system` namespace
* Pre-configure the Authorino Service with a service-ca annotation to auto-generate a TLS certificate (`authorino-server-cert`) for secure Gateway-to-Authorino communication
* Deploy the Kuadrant CR with observability enabled, which triggers the Kuadrant operator to install Authorino and Limitador components. The `observability.enable: true` setting exposes rate-limiting and auth metrics for the RHOAI monitoring stack (COO) and the optional observability dashboards in Phase 7.

The Kuadrant operator auto-creates an Authorino instance when reconciling the Kuadrant resource. You'll enable TLS on that Authorino instance in the next step.

> [!NOTE]
> Apply the namespace, service annotation, and Kuadrant CR. Do **not** apply the full kustomization in one shot. The Kuadrant operator auto-creates an Authorino CR when it reconciles the Kuadrant resource, so the Authorino CR must be configured separately via `oc patch` after Kuadrant is ready.

```sh
oc apply -f manifests/02-platform-config/kuadrant/namespace.yaml
oc apply -f manifests/02-platform-config/kuadrant/service-annotation.yaml
oc apply -f manifests/02-platform-config/kuadrant/kuadrant.yaml
```

Wait for Kuadrant to become ready:

```sh
oc wait --for=condition=Ready kuadrant/kuadrant -n kuadrant-system --timeout=120s
```

> [!NOTE]
> **Expected on fresh clusters:** If the cluster has no GatewayClass yet, this wait times out with `Ready=False`, reason `MissingDependency` (*"Gateway API provider (istio / envoy gateway) is not installed"*). This is normal - Istio is only provisioned when the GatewayClass is created in Step 4. Continue with Steps 2-4, then restart the Kuadrant operator pod and re-run the wait:
>
> ```sh
> oc delete pod -n openshift-operators \
>   $(oc get pods -n openshift-operators --no-headers | grep kuadrant-operator | awk '{print $1}')
> oc wait --for=condition=Ready kuadrant/kuadrant -n kuadrant-system --timeout=180s
> ```
>
> The same fix applies if Kuadrant reports `MissingDependency` on a cluster where Istio was installed **after** the Kuadrant CR (race condition).

## Step 2: Configure TLS for Models-as-a-Service

Now that Kuadrant is deployed, we need to update the Authorino CR to enable TLS. (Detailed documentation for this step is available in the RHOAI docs: [3.5](https://docs.redhat.com/en/documentation/red_hat_openshift_ai_self-managed/3.5/html/govern_llm_access_with_models-as-a-service/deploy-and-manage-models-as-a-service#configure-tls-for-maas_maas-deploy) | [3.4](https://docs.redhat.com/en/documentation/red_hat_openshift_ai_self-managed/3.4/html/govern_llm_access_with_models-as-a-service/deploy-and-manage-models-as-a-service_maas#configure-tls-for-maas_maas-deploy).)
Follow the three steps below to enable TLS between the Gateway and Authorino. (The fourth step from the official docs - annotating the Gateway for the Authorino TLS bootstrap - is applied in Step 5c, after the Gateway is created.)

**Step 2a:** The service annotation (already applied above) triggered the service-ca operator to generate the `authorino-server-cert` TLS Secret:

```sh
oc get secret authorino-server-cert -n kuadrant-system
```

**Step 2b:** Patch the Authorino CR to enable the TLS listener:

```sh
oc patch authorino authorino -n kuadrant-system --type=merge --patch '{
  "spec": {
    "listener": {
      "tls": {
        "enabled": true,
        "certSecretRef": {
          "name": "authorino-server-cert"
        }
      }
    }
  }
}'
```

**Step 2c:** Configure Authorino deployment with TLS certificate env vars:

```sh
oc -n kuadrant-system set env deployment/authorino \
  SSL_CERT_FILE=/etc/ssl/certs/openshift-service-ca/service-ca-bundle.crt \
  REQUESTS_CA_BUNDLE=/etc/ssl/certs/openshift-service-ca/service-ca-bundle.crt
```

Wait for the Authorino deployment to become available:

```sh
oc wait --for=condition=Available deployment/authorino -n kuadrant-system --timeout=300s
```

## Step 3: User Workload Monitoring (Optional)

> [!NOTE]
> In Red Hat OpenShift AI 3.5, User Workload Monitoring is **no longer required** for MaaS. The RHOAI operator creates its own ServiceMonitors with `monitoring.opendatahub.io/scrape` labels, and the COO MonitoringStack (configured in Phase 7) handles metrics collection. Enable UWM if you want the cluster to collect and forward MaaS metrics to external observability tools (Grafana, Datadog, etc.) via the standard OpenShift remote-write configuration. Skip it if you only need the RHOAI-native observability dashboards.

Enable User Workload Monitoring so that Prometheus scrapes MaaS and Kuadrant metrics from user namespaces.

```sh
oc apply -k manifests/02-platform-config/uwm/
```

Wait for the user-workload monitoring stack to start:

> [!TIP]
> The `prometheus-operator` deployment may take 10-20 seconds to appear after applying the ConfigMap. If the wait command returns "not found", retry after a few seconds.

```sh
oc wait --for=condition=Available deployment/prometheus-operator \
  -n openshift-user-workload-monitoring --timeout=300s
```

Verify the Prometheus pods are running:

```sh
oc get pods -n openshift-user-workload-monitoring
```

You should see `prometheus-user-workload-0` and `thanos-ruler-user-workload-0` pods in Running state.

Expected output:

```text
NAME                                   READY   STATUS    RESTARTS   AGE
prometheus-operator-76b9c6d5dc-rrvn8   2/2     Running   0          23m
prometheus-user-workload-0             6/6     Running   0          23m
thanos-ruler-user-workload-0           4/4     Running   0          23m
```

## Step 4: GatewayClass

Apply the GatewayClass that initializes OpenShift's built-in Gateway API controller:

```sh
oc apply -f manifests/02-platform-config/gatewayclass.yaml
```

Wait for the GatewayClass to be accepted:

```sh
oc wait --for=condition=Accepted gatewayclass/openshift-default --timeout=120s
```

Verify:

```sh
oc get gatewayclass openshift-default
```

Expected output:

```text
NAME                CONTROLLER                           ACCEPTED   AGE
openshift-default   openshift.io/gateway-controller/v1   True       ...
```

## Step 5: MaaS Gateway

The Gateway uses cluster-specific values (domain and TLS cert name), so it is provided as an `envsubst` template. Here we will extract the values, render the template, and apply them.

**Step 5a:** Check Your Platform Type

Before creating the Gateway, determine if your cluster requires additional configuration for non-cloud platforms:

```sh
oc get infrastructure cluster -o jsonpath='{.status.platform}'
```

| Platform output | What to do |
| --- | --- |
| `AWS`, `Azure`, `GCP` (cloud) | **Skip to Step 5b** — create the Gateway directly. |
| `None`, `BareMetal`, `OpenStack` | **Continue to Step 5a.1** — verify MetalLB is installed first. |

**Step 5a.1:** Verify MetalLB is Installed (Non-Cloud Platforms Only)

Check if MetalLB is installed:

```sh
oc get deployment metallb-operator-controller-manager -n metallb-system 2>/dev/null
```

If you see "NotFound" or "Error":

> [!WARNING]
> MetalLB is not installed. Without it, the Gateway will never reach `Programmed=True` because there is no cloud load balancer to assign an external IP.
>
> You must go back and complete: [Phase 1: MetalLB for Non-Cloud Clusters]({{< relref "/maas/installation-guide/prerequisites#optional-metallb-operator-non-cloud-clusters" >}})
>
> After installing MetalLB and configuring an IPAddressPool, return to this step.

If MetalLB is installed: Continue to the next step.

**Step 5b:** Create the MaaS Gateway

First, apply the Gateway resource overrides ConfigMap. This sets the gateway proxy memory limit to `2Gi` (the Istio default of `1Gi` is insufficient when Kuadrant Wasm extensions are loaded):

```sh
oc apply -f manifests/02-platform-config/gateway-resources.yaml
```

Now create the Gateway. The Gateway template includes `spec.infrastructure.parametersRef` pointing to the ConfigMap above, so Istio applies the `2Gi` limit to the generated Deployment and preserves it across reconciliations.

```sh
export CLUSTER_DOMAIN=$(oc get ingresses.config.openshift.io cluster \
  -o jsonpath='{.spec.domain}')
export MAAS_HOSTNAME="maas.${CLUSTER_DOMAIN}"
echo $MAAS_HOSTNAME
```

```sh
export CERT_NAME=$(oc get ingresscontroller default \
  -n openshift-ingress-operator \
  -o jsonpath='{.spec.defaultCertificate.name}' 2>/dev/null)
export CERT_NAME="${CERT_NAME:-router-certs-default}"
echo $CERT_NAME
```

```sh
envsubst '${MAAS_HOSTNAME} ${CERT_NAME}' < manifests/02-platform-config/gateway.yaml.tmpl | oc apply -f -
```

**Step 5c:** Annotate the Gateway for Authorino TLS bootstrap:

```sh
oc annotate gateway maas-default-gateway -n openshift-ingress \
  security.opendatahub.io/authorino-tls-bootstrap="true" --overwrite
```

> [!NOTE]
> If Authorino TLS is enabled *after* odh-model-controller already reconciled this Gateway (for example an install retried after `LimitadorNotReady`), the controller skips the `maas-default-gateway-authn-ssl` EnvoyFilter and does not come back by itself, because it does not watch the Authorino CR. The gateway then talks plaintext to Authorino and every MaaS call returns `500 Internal Server Error.`. Check the EnvoyFilter and, if it is missing, touch the Gateway to re-trigger the controller:
>
> ```sh
> oc get envoyfilter maas-default-gateway-authn-ssl -n openshift-ingress
> oc annotate gateway maas-default-gateway -n openshift-ingress \
>   maas.opendatahub.io/tls-resync="$(date +%s)" --overwrite
> ```
>
> `setup-maas.sh` does this check in Phase 4 and fails if the EnvoyFilter does not show up in 120s.

Wait for the Gateway to be programmed:

```sh
oc wait --for=condition=Programmed gateway/maas-default-gateway \
  -n openshift-ingress --timeout=120s
```

<a id="gateway-pod-oomkill-prevention"></a>

> [!NOTE]
> **Gateway Pod OOMKill Prevention**
>
> The ConfigMap applied in Step 5b overrides the Istio default `1Gi` memory limit to `2Gi` via `spec.infrastructure.parametersRef`. This prevents the gateway pod from being OOMKilled when Kuadrant Wasm extensions (Authorino auth, Limitador rate limiting) are compiled at startup. Unlike `oc patch deployment`, this approach survives Istio reconciliation.
>
> If you deployed the Gateway **without** the ConfigMap (e.g. from an older version of this guide), apply the fix retroactively:
>
> ```sh
> oc apply -f manifests/02-platform-config/gateway-resources.yaml
>
> oc patch gateway maas-default-gateway -n openshift-ingress --type=merge -p '{
>   "spec": {
>     "infrastructure": {
>       "parametersRef": {
>         "group": "",
>         "kind": "ConfigMap",
>         "name": "maas-gateway-options"
>       }
>     }
>   }
> }'
> ```

**Step 5d:** Label namespaces for Gateway route binding

The Gateway restricts HTTPRoute attachment to namespaces explicitly labeled with `maas.opendatahub.io/gateway-access=true`. This follows the principle of least privilege - only namespaces that are designated to expose services through the Gateway can create routes.

> [!TIP]
> For additional Gateway hardening beyond namespace selectors - including RBAC restrictions on HTTPRoute creation, ValidatingAdmissionPolicy enforcement, and audit procedures - see the KCS [How to verify and secure configuration of OpenShift AI Gateway for Model Serving](https://access.redhat.com/solutions/7145755).

> [!IMPORTANT]
> Any namespace that needs to serve models through the MaaS Gateway must be labeled with `maas.opendatahub.io/gateway-access=true`. Without this label, HTTPRoutes created in that namespace will not be accepted by the Gateway and the model will not be reachable.
>
> If you create additional namespaces for model serving, remember to apply this label:
>
> ```sh
> oc label namespace <your-namespace> \
>   maas.opendatahub.io/gateway-access=true --overwrite
> ```

Label the namespace where the MaaS API route is created:

{{< variant version "3.5 3.6" >}}
The `redhat-ai-gateway-infra` namespace does not exist yet - it is created by the RHOAI operator when MaaS is enabled in [Phase 4]({{< relref "/maas/installation-guide/rhoai-config" >}}). After completing Phase 4, come back and label it:

```sh
oc label namespace redhat-ai-gateway-infra \
  maas.opendatahub.io/gateway-access=true --overwrite
```
{{< /variant >}}

{{< variant version 3.4 >}}
```sh
oc label namespace redhat-ods-applications \
  maas.opendatahub.io/gateway-access=true --overwrite
```
{{< /variant >}}

> [!NOTE]
> Model namespaces (`llm`, `external-models`) are labeled in their respective deployment phases.

### Step 5e: Create Passthrough Route (Non-Cloud Platforms Only) {#step-5e-passthrough-route}

If your platform type from Step 5a was `None`, `BareMetal`, or `OpenStack`, you must create a passthrough Route. This routes external traffic through the OpenShift ingress controller to the Gateway's LoadBalancer service.

> [!NOTE]
> If your platform type from Step 5a was `AWS`, `Azure`, `GCP`, or another cloud provider, you can skip this step.

```sh
export CLUSTER_DOMAIN=$(oc get ingresses.config.openshift.io cluster \
  -o jsonpath='{.spec.domain}')
export MAAS_HOSTNAME="maas.${CLUSTER_DOMAIN}"

envsubst '${MAAS_HOSTNAME}' < manifests/03-maas-platform/openshift-gateway-setup/route.yaml.tmpl | oc apply -f -
```

> [!NOTE]
> **Why is this needed?**
>
> On non-cloud platforms, the Gateway's LoadBalancer service receives an IP from MetalLB (e.g., 10.10.10.11), but that IP is only routable within the cluster network. External traffic cannot reach it directly.
>
> The passthrough Route bridges external requests (via the OpenShift router at your cluster's public DNS) to the internal LoadBalancer IP, allowing the Gateway to be accessible from outside the cluster.

> [!TIP]
> **MetalLB and the Route solve different problems.** MetalLB assigns a LoadBalancer IP so the Gateway reaches `Programmed=True` - without it, the Gateway stays stuck in Pending. The passthrough Route makes that internal IP reachable from outside the cluster. Both are required on non-cloud platforms.

> [!WARNING]
> **Environments without a Router VIP (round-robin DNS)**
>
> This setup assumes `*.apps.<base_domain>` resolves to the OpenShift Router VIP so that the passthrough Route can intercept traffic for `maas.apps.<base_domain>`.
>
> In some on-prem environments, `*.apps` is configured as round-robin DNS pointing directly to worker node IPs instead of a single VIP. If the Router pods are not scheduled on all workers, requests may land on a node without a Router and fail silently.
>
> In that case, create a dedicated DNS A record for `maas.apps.<base_domain>` pointing to the MetalLB-assigned IP of the Gateway's LoadBalancer service:
>
> ```sh
> oc get svc -n openshift-ingress maas-default-gateway-openshift-default \
>   -o jsonpath='{.status.loadBalancer.ingress[0].ip}'
> ```
>
> Use that IP as the target for the DNS record.

Verify the Route was created:

```sh
oc get route maas-default-gateway-https -n openshift-ingress
```

Expected output:

```text
NAME                         HOST/PORT                              PATH   SERVICES                                 PORT    TERMINATION            WILDCARD
maas-default-gateway-https   maas.apps.<cluster-domain>                    maas-default-gateway-openshift-default   https   passthrough/Redirect   None
```

### Step 5f: Corporate Proxy Configuration (OCP < 4.22 Only) {#step-5f-proxy}

On OCP versions before 4.22, the OpenShift Gateway controller does not propagate the cluster-wide proxy settings (`config.openshift.io/v1 Proxy`) into the gateway pod. If your cluster sits behind a corporate HTTP proxy, the istio-proxy container cannot reach external endpoints - this breaks ExternalModel provider calls and WASM plugin OCI image pulls.

This is tracked as [OCPBUGS-77457](https://redhat.atlassian.net/browse/OCPBUGS-77457) and is fixed in OCP 4.22+. On earlier versions, you must inject the proxy env vars manually through the gateway ConfigMap.

> [!NOTE]
> If your cluster is **not** behind a corporate proxy, or you are on OCP 4.22+, skip this step.

**Detect if this applies to you:**

```sh
# Check OCP version
oc get clusterversion version -o jsonpath='{.status.desired.version}'

# Check if the cluster has a proxy configured
oc get proxy/cluster -o jsonpath='{.spec.httpProxy}'
```

If the OCP version is below 4.22 and `httpProxy` returns a value, apply the proxy-aware ConfigMap.

**Step 5f.1:** Extract the proxy values from the cluster-wide Proxy config:

```sh
export HTTP_PROXY=$(oc get proxy/cluster -o jsonpath='{.spec.httpProxy}')
export HTTPS_PROXY=$(oc get proxy/cluster -o jsonpath='{.spec.httpsProxy}')
export NO_PROXY=$(oc get proxy/cluster -o jsonpath='{.spec.noProxy}')
echo "HTTP_PROXY=${HTTP_PROXY}"
echo "HTTPS_PROXY=${HTTPS_PROXY}"
echo "NO_PROXY=${NO_PROXY}"
```

**Step 5f.2:** Apply the proxy-aware ConfigMap (this replaces the `gateway-resources.yaml` applied in Step 5b - it includes the same 2Gi memory limit plus the proxy env vars):

```sh
envsubst '${HTTP_PROXY} ${HTTPS_PROXY} ${NO_PROXY}' \
  < manifests/02-platform-config/gateway-resources-proxy.yaml.tmpl \
  | oc apply -f -
```

The gateway pod will restart automatically. Wait for it to come back:

```sh
oc rollout status deployment/maas-default-gateway-openshift-default \
  -n openshift-ingress --timeout=120s
```

**Step 5f.3:** Verify the proxy env vars are set on the gateway pod:

```sh
GATEWAY_POD=$(oc get pods -n openshift-ingress \
  -l gateway.networking.k8s.io/gateway-name=maas-default-gateway \
  -o jsonpath='{.items[0].metadata.name}')
oc exec "${GATEWAY_POD}" -n openshift-ingress -c istio-proxy \
  -- env | grep -i proxy
```

You should see `HTTP_PROXY`, `HTTPS_PROXY`, and `NO_PROXY` with the correct values.

> [!NOTE]
> **How it works:** The `gateway-resources-proxy.yaml.tmpl` produces the same `maas-gateway-options` ConfigMap that the Gateway already references via `spec.infrastructure.parametersRef`. The gateway controller merges this ConfigMap into the generated Deployment, injecting the proxy env vars into the istio-proxy container alongside the 2Gi memory limit.
>
> If you already applied `gateway-resources.yaml` in Step 5b, this step overwrites it with the proxy-aware version. The ConfigMap name (`maas-gateway-options`) and the Gateway's `parametersRef` remain unchanged.

## Verification

After completing all steps, confirm the full platform state:

> [!TIP]
> On macOS, the local DNS resolver may cache negative lookups for `maas.apps.<cluster-domain>`. If `curl` reports "Could not resolve host" but `dig` or `nslookup` resolves the address correctly, either flush your DNS cache (`sudo dscacheutil -flushcache; sudo killall -HUP mDNSResponder`) or use the `--resolve` flag: `curl -vsk --resolve "maas.${CLUSTER_DOMAIN}:443:$(dig +short maas.${CLUSTER_DOMAIN} | head -1)" https://maas.${CLUSTER_DOMAIN}`.

```sh
# Kuadrant ready
oc get kuadrant -n kuadrant-system

# Authorino running with TLS
oc get deployment authorino -n kuadrant-system
oc get secret authorino-server-cert -n kuadrant-system

# UWM running
oc get pods -n openshift-user-workload-monitoring

# GatewayClass accepted
oc get gatewayclass openshift-default

# Gateway programmed
oc get gateway maas-default-gateway -n openshift-ingress

# Check passthrough route exists (bare metal, OpenStack or None platform type)
oc get route maas-default-gateway-https -n openshift-ingress -o jsonpath='{.status.ingress[0].conditions[?(@.type=="Admitted")].status}'

# Verify TLS connection to the Gateway
CLUSTER_DOMAIN=$(oc get ingresses.config.openshift.io cluster -o jsonpath='{.spec.domain}')
echo $CLUSTER_DOMAIN
curl -vsk https://maas.${CLUSTER_DOMAIN} 2>&1 | grep -E "SSL connection|Connected"
```

Expected output:

```text
$ oc get kuadrant -n kuadrant-system
NAME       MTLS AUTHORINO   MTLS LIMITADOR   AGE
kuadrant   false            false            49m

$ oc get deployment authorino -n kuadrant-system
oc get secret authorino-server-cert -n kuadrant-system
NAME        READY   UP-TO-DATE   AVAILABLE   AGE
authorino   1/1     1            1           49m
NAME                    TYPE                DATA   AGE
authorino-server-cert   kubernetes.io/tls   2      49m

$ oc get pods -n openshift-user-workload-monitoring
NAME                                   READY   STATUS    RESTARTS   AGE
prometheus-operator-76b9c6d5dc-rrvn8   2/2     Running   0          23m
prometheus-user-workload-0             6/6     Running   0          23m
thanos-ruler-user-workload-0           4/4     Running   0          23m

$ oc get gatewayclass openshift-default
NAME                CONTROLLER                           ACCEPTED   AGE
openshift-default   openshift.io/gateway-controller/v1   True       23m

$ oc get gateway maas-default-gateway -n openshift-ingress
NAME                   CLASS               ADDRESS       PROGRAMMED   AGE
maas-default-gateway   openshift-default   10.10.10.11   True         13m

# (If you created a passthrough route in Step 5e)
$ oc get route maas-default-gateway-https -n openshift-ingress -o jsonpath='{.status.ingress[0].conditions[?(@.type=="Admitted")].status}'
True

$ CLUSTER_DOMAIN=$(oc get ingresses.config.openshift.io cluster -o jsonpath='{.spec.domain}')
$ echo $CLUSTER_DOMAIN
apps.`<your cluster name>`.`<your domain>`
curl -vsk https://maas.${CLUSTER_DOMAIN} 2>&1 | grep -E "SSL connection|Connected"
* Connected to maas.apps.<cluster-domain> (...) port 443
* SSL connection using TLSv1.3 / ...    <-- exact cipher varies by client
```

## Appendix

### Directory Structure

```text
manifests/02-platform-config/
  gateway-resources.yaml         # ConfigMap: gateway proxy resource overrides (2Gi memory)
  gateway-resources-proxy.yaml.tmpl  # ConfigMap: proxy-aware variant (2Gi memory + HTTP_PROXY env vars, OCP < 4.22)
  gateway.yaml.tmpl              # Gateway template (envsubst, references ConfigMap via parametersRef)
  gatewayclass.yaml              # GatewayClass resource
  kustomization.yaml             # Aggregates all subdirectories
  kuadrant/
    namespace.yaml               # kuadrant-system namespace
    service-annotation.yaml      # TLS cert annotation for Authorino
    kuadrant.yaml                # Kuadrant CR
    authorino.yaml               # Authorino TLS patch
    kustomization.yaml
  uwm/
    cluster-monitoring-config.yaml   # User Workload Monitoring ConfigMap
    kustomization.yaml
```

## References

* [MaaS Platform Setup (upstream)](https://github.com/opendatahub-io/models-as-a-service/blob/main/docs/content/install/platform-setup.md)
* [MaaS Gateway Setup (upstream)](https://github.com/opendatahub-io/models-as-a-service/blob/main/docs/content/install/maas-setup.md)
* [Red Hat Connectivity Link documentation](https://docs.redhat.com/en/documentation/red_hat_connectivity_link)
* [OpenShift User Workload Monitoring](https://docs.redhat.com/en/documentation/openshift_container_platform/4.17/html/monitoring/enabling-monitoring-for-user-defined-projects)
* [Gateway API on OpenShift](https://docs.redhat.com/en/documentation/openshift_container_platform/4.17/html/networking/gateway-api)
* [Gateway Hardening KCS - Verify and secure Gateway for Model Serving](https://access.redhat.com/solutions/7145755)

## Next step

Proceed to [Phase 3: MaaS Platform]({{< relref "/maas/installation-guide/maas-platform" >}}).
