extends RefCounted
## Authored game mesh placements. A registered item or a scene proxy alone is
## never evidence that a replacement can be displayed on this host.
const DATA := preload("res://games/duckov/data/visuals/shared_gunsmith/fit_catalog.tres")
const ASSETS := "res://games/duckov/data/visuals/shared_gunsmith/meshes/"

static func managed(build) -> bool:
	return build != null and build.data != null and build.assembly == null and DATA.hosts.has(build.data.id)

static func row(build, part_id: String) -> Dictionary:
	if not managed(build):
		return {}
	return DATA.hosts[build.data.id].get(part_id, {})

static func candidate(build, part) -> Dictionary:
	if part == null:
		return {"ok": false, "text": "没有选择配件"}
	var base: Dictionary = part.fit_result(build.data.weapon_type, build.data.get_slots(), build.data.gun_tag)
	if not managed(build):
		return base
	var fit := row(build, part.id)
	if fit.is_empty():
		var text := "这一枪型尚未验证该配件的接口与外观" if base.ok else str(base.text)
		return {"ok": false, "state": "unverified" if base.ok else "incompatible", "text": text}
	if int(fit.slot) != int(part.slot) or not build.data.has_slot(part.slot):
		return {"ok": false, "state": "incompatible", "text": "枪型没有对应装配位"}
	if not base.ok and not fit.get("platform_override", false):
		return base
	var missing: Array = []
	for prerequisite in fit.get("requires", []):
		var support := build.get_attachment(int(prerequisite.slot)) as Resource
		if support == null or str(support.get("id")) != str(prerequisite.id):
			missing.append(prerequisite)
	if not missing.is_empty():
		var labels := PackedStringArray()
		for requirement in missing:
			labels.append(requirement.label)
		return {"ok": false, "state": "prerequisite", "text": "先装：" + "、".join(labels), "missing": missing}
	return {"ok": true, "state": "allowed", "text": "游戏装配位已适配"}

static func changed_dependency_failure(before, after) -> Dictionary:
	if not managed(after):
		return {}
	for part in after.mounted_list():
		var fit := row(after, part.id)
		if fit.is_empty():
			continue
		var result := candidate(after, part)
		if result.ok:
			continue
		# Old saves stay readable and can always remove obsolete parts.
		# Reject only edits that introduce a failure.
		if before.get_attachment(part.slot) != part or candidate(before, part).ok:
			return result
	return {}

static func asset(asset_id: String) -> Mesh:
	if not asset_id.is_valid_filename():
		return null
	return load(ASSETS.path_join(asset_id + ".res")) as Mesh

static func part_view(build, part, overlay: Material = null) -> MeshInstance3D:
	if part == null or not managed(build) or not candidate(build, part).ok:
		return null
	var fit := row(build, part.id)
	if not fit.has("asset"):
		return null # The source host owns this authored replacement.
	var mesh := asset(fit.asset)
	if mesh == null:
		return null
	var view := MeshInstance3D.new()
	view.name = part.id
	view.mesh = mesh
	view.transform = fit.pose
	view.material_override = overlay
	view.set_meta("preview_mount", str(part.slot))
	view.set_meta("warducks_rendered_id", part.id)
	view.set_meta("fit_asset", fit.asset)
	return view
