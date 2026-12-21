# Secrets for plan and apply

Informative, never blocking. Print names, never values.

1. List the variables that have no value: `variable` blocks without `default`, minus those set in `*.tfvars`, `*.auto.tfvars` and `TF_VAR_*` of the environment.
2. Look in the store the project already uses, listing names only:

| Store found | Command that lists names |
|---|---|
| 1Password, `op` installed and `OP_SERVICE_ACCOUNT_TOKEN` set | `op item list --vault <vault> --format json \| jq -r '.[].title'` |
| Vault, `VAULT_ADDR` set | `vault kv list <path>` |
| `sops` files in the repository | list the key names without decrypting: `grep -oE '^[A-Za-z_][A-Za-z0-9_.-]*:' <file>` |
| CI secret store | name the variables the pipeline defines; do not read them |

3. No store found: tell the user which variables are missing and stop short of any guess. Never write a value into a file, a command line or the report.
