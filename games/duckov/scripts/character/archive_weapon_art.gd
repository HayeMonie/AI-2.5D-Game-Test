extends Resource
## Render replacements for registered game slots. Socket presence means the
## source art has a verified visible mount; absent sockets must not float.
const Exterior := preload("res://games/duckov/scripts/attachment_exterior.gd")
const Defs := preload("res://games/duckov/scripts/weapon_defs.gd")
const MountFit := preload("res://games/duckov/scripts/gunsmith_fit_catalog.gd")
@export var base_model: Mesh
@export var stock_model: Mesh
@export var magazine_model: Mesh
@export var magazine_origin := Vector3.ZERO
@export var sockets: Dictionary = {}
@export var origin_label := ""

func can_render(slot: int) -> bool:
	return sockets.has(slot)

func draw(parent: Node3D, build, overlay: Material = null) -> Dictionary:
	var host: Resource = build.data
	var covered := {}
	var base := MeshInstance3D.new()
	base.name = "WeaponBase"
	base.mesh = base_model
	base.material_override = overlay
	parent.add_child(base)
	for slot: int in host.get_slots():
		covered[slot] = true  # This presenter owns both visible and unavailable slots.
		var part: Resource = build.get_attachment(slot)
		var view := part_view(host, slot, part, overlay, build)
		if view != null:
			parent.add_child(view)
	return covered

func part_view(host: Resource, slot: int, part: Resource,
		overlay: Material = null, build = null) -> MeshInstance3D:
	var original: Mesh
	if slot == Defs.SlotType.MAGAZINE:
		original = magazine_model
	elif slot == Defs.SlotType.STOCK:
		original = stock_model
	if part == null and original == null:
		return null
	var node: MeshInstance3D
	if MountFit.managed(build):
		node = MountFit.part_view(build, part, overlay)
	elif part != null and can_render(slot):
		var socket := Transform3D(Basis.IDENTITY,sockets[slot] as Vector3)
		node = Exterior.part(part,host,socket,"",overlay)
		if node == null and part.get("mesh") != null:
			node = MeshInstance3D.new()
			node.mesh = part.get("mesh")
		if node != null:
			var axis := 1
			var high := false
			var signed := false
			match slot:
				Defs.SlotType.MUZZLE: axis = 2; signed = true
				Defs.SlotType.STOCK: axis = 2; high = true; signed = true
				Defs.SlotType.MAGAZINE, Defs.SlotType.GRIP: high = true; signed = true
				Defs.SlotType.SCOPE: signed = true
				Defs.SlotType.TACTICAL: axis = 0; high = (socket.origin.x < 0); signed = true
			var box := node.mesh.get_aabb()
			var basis := Basis.IDENTITY
			if original != null and (slot == Defs.SlotType.MAGAZINE or slot == Defs.SlotType.STOCK):
				var src := original.get_aabb().size
				var from := box.size
				var size_axis := int(src.max_axis_index())
				var factor := clampf(src[size_axis] / maxf(from[size_axis], .001), .08, 6.)
				basis = basis.scaled(Vector3.ONE * factor)
			else:
				var length := box.size[box.size.max_axis_index()]
				var factor := minf(1.0,.25 / maxf(.001,length))
				basis = node.transform.basis.orthonormalized().scaled(Vector3.ONE * factor)
			var local := box.get_center()
			if signed:
				local = Exterior.edge_band(node.mesh,axis,high,.07).get_center()
				local[axis] = box.end[axis] if high else box.position[axis]
			node.transform = Transform3D(basis,socket.origin - basis * local)
			node.set_meta(&"warducks_rendered_id", str(part.get("id")))
	if node == null and original != null:
		node = MeshInstance3D.new()
		node.mesh = original
		node.position = magazine_origin if slot == Defs.SlotType.MAGAZINE else Vector3.ZERO
	if node != null:
		node.name = Defs.slot_key(slot)
		node.material_override = overlay
		node.set_meta(&"preview_mount",str(slot))
	return node

func marker_for_slot(slot: int, fallback: Vector3) -> Vector3:
	var point: Variant = sockets.get(slot)
	return point if point is Vector3 else fallback
