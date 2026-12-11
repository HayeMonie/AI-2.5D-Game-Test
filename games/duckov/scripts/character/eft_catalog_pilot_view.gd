extends RefCounted
## Local study only: reflect the two equipped stacks into a catalogue display.
## No templates, equipment parameters, sockets or authority decisions come from this view.
const Registry := preload("res://games/duckov/scripts/weapon_registry.gd")
const Items := preload("res://games/duckov/scripts/item_registry.gd")
const EquipDefs := preload("res://games/duckov/scripts/item_defs.gd")

const GUN_SLOTS := {"M4A1": EquipDefs.EquipSlot.PRIMARY, "AK47": EquipDefs.EquipSlot.SECONDARY}
const PREVIEW_IDS := ["scope_reddot", "mag_ar_30", "mag_ak_30"]

var meta: Dictionary = {}
var _bindings: Dictionary = {}
var _nodes: Dictionary = {}
var _owners: Dictionary = {}
var _item_paths: Dictionary = {}
var _items: Dictionary = {}
var _inventory
var sync_events := 0
var error := ""


func _fail(reason: String) -> bool:
	error = reason
	return false


func setup(parent: Node3D, session, catalog_path: String, export_root: String) -> bool:
	var file := FileAccess.open(catalog_path, FileAccess.READ)
	if file == null:
		return _fail("Cannot read sample catalog: " + catalog_path)
	var catalog: Variant = JSON.parse_string(file.get_as_text())
	file.close()
	if not catalog is Dictionary or catalog.get("schema") != 1 or not catalog.get("assets") is Array or not catalog.get("bindings") is Dictionary:
		return _fail("Unsupported catalog schema")
	for bay in ["Backpack", "M4A1", "AK47"]:
		var holder := Node3D.new()
		holder.name = bay
		parent.add_child(holder)
		_owners[bay] = holder
	_inventory = session.inv
	for item_id: String in PREVIEW_IDS:
		var key := str(catalog.bindings.get(item_id, ""))
		if key.is_empty() or _bindings.values().has(key):
			return _fail("Unbound or ambiguous sample: " + item_id)
		var row: Dictionary = {}
		for entry: Variant in catalog.assets:
			if entry is Dictionary and entry.get("key") == key:
				if not row.is_empty():
					return _fail("Duplicate catalog key: " + key)
				row = entry
		var asset = Registry.attachment_by_id(item_id)
		if asset == null or asset.resource_path.is_empty() or row.is_empty():
			return _fail("Missing project item or catalog record: " + item_id)
		_bindings[item_id] = key
		_item_paths[item_id] = asset.resource_path
		_items[item_id] = Items.item_for_attachment(asset)
		if not _load_model(key, row, export_root):
			return false
	if not _sync():
		return false
	# Gunstxn.run() emits this only after both the equipment stack and the bag have committed.
	# Rejections and client intentions must not drive a catalogue model change.
	_inventory.backpack.changed.connect(_after_inventory_commit)
	return true


func _load_model(key: String, row: Dictionary, export_root: String) -> bool:
	var rel := str(row.get("glb_rel", "")).replace("\\", "/")
	var hash_value := str(row.get("sha256", "")).to_lower()
	if rel.is_empty() or rel.is_absolute_path() or ".." in rel.split("/") or rel.get_extension().to_lower() != "glb":
		return _fail("Invalid catalog geometry path: " + key)
	if not row.get("path_id") is String or str(row.path_id).is_empty() or str(row.get("source_rel", "")).is_empty():
		return _fail("Missing exact EFT source identity: " + key)
	var path := export_root.path_join(rel)
	if hash_value.length() != 64 or not FileAccess.file_exists(path) or FileAccess.get_sha256(path) != hash_value:
		return _fail("GLB missing or differs from catalogue SHA-256: " + key)
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if doc.append_from_file(path, state) != OK:
		return _fail("Godot cannot read the GLB: " + key)
	var model := doc.generate_scene(state) as Node3D
	if model == null:
		return _fail("Godot produced no spatial scene: " + key)
	var meshes := model.find_children("*", "MeshInstance3D", true, false)
	if model is MeshInstance3D:
		meshes.append(model)
	var vertices := 0
	var triangles := 0
	var surfaces := 0
	for child: MeshInstance3D in meshes:
		var mesh := child.mesh as ArrayMesh
		if mesh == null:
			continue
		for i in mesh.get_surface_count():
			if mesh.surface_get_primitive_type(i) != Mesh.PRIMITIVE_TRIANGLES:
				continue
			var count := mesh.surface_get_array_len(i)
			var indexed := mesh.surface_get_array_index_len(i)
			if count < 3:
				continue
			surfaces += 1
			vertices += count
			triangles += floori(float(indexed if indexed > 0 else count) / 3.0)
	if triangles < 1:
		model.free()
		return _fail("No drawable triangles in GLB: " + key)
	model.name = key
	_owners.Backpack.add_child(model)
	_nodes[key] = model
	meta[key] = {"path_id": row.path_id, "source_rel": row.source_rel, "glb_rel": rel,
		"sha256": hash_value, "instance": str(model.get_instance_id()), "surfaces": surfaces,
		"vertices": vertices, "triangles": triangles}
	return true


func _after_inventory_commit() -> void:
	sync_events += 1
	_sync()


func _sync() -> bool:
	# This small fixture tracks one copy of each bound item. Unknown project items
	# intentionally have no EFT model. Never borrow an unrelated catalogue appearance.
	for item_id: String in _bindings:
		var key: String = _bindings[item_id]
		var holder := "Backpack"
		var mounted := 0
		for gun: String in GUN_SLOTS:
			var stack = _inventory.equipment.get_stack(GUN_SLOTS[gun])
			if stack == null:
				return _fail("Missing equipped weapon: " + gun)
			for path in stack.weapon_part_ids.values():
				if str(path) == _item_paths[item_id]:
					holder = gun
					mounted += 1
		var item = _items[item_id]
		if item == null or mounted + _inventory.backpack.count_of(item) != 1:
			return _fail("A bound sample was duplicated or lost: " + item_id)
		var model: Node3D = _nodes[key]
		if model.get_parent() != _owners[holder]:
			model.reparent(_owners[holder], false)
	return true


func owners() -> Dictionary:
	var out := {}
	for key: String in _nodes:
		var model: Node3D = _nodes[key]
		out[key] = str(model.get_parent().name) if model.is_visible_in_tree() else ""
	return out


func identities() -> Dictionary:
	var out := {}
	for key: String in _nodes:
		out[key] = str(_nodes[key].get_instance_id())
	return out
