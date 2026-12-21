# Terraform/Terragrunt Workflows

## Phase 1.0: Detection

Detect infrastructure tool and configuration:

```yaml
detection:
  terraform:
    files: ["*.tf", "terraform.tfvars"]
    tool: "terraform"

  terragrunt:
    files: ["terragrunt.hcl"]
    tool: "terragrunt"

  opentofu:
    files: ["*.tf", ".terraform-version"]
    check: "tofu version"
    tool: "tofu"
```

**Output:**

```
═══════════════════════════════════════════════════════════════
  /infra - Infrastructure Detection
═══════════════════════════════════════════════════════════════

  Directory: /workspace/terraform/k8s_driver

  Detected:
    ├─ Tool: Terragrunt (terragrunt.hcl found)
    ├─ Backend: Consul
    └─ Modules: 5 referenced

  Dependencies:
    ├─ ../infrastructure (required)
    └─ ../vault (required)

═══════════════════════════════════════════════════════════════
```

---

## Phase 2.0: Secret Discovery (1Password)

**Check 1Password for infrastructure secrets before any operation:**

```yaml
infra_secret_discovery:
  trigger: "Before --plan, --apply, --validate"
  blocking: false  # Informatif seulement

  1_check_1password:
    condition: "command -v op && test -n $OP_SERVICE_ACCOUNT_TOKEN"
    on_failure: "Skip (1Password not configured)"

  2_resolve_project_path:
    action: "Extract org/repo from git remote"

  3_scan_tfvars:
    action: "Detect variables referenced in *.tf and *.tfvars"
    command: 'grep -rh "variable\s" *.tf | sed "s/variable\s*\"/TF_VAR_/;s/\".*//"'
    output: "required_vars[]"

  4_check_vault_for_secrets:
    action: "List 1Password items matching project path + TF_VAR_ prefix"
    command: |
      op item list --vault='$VAULT_ID' --format=json \
        | jq -r '.[] | select(.title | startswith("'$PROJECT_PATH'/")) | .title'
    filter: "Items matching TF_VAR_*, AWS_*, AZURE_*, GCP_*"

  5_cross_path_check:
    action: "Also check shared-infra path for common secrets"
    paths:
      - "${ORG}/shared-infra"
      - "${ORG}/infrastructure"
    match: "AWS_*, AZURE_*, GCP_*, TF_VAR_*"

  6_output:
    if_secrets_found: |
      ═══════════════════════════════════════════════════════════════
        /infra - 1Password Secrets Available
      ═══════════════════════════════════════════════════════════════

        Project secrets ({PROJECT_PATH}):
          ├─ TF_VAR_db_password
          └─ TF_VAR_api_key

        Shared secrets ({ORG}/shared-infra):
          ├─ AWS_CREDENTIALS
          └─ TF_VAR_region

        Retrieve it from the project's own secret store — an .env that is
        gitignored, the CI secret store, or a password manager. This host has
        no `op` CLI installed, so do not suggest a 1Password command.

      ═══════════════════════════════════════════════════════════════
    if_no_secrets: "(no infra secrets found in 1Password)"
```

---

## Phase 4.0: Plan (--plan)

Generate and analyze execution plan:

```yaml
plan_workflow:
  1_init:
    condition: ".terraform not exists OR --force-init"
    command: "terraform init -upgrade"

  2_plan:
    command: "terraform plan -out=tfplan"
    output: "tfplan"

  3_analyze:
    action: "Parse plan for changes"
    categories:
      - create
      - update
      - replace
      - destroy

  4_security_review:
    action: "Check for sensitive changes"
    warn_on:
      - "aws_iam_*"
      - "vault_*_secret*"
      - "*_password*"
      - "*_token*"
```

**Output:**

```
═══════════════════════════════════════════════════════════════
  /infra --plan
═══════════════════════════════════════════════════════════════

  Module: terraform/k8s_driver

  Changes Summary:
    ├─ Create: 3
    │   ├─ kubernetes_deployment.app
    │   ├─ kubernetes_service.app
    │   └─ kubernetes_config_map.config
    ├─ Update: 1
    │   └─ helm_release.cilium (values changed)
    ├─ Replace: 0
    └─ Destroy: 0

  Resource Details:
    + kubernetes_deployment.app
      + metadata.name = "my-app"
      + spec.replicas = 3

    ~ helm_release.cilium
      ~ values = (sensitive)

  Security Review:
    └─ No sensitive resources modified

  Plan saved to: tfplan

  Next: Run `/infra --apply` to apply these changes

═══════════════════════════════════════════════════════════════
```

---

## Phase 5.0: Apply (--apply)

Apply changes with safety checks:

```yaml
apply_workflow:
  1_verify_plan:
    condition: "tfplan file exists"
    action: "Verify plan is current"

  2_confirmation:
    condition: "NOT --auto-approve"
    tool: AskUserQuestion
    question: "Apply these changes?"

  3_apply:
    command: "terraform apply tfplan"

  4_verify:
    command: "terraform show"
    action: "Verify resources created"

  5_cleanup:
    action: "Remove tfplan file"
```

### Monitor stream (PR5b — Skills Architecture v1.3)

When `Monitor` primitive is `present` (per PR0), wrap the `terraform
apply` invocation so progress events stream as notifications instead of
filling the agent transcript with raw lines:

```
Monitor(
  description: "terraform apply <module>",
  timeout_ms: 1800000,
  command: "terraform apply -auto-approve tfplan 2>&1 | grep --line-buffered -E '^(Apply complete|Error:|Plan:|\\s+\\w+\\.\\w+:.*[Cc]reat|\\s+\\w+\\.\\w+:.*[Dd]estroy)'"
)
```

Emit one `PushNotification` on terminal state (success / error / drift detected).

**Output:**

```
═══════════════════════════════════════════════════════════════
  /infra --apply
═══════════════════════════════════════════════════════════════

  Module: terraform/k8s_driver
  Plan: tfplan (generated 5m ago)

  Applying changes...

  Progress:
    [====================] 100%

  Applied:
    kubernetes_deployment.app (created)
    kubernetes_service.app (created)
    kubernetes_config_map.config (created)
    helm_release.cilium (updated)

  Summary:
    ├─ Created: 3
    ├─ Updated: 1
    ├─ Destroyed: 0
    └─ Duration: 45s

  State: terraform.tfstate updated

═══════════════════════════════════════════════════════════════
```

---

## Phase 6.0: Documentation (--docs)

Generate documentation with terraform-docs:

```yaml
docs_workflow:
  1_find_modules:
    command: "find . -name '.terraform-docs.yml'"

  2_generate:
    for_each: module
    command: "terraform-docs --config .terraform-docs.yml ."

  3_verify:
    command: "terraform-docs --output-check"
```

**Output:**

```
═══════════════════════════════════════════════════════════════
  /infra --docs
═══════════════════════════════════════════════════════════════

  Generating documentation...

  Modules processed:
    ├─ terraform/_modules/networking  README.md updated
    ├─ terraform/_modules/kubernetes  README.md updated
    ├─ terraform/_modules/vault       README.md updated
    └─ terraform/_modules/openstack   README.md updated

  Summary: 4 modules documented

═══════════════════════════════════════════════════════════════
```

---

## Terragrunt Support

### `run --all` Commands

```yaml
terragrunt_commands:
  plan_all:
    command: "terragrunt run --all plan"

  apply_all:
    warning: "Terragrunt adds -auto-approve to every `run --all apply`: the saved plans are the only review"
    1_plan: "terragrunt run --all plan --out-dir <dir>"   # <dir>: absolute path, new and empty (mktemp -d)
    2_review:
      show: "The summary of each unit: create, update, replace, destroy, and its changes to outputs. Name the units whose plan has outdated inputs (first rule)"
      outdated_inputs: "When there is such a unit, or a unit whose plan failed because a dependency has no outputs yet, ask nothing for the whole set and apply no plan of <dir>. Remove <dir>, run steps 1 to 5 on the dependencies alone (--filter, a new <dir>), then on the units that read them, until every unit is applied. Any other plan failure stops; a unit skipped because such a unit failed is not one"
    3_confirmation:
      tool: AskUserQuestion
      question: "Apply these plans to <N> units?"
    4_apply: "terragrunt run --all apply --out-dir <dir>"
    5_cleanup: "Remove <dir> on every way out: applied, refused, a plan or an apply that failed, a unit without a saved plan. Its plan files hold configuration values in clear text"
    rules:
      - "A saved plan keeps the inputs it was made with. When the plan of a unit changes an output that another unit reads, or when a plan was made with mock_outputs, apply the dependency first, then plan, review and apply the dependent unit again"
      - "When a unit still has mocked inputs, or still finds no outputs, after its dependencies were applied, stop and name the dependency block to correct: skip_outputs = true always returns the mocks"
      - "A unit without a saved plan stops the apply: plan again, never apply without --out-dir"
      - "A --filter given to the plan is given unchanged to the apply"
    options:
      - "--parallelism 3"

  destroy_all:
    warning: "Terragrunt adds -auto-approve here too: the saved destroy plans are the only review"
    1_plan: "terragrunt run --all --out-dir <dir> -- plan -destroy"   # <dir>: absolute path, new and empty
    2_review: "Show what each unit would destroy"
    3_confirmation: "MANDATORY, --auto-approve included: AskUserQuestion with the number of units and resources"
    4_apply: "terragrunt run --all --out-dir <dir> -- apply"
    5_cleanup: "Remove <dir> on every way out: applied, refused, a plan or an apply that failed, a unit without a saved plan. Its plan files hold configuration values in clear text"
```

### Dependency Graph

```yaml
dependency_analysis:
  command: "terragrunt dag graph"
  output: "Show dependency tree"
```

---

## Configuration

### .infra.yml (optional)

```yaml
# Project-specific infrastructure configuration

default_tool: terragrunt
modules_path: terraform/_modules

validation:
  tflint: true
  tfsec: true
  checkov: false

environments:
  production:
    require_approval: true
    backend: consul
  staging:
    require_approval: false
    backend: local
```
