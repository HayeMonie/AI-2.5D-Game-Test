extends Node3D
## A second, opt-in study: screen an intent using evidence for the exact source host
## and review context, then leave the actual acceptance and stock mutation to Warducks.
const Session := preload("res://games/duckov/scripts/character/arma_bench_session.gd")
const View := preload("res://games/duckov/scripts/character/eft_catalog_pilot_view.gd")
const CATALOG := "res://games/duckov/data/visuals/eft_catalog_pilot/catalog.json"
const POLICY := "res://games/duckov/data/visuals/eft_catalog_pilot/source_gate.json"
const EXACT_HOST_TPL := "5447a9cd4bdc2dbd208b4567"  # Source reference identity for this local M4A1 fixture.

var session := Session.new()
var view := View.new()
var rules: Dictionary = {}
var records: Array = []
var failures: Array = []
var report_path := ""
var policy_path := POLICY
var catalog_path := CATALOG
var candidate_tpl := ""
var template_digest := ""
var preset_digest := ""


func _ready() -> void:
	var export_root := "E:/Reverse/EFT/Exported"
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--report="):
			report_path = arg.trim_prefix("--report=")
		elif arg.begins_with("--eft-export="):
			export_root = arg.trim_prefix("--eft-export=")
		elif arg.begins_with("--catalog="):
			catalog_path = arg.trim_prefix("--catalog=")
		elif arg.begins_with("--policy="):
			policy_path = arg.trim_prefix("--policy=")
	var raw: Variant = null
	if FileAccess.file_exists(policy_path):
		raw = JSON.parse_string(FileAccess.get_file_as_string(policy_path))
	if not raw is Dictionary or raw.get("schema") != 1 or raw.get("host") != "M4A1" or not raw.get("contexts") is Dictionary or not raw.get("witnesses") is Dictionary:
		failures.append("Source rule file unreadable, unsupported, or not for the exact pilot host")
		_end()
		return
	rules = raw
	if not session.setup(self):
		failures.append(session.failed)
		_end()
		return
	var holder := Node3D.new()
	holder.name = "CatalogPreview"
	add_child(holder)
	if not view.setup(holder, session, catalog_path, export_root):
		failures.append(view.error)
		_end()
		return
	var catalog: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(catalog_path))
	var sources: Variant = catalog.get("sources")
	if sources is Dictionary and sources.get("templates") is Dictionary and sources.get("presets") is Dictionary:
		template_digest = str(sources.templates.get("payload_sha256", ""))
		preset_digest = str(sources.presets.get("payload_sha256", ""))
	if not _hex(template_digest, 64) or not _hex(preset_digest, 64):
		failures.append("Missing source payload digests in the verified asset catalog")
		_end()
		return
	for entry in catalog.assets:
		if entry.key == catalog.bindings.get(Session.DOT, ""):
			candidate_tpl = str(entry.get("template_id", ""))
	if candidate_tpl.is_empty():
		failures.append("No exact bound EFT template for the pilot intent")
		_end()
		return
	# A named reference preset is only a context for the policy. It does not alter any rig,
	# attachment transforms, project loadout or inventory by itself.
	_probe("default_denied", "M4A1", "default", "optic_shared", "deny")
	_probe("nearby_host_unknown", "AK47", "witnessed", "optic_shared", "unknown_host")
	_probe("missing_context", "M4A1", "unverified", "optic_shared", "unknown_context")
	_probe("missing_rule", "M4A1", "witnessed", "unknown_asset", "unknown_rule")
	# A deliberate malformed-input control: an allowed boolean alone must permit nothing.
	var actual_proofs: Dictionary = rules.witnesses
	rules.witnesses = {}
	_probe("negative_control_without_witness", "M4A1", "witnessed", "optic_shared", "missing_witness")
	rules.witnesses = actual_proofs
	var invalid_proofs := actual_proofs.duplicate(true)
	if invalid_proofs.get("witnessed") is Dictionary and invalid_proofs.witnessed.get("optic_shared") is Dictionary:
		invalid_proofs.witnessed.optic_shared.host_tpl = "000000000000000000000000"
	rules.witnesses = invalid_proofs
	_probe("negative_control_wrong_template", "M4A1", "witnessed", "optic_shared", "invalid_witness")
	var stale_proofs := actual_proofs.duplicate(true)
	if stale_proofs.get("witnessed") is Dictionary and stale_proofs.witnessed.get("optic_shared") is Dictionary:
		stale_proofs.witnessed.optic_shared.raw_preset_sha256 = "0".repeat(64) if preset_digest != "0".repeat(64) else "1".repeat(64)
	rules.witnesses = stale_proofs
	_probe("negative_control_wrong_digest", "M4A1", "witnessed", "optic_shared", "invalid_witness")
	rules.witnesses = actual_proofs
	_probe("witnessed_submit", "M4A1", "witnessed", "optic_shared", "allow")
	if session.receipts.size() != 1 or view.sync_events != 1 or session.count(Session.DOT) != 0 or session.part("M4A1", "optic") != Session.DOT:
		failures.append("The source gate must send exactly one intent, with one real commit")
	_end()


func _evaluate(gun: String, context: String, asset: String) -> String:
	if gun != "M4A1" or gun != rules.host:
		return "unknown_host"
	var section: Variant = rules.contexts.get(context)
	if not section is Dictionary:
		return "unknown_context"
	var flag: Variant = section.get(asset)
	if not flag is bool:
		return "unknown_rule"
	var proofs: Variant = rules.witnesses.get(context)
	if not proofs is Dictionary or not proofs.get(asset) is Dictionary or proofs[asset].is_empty():
		return "missing_witness"
	var proof: Dictionary = proofs[asset]
	if str(proof.get("candidate_tpl", "")) != candidate_tpl or str(proof.get("host_tpl", "")) != EXACT_HOST_TPL:
		return "invalid_witness"
	if str(proof.get("context_id", "")) != context or str(proof.get("preset_id", "")).is_empty():
		return "invalid_witness"
	if proof.get("raw_template_sha256") != template_digest or proof.get("raw_preset_sha256") != preset_digest:
		return "invalid_witness"
	var n: Variant = proof.get("allowed_parent_count")
	if typeof(n) not in [TYPE_FLOAT, TYPE_INT] or float(n) < 0 or float(n) != floorf(float(n)) or not proof.get("conflict_free") is bool:
		return "invalid_witness"
	if flag != (int(n) > 0 and proof.conflict_free):
		return "invalid_witness"
	return "allow" if flag else "deny"


func _hex(value: String, length: int) -> bool:
	if value.length() != length:
		return false
	for character in value.to_lower():
		if not "0123456789abcdef".contains(character):
			return false
	return true


func _probe(id: String, gun: String, context: String, asset: String, expected: String) -> void:
	var before := session.view()
	var owners := view.owners()
	var ids := view.identities()
	var previous := session.receipts.size()
	var signals := view.sync_events
	var result := _evaluate(gun, context, asset)
	var response: Dictionary = {}
	# This study binds exactly one type of intent. Unmapped values must never reach authority.
	if result == "allow":
		if gun == "M4A1" and asset == "optic_shared":
			response = session.mount(gun, "optic", Session.DOT, true, id)
		else:
			result = "unmapped_intent"
	var transactions := session.receipts.size() - previous
	var events := view.sync_events - signals
	var after := session.view()
	var after_owners := view.owners()
	var wanted := expected == "allow"
	var passed: bool = result == expected and transactions == int(wanted) and events == int(wanted)
	passed = passed and view.error.is_empty() and session.failed.is_empty() and ids == view.identities()
	if wanted:
		passed = passed and response.get("ok") == true and not response.get("pending", false)
		passed = passed and owners.optic_shared == "Backpack" and after_owners.optic_shared == "M4A1"
		passed = passed and before.pack[Session.DOT] == 1 and after.pack[Session.DOT] == 0
		passed = passed and before.M4A1.optic == "" and after.M4A1.optic == Session.DOT and before.AK47 == after.AK47
	else:
		passed = passed and before == after and owners == after_owners and response.is_empty()
	if not passed:
		failures.append(id)
	records.append({"id":id, "host":gun, "context":context, "asset":asset,
		"source_verdict":result, "expected_verdict":expected, "verified":passed,
		"submitted":transactions, "commit_signals":events, "project_reply":response,
		"same_geometry_nodes":ids == view.identities(), "catalog_before":owners, "catalog_after":after_owners,
		"equipment_before":before, "equipment_after":after})


func _end() -> void:
	var payload := {"schema": 1, "ok": failures.is_empty(), "failures": failures, "records": records,
		"context_scope":"Selected source-reference preset context only; no project weapon configuration or sockets reconstructed.",
		"nearby_hosts":"no substitution", "rule_sha256":FileAccess.get_sha256(policy_path) if FileAccess.file_exists(policy_path) else "",
		"catalog_sha256":FileAccess.get_sha256(catalog_path) if FileAccess.file_exists(catalog_path) else "",
		"submitted":session.receipts.size(), "commit_signals":view.sync_events, "models":view.meta}
	if not report_path.is_empty():
		var file := FileAccess.open(report_path, FileAccess.WRITE)
		if file == null:
			failures.append("Cannot write report: " + report_path)
		else:
			file.store_string(JSON.stringify(payload, "\t"))
			file.close()
	print("[eft-source-gate] %s cases=%d calls=%d commits=%d failures=%s" % [
		"PASS" if failures.is_empty() else "FAIL", records.size(), session.receipts.size(), view.sync_events, str(failures)])
	get_tree().quit(0 if failures.is_empty() else 2)
