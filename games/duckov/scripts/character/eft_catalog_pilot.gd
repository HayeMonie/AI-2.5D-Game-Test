extends Node3D
## Offline, isolated validation. Uses production inventory transactions with the existing
## two-gun pilot profiles. The three EFT meshes serve only as catalogue appearances.
const Session := preload("res://games/duckov/scripts/character/arma_bench_session.gd")
const CatalogView := preload("res://games/duckov/scripts/character/eft_catalog_pilot_view.gd")
const Transaction := preload("res://games/duckov/scripts/gunsmith_transaction.gd")
const CATALOG := "res://games/duckov/data/visuals/eft_catalog_pilot/catalog.json"
const DEFAULT_ROOT := "E:/Reverse/EFT/Exported"

var session := Session.new()
var catalog_view := CatalogView.new()
var checks: Array = []
var receipts: Array = []
var initial: Dictionary = {}
var first_ids: Dictionary = {}
var failure := ""
var report_path := ""
var catalog_path := CATALOG
var accepted := 0
var rejected := 0


func _ready() -> void:
	var export_root := DEFAULT_ROOT
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--report="):
			report_path = arg.trim_prefix("--report=")
		elif arg.begins_with("--eft-export="):
			export_root = arg.trim_prefix("--eft-export=")
		elif arg.begins_with("--catalog="):
			catalog_path = arg.trim_prefix("--catalog=")
	if not session.setup(self):
		_end("Warducks fixture setup failed: " + session.failed)
		return
	var view_parent := Node3D.new()
	view_parent.name = "CatalogPreview"
	add_child(view_parent)
	if not catalog_view.setup(view_parent, session, catalog_path, export_root):
		_end(catalog_view.error)
		return
	initial = catalog_view.owners()
	first_ids = catalog_view.identities()
	if not _check("initial_owner", initial == _state("Backpack", "M4A1", "AK47")):
		_end(failure)
		return
	_check("equipped_independent_instances", _stacks_ok())
	# Expect independent outcomes for the shared appearance and both family-specific appearances.
	_step("m4_optic_install", "M4A1", {"op":"mount", "node":"optic", "part":Session.DOT}, true, _state("M4A1", "M4A1", "AK47"))
	_step("ak_duplicate_from_empty_stock", "AK47", {"op":"preset", "parts":{"optic_mount":Session.BRIDGE, "optic":Session.DOT}}, false, _state("M4A1", "M4A1", "AK47"))
	_step("m4_other_mag_to_show_unbound", "M4A1", {"op":"mount", "node":"magazine", "part":"mag_ar_20"}, true, _state("M4A1", "Backpack", "AK47"))
	_check("m4_mag_in_stock_before_rejection", session.count("mag_ar_30") == 1)
	_step("ak_reject_m4_mag_from_stock", "AK47", {"op":"mount", "node":"magazine", "part":"mag_ar_30"}, false, _state("M4A1", "Backpack", "AK47"))
	_step("m4_restore_bound_mag", "M4A1", {"op":"mount", "node":"magazine", "part":"mag_ar_30"}, true, _state("M4A1", "M4A1", "AK47"))
	_step("shared_optic_returned", "M4A1", {"op":"remove", "node":"optic"}, true, _state("Backpack", "M4A1", "AK47"))
	_check("optic_in_stock_before_dependency_rejection", session.count(Session.DOT) == 1)
	_step("ak_optic_without_dependency", "AK47", {"op":"mount", "node":"optic", "part":Session.DOT}, false, _state("Backpack", "M4A1", "AK47"))
	_step("ak_shared_optic_preset", "AK47", {"op":"preset", "parts":{"optic_mount":Session.BRIDGE, "optic":Session.DOT}}, true, _state("AK47", "M4A1", "AK47"))
	_step("ak_other_mag_to_show_unbound", "AK47", {"op":"mount", "node":"magazine", "part":"mag_ak_drum"}, true, _state("AK47", "M4A1", "Backpack"))
	_check("ak_mag_in_stock_before_rejection", session.count("mag_ak_30") == 1)
	_step("m4_reject_ak_mag_from_stock", "M4A1", {"op":"mount", "node":"magazine", "part":"mag_ak_30"}, false, _state("AK47", "M4A1", "Backpack"))
	_step("ak_restore_bound_mag", "AK47", {"op":"mount", "node":"magazine", "part":"mag_ak_30"}, true, _state("AK47", "M4A1", "AK47"))
	_check("all_transactions", accepted == 7 and rejected == 4 and receipts.size() == 11)
	_check("single_inventory_commit_signal_per_success", catalog_view.sync_events == accepted)
	_check("same_three_model_instances", first_ids == catalog_view.identities())
	_end(failure)


func _state(optic: String, m4: String, ak: String) -> Dictionary:
	return {"optic_shared": optic, "mag_m4": m4, "mag_ak": ak}


func _stacks_ok() -> bool:
	if session.stacks.M4A1.weapon_build_id == session.stacks.AK47.weapon_build_id:
		return false
	for gun: String in session.stacks:
		var stack = session.stacks[gun]
		var id: String = stack.weapon_build_id
		if id.is_empty() or Transaction.find_stack(session.inv, id) != stack:
			return false
		if session.builds[gun].build_id != id or Session.Store.serialize_parts(session.builds[gun]) != stack.weapon_part_ids:
			return false
	return true


func _step(id: String, gun: String, cmd: Dictionary, expect_ok: bool, desired: Dictionary) -> void:
	if not failure.is_empty():
		return
	var before := catalog_view.owners()
	var signal_before := catalog_view.sync_events
	var result: Dictionary
	if cmd.op == "preset":
		result = session.preset(gun, cmd.parts, id, expect_ok)
	else:
		result = session.edit(gun, cmd, expect_ok, id)
	var after := catalog_view.owners()
	var source: Dictionary = session.receipts.back()
	var ok := bool(result.get("ok", false))
	var signal_count := catalog_view.sync_events - signal_before
	var pass_step: bool = ok == expect_ok and not result.get("pending", false) and session.failed == ""
	pass_step = pass_step and catalog_view.error.is_empty() and _stacks_ok() and first_ids == catalog_view.identities()
	pass_step = pass_step and after == desired and signal_count == int(expect_ok)
	if expect_ok:
		accepted += int(ok)
		pass_step = pass_step and before != after
	else:
		rejected += int(not ok)
		pass_step = pass_step and before == after and source.before == source.after
	var record := {"id": id, "gun": gun, "command": source.op, "expected_ok": expect_ok,
		"ok": ok, "verified": pass_step, "reason": str(result.get("message", "")),
		"signals": signal_count, "before": before, "after": after, "equipment_before": source.before,
		"equipment_after": source.after, "same_model_nodes": first_ids == catalog_view.identities()}
	receipts.append(record)
	_check(id, pass_step)


func _check(id: String, result: bool) -> bool:
	checks.append({"id": id, "ok": result})
	if not result and failure.is_empty():
		failure = id
	return result


func _end(reason: String) -> void:
	var ok := reason.is_empty()
	var payload := {"schema": 1, "ok": ok, "failure": reason, "engine": Engine.get_version_info().string,
		"rule_source": "Warducks isolated Arma pilot profiles + production inventory.submit_gunsmith",
		"appearance_scope": "Runtime-imported geometry nodes in catalogue owner groups; no weapon socket fitting, materials, or network claim.",
		"catalog_sha256": FileAccess.get_sha256(catalog_path) if FileAccess.file_exists(catalog_path) else "",
		"initial": initial, "final": catalog_view.owners(), "models": catalog_view.meta, "checks": checks,
		"receipts": receipts, "accepted": accepted, "rejected": rejected, "commit_events": catalog_view.sync_events}
	if not report_path.is_empty():
		var file := FileAccess.open(report_path, FileAccess.WRITE)
		if file == null:
			ok = false
			push_error("Cannot write report: " + report_path)
		else:
			file.store_string(JSON.stringify(payload, "\t"))
			file.close()
	print("[eft-catalog] %s checks=%d models=%d accepted=%d rejected=%d sync_events=%d%s" % [
		"PASS" if ok else "FAIL", checks.size(), catalog_view.meta.size(), accepted, rejected,
		catalog_view.sync_events, "" if ok else " reason=" + reason])
	get_tree().quit(0 if ok else 2)
