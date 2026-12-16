# Terraform Cato Bulk Anti-Malware File Hash Rules Module

> [!IMPORTANT]
> This module targets the Cato Terraform provider `2.0.0` (general
> availability). Ensure your configuration resolves provider `2.0.0` or newer.


This module allows you to bulk import Anti-Malware File Hash (AMFH) rules and sections from a JSON configuration file, and define the order of those rules and sections within the Cato policy. The Anti-Malware File Hash policy is a flat policy - no sub-policies exist for this type. `cato_bulk_anti_malware_file_hash_move_rule` applies ordering and republishes the policy on every apply.

## Usage

The module reads a JSON configuration file that defines:
- **Rules**: Individual Anti-Malware File Hash rules (`action` of `BLOCK`|`BYPASS`, `fileName`, `sha256`, `expirationDate`)
- **Sections**: Logical groupings for organizing rules
- **Rule ordering**: Defines which rules belong to which sections and their order within sections

### Basic Example

```hcl
module "amfh_rules" {
  source = "catonetworks/bulk-amfh-rules/cato"

  amfh_rules_json_file_path = "./config_data/all_amfh_rules_and_sections.json"
  policy_enabled             = true # Optional - Anti-Malware File Hash ships disabled on new tenants
}
```

### JSON Configuration Structure

The JSON file should contain a nested structure with the following key components:

- `data.policy.antiMalwareFileHash.policy.rules[]` - Array of Anti-Malware File Hash rules
- `data.policy.antiMalwareFileHash.policy.sections[]` - Array of sections with index and name
- `data.policy.antiMalwareFileHash.policy.rules_in_sections[]` - Mapping of rules to sections with ordering

#### Key Fields:

**Rules Array**: Each rule is wrapped in `{audit, rule, properties}` (ids retained for brownfield import) and contains standard AMFH rule properties: name, description, enabled status, `action` (`BLOCK`|`BYPASS`), `expirationDate`, `fileName`, and `sha256`.

**Sections Array**: Defines sections with:
- `section_index`: The order of the section in the policy
- `section_name`: The display name of the section

**Rules in Sections Array**: Maps rules to sections with:
- `index_in_section`: The order of the rule within its section
- `section_name`: The section this rule belongs to (`""` places the rule at the policy root, outside any managed section)
- `rule_name`: The name of the rule to place in the section

### How Rule Ordering Works

`cato_bulk_anti_malware_file_hash_move_rule.all_amfh_rules` orders sections (by `section_index`) and rules (by `index_in_section`) and republishes the policy on every apply - without it, applies never go live. Rows in `rules_in_sections` with `section_name: ""` have no managed section to order within, so they're excluded from the move resource and surfaced via the `unordered_rules` output instead; their order is creation order only.

### Parameters

- `amfh_rules_json_file_path`: Path to your JSON configuration file (`data.policy.antiMalwareFileHash.policy` root)
- `policy_enabled`: (Optional) Manage the account-level Anti-Malware File Hash policy toggle. `null` leaves it unmanaged; `true`/`false` manages it via `cato_anti_malware_file_hash_policy`. Anti-Malware File Hash ships **disabled** on new tenants - set this to `true` (or enable it in the CMA) for published rules to take effect.
- `allow_empty_policy`: (Optional) Safety guard - fails planning when the policy JSON contains 0 rules unless explicitly set `true`. Protects against a truncated or wrong-tenant export destroying the live policy.

## Working with Existing Rules (Brownfield Deployments)

For brownfield deployments where you have existing Anti-Malware File Hash rules in your Cato Management Application, you can use the Cato CLI to export and import these rules into Terraform state.

### Installing and Configuring Cato CLI

1. **Install the Cato CLI:**
   ```bash
   pip3 install catocli
   ```

2. **Configure the CLI with your Cato credentials:**
   ```bash
   catocli configure set
   ```
   This will prompt you for your Cato Management Application credentials and account information.

### Exporting Existing Rules

To export your existing Anti-Malware File Hash rules and sections into the JSON format required by this module:

```bash
catocli export amfh_rules --json-filename all_amfh_rules_and_sections.json
```

This command will generate a JSON file containing all your existing Anti-Malware File Hash rules and sections in the correct format for this Terraform module.

### Importing Existing Rules into Terraform State (native import blocks)

Once you have the JSON configuration file, you can adopt the existing rules and sections into Terraform state. This is useful for:

- **Brownfield deployments**: Managing existing rules with Terraform
- **Backup and restore**: Restoring rules to a known good state after unintended changes
- **State management**: Bringing existing infrastructure under Terraform control

There are two ways to do this. All of this module's `for_each` state addresses are keyed by name (`section_name` / rule `name`), which is exactly what lets both options below line up directly against the exported JSON.

<details>
<summary>Option A (recommended) — native Terraform import blocks (migration.tf)</summary>

Requires Terraform >= 1.7. Create a one-shot `migration.tf` file beside your module call with one `import` block per resource type:

<details>
<summary>migration.tf — import blocks for Anti-Malware File Hash</summary>

```hcl
# migration.tf — one-shot; delete after a successful `terraform apply` adopts
# the existing rules/sections into state.

locals {
  migrate_json     = jsondecode(file("${path.module}/config_data/all_amfh_rules_and_sections.json"))
  migrate_policy   = local.migrate_json.data.policy.antiMalwareFileHash.policy
  migrate_sections = { for s in local.migrate_policy.sections : s.section_name => s.section_id }
  migrate_rules    = { for rw in local.migrate_policy.rules : rw.rule.name => rw.rule.id }
}

import {
  for_each = local.migrate_sections
  to       = module.amfh_rules.cato_anti_malware_file_hash_section.sections[each.key]
  id       = each.value
}

import {
  for_each = local.migrate_rules
  to       = module.amfh_rules.cato_anti_malware_file_hash_rule.rules[each.key]
  id       = each.value
}

# Only if your module call sets policy_enabled to a non-null value - that's
# what makes cato_anti_malware_file_hash_policy.policy exist as index [0].
# Its ImportState ignores the id you pass (it hardcodes state to a fixed
# singleton value), so any string works here.
import {
  to = module.amfh_rules.cato_anti_malware_file_hash_policy.policy[0]
  id = "anti_malware_file_hash"
}

# cato_bulk_anti_malware_file_hash_move_rule.all_amfh_rules is plan-time ordering/publish
# orchestration — it has no live object of its own (no ImportState in the
# provider), so it is never imported; it's created fresh on the first apply
# after the resources above are adopted.
```

</details>

Preview the adoption before anything touches state:

```bash
terraform plan
```

Expect `N to import, 1 to add, 0 to change, 0 to destroy`. The "1 to add" is expected - it's `cato_bulk_anti_malware_file_hash_move_rule.all_amfh_rules`, which **cannot be imported** and is always created fresh on the first apply after an import (a harmless no-op republish, since content already matches the live policy). Any *other* "to change" on an imported section/rule means the JSON export is stale relative to the live policy - **re-export** (`catocli export amfh_rules --json-filename all_amfh_rules_and_sections.json`) and regenerate the locals above, rather than letting `terraform apply` overwrite the live policy with stale config.

Once the plan is clean, adopt the resources into state:

```bash
terraform apply
```

Then delete `migration.tf` - its job is done, and leaving it in place just re-runs the same (no-op) import blocks on every future plan.

</details>

<details>
<summary>Option B — catocli import amfh_rules_to_tf (imperative alternative)</summary>

An imperative alternative to Option A, for when native import blocks aren't practical (e.g. scripting a fully automated onboarding pipeline). Unlike Option A, this mutates Terraform state immediately - there is no plan preview before the import happens.

```bash
catocli import amfh_rules_to_tf config_data/all_amfh_rules_and_sections.json --module-name=module.amfh_rules
```

**Parameters:**
- `config_data/all_amfh_rules_and_sections.json`: Path to your exported JSON file
- `--module-name=module.amfh_rules`: The name of your Terraform module instance

</details>

### Typical Brownfield Workflow

1. **Export existing rules:**
   ```bash
   catocli export amfh_rules --json-filename all_amfh_rules_and_sections.json
   ```

2. **Create your Terraform configuration:**
   ```hcl
   module "amfh_rules" {
     source = "catonetworks/bulk-amfh-rules/cato"

     amfh_rules_json_file_path = "./config_data/all_amfh_rules_and_sections.json"
   }
   ```

3. **Adopt existing state (Option A — recommended):** create `migration.tf` with the import blocks shown above, then:
   ```bash
   terraform plan    # preview: expect "to import" plus the move resource "to add"
   terraform apply   # adopt into state
   ```
   Delete `migration.tf` afterwards. (Option B: `catocli import amfh_rules_to_tf config_data/all_amfh_rules_and_sections.json --module-name=module.amfh_rules` — imperative, no plan preview.)

4. **Run Terraform plan to verify:**
   ```bash
   terraform plan
   ```
   This should show no changes if the import was successful.

### Backup and Restore Workflow

If unintended changes are made directly to rules and sections in the Cato Management Application, you can restore to the last known good state:

1. **Apply your last known good configuration:**
   ```bash
   terraform apply
   ```
   This will restore rules and sections to match your Terraform configuration.

2. **Alternatively, re-export and compare:**
   ```bash
   catocli export amfh_rules --json-filename all_amfh_rules_and_sections.json
   # Compare with your existing JSON file to identify changes
   ```

## Using Module Outputs

The module provides outputs that can be used for monitoring, auditing, integration with other systems, and operational insights. Below are practical examples of how to use these outputs in your Terraform configuration.

<details>
<summary>Click to expand example client-side outputs</summary>

```hcl
# Basic deployment information
output "deployment_info" {
  description = "Basic information about the Anti-Malware File Hash deployment"
  value = {
    total_sections = module.amfh_rules.deployment_summary.sections
    total_rules    = module.amfh_rules.deployment_summary.rules
  }
}

# Quick reference for rule and section IDs
output "quick_reference" {
  description = "Quick reference maps for rules and sections"
  value = {
    section_ids = module.amfh_rules.section_ids
    rule_ids    = module.amfh_rules.rule_ids
  }
}

# Example: Rules that might need attention
output "rules_needing_attention" {
  description = "Example of identifying rules excluded from managed ordering"
  value = {
    unordered_rules       = module.amfh_rules.unordered_rules
    unordered_rules_count = length(module.amfh_rules.unordered_rules)
  }
}

# Example: For integration with monitoring systems
output "monitoring_metrics" {
  description = "Example metrics that could be sent to monitoring systems"
  value = {
    deployment_timestamp = timestamp()
    total_amfh_rules     = module.amfh_rules.deployment_summary.rules
    total_amfh_sections   = module.amfh_rules.deployment_summary.sections
  }
}
```
</details>

### Output Use Cases

These example outputs demonstrate various practical applications:

- **`deployment_info`**: Quick deployment overview for dashboards
- **`quick_reference`**: ID mappings for referencing resources in other modules
- **`rules_needing_attention`**: Identifying rules excluded from managed ordering, for review
- **`monitoring_metrics`**: Metrics formatted for monitoring systems

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
| ---- | ------- |
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.5.0 |
| <a name="requirement_cato"></a> [cato](#requirement\_cato) | >= 2.0.1 |

## Providers

| Name | Version |
| ---- | ------- |
| <a name="provider_cato"></a> [cato](#provider\_cato) | 2.1.0 |
| <a name="provider_terraform"></a> [terraform](#provider\_terraform) | n/a |

## Modules

No modules.

## Resources

| Name | Type |
| ---- | ---- |
| [cato_anti_malware_file_hash_policy.policy](https://registry.terraform.io/providers/catonetworks/cato/latest/docs/resources/anti_malware_file_hash_policy) | resource |
| [cato_anti_malware_file_hash_rule.rules](https://registry.terraform.io/providers/catonetworks/cato/latest/docs/resources/anti_malware_file_hash_rule) | resource |
| [cato_anti_malware_file_hash_section.sections](https://registry.terraform.io/providers/catonetworks/cato/latest/docs/resources/anti_malware_file_hash_section) | resource |
| [cato_bulk_anti_malware_file_hash_move_rule.all_amfh_rules](https://registry.terraform.io/providers/catonetworks/cato/latest/docs/resources/bulk_anti_malware_file_hash_move_rule) | resource |
| [terraform_data.guard_empty_policy](https://registry.terraform.io/providers/hashicorp/terraform/latest/docs/resources/data) | resource |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| <a name="input_allow_empty_policy"></a> [allow\_empty\_policy](#input\_allow\_empty\_policy) | Safety guard: fail planning when the policy JSON contains 0 rules unless explicitly allowed. Protects against a truncated or wrong-tenant export destroying the live policy. Set true only for intentional greenfield/teardown. | `bool` | `false` | no |
| <a name="input_amfh_rules_json_file_path"></a> [amfh\_rules\_json\_file\_path](#input\_amfh\_rules\_json\_file\_path) | Path to the Anti-Malware File Hash JSON export produced by `catocli export amfh_rules` (data.policy.antiMalwareFileHash.policy root). | `string` | n/a | yes |
| <a name="input_import_from_ids"></a> [import\_from\_ids](#input\_import\_from\_ids) | Brownfield adoption toggle. When true, this module's sections, rules,<br/>sub-policies, and sub-rules are IMPORTED from their existing Cato ids (read<br/>from the same rules JSON export this module already parses) instead of being<br/>created -- adopting a tenant that already contains these objects. When false<br/>(default) the module creates them normally. Requires Terraform >= 1.16.0<br/>(import blocks inside modules). | `bool` | `false` | no |
| <a name="input_policy_enabled"></a> [policy\_enabled](#input\_policy\_enabled) | Manage the account-level Anti-Malware File Hash policy toggle. null leaves the toggle unmanaged; true/false manages it via cato\_anti\_malware\_file\_hash\_policy. | `bool` | `null` | no |
| <a name="input_section_id_to_start_after"></a> [section\_id\_to\_start\_after](#input\_section\_id\_to\_start\_after) | ID of the section after which to start adding this policy's rules/sections. Accepted for interface parity across the catonetworks/bulk-* modules; NOT yet honored for this family -- the provider's move-rule resource for this policy type has no section\_to\_start\_after\_id attribute. Reserved for when the provider adds it. | `string` | `null` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| <a name="output_deployment_summary"></a> [deployment\_summary](#output\_deployment\_summary) | Counts of managed Anti-Malware File Hash objects. |
| <a name="output_rule_ids"></a> [rule\_ids](#output\_rule\_ids) | Map of rule name to rule id. |
| <a name="output_section_ids"></a> [section\_ids](#output\_section\_ids) | Map of section name to section id. |
| <a name="output_unordered_rules"></a> [unordered\_rules](#output\_unordered\_rules) | rules\_in\_sections rows excluded from cato\_bulk\_anti\_malware\_file\_hash\_move\_rule (no managed section to order within). |
<!-- END_TF_DOCS -->
