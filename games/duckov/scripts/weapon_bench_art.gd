extends Resource
const Exterior := preload("res://games/duckov/scripts/attachment_exterior.gd")
const MountFit := preload("res://games/duckov/scripts/gunsmith_fit_catalog.gd")
## Workbench art sampled from a character appearance. Only explicitly covered parts
## are owned here. Inventory and compatibility remain with the original GunBuild.
@export var base: Array[Dictionary] = []
@export var alternate_body: Array[Dictionary] = []
@export var options: Dictionary = {}
@export var alternate_body_item := ""
@export var alternate_body_items: Array[String] = []
@export var default_magazine := ""
@export var source_id := ""
## A visual slot's factory shell and fitted shell are alternatives, even when an
## optic changes the core mesh or the user is just hovering a candidate.
@export var handguard_slot := -1
@export var factory_handguard: Dictionary = {}
@export var handguard_pose := Transform3D.IDENTITY
@export_range(0.0,1.0) var handguard_anchor_z := 0.5

func body_mesh_named(alternate: bool, name_: String) -> Mesh:
	for row in (alternate_body if alternate else base):
		if str(row.name) == name_:
			return row.mesh as Mesh
	return null

func bind_stock_core(model: Node3D) -> bool:
	var core := model.find_child("RHS_RF01",true,false) as MeshInstance3D
	var shell := model.find_child("RHS_A32",true,false) as MeshInstance3D
	var mesh := body_mesh_named(false,"RHS_RF01")
	if core == null or shell == null or mesh == null:
		return false
	core.mesh = mesh
	return true

func is_handguard(item: Resource) -> bool:
	return handguard_slot >= 0 and item != null and str(item.get("node_id")) == "handguard"

func handguard_row(item: Resource) -> Dictionary:
	if handguard_slot < 0:
		return {}
	if not is_handguard(item):
		return factory_handguard
	var explicit := candidate(str(item.get("id")))
	if not explicit.is_empty():
		return explicit
	var mesh: Mesh = Exterior.display_mesh(item, "m4")
	if mesh == null:
		mesh = item.get("mesh") as Mesh
	if mesh == null:
		return {}
	var fit := handguard_pose
	var bounds := mesh.get_aabb()
	fit.origin -= fit.basis * (bounds.position + bounds.size * Vector3(0.5,0.5,handguard_anchor_z))
	return {"name": str(item.get("id")), "mesh": mesh, "pose": fit}

func draw(parent: Node3D, build, xray: Material) -> Dictionary:
	var owned := {}
	var equipped := {}
	var item_ids := {}
	if build != null:
		if build.assembly != null:
			for node in build.assembly.ordered_nodes():
				var item=build.get_node_part(node.id)
				if item != null:
					equipped[int(node.legacy_slot)]=item.id
					item_ids[item.id]=true
		else:
			for slot in build.attachments:
				var item=build.attachments[slot]
				if item!=null:
					equipped[int(slot)]=item.id
					item_ids[item.id]=true
	var body:=base
	if item_ids.has(alternate_body_item):
		body=alternate_body
	for variant in alternate_body_items:
		if item_ids.has(variant):body=alternate_body
	for row in body:
		_append(parent,row,xray)
	if handguard_slot >= 0:
		var guard: Resource = null
		if build != null:
			guard = build.get_node_part("handguard") if build.assembly != null else build.get_attachment(handguard_slot)
		var shell := handguard_row(guard)
		if not shell.is_empty():
			_append(parent, shell, xray, "handguard")
		# Modular UIs key ownership by node; flat UIs may share SPECIAL with unrelated items.
		if build != null and build.assembly != null:
			owned["handguard"] = true
		elif is_handguard(guard):
			owned[handguard_slot] = true
	for key in options:
		var option: Dictionary=options[key]
		if option.get("node", "") == "handguard":
			continue
		var slot:=int(option.slot)
		var specific:=str(option.get("node","")) if build != null and build.assembly != null else ""
		var item_id:=str(equipped.get(slot,""))
		if not specific.is_empty():
			var item=build.get_node_part(specific)
			item_id=str(item.id) if item!=null else ""
		if item_id!=key and not (item_id.is_empty() and key==default_magazine):continue
		if not item_id.is_empty() and MountFit.managed(build):
			var item = build.get_attachment(slot)
			if not MountFit.candidate(build,item).ok: continue
			if MountFit.row(build,item_id).has("asset"): continue
		for row in option.rows:_append(parent,row,xray,specific if not specific.is_empty() else str(slot))
		owned[specific if not specific.is_empty() else slot]=true
	if MountFit.managed(build):
		for item in build.mounted_list():
			var view := MountFit.part_view(build, item, xray)
			if view != null:
				parent.add_child(view)
				owned[int(item.slot)] = true
	return owned

func candidate(item_id: String) -> Dictionary:
	if not options.has(item_id):
		return {}
	var entries: Array = options[item_id].rows
	return entries[0] if entries.size()==1 else {}

func marker_for_slot(slot: int, fallback: Vector3) -> Vector3:
	for option in options.values():
		var rows: Array=option.rows
		if int(option.slot)==slot and rows.size()==1:
			return rows[0].pose.origin
	return fallback

func _append(parent: Node3D, row: Dictionary, xray: Material, mount: String="") -> void:
	var part:=MeshInstance3D.new()
	part.name=row.name;part.mesh=row.mesh;part.transform=row.pose
	if xray!=null:part.material_override=xray
	part.set_meta("appearance_source",source_id)
	if not mount.is_empty():part.set_meta("preview_mount",mount)
	parent.add_child(part)
