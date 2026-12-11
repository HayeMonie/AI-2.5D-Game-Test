extends RefCounted
## Fixed casing in the same coordinate system as the closed leaves. The original
## wall, hinges, guides and physics remain the authority for movement.

# Measured at the shared jamb/header contact plane of the imported wall meshes.
# Offsets are in metres from the centre of the closed panel bounds.
const SEATS := {
	"GAS01/D1": -.06, "SHOP01/Door": -.021, "SHOP02/D1": -.02,
	"DINER01/D1": -.02, "DINER01/D2": .02, "WASH01/D1": -.04,
	"GARAGE01/D1": -.04, "WARE01/D1": -.06, "WARE01/D2": -.04,
	"MOTEL01/D0": -.04, "MOTEL01/D1": -.02, "MOTEL01/D2": -.02,
	"MOTEL01/D3": -.02, "KIOSK01/D1": -.02, "POWER01/D1": -.06,
	"CLINIC01/D1": -.04, "FIRE01/D1": -.06, "FIRE01/D2": -.06,
	"FIRE01/D3": -.06, "PUMP01/D1": -.06,
}
# Where the physical threshold already reaches the panel but its visible
# landing stops short, restore the missing face against the measured floor.
const SILLS := {
	"GAS01/D1": .159, "WASH01/D1": .156, "GARAGE01/D1": .079,
	"FIRE01/D2": .055, "FIRE01/D3": .055, "WARE01/D2": .025,
	"DINER01/D2": .05, "GUARD01/D1": .016, "GREEN01/D1": .037,
	"SHOP02/D1": .042, "SHOP03/D1": .042, "SHOP04/D1": .042,
	"ROW01/AD": .032, "ROW01/BD": .032, "ROW01/CD": .032,
	"HOUSE01/D1": .030, "MOTEL01/D1": .025, "MOTEL01/D2": .025,
	"MOTEL01/D3": .025, "WC01/D1": .042, "WC01/D2": .042, "WC01/D3": .042,
}
const HEAD_INFILL := {"HOUSE01/I2": .290, "CLINIC01/I2": .050}
# Actual meeting edges recede from their bounding boxes on these two double
# doors. Recess the astragal on the non-swing face and fasten it to the left leaf.
const MEETING_STILES := {"CLINIC01/D1": Vector3(.158, -.089, -.061),
	"DINER01/D1": Vector3(.100, -.039, -.017)}
const REVEAL := .002 # A small working clearance; ordinary seams still read.

static func install(building: Node3D) -> void:
	var mounts := building.get_node_or_null("Doors")
	if mounts != null:
		for mount: Node3D in mounts.get_children():
			if mount.has_meta(&"batch_door_kind"):
				_fit(mount, str(building.name), [&"Leaf", &"Leaf2"])
	elif building.name == &"SHOP01":
		_fit(building.get_node("Door"), str(building.name), [&"Left", &"Right"])

static func _fit(mount: Node3D, site: String, paths: Array[StringName]) -> void:
	var box := AABB()
	var found := false
	var to_mount := mount.global_transform.affine_inverse()
	for path in paths:
		var leaf := mount.get_node_or_null(NodePath(path))
		if leaf == null:
			continue
		for surface: MeshInstance3D in leaf.find_children("*", "MeshInstance3D", true, false):
			if surface.mesh == null:
				continue
			var bounds := to_mount * surface.global_transform * surface.get_aabb()
			box = box.merge(bounds) if found else bounds
			found = true
	if not found or box.size.y < 1.5:
		return
	var frame := Node3D.new()
	frame.name = "FittedFrame"
	mount.add_child(frame)
	# Normalise side-opening doors to the same frame coordinates as front doors.
	if box.size.z > box.size.x:
		frame.rotation.y = PI * .5
		box = frame.transform.affine_inverse() * box
	var id := site + "/" + str(mount.name)
	var mode := str(mount.get_meta(&"batch_door_kind", "swing"))
	var seat := box.get_center().z + float(SEATS.get(id, 0.0))
	var back := minf(box.position.z, seat - .02)
	var front := maxf(box.end.z, seat + .02)
	var width := .038 if mode == "roll" else .028
	var span := box.size.x + width * 2.
	var left := box.position.x - width
	var sill_height := float(SILLS.get(id, 0.))
	var heel := box.position.y - sill_height
	var head := box.end.y + REVEAL
	var finish := _finish(site, mode)
	for side in [Vector2(left, box.position.x - REVEAL), Vector2(box.end.x + REVEAL, box.end.x + width)]:
		_box(frame, "Jamb", Vector3(side.x, heel, back), Vector3(side.y, head, front), finish)
	_box(frame, "Head", Vector3(left, head, back), Vector3(left + span, head + .032, front), finish)
	if HEAD_INFILL.has(id):
		var top := box.end.y + float(HEAD_INFILL[id])
		var infill := StandardMaterial3D.new()
		infill.albedo_color = Color("#b5aa98") if site == "HOUSE01" else Color("#c9c9bd")
		infill.roughness = .87
		_box(frame, "Transom", Vector3(left, head + .028, seat - .038),
			Vector3(left + span, top, seat + .022), infill)
	if sill_height > .0:
		# Set the wear plate under the stationary closed position. It follows
		# the existing threshold rather than raising the collision floor.
		_box(frame, "Threshold", Vector3(left, heel - .003, back),
			Vector3(left + span, box.position.y - REVEAL, front), finish)
	if MEETING_STILES.has(id):
		var leaf := mount.get_node("Leaf") as Node3D
		var to_leaf := leaf.global_transform.affine_inverse() * frame.global_transform
		var profile: Vector3 = MEETING_STILES[id]
		var middle := box.get_center().x
		var stop := AABB(Vector3(middle-profile.x*.5, box.position.y+.004, box.get_center().z+profile.y),
			Vector3(profile.x, box.size.y-.008, profile.z-profile.y))
		var stile := to_leaf * stop
		_box(leaf, "MeetingStile", stile.position, stile.end, finish)

static func _finish(site: String, mode: String) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	var wood := site in ["HOUSE01", "ROW01", "MOTEL01", "SHOP04"]
	mat.albedo_color = Color("#806548") if wood else (
		Color("#857d70") if site in ["DINER01", "WC01"] else Color("#535c57"))
	if mode == "roll":
		mat.albedo_color = Color("#656c6d")
	mat.roughness = .74 if wood else .56
	mat.metallic = 0. if wood else .30
	return mat

static func _box(parent: Node3D, label: String, lo: Vector3, hi: Vector3, mat: Material) -> void:
	var mesh := BoxMesh.new()
	mesh.size = hi - lo
	mesh.material = mat
	var part := MeshInstance3D.new()
	part.name = label
	part.mesh = mesh
	parent.add_child(part, true)
	part.position = (lo + hi) * .5
