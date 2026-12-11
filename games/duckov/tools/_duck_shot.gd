extends Node3D
# Dev tool: renders the duck character alone into an offscreen SubViewport and
# prints every surface material + texture binding. Much cheaper than the full
# level screenshot, so it is the quick way to check character materials.
# Usage: godot --headless --path <proj> res://games/duckov/tools/_duck_shot.tscn

const DUCK := "res://games/duckov/art/character/DuckV2_2.fbx"
const OUT := "res://games/duckov/tools/_duck_shot.png"
const SIZE := Vector2i(1200, 1200)

var _vp: SubViewport = null
var _done := false


func _ready() -> void:
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)

	var world := Node3D.new()
	_vp.add_child(world)

	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.32, 0.36, 0.44)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.75, 0.78, 0.85)
	e.ambient_light_energy = 1.0
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = e
	world.add_child(env)

	var duck := (load(DUCK) as PackedScene).instantiate()
	world.add_child(duck)

	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-38.0, 35.0, 0.0)
	key.light_energy = 2.2
	world.add_child(key)
	var rim := DirectionalLight3D.new()
	rim.rotation_degrees = Vector3(-20.0, -140.0, 0.0)
	rim.light_energy = 0.9
	world.add_child(rim)

	_report(duck)

	var ab := AABB()
	for mi in _all(duck):
		if mi is MeshInstance3D and (mi as MeshInstance3D).mesh != null:
			ab = ab.merge(mi.global_transform * mi.mesh.get_aabb())
	if ab.size == Vector3.ZERO:
		ab = AABB(Vector3(-1, -1, -1), Vector3(2, 2, 2))
	var c := ab.get_center()
	var r: float = max(ab.size.x, max(ab.size.y, ab.size.z)) * 0.5
	print("[duckshot] aabb pos=%s size=%s r=%.3f" % [str(ab.position), str(ab.size), r])

	var cam := Camera3D.new()
	world.add_child(cam)
	cam.current = true
	cam.global_position = c + Vector3(1.0, 0.35, 1.0).normalized() * r * 2.3
	cam.look_at(c, Vector3.UP)

	await _frames(4)
	var img := _vp.get_texture().get_image()
	print("[duckshot] save err=%d size=%s" % [img.save_png(OUT), str(img.get_size())])
	get_tree().quit(0)


func _report(root: Node) -> void:
	var seen := {}
	for n in _all(root):
		if not (n is MeshInstance3D):
			continue
		var mi := n as MeshInstance3D
		if mi.mesh == null:
			continue
		for s in mi.mesh.get_surface_count():
			var m := mi.get_surface_override_material(s)
			if m == null:
				m = mi.mesh.surface_get_material(s)
			if m == null or seen.has(m):
				continue
			seen[m] = true
			if m is ShaderMaterial:
				var sm := m as ShaderMaterial
				var parts: Array = []
				for k in ["albedo_tex", "normal_tex", "metallic_tex", "roughness_tex"]:
					var t := sm.get_shader_parameter(k) as Texture2D
					parts.append("%s=%s" % [k.substr(0, 2), "none" if t == null else t.resource_path.get_file()])
				parts.append("nscale=%.2f" % float(sm.get_shader_parameter("normal_scale")))
				parts.append("flip=%s" % str(sm.get_shader_parameter("flip_normal_y")))
				print("[mat] %-34s %s" % [str(m.resource_path.get_file()), " ".join(parts)])
			else:
				print("[mat] %-34s %s" % [str(m.resource_path.get_file()), m.get_class()])


func _all(n: Node) -> Array:
	var out: Array = [n]
	for c in n.get_children():
		out.append_array(_all(c))
	return out


func _frames(count: int) -> void:
	for _i in count:
		await RenderingServer.frame_post_draw
