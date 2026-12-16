# Changelog

## 0.2.0 (2026-12-16)

### Features
- Added brownfield adoption: new `import_from_ids` input (bool, default `false`). When `true`, this module's sections and rules are IMPORTED from their existing Cato ids (read from the export) instead of created, so a tenant that already holds these objects can be adopted. Requires Terraform >= 1.16.0.

### Fixes
- Preserve the export's real "Default Section" `section_id` so it is adopted on import instead of recreated — the synthesized default-section placeholder no longer clobbers it (fixes `sectionNameAlreadyExists` on apply against a tenant that already has the default section).

## 0.1.1 (2026-12-15)

### Fixes
- Fixed move-rule section resolution: main-policy/sectionless rules now resolve to a synthesized default section instead of erroring 'section not found'.

## 0.1.0 (2026-12-15)

### Features
- Added optional input `section_id_to_start_after` (reserved; not yet honored
  for this family — provider move-rule has no section_to_start_after_id attribute).

## 0.0.3 (2026-12-01)

### Fixes
- Align the bulk move resource with the published Cato provider: renamed
  `cato_bulk_amfh_move_rule` to `cato_bulk_anti_malware_file_hash_move_rule` — the type
  registered by provider `>= 2.0.1`. The abbreviated name was never published,
  so `terraform plan` failed with "provider does not support resource type".
- Require the Cato provider `>= 2.0.1` (was `>= 2.0.0`; the renamed resources
  are not registered in 2.0.0).

## 0.0.2 (2026-11-24)

### Changes
- Require the Cato provider `>= 2.0.0` (now GA on the Terraform Registry).
- README: replaced the early-access/beta provider notice with a GA notice.

## 0.0.1 (2026-11-04)

### Features
- Initial release: bulk management of Anti-Malware File Hash
  (antiMalwareFileHash) rules & sections from a catocli JSON export, with
  name-keyed state addressing.
- Added `allow_empty_policy` safety guard — planning fails when the policy
  JSON contains 0 rules unless explicitly allowed, protecting against
  truncated or wrong-tenant exports mass-destroying a live policy.
- README: brownfield import documentation covers two options — native
  Terraform `import` blocks (recommended, declarative/previewable) and the
  `catocli import amfh_rules_to_tf` imperative alternative.
