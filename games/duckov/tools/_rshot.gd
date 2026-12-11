extends SceneTree
## 离线把烘焙好的渲染层拍下来：自由机位，不受游戏相机限制。
##
##   RSHOT="camx,camy,camz,tx,ty,tz"   RSHOT_FOV=40  RSHOT_TAG=名字
##   godot --path D:\GodotProject\warducks --resolution 1024x640 \
##         res://games/duckov/tools/_rshot.gd

const RENDER := "res://games/duckov/scenes/level34_render.scn"
const SIZE := Vector2i(1024, 640)


func _initialize() -> void:
	var raw := OS.get_environment("RSHOT")
	var p := raw.split(",")
	if p.size() < 6:
		print("RSHOT=camx,camy,camz,tx,ty,tz")
		quit(1)
		return
	var cam_at := Vector3(float(p[0]), float(p[1]), float(p[2]))
	var look := Vector3(float(p[3]), float(p[4]), float(p[5]))

	var vp := SubViewport.new()
	vp.size = SIZE
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.world_3d = World3D.new()
	root.add_child(vp)

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.55, 0.66, 0.78)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_sky_contribution = 0.0
	env.ambient_light_color = Color(0.72, 0.72, 0.72)
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	var cam := Camera3D.new()
	var fov := float(OS.get_environment("RSHOT_FOV") if OS.get_environment("RSHOT_FOV") != "" else "40")
	cam.fov = fov
	cam.near = 0.1
	cam.far = 2000.0
	cam.environment = env
	cam.global_position = cam_at
	cam.look_at(look, Vector3.UP)
	vp.add_child(cam)
	cam.make_current()

	var sun := DirectionalLight3D.new()
	sun.light_energy = 1.6
	sun.transform = Transform3D().looking_at(Vector3(-0.5, -1.0, -0.4), Vector3.UP)
	vp.add_child(sun)

	var ps := load(RENDER) as PackedScene
	if ps == null:
		print("[rs] 读不到 " + RENDER)
		quit(1)
		return
	var inst := ps.instantiate()
	vp.add_child(inst)
	if inst is LevelRender:
		(inst as LevelRender).apply_instance_data()

	for i in range(6):
		await process_frame
	var tag := OS.get_environment("RSHOT_TAG")
	if tag == "":
		tag = "rs"
	var path := "res://games/duckov/tools/_rs_%s.png" % tag
	var img := vp.get_texture().get_image()
	print("[rs] %s err=%d cam=(%.1f,%.1f,%.1f) -> (%.1f,%.1f,%.1f)" % [
		path, img.save_png(path), cam_at.x, cam_at.y, cam_at.z, look.x, look.y, look.z])
	quit(0)
