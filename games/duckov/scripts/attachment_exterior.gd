extends RefCounted
## Display-only binding of approved G3 shells. The build/ItemStack remains authoritative.
const Slots := preload("res://games/duckov/scripts/weapon_defs.gd")
const MountFit := preload("res://games/duckov/scripts/gunsmith_fit_catalog.gd")
const CATALOG := "res://games/duckov/data/visuals/attachment_exteriors_v3/catalog.json"
const PBR := preload("res://MagicLomix/Shaders/SH_StandardPBR.gdshader")
const STYLE_MAG := preload("res://games/duckov/data/visuals/m4_field/A06.res")
const STYLE_STOCK := preload("res://games/duckov/data/visuals/m4_field/A03.res")
const STYLE_OPTIC := preload("res://games/duckov/data/visuals/m4_field/A07.res")
const STYLE_FRONT := preload("res://games/duckov/data/visuals/m4_field/A08F.res")
const STYLE_SIDE := preload("res://games/duckov/data/visuals/m4_field/A08S.res")
const TOZ106_BODY := preload("res://games/duckov/data/visuals/attachment_exteriors_v3/hosts/toz106_body.res")
const S := Slots.SlotType
# Local art coordinates measured on the game's legacy silhouettes. Neither the weapon
# sockets used by simulation nor the attachment resources are changed by these fits.
# [contact on the host mesh, contact as a fraction of the shell AABB, shell length along Z]
const HOST_ART_FITS := {
	"ak47": {S.STOCK: [Vector3(0,.134,-.204), Vector3(.5,.78,1), .29]},
	"mp5": {S.SCOPE: [Vector3(0,.196,-.069), Vector3(.5,0,.5), .205]},
	"toz106": {S.MAGAZINE: [Vector3(0,.016,.063), Vector3(.5,1,.5), .155]},
	"mp155": {S.MAGAZINE: [Vector3(0,-.019,.377), Vector3(.5,1,.5), .37]},
}
static var _catalog: Dictionary
static var _ready := false
static var _cache := {}
static var _order: Array[String] = []

static func entry(id: String) -> Dictionary:
	if not _ready:
		var value: Variant = JSON.parse_string(FileAccess.get_file_as_string(CATALOG))
		if value is Dictionary:
			_catalog = value.get("items", {})
		_ready = true
	return _catalog.get(id, {})

static func path_for(id: String, host_id: String, inventory := false) -> String:
	var row := entry(id)
	if not inventory and row.get("role", "") == "inventory_packaging":
		return ""
	var path: Variant
	if row.has("by_host"):
		path = row.get("inventory_preview") if inventory else row.by_host.get(host_id)
	else:
		path = row.get("model")
	return path if path is String else ""

static func _extract(scene: Node) -> Mesh:
	if scene == null:
		return null
	var node := scene as MeshInstance3D
	if node == null:
		var found := scene.find_children("*", "MeshInstance3D", true, false)
		if not found.is_empty():
			node = found[0] as MeshInstance3D
	var mesh: Mesh
	if node != null and node.mesh != null:
		mesh = node.mesh
		if node.get_active_material(0) != mesh.surface_get_material(0):
			mesh = mesh.duplicate()
			mesh.surface_set_material(0, node.get_active_material(0))
	scene.free()
	return mesh

static func _loose_mesh(path: String) -> Mesh:
	# A raw checkout may contain .import declarations before the editor has populated its cache.
	# Decode only the requested GLB; images stay embedded in memory, never reimport at runtime.
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	state.handle_binary_image = GLTFState.HANDLE_BINARY_EMBED_AS_UNCOMPRESSED
	if doc.append_from_buffer(FileAccess.get_file_as_bytes(path), "", state) != OK:
		return null
	var mesh := _extract(doc.generate_scene(state))
	var tex := state.get_images()
	if mesh == null or tex.size() != 3:
		return null
	var mat := ShaderMaterial.new()
	mat.shader = PBR
	mat.set_shader_parameter("albedo_tex", tex[0])
	mat.set_shader_parameter("albedo_color", Color.WHITE)
	mat.set_shader_parameter("normal_tex", tex[1])
	mat.set_shader_parameter("normal_scale", 0.67)
	mat.set_shader_parameter("packed_tex", tex[2])
	mat.set_shader_parameter("texture_mode", 0)
	mat.set_shader_parameter("packed_format", 2)
	mesh.surface_set_material(0, mat)
	return mesh

static func display_mesh(att: Resource, host_id: String, inventory := false) -> Mesh:
	if att == null: return null
	var path := path_for(str(att.get("id")), host_id, inventory)
	if path.is_empty(): return null
	if _cache.has(path):
		_order.erase(path)
		_order.append(path)
		return _cache[path]
	var mesh: Mesh
	if OS.has_feature("editor") and FileAccess.file_exists(path):
		mesh = _loose_mesh(path)
	else:
		var packed := ResourceLoader.load(path, "PackedScene") as PackedScene
		if packed != null: mesh = _extract(packed.instantiate())
	if mesh != null:
		_cache[path] = mesh
		_order.append(path)
		if _order.size() > 24: _cache.erase(_order.pop_front())
	return mesh

static func _scaled(box: AABB, basis: Basis, desired_anchor: Vector3, source_anchor: Vector3) -> Transform3D:
	return Transform3D(basis, desired_anchor - basis * (box.position + box.size * source_anchor))

static func _m4_transform(att: Resource, mesh: Mesh) -> Transform3D:
	var box := mesh.get_aabb()
	var src := box.size
	var ref: Mesh
	var origin := Vector3.ZERO
	var source_point := Vector3(.5, .5, .5)
	var target_point := source_point
	var scale_by := 2
	match int(att.get("slot")):
		S.STOCK:
			ref = STYLE_STOCK
			origin = Vector3(0,.0517,-.374)
			source_point = Vector3(.5,.77,1)
			target_point = source_point
		S.MAGAZINE: return Transform3D(Basis.IDENTITY, Vector3(0,-.0242,.0198)) * magazine_local(mesh)
		S.SCOPE:
			ref = STYLE_OPTIC
			origin = Vector3(0,.099,-.1144)
			source_point = Vector3(.5,0,.5)
			target_point = source_point
		S.MUZZLE:
			ref = STYLE_FRONT
			origin = Vector3(0,.0561,.4565)
			source_point = Vector3(.5,.5,0)
			target_point = source_point
		S.TACTICAL:
			ref = STYLE_SIDE
			origin = Vector3(.0451,.0396,.242)
			source_point = Vector3(0,.5,.5)
			target_point = source_point
		S.GRIP:
			var sc := .118 / maxf(src.y,.001)
			return _scaled(box, Basis.IDENTITY.scaled(Vector3.ONE*sc), Vector3(0,.023,.175), Vector3(.5,1,.5))
		_: return Transform3D.IDENTITY
	var old := ref.get_aabb()
	var ratio: float = old.size[scale_by] / maxf(src[scale_by],.001)
	# Long optics and muzzle cosmetics can extend past the factory silhouette.
	if int(att.get("slot")) == S.SCOPE:
		ratio = clampf(.07/maxf(src.y,.001),ratio*.85,ratio*1.8)
	elif int(att.get("slot")) == S.MUZZLE:
		ratio = clampf(.052/maxf(src.x,.001),ratio*.7,ratio*2.4)
	return _scaled(box,Basis.IDENTITY.scaled(Vector3.ONE*ratio),origin+old.position+old.size*target_point,source_point)

static func magazine_local(mesh: Mesh) -> Transform3D:
	# Preserve the animation carrier. Align the top and near palm face with the accepted hand pose.
	var b := mesh.get_aabb()
	var legacy := STYLE_MAG.get_aabb()
	var height := clampf(b.size.y*.24, legacy.size.y*.77, legacy.size.y*1.36)
	var scale3 := Vector3(legacy.size.x*.88/maxf(b.size.x,.001), height/maxf(b.size.y,.001), legacy.size.z*.86/maxf(b.size.z,.001))
	return _scaled(b,Basis.IDENTITY.scaled(scale3),Vector3(-.002,legacy.end.y,legacy.get_center().z),Vector3(.5,1,.5))

static func body_mesh(host: Resource, build: Variant, candidate: Resource = null) -> Mesh:
	if host == null:
		return null
	if host.get("field_without_mag") != null:
		var fitted: Resource = candidate if candidate != null and int(candidate.get("slot")) == S.MAGAZINE else (build.get_attachment(S.MAGAZINE) if build != null else null)
		if MountFit.managed(build) and fitted != null and not MountFit.candidate(build,fitted).ok:
			fitted = null
		if fitted != null and (fitted.get("mesh") != null or display_mesh(fitted,str(host.get("id"))) != null):
			return host.get("field_without_mag") as Mesh
	if host.get("id") == "toz106":
		var mag: Resource = candidate if candidate != null and int(candidate.get("slot")) == S.MAGAZINE else (build.get_attachment(S.MAGAZINE) if build != null else null)
		if mag != null and display_mesh(mag, "toz106") != null:
			return TOZ106_BODY
	return host.get("weapon_mesh") as Mesh

## The end band describes the actual join, even if the part has a curved or offset body.
static func edge_band(mesh: Mesh, axis: int, high: bool, fraction: float) -> AABB:
	var box := mesh.get_aabb()
	var tip := box.end[axis] if high else box.position[axis]
	var tolerance := maxf(.00001, box.size[axis] * fraction)
	var ring := AABB()
	var found := false
	for s in mesh.get_surface_count():
		var vertices: PackedVector3Array = mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX]
		for vertex in vertices:
			if absf(vertex[axis] - tip) <= tolerance:
				ring = ring.expand(vertex) if found else AABB(vertex, Vector3.ZERO)
				found = true
	return ring if found else box

static func _back_center(mesh: Mesh) -> Vector3:
	if not mesh.has_meta(&"exterior_back_center"):
		var anchor := edge_band(mesh, 2, false, .01).get_center()
		anchor.z = mesh.get_aabb().position.z
		mesh.set_meta(&"exterior_back_center", anchor)
	return mesh.get_meta(&"exterior_back_center")

static func art_mounts(skin: PackedScene) -> Dictionary:
	return skin.get_meta(&"visual_slot_mounts") if skin != null and skin.has_meta(&"visual_slot_mounts") else {}

static func marker_point(skin: PackedScene, slot: int, fallback: Vector3) -> Vector3:
	var point: Variant = art_mounts(skin).get(slot)
	return point if point is Vector3 else fallback

## Return the magazine's transform relative to the existing animation carrier.
## The fitted inlet, rather than the center of the curved silhouette, controls seating.
static func fitted_magazine_local(mesh: Mesh, spec: Dictionary) -> Transform3D:
	if spec.is_empty():
		return magazine_local(mesh)
	if not mesh.has_meta(&"exterior_mag_join"):
		mesh.set_meta(&"exterior_mag_join", edge_band(mesh, 1, true, .065))
	var join: AABB = mesh.get_meta(&"exterior_mag_join")
	var box := mesh.get_aabb()
	var size: Vector3 = spec["size"]
	var scale := Vector3(size.x / maxf(box.size.x, .001),
		clampf(box.size.y * .32, .19, .272) / maxf(box.size.y, .001),
		size.z / maxf(join.size.z, .001))
	var basis := Basis.IDENTITY.scaled(scale)
	var anchor := join.get_center()
	anchor.y = box.end.y
	return Transform3D(basis, (spec["mouth"] as Vector3) - basis * anchor)

static func _mount_m4_skin(att: Resource, mesh: Mesh, skin: PackedScene, base: Transform3D) -> Transform3D:
	var slot := int(att.get("slot"))
	var mounts := art_mounts(skin)
	if slot == S.MAGAZINE and skin != null and skin.has_meta(&"visual_mag_fit"):
		var spec: Dictionary = skin.get_meta(&"visual_mag_fit")
		return Transform3D(Basis.IDENTITY, spec["seat"]) * fitted_magazine_local(mesh, spec)
	if slot == S.MUZZLE and skin != null and skin.has_meta(&"visual_front_socket"):
		var frame: Transform3D = skin.get_meta(&"visual_front_socket")
		return _mount_m4_at(slot, mesh, frame, base)
	if not mounts.has(slot):
		return base
	return _mount_m4_at(slot, mesh, Transform3D(Basis.IDENTITY, mounts[slot]), base)


static func _mount_m4_at(slot: int, mesh: Mesh, socket: Transform3D, base: Transform3D,
		tactical_uses_bottom := false) -> Transform3D:
	var box := mesh.get_aabb()
	var contact := box.get_center()
	var basis := socket.basis * base.basis
	match slot:
		S.MUZZLE:
			contact = _back_center(mesh)
		S.STOCK:
			contact = edge_band(mesh, 2, true, .08).get_center()
			contact.z = box.end.z
			# Keep the replacement stock long enough to cover the donor's exposed rear tube.
			basis = Basis.IDENTITY.scaled(Vector3.ONE * (.225 / maxf(box.size.z, .001)))
		S.TACTICAL:
			# The trial side rail rotates the device's upright frame. Seat its base,
			# rather than its flank, on that rail. Legacy flat mounts keep their fit.
			var axis := 1 if tactical_uses_bottom else 0
			contact = edge_band(mesh, axis, false, .12).get_center()
			contact[axis] = box.position[axis]
		S.GRIP:
			contact = edge_band(mesh, 1, true, .08).get_center()
			contact.y = box.end.y
		S.SCOPE:
			contact.y = box.position.y
		_:
			return base
	return Transform3D(basis, socket.origin - basis * contact)

static func part(att: Resource, host: Resource, socket: Transform3D, node_id := "", overlay: Material = null) -> MeshInstance3D:
	if att == null or host == null: return null
	var fit_scene := host.get("field_visual") as PackedScene
	var trial_tree := fit_scene != null and bool(fit_scene.get_meta(&"visual_assembly",false))
	var authored_local := bool(att.get_meta(&"visual_local_mesh",false))
	var mesh := att.get("mesh") as Mesh if authored_local else display_mesh(att, str(host.get("id")))
	if mesh == null: return null
	var mi := MeshInstance3D.new()
	mi.name = str(att.get("id"))
	mi.set_meta("exterior_path", path_for(str(att.get("id")),str(host.get("id"))))
	mi.mesh = mesh
	mi.material_override = overlay
	if authored_local:
		mi.transform = socket
	elif trial_tree and not node_id.is_empty():
		if int(att.get("slot")) == S.MAGAZINE:
			mi.transform = socket * fitted_magazine_local(mesh, fit_scene.get_meta(&"visual_mag_fit",{}))
		else:
			var base := _m4_transform(att,mesh)
			var moved := {"muzzle":S.MUZZLE,"tactical":S.TACTICAL,"foregrip":S.GRIP,"optic":S.SCOPE,"stock":S.STOCK}
			if not moved.has(node_id):
				mi.free()
				return null
			mi.transform = _mount_m4_at(int(moved[node_id]),mesh,socket,base,node_id == "tactical")
	elif str(host.get("id")) == "m4" and node_id == "":
		var skin := host.get("field_visual") as PackedScene
		mi.transform = _mount_m4_skin(att, mesh, skin, _m4_transform(att, mesh))
	elif node_id.is_empty() and HOST_ART_FITS.get(str(host.get("id")), {}).has(int(att.get("slot"))):
		var fit: Array = HOST_ART_FITS[str(host.get("id"))][int(att.get("slot"))]
		var box := mesh.get_aabb()
		var size_factor := float(fit[2]) / maxf(box.size.z,.001)
		mi.transform = _scaled(box, Basis.IDENTITY.scaled(Vector3.ONE * size_factor), fit[0], fit[1])
	else:
		var legacy := att.get("mesh") as Mesh
		var b := mesh.get_aabb()
		var scale_factor := .14 / maxf(.001,b.size[b.size.max_axis_index()])
		var desired := Vector3.ZERO
		var anchor := Vector3(.5,.5,.5)
		if legacy != null:
			var base := legacy.get_aabb()
			var axis := base.size.max_axis_index()
			scale_factor = base.size[axis] / maxf(b.size[axis],.001)
			desired = base.get_center()
		else:
			match int(att.get("slot")):
				S.GRIP, S.MAGAZINE: anchor.y=1.
				S.SCOPE: anchor.y=0.
				S.STOCK: anchor.z=1.
				S.MUZZLE: anchor.z=0.
		mi.transform = att.call("mount_transform",socket) * _scaled(b,Basis.IDENTITY.scaled(Vector3.ONE*scale_factor),desired,anchor)
	return mi

