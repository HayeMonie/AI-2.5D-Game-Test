extends Node3D
## BUG.37 用户复核前后对照截图：SubViewport 里渲染真实直升机 FBX。
## 蓝箭头＝实际移动方向，红箭头＝机头，绿箭头＝鼠标准星方向。
## `before` 注回「机头追准星」旧缺陷，`after` 用生产 `VehicleFlight._steer_heading()`
## 从权威 `vel_h` 计算机头；两组都给驾驶员喂同一条移动鼠标轨迹。

const VEHICLE_SCENE := "res://games/duckov/scenes/vehicle.tscn"
const OUT := "res://docs/04_开发报告/BUG_20261113_截图/"
const SIZE := Vector2i(1600, 900)
const FPS := 60.0
const DT := 1.0 / FPS
const FRAMES := 180
const DEG := 180.0 / PI
const FLIGHT_LAYER := preload("res://games/duckov/scripts/vehicle/vehicle_flight.gd")

var _vp: SubViewport = null
var _cam: Camera3D = null
var _heli: Vehicle = null
var _layer: CanvasLayer = null
var _phase := "after"
var _checks := 0
var _fails := 0
var _rows: Array[Dictionary] = []
var _legacy_bad := 0
var _net_bad := 0
var _worst_yaw := 0.0
var _worst_vel := 0.0
var _yaw_bad := 0
var _cursor_separations := 0
var _last_heading := 0.0
var _arrows: Array[Node] = []


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--phase="):
			_phase = a.substr(8)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	_setup_view()
	await _run()
	print("[bug37-shots] phase=%s 截图=4 断言=%d 失败=%d nose_move_bad=%d net_bad=%d yaw_bad=%d cursor_separations=%d" % [
		_phase, _checks, _fails, _legacy_bad, _net_bad, _yaw_bad, _cursor_separations])
	get_tree().quit(0 if _fails == 0 else 1)


func _setup_view() -> void:
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	var env_node := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.11, 0.15, 0.20)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.68, 0.72, 0.78)
	env.ambient_light_energy = 1.0
	env_node.environment = env
	_vp.add_child(env_node)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-48.0, -26.0, 0.0)
	sun.light_energy = 1.5
	_vp.add_child(sun)
	_cam = Camera3D.new()
	_cam.fov = 44.0
	_cam.far = 300.0
	_vp.add_child(_cam)
	_cam.current = true
	_heli = (load(VEHICLE_SCENE) as PackedScene).instantiate() as Vehicle
	_heli.name = "Bug37ShotHeli"
	_heli.def_id = "vehicle_heli_transport"
	_heli.set_physics_process(false)
	_vp.add_child(_heli)
	_heli.global_position = Vector3.ZERO
	_heli._flight = {"phase": 4, "altitude": 3.0, "vario": 0.0, "spool": 4.0}
	_heli.set_physics_process(false)
	_heli.set_process(false)
	# 真实驾驶员会提供鼠标准星；飞行层不得读取它决定机头。
	var driver := TestDriver.new()
	_vp.add_child(driver)
	if _heli._seats.is_empty():
		_heli._seats.append(driver)
	else:
		_heli._seats[0] = driver
	await get_tree().process_frame
	_last_heading = float(_heli._heading)


func _run() -> void:
	var shots := [0, 60, 105, 165]
	var next := 0
	var prev := Vector2.ZERO
	var clock := 0.0
	for f in FRAMES:
		var row := _trajectory(f)
		clock += DT
		row["clock"] = clock
		_apply_pose(row)
		if next < shots.size() and f == shots[next]:
			var move := Vector2(_heli.global_position.x - prev.x,
				_heli.global_position.z - prev.y)
			await _save_shot(next + 1, row, move)
			next += 1
		prev = Vector2(_heli.global_position.x, _heli.global_position.z)
		var yaw := float(_heli._heading)
		var vel := row["vel"] as Vector2
		var nose := Vector2(sin(yaw), cos(yaw))
		var want_yaw := float(row["yaw"])
		var aim_yaw := float(row["aim_yaw"])
		var heading_ok := true
		# 旧缺陷：机头跟鼠标，方向不再等于移动。新实现：红蓝同向。
		var nose_move_error := (nose * vel.length()).distance_to(vel)
		if nose_move_error > 0.5:
			_legacy_bad += 1
		if _phase == "after" and vel.length() > FLIGHT_LAYER.HEADING_SPEED_EPS:
			heading_ok = absf(angle_difference(yaw, want_yaw)) < 0.0001
			if not heading_ok:
				_yaw_bad += 1
				print("[bug37-shots] heading mismatch frame=%d yaw=%.5f want=%.5f vel=(%.5f,%.5f) len=%.5f" % [
					f + 1, yaw, want_yaw, vel.x, vel.y, vel.length()])
		if absf(angle_difference(aim_yaw, want_yaw)) > 0.25:
			_cursor_separations += 1
		var net_vel := _heli.get("_net_vel") as Vector2
		if _phase == "after":
			var net_err := net_vel.distance_to(vel)
			_worst_vel = maxf(_worst_vel, net_err)
			if net_err > 0.5:
				_net_bad += 1
		if f % 5 == 0:
			_rows.append({"frame": f + 1, "yaw_deg": yaw * DEG,
				"velocity_yaw_deg": want_yaw * DEG,
				"mouse_aim_yaw_deg": aim_yaw * DEG,
				"vel": [vel.x, vel.y], "velocity_mps": vel.length(),
				"nose_move_error_mps": nose_move_error})
	_check("前后对照四张截图均保存", next == shots.size(), "shots=%d" % next)
	_check("鼠标准星与移动方向在多数帧明显不同", _cursor_separations > FRAMES / 2,
		"frames=%d" % _cursor_separations)
	if _phase == "before":
		_check("注回机头追准星后红蓝方向分离", _legacy_bad > 0,
			"frames=%d" % _legacy_bad)
	else:
		_check("修复后机头与移动方向每帧一致", _legacy_bad == 0 and _yaw_bad == 0,
			"nose_move_bad=%d yaw_bad=%d" % [_legacy_bad, _yaw_bad])
		_check("修复后客户端世界向量无方向偏差", _net_bad == 0,
			"frames=%d worst=%.3fmps" % [_net_bad, _worst_vel])
	_write_json()


func _trajectory(f: int) -> Dictionary:
	var vel := Vector2(0.0, -8.0)
	if f >= 90 and f < 135:
		var k := float(f - 89) / 46.0
		vel = Vector2(6.0 * k, -8.0 * (1.0 - k))
	elif f >= 135:
		vel = Vector2(6.0, 0.0)
	if f >= 150:
		vel = vel.move_toward(Vector2.ZERO, 0.12)
	var yaw := FLIGHT_LAYER._yaw_target(vel)
	if is_nan(yaw):
		yaw = float(_last_heading)
	# 每个截图帧都把光标放在与移动方向约 90° 的一侧，模拟玩家移动鼠标。
	var aim_yaw := yaw + PI * 0.5 + 0.16 * sin(float(f) * 0.035)
	var cursor := Vector2(sin(aim_yaw), cos(aim_yaw))
	return {"yaw": yaw, "aim_yaw": aim_yaw, "cursor": cursor,
		"vel": vel, "spd": vel.length()}


func _apply_pose(row: Dictionary) -> void:
	var vel := row["vel"] as Vector2
	var yaw := float(row["yaw"])
	var aim_yaw := float(row["aim_yaw"])
	var cursor := row["cursor"] as Vector2
	_heli.global_position = Vector3(vel.x * 0.02, 2.4, vel.y * 0.02)
	_heli._speed = float(row["spd"])
	_heli._flight["vel_h"] = vel
	# 喂给驾驶席一条不断变化的鼠标准星，after 的生产函数必须无视它。
	var driver := _heli._seats[0] as Node
	driver.set("point", _heli.global_position +
		Vector3(cursor.x * 20.0, 0.0, cursor.y * 20.0))
	FLIGHT_LAYER._steer_heading(_heli, vel, true)
	if _phase == "before":
		# 注回旧缺陷：机头被准星拉走。
		yaw = aim_yaw
		_heli._heading = yaw
		_heli.rotation.y = yaw
	else:
		yaw = float(_heli._heading)
	_last_heading = yaw
	_heli.net_apply_at(_heli.global_position, yaw, float(row["spd"]),
		float(row["clock"]),
		Vector2.INF if _phase == "before" else vel)


func _save_shot(index: int, row: Dictionary, move: Vector2) -> void:
	var vel := row["vel"] as Vector2
	var yaw := float(_heli._heading)
	var aim_yaw := float(row["aim_yaw"])
	_camera_for(index, vel)
	_show_banner(index, yaw, aim_yaw, vel, move)
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img := _vp.get_texture().get_image()
	var name := "BUG-37_%s_%02d_%s.png" % [_phase, index,
		"前进" if index == 1 else ("转向" if index == 2 else
		("改向" if index == 3 else "收敛"))]
	var err := img.save_png(OUT + name)
	_check("第 %d 张前后对照已保存" % index,
		err == OK and img.get_width() == SIZE.x and img.get_height() == SIZE.y,
		"%s err=%d %dx%d" % [name, err, img.get_width(), img.get_height()])
	print("[bug37-shots] %s err=%d yaw=%.1f vel=(%.2f,%.2f)" % [
		name, err, yaw * DEG, vel.x, vel.y])


func _camera_for(index: int, vel: Vector2) -> void:
	var from := Vector3(12.0, 15.0, 14.0)
	if index == 2:
		from = Vector3(15.0, 13.0, 10.0)
	elif index >= 3:
		from = Vector3(10.0, 16.0, -13.0)
	_cam.global_position = from
	_cam.look_at(Vector3.ZERO + Vector3(0.0, 1.5, 0.0), Vector3.UP)


func _show_banner(index: int, yaw: float, aim_yaw: float, vel: Vector2, move: Vector2) -> void:
	if _layer != null:
		_layer.queue_free()
	_layer = CanvasLayer.new()
	_layer.layer = 220
	_vp.add_child(_layer)
	var panel := PanelContainer.new()
	panel.position = Vector2(22.0, 18.0)
	panel.custom_minimum_size = Vector2(1120.0, 0.0)
	_layer.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 5)
	panel.add_child(box)
	var title := Label.new()
	title.text = "BUG.37 ｜ %s ｜ 第 %d 张：%s" % [
		"修复前（注回机头追准星）" if _phase == "before" else "修复后（机头跟移动）",
		index, "前进" if index == 1 else ("转向" if index == 2 else
		("改向" if index == 3 else "收敛"))]
	title.add_theme_font_size_override("font_size", 23)
	title.add_theme_color_override("font_color", Color(1.0, 0.86, 0.42))
	box.add_child(title)
	var line := Label.new()
	line.text = "机头 yaw=%.1f° ｜ 鼠标 yaw=%.1f° ｜ 移动 yaw=%.1f° ｜ 世界速度=(%.2f, %.2f) m/s" % [
		yaw * DEG, aim_yaw * DEG, atan2(vel.x, vel.y) * DEG, vel.x, vel.y]
	line.add_theme_font_size_override("font_size", 17)
	box.add_child(line)
	var note := Label.new()
	note.text = "红＝机头，蓝＝实际移动，绿＝鼠标准星；修复后红蓝重合且机头不跟绿箭头。" \
		if _phase == "after" else "红箭头跟绿色准星走、与蓝色移动方向分离＝复现线上缺陷。"
	note.add_theme_font_size_override("font_size", 15)
	box.add_child(note)
	DuckovSkin.apply(panel)
	_draw_arrows(yaw, aim_yaw, vel)


func _draw_arrows(yaw: float, aim_yaw: float, vel: Vector2) -> void:
	for node in _arrows:
		if is_instance_valid(node):
			node.queue_free()
	_arrows.clear()
	var nose := Vector2(sin(yaw), cos(yaw))
	var cursor := Vector2(sin(aim_yaw), cos(aim_yaw))
	var move := vel.normalized() if vel.length() > 0.001 else nose
	# 三根箭头轻微错开，重合时也能看见红蓝两条；绿箭头始终指向鼠标准星。
	_arrow(nose, Color(1.0, 0.24, 0.10), 5.2, -0.22)
	_arrow(move, Color(0.12, 0.58, 1.0), 5.2, 0.22)
	_arrow(cursor, Color(0.28, 0.92, 0.35), 3.8, 0.0)


func _arrow(dir: Vector2, color: Color, length: float, side: float) -> void:
	var mesh := BoxMesh.new()
	mesh.size = Vector3(0.16, 0.10, length)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.emission_enabled = true
	mat.emission = color
	mi.material_override = mat
	var center := Vector3(dir.x, 2.0, dir.y) * length * 0.5
	mi.position = center + Vector3(-dir.y, 0.0, dir.x) * side
	mi.rotation.y = atan2(dir.x, dir.y)
	_vp.add_child(mi)
	_arrows.append(mi)


func _write_json() -> void:
	var data := {"phase": _phase, "nose_move_bad_frames": _legacy_bad,
		"yaw_bad_frames": _yaw_bad, "cursor_separation_frames": _cursor_separations,
		"net_bad_frames": _net_bad, "worst_velocity_error_mps": _worst_vel,
		"baseline": "机头由权威 vel_h 决定；鼠标准星不参与",
		"frames": _rows}
	var f := FileAccess.open(OUT + "bug37_%s_shot_frames.json" % _phase,
		FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(data, "\t"))
		f.close()


func _check(title: String, ok: bool, detail := "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
	print("[bug37-shots] %s %s %s" % ["OK " if ok else "BAD", title, detail])
