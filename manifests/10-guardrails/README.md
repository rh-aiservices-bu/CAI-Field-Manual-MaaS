# Phase 10: Guardrails (Optional)

TrustyAI NeMo Guardrails in the MaaS request path (RHOAI 3.6): PII masking, HAP filter and prompt-injection detection, attached at AITenant, MaaSTenantConfig and MaaSSubscription scope.

- `setup-guardrails.sh` deploys everything (`--output-checks` also enables the output check, `--cleanup` removes it all).
- `test-guardrails.sh` sends the probe prompts with two temporary API keys.

Full documentation: https://rh-aiservices-bu.github.io/CAI-Field-Manual-MaaS/maas/guardrails/
