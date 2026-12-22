# Specialist dispatch

After detection, read the providers: `grep -rhoE --include='*.tf' --include='*.tofu' '^[[:space:]]*(provider|resource|data|ephemeral|action|provisioner)[[:space:]]+"[a-z0-9-]+|user_data[a-z0-9_]*[[:space:]]*=|source[[:space:]]*=[[:space:]]*"[^"]+' . | sort -u`. A module may use a provider without a `provider` block: the type of a resource starts with its name, and `required_providers` gives its source. Dispatch in one message, one Agent call per row that applies, read-only. The main thread runs plan and apply itself.

| Role | When | Agent |
|---|---|---|
| Infrastructure | always | `kodflow-specialists:devops-specialist-infrastructure` |
| Security | always | `kodflow-specialists:devops-specialist-security` |
| HashiCorp | a `vault`, `consul` or `nomad` provider | `kodflow-specialists:devops-specialist-hashicorp` |
| Kubernetes | a `kubernetes`, `helm` or `kubectl` provider | `kodflow-specialists:devops-specialist-kubernetes` |
| Operating system | a provisioner or `user_data` | `kodflow-specialists:devops-executor-linux` |
| Cloud provider or cost | `aws`, `google`, `azurerm`, `oci`, `alicloud`, or `--plan` and `--apply` for cost | inline, no agent |

Each call passes the model and effort its agent definition pins. In Claude Code: sonnet and medium for the specialists, haiku and low for `devops-executor-linux`. In Codex, pass neither: the TOML of the agent pins both. Each prompt names the directory and the question; the result comes back as a condensed list per agent, merged into one report.

A cloud provider or a cost question has no specialist: this marketplace ships none. Analyse it inline: read the IaC, fetch the provider's own documentation (context7 or WebFetch), cite it, and write "no specialist backed this" in the output.

A dispatch to `general-purpose` is never the default. If one is wanted, the call passes `model` and
`effort` from the tier table (model-policy §2, sonnet/medium for a defect in
existing code) and its prompt carries
`[general-purpose-ok]` (the kodflow-hooks routing gate otherwise sends a description naming
Terraform or Vault to the specialist).

## Related skills

| Skill | Use |
|-------|-----|
| `/kodflow-workflow:plan` | Before `/infra --plan`, for a complex change |
| `/kodflow-review:review` | Review the infrastructure code |
| `/kodflow-workflow:search` | Research Terraform patterns |
