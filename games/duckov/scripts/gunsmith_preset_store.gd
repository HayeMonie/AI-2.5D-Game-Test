class_name GunsmithPresetStore
extends RefCounted
## 改枪台本地预设：只记录资源 ID，不采购、不生成物品。
## 保存到 user://gunsmith_presets.json；损坏文件不会让游戏启动失败。

const SAVE_PATH := "user://gunsmith_presets.json"
const SCHEMA := 1


static func list_for(weapon: WeaponData) -> Array[Dictionary]:
	if weapon == null:
		return []
	var out: Array[Dictionary] = []
	for item in _load_all():
		if str(item.get("weapon_id", "")) == weapon.id:
			out.append(item)
	return out


static func names_for(weapon: WeaponData) -> Array[String]:
	var out: Array[String] = []
	for item in list_for(weapon):
		out.append(str(item.get("name", "未命名")))
	return out


static func save_preset(weapon: WeaponData, build: GunBuild, name_value: String) -> bool:
	if weapon == null or build == null:
		return false
	var preset_name := name_value.strip_edges()
	if preset_name == "":
		preset_name = "新预设"
	var item := {
		"schema": SCHEMA,
		"name": preset_name,
		"weapon_id": weapon.id,
		"ammo_id": build.ammo.id if build.ammo != null else "",
		"attachment_ids": _attachment_ids(build),
		"node_parts": _node_part_ids(build),
		"created_at": Time.get_datetime_string_from_system(),
	}
	var all := _load_all()
	var replaced := false
	for i in all.size():
		if str(all[i].get("weapon_id", "")) == weapon.id \
				and str(all[i].get("name", "")) == preset_name:
			all[i] = item
			replaced = true
			break
	if not replaced:
		all.append(item)
	return _save_all(all)


static func remove_preset(weapon: WeaponData, name_value: String) -> bool:
	if weapon == null:
		return false
	var all := _load_all()
	var next: Array[Dictionary] = []
	var removed := false
	for item in all:
		if str(item.get("weapon_id", "")) == weapon.id \
				and str(item.get("name", "")) == name_value:
			removed = true
			continue
		next.append(item)
	return removed and _save_all(next)


static func get_preset(weapon: WeaponData, name_value: String) -> Dictionary:
	for item in list_for(weapon):
		if str(item.get("name", "")) == name_value:
			return item
	return {}


static func _attachment_ids(build: GunBuild) -> Array[String]:
	var out: Array[String] = []
	if build.assembly != null:
		# 模块枪按节点存：枪管/护木/枪托……各自独立，槽位号不再够用。
		for node in build.assembly.ordered_nodes():
			var part := build.get_node_part(node.id)
			if part != null:
				out.append(part.id)
		return out
	var slots: Array[int] = []
	for slot_value in build.attachments.keys():
		slots.append(int(slot_value))
	slots.sort()
	for slot in slots:
		var a := build.attachments[slot] as AttachmentData
		if a != null:
			out.append(a.id)
	return out


static func _node_part_ids(build: GunBuild) -> Dictionary:
	var out := {}
	if build.assembly == null:
		return out
	for node in build.assembly.ordered_nodes():
		var part := build.get_node_part(node.id)
		if part != null:
			out[node.id] = part.id
	return out


static func _load_all() -> Array[Dictionary]:
	if not FileAccess.file_exists(SAVE_PATH):
		return []
	var f := FileAccess.open(SAVE_PATH, FileAccess.READ)
	if f == null:
		return []
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	if not (parsed is Dictionary):
		return []
	var raw: Variant = (parsed as Dictionary).get("presets", [])
	if not (raw is Array):
		return []
	var out: Array[Dictionary] = []
	for item in raw as Array:
		if item is Dictionary and int((item as Dictionary).get("schema", 0)) == SCHEMA:
			out.append(item as Dictionary)
	return out


static func _save_all(all: Array[Dictionary]) -> bool:
	var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify({"schema": SCHEMA, "presets": all}, "\t"))
	return true
