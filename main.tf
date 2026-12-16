# terraform-cato-bulk-amfh-rules
#
# Bulk-manages the Cato Anti-Malware File Hash (antiMalwareFileHash) policy from one JSON
# export produced by `catocli export amfh_rules`:
#   sections[] / rules[] / rules_in_sections[] - flat policy, no sub-policies.
# cato_bulk_anti_malware_file_hash_move_rule applies ordering and republishes.
# Rule fields: action (BLOCK|BYPASS), expirationDate, fileName, sha256.

locals {
  amfh_json = jsondecode(file("${var.amfh_rules_json_file_path}"))
  amfh      = local.amfh_json.data.policy.antiMalwareFileHash.policy

  sections_data_raw      = try(local.amfh.sections, [])
  rules_data_raw         = try(local.amfh.rules, [])
  rules_in_sections_data = try(local.amfh.rules_in_sections, [])

  _sections_base = {
    for s in local.sections_data_raw : s.section_name => s
  }

  # Section reconciliation: a main-policy rule with section_name "" must still land
  # in a real section (the published cato_bulk_*_move_rule looks "" up as a section
  # name and fails "section '' not found"). Resolve rules_in_sections.section_name
  # -> rule.section.name -> a synthesized default section (materialized only when used).
  _default_section_name = "Default Section"
  _rule_section_by_name = {
    for rw in local.rules_data_raw : rw.rule.name => trimspace(try(rw.rule.section.name, ""))
  }
  _resolved_section_name = {
    for row in local.rules_in_sections_data : row.rule_name => (
      trimspace(try(row.section_name, "")) != "" ? trimspace(row.section_name) : (
        try(local._rule_section_by_name[row.rule_name], "") != "" ? local._rule_section_by_name[row.rule_name] : local._default_section_name
      )
    )
  }
  _default_section_used = contains(values(local._resolved_section_name), local._default_section_name)
  _max_section_index    = length(local.sections_data_raw) > 0 ? max([for s in local.sections_data_raw : tonumber(s.section_index)]...) : 0

  sections_data = merge(
    local._sections_base,
    local._default_section_used && !contains(keys(local._sections_base), local._default_section_name) ? {
      (local._default_section_name) = { section_name = local._default_section_name, section_index = local._max_section_index + 1 }
    } : {}
  )

  rules_by_name = {
    for rw in local.rules_data_raw : rw.rule.name => rw
  }

  move_section_data = {
    for name, s in local.sections_data : name => {
      section_index = s.section_index
    }
  }

  move_rule_data = {
    for row in local.rules_in_sections_data :
    row.rule_name => {
      index_in_section = row.index_in_section
      section_name     = local._resolved_section_name[row.rule_name]
    }
  }

  unordered_rules_data = [
    for row in local.rules_in_sections_data : row
    if !contains(keys(local.move_rule_data), try(row.rule_name, ""))
  ]

  rule_bodies = {
    for name, rw in local.rules_by_name : name => merge(
      {
        name            = rw.rule.name
        enabled         = try(rw.rule.enabled, true)
        action          = try(rw.rule.action, "BLOCK")
        expiration_date = rw.rule.expirationDate
        file_name       = rw.rule.fileName
        sha256          = rw.rule.sha256
      },
      try(rw.rule.description, "") != "" ? { description = rw.rule.description } : {}
    )
  }
}

# Fail fast if the JSON export has 0 rules - guards against a truncated or
# wrong-tenant export silently destroying the live policy.
resource "terraform_data" "guard_empty_policy" {
  lifecycle {
    precondition {
      condition     = var.allow_empty_policy || length(local.rules_data_raw) > 0
      error_message = "Policy JSON contains 0 rules. If intentional (greenfield/teardown), set allow_empty_policy = true. A truncated or wrong-tenant export would otherwise destroy the entire live policy."
    }
  }
}

# Optional account-level policy toggle (Anti-Malware File Hash ships disabled on new
# tenants - without enabling it, published rules have no effect).
resource "cato_anti_malware_file_hash_policy" "policy" {
  count   = var.policy_enabled == null ? 0 : 1
  enabled = var.policy_enabled
}

resource "cato_anti_malware_file_hash_section" "sections" {
  for_each = local.sections_data
  at = {
    position = "LAST_IN_POLICY"
  }
  section = {
    name = each.value.section_name
  }
}

resource "cato_anti_malware_file_hash_rule" "rules" {
  depends_on = [cato_anti_malware_file_hash_section.sections]
  for_each   = local.rules_by_name

  at = contains(keys(local.sections_data), each.value.rule.section.name) ? {
    position = "LAST_IN_SECTION"
    ref      = cato_anti_malware_file_hash_section.sections[each.value.rule.section.name].id
    } : {
    position = "LAST_IN_POLICY"
  }

  rule = local.rule_bodies[each.key]

  lifecycle {
    ignore_changes = [at] # create-only positioning; ordering owned by the move resource
  }
}

# Ordering + republish on changes.
resource "cato_bulk_anti_malware_file_hash_move_rule" "all_amfh_rules" {
  depends_on = [cato_anti_malware_file_hash_section.sections, cato_anti_malware_file_hash_rule.rules]

  section_data = local.move_section_data
  rule_data    = local.move_rule_data

  # Reserved: uncomment once the provider adds section_to_start_after_id to this move-rule resource.
  # section_to_start_after_id = var.section_id_to_start_after != null ? var.section_id_to_start_after : null
}

# ───────────────────────────────────────────────────────────────────────────
# Brownfield adoption — import_from_ids (Terraform >= 1.16; import blocks in a
# module). When var.import_from_ids = true, adopt this family's existing objects
# into state by their Cato id (read from the same export JSON parsed above)
# instead of creating them. Each for_each mirrors the matching resource's
# for_each key EXACTLY so the import targets line up; the id comes from the
# export. When false (default) every for_each is {} -> no imports, normal create.
# Sections with no section_id (default-only / placeholder) are skipped: nothing
# to import, so they are created. The move-rule + guard resources are synthetic
# (no live object) and are never imported.
# ───────────────────────────────────────────────────────────────────────────
import {
  for_each = var.import_from_ids ? {
    for k, s in local.sections_data : k => s
    if try(s.section_id, null) != null && try(s.section_id, "") != ""
  } : {}
  to = cato_anti_malware_file_hash_section.sections[each.key]
  id = each.value.section_id
}

import {
  for_each = var.import_from_ids ? local.rules_by_name : {}
  to       = cato_anti_malware_file_hash_rule.rules[each.key]
  id       = each.value.rule.id
}
