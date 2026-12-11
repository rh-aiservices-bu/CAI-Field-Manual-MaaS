#!/usr/bin/env bash
#
# setup-guardrails.sh - Put NeMo Guardrails in the MaaS inference path (RHOAI 3.6+)
#
# Deploys a NeMo Guardrails server with the three built-in TrustyAI
# configurations, creates the AIGuardrail policies, and attaches input checks
# at the three MaaS scopes:
#   AITenant models-as-a-service       -> pii-in    (every request)
#   MaaSTenantConfig default-tenant    -> hap       (every request in the tenant)
#   MaaSSubscription qwen3-06b-guarded -> jailbreak (only that subscription)
#
# With --output-checks it also turns API translation off for the tenant and
# attaches the hap-out output check to qwen3-06b-guarded. API translation off
# means the gateway no longer translates the Anthropic Messages API
# (/v1/messages), and requests on the guarded subscription can no longer
# stream. Read the Phase 10 page before you use it.
#
# Prerequisites:
#   - oc logged into the cluster as cluster-admin
#   - RHOAI 3.6 with MaaS and TrustyAI Managed in the DataScienceCluster
#   - The qwen3-06b model from Phase 5 (the guarded subscription points to it)
#
# Usage:
#   ./setup-guardrails.sh [OPTIONS]
#
# Options:
#   --output-checks   Also enable the hap-out output check (turns API translation off)
#   --cleanup         Remove the attachments, policies, subscription and NeMo server
#   --dry-run         Print what would change, change nothing
#   -h, --help        Show this help message
#

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Colors
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
RED='\033[0;31m'
NC='\033[0m'

log_info()  { echo -e "${GREEN}[INFO]${NC} $*"; }
log_warn()  { echo -e "${YELLOW}[WARN]${NC} $*"; }
log_step()  { echo -e "${BLUE}[STEP]${NC} $*"; }
log_error() { echo -e "${RED}[ERROR]${NC} $*"; }

TENANT=models-as-a-service
AI_TENANTS_NS=ai-tenants
INFRA_NS=redhat-ai-gateway-infra
NEMO_NAME=maas-rails

CLEANUP=false
DRY_RUN=false
OUTPUT_CHECKS=false
while [[ $# -gt 0 ]]; do
    case $1 in
        --output-checks) OUTPUT_CHECKS=true; shift ;;
        --cleanup)       CLEANUP=true; shift ;;
        --dry-run)       DRY_RUN=true; shift ;;
        -h|--help)
            sed -n '2,/^$/p' "$0" | sed 's/^# *//'
            exit 0
            ;;
        *) log_error "Unknown option: $1"; exit 1 ;;
    esac
done

run_cmd() {
    if [ "$DRY_RUN" = true ]; then
        echo "  [dry-run] $*"
    else
        "$@"
    fi
}

# =============================================================================
# Preflight
# =============================================================================
oc whoami &>/dev/null || { log_error "Not logged in. Run 'oc login' first."; exit 1; }

for crd in aiguardrails.aigateway.opendatahub.io nemoguardrails.trustyai.opendatahub.io aitenants.maas.opendatahub.io; do
    if ! oc get crd "$crd" &>/dev/null; then
        log_error "CRD $crd not found. MaaS guardrails need RHOAI 3.6 with MaaS and TrustyAI Managed."
        exit 1
    fi
done

TENANT_NS=$(oc get aitenant "$TENANT" -n "$AI_TENANTS_NS" -o jsonpath='{.status.tenantNamespace}' 2>/dev/null || true)
if [ -z "$TENANT_NS" ]; then
    log_error "AITenant $TENANT not found in $AI_TENANTS_NS (or it has no status.tenantNamespace yet)."
    exit 1
fi
if [ "$TENANT_NS" != "models-as-a-service" ]; then
    log_error "Tenant namespace is $TENANT_NS, but the manifests in this directory use models-as-a-service."
    exit 1
fi

# Every attachment change makes ai-gateway-controller rewrite the ext_proc
# config and roll out payload-processing. Wait for it before testing.
wait_payload_processing() {
    [ "$DRY_RUN" = true ] && return 0
    log_info "Waiting for the payload-processing rollout in openshift-ingress..."
    sleep 10
    if ! oc rollout status deployment/payload-processing -n openshift-ingress --timeout=600s; then
        log_error "payload-processing rollout did not finish. Check for a Pending pod:"
        log_error "  oc get pods -n openshift-ingress | grep payload-processing"
        return 1
    fi
    # The old pod keeps serving, without the new checks, until it is gone
    # (preStop 5s + up to 30s grace period).
    local i pods want
    want=$(oc get deployment payload-processing -n openshift-ingress -o jsonpath='{.spec.replicas}')
    for i in $(seq 1 30); do
        pods=$(oc get pods -n openshift-ingress -l app=payload-processing -o name) || return 1
        [ "$(echo "$pods" | grep -c .)" -le "${want:-1}" ] && return 0
        sleep 2
    done
    log_error "The old payload-processing pod is still running after 60s, so the new checks are not active for every request yet."
    return 1
}

api_translation() {
    oc get maastenantconfig default-tenant -n "$TENANT_NS" -o jsonpath='{.spec.apiTranslation.enabled}' 2>/dev/null || true
}

# The AITenant and MaaSTenantConfig guardrail lists can hold other policies.
# Only add or remove the entries of this phase, keep everything else.
OWN_REFS='["maas-safety","maas-output"]'
others_only() { jq -c --argjson own "$OWN_REFS" '[.[] | select(.ref.name | IN($own[]) | not)]'; }

# set_guardrails <kind> <name> <namespace> <entries-json>
set_guardrails() {
    local cur others new
    cur=$(oc get "$1" "$2" -n "$3" -o json | jq -c '.spec.guardrails // []')
    others=$(others_only <<<"$cur")
    [ "$others" = "[]" ] || log_info "$1 $2 keeps its other guardrails: ${others}"
    new=$(jq -c --argjson add "$4" '. + $add' <<<"$others")
    run_cmd oc patch "$1" "$2" -n "$3" --type merge -p "{\"spec\":{\"guardrails\":${new}}}"
}

# unset_guardrails <kind> <name> <namespace>
unset_guardrails() {
    local cur new
    cur=$(oc get "$1" "$2" -n "$3" -o json | jq -c '.spec.guardrails // []')
    new=$(others_only <<<"$cur")
    if [ "$cur" = "$new" ]; then
        log_info "$1 $2 has no guardrails from this phase"
    elif [ "$new" = "[]" ]; then
        run_cmd oc patch "$1" "$2" -n "$3" --type json -p '[{"op": "remove", "path": "/spec/guardrails"}]'
    else
        log_info "$1 $2 keeps its other guardrails: ${new}"
        run_cmd oc patch "$1" "$2" -n "$3" --type merge -p "{\"spec\":{\"guardrails\":${new}}}"
    fi
}

# =============================================================================
# Cleanup
# =============================================================================
if [ "$CLEANUP" = true ]; then
    log_step "Removing this phase's guardrail attachments from AITenant and MaaSTenantConfig"
    unset_guardrails aitenant "$TENANT" "$AI_TENANTS_NS"
    unset_guardrails maastenantconfig default-tenant "$TENANT_NS"

    log_step "Deleting the guarded subscription, the AIGuardrails and the NeMo server"
    run_cmd oc delete -f "$SCRIPT_DIR/maassubscription-guarded.yaml" --ignore-not-found
    run_cmd oc delete -f "$SCRIPT_DIR/aiguardrail.yaml" -f "$SCRIPT_DIR/aiguardrail-output.yaml" --ignore-not-found
    run_cmd oc delete -f "$SCRIPT_DIR/nemoguardrails.yaml" --ignore-not-found
    wait_payload_processing

    if [ "$(api_translation)" = "false" ]; then
        log_warn "API translation is still off for the tenant. If it was on before, turn it back on:"
        log_warn "  oc patch maastenantconfig default-tenant -n $TENANT_NS --type merge -p '{\"spec\":{\"apiTranslation\":{\"enabled\":true}}}'"
    fi
    log_info "Guardrails removed."
    exit 0
fi

# =============================================================================
# Step 1: NeMo Guardrails server
# =============================================================================
log_step "Step 1: Deploying NemoGuardrails $NEMO_NAME"
run_cmd oc apply -f "$SCRIPT_DIR/nemoguardrails.yaml"

if [ "$DRY_RUN" = false ]; then
    log_info "Waiting for deployment ${TENANT_NS}-${NEMO_NAME} in $INFRA_NS (the first pull of the 11.8 GB image takes a few minutes)..."
    for _ in $(seq 1 60); do
        oc get deployment "${TENANT_NS}-${NEMO_NAME}" -n "$INFRA_NS" &>/dev/null && break
        sleep 5
    done
    oc wait deployment "${TENANT_NS}-${NEMO_NAME}" -n "$INFRA_NS" \
        --for=condition=Available --timeout=900s
fi

# =============================================================================
# Step 2: AIGuardrail policies
# =============================================================================
log_step "Step 2: Creating AIGuardrail maas-safety (input) and maas-output (output)"
run_cmd oc apply -f "$SCRIPT_DIR/aiguardrail.yaml" -f "$SCRIPT_DIR/aiguardrail-output.yaml"

if [ "$DRY_RUN" = false ]; then
    oc wait aiguardrail maas-safety -n "$TENANT_NS" --for=condition=Accepted --timeout=180s
fi

# =============================================================================
# Step 3: Tenant baseline (AITenant) and tenant config (MaaSTenantConfig)
# =============================================================================
log_step "Step 3: Attaching pii-in to AITenant $TENANT"
set_guardrails aitenant "$TENANT" "$AI_TENANTS_NS" '[{"ref":{"name":"maas-safety"},"checks":["pii-in"]}]'

log_step "Step 3: Attaching hap to MaaSTenantConfig default-tenant"
set_guardrails maastenantconfig default-tenant "$TENANT_NS" '[{"ref":{"name":"maas-safety"},"checks":["hap"]}]'

# =============================================================================
# Step 4: Guarded subscription
# =============================================================================
log_step "Step 4: Creating MaaSSubscription qwen3-06b-guarded"
run_cmd oc apply -f "$SCRIPT_DIR/maassubscription-guarded.yaml"

# =============================================================================
# Step 5 (optional): output check
# =============================================================================
if [ "$OUTPUT_CHECKS" = true ]; then
    log_step "Step 5: Turning API translation off for the tenant (needed for output checks)"
    run_cmd oc patch maastenantconfig default-tenant -n "$TENANT_NS" --type merge \
        -p '{"spec":{"apiTranslation":{"enabled":false}}}'
    if [ "$DRY_RUN" = false ]; then
        oc wait aiguardrail maas-output -n "$TENANT_NS" --for=condition=Accepted --timeout=180s
    fi
    # Attach only after maas-output is Accepted. A reference to a policy that
    # is not Accepted makes every request on the subscription fail with 403.
    log_step "Step 5: Attaching hap-out to MaaSSubscription qwen3-06b-guarded"
    run_cmd oc patch maassubscription qwen3-06b-guarded -n "$TENANT_NS" --type merge \
        -p '{"spec":{"guardrails":[{"ref":{"name":"maas-safety"},"checks":["jailbreak"]},{"ref":{"name":"maas-output"},"checks":["hap-out"]}]}}'
elif [ "$DRY_RUN" = false ]; then
    sleep 5
    OUT_REASON=$(oc get aiguardrail maas-output -n "$TENANT_NS" \
        -o jsonpath='{.status.conditions[?(@.type=="Accepted")].reason}')
    if [ "$OUT_REASON" = "OutputChecksUnsupported" ]; then
        log_info "AIGuardrail maas-output is not Accepted because API translation is on. That is expected."
        log_info "It is not attached anywhere. Re-run with --output-checks to use it."
    fi
fi

wait_payload_processing

echo ""
log_info "Guardrails are in place. Run ./test-guardrails.sh to check them."
