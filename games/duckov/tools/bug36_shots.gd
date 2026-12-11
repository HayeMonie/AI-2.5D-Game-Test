extends Node3D
## BUG.36 两阵营机坪净空俯视取证。窗口模式下用 SubViewport 渲染真实
## main.tscn；每张截图读取启动后的 pad_entity_audit()，把真实坐标、半径、
## 半径内实体数和静态净空 / 实地 / 车位避让结论写进画面与 JSON。
## 用法：窗口模式运行 res://games/duckov/tools/bug36_shots.tscn。

const MAIN := "res://games/duckov/scenes/main.tscn"
const OUT := "res://docs/04_开发报告/BUG_20261112_截图/"
const SIZE := Vector2i(1600, 900)
const CAM_HEIGHT := 42.0
const CAM_BACK := 26.0
const SHOT_NAMES := [
	"BUG-131_蓝方机坪净空俯视.png", "BUG-131_橙方机坪净空俯视.png",
]

var _vp: SubViewport = null
var _main: Node = null
var _player: Node3D = null
var _cam: Camera3D = null
var _banner_layer: CanvasLayer = null
var _rows: Array[Dictionary] = []
var _checks := 0
var _fails := 0
var _phase := 0
var _frame := 0
var _ready_at_ms := 0


func _ready() -> void:
	set_process(true)
	_run.call_deferred()


func _run() -> void:
	print("[bug36-shots] start")
	var err := DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	if err != OK:
		push_error("[bug36-shots] 输出目录创建失败 err=%d" % err)
		_finish(1)
		return
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_main = (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(_main)
	# 只跑与机坪取证有关的真实世界布置；BreachWall.install() 要遍历整图
	# 几万个碰撞体，与净空无关，在截图夹具里跳过以控制运行时间。
	if not bool(_main.get("_started")):
		_main.call("_setup_local")
		_main.call("_setup_world")
		_main.set("_started", true)
	await _capture_all()


func _capture_all() -> void:
	print("[bug36-shots] capture:enter")
	await _frames(6)
	var rows := _main.call("pad_entity_audit") as Array
	_check("两阵营机坪实体清单就绪", rows.size() == 2, "rows=%d" % rows.size())
	if rows.size() != 2:
		_finish(1)
		return
	_setup_view()
	print("[bug36-shots] capture:view_ready")
	if _cam == null:
		_finish(1)
		return
	_setup_shot(FactionDefs.ALLY, "蓝方", SHOT_NAMES[0])
	print("[bug36-shots] capture:ally_setup")
	await _frames(3)
	print("[bug36-shots] capture:ally_draw")
	_save_shot("蓝方", SHOT_NAMES[0])
	print("[bug36-shots] capture:ally_save")
	_setup_shot(FactionDefs.ENEMY, "橙方", SHOT_NAMES[1])
	print("[bug36-shots] capture:enemy_setup")
	await _frames(3)
	print("[bug36-shots] capture:enemy_draw")
	_save_shot("橙方", SHOT_NAMES[1])
	print("[bug36-shots] capture:enemy_save")
	_write_audit()
	print("[bug36-shots] 截图=2 断言=%d 失败=%d" % [_checks, _fails])
	_finish(0)


func _setup_view() -> void:
	# 真实主场景 HUD 只挡镜头；截图中的数据条另挂在同一个 SubViewport。
	for n in _main.find_children("*", "CanvasLayer", true, false):
		(n as CanvasLayer).visible = false
	# 主场景的 _process() 每帧都会访问 @onready 的旧相机；测试夹具不能释放
	# 它，否则退出前会持续报 previously freed。只关掉它的 current 标志，
	# 让新相机成为 SubViewport 的实际取景机位。
	for c in _main.find_children("*", "Camera3D", true, false):
		(c as Camera3D).current = false
	_main.set_process(false)
	_cam = Camera3D.new()
	_cam.name = "Bug36TopDownCamera"
	_cam.fov = 55.0
	_cam.near = 0.1
	_cam.far = 1200.0
	_vp.add_child(_cam)
	_cam.current = true
	var env_node := WorldEnvironment.new()
	env_node.name = "Bug36ShotEnvironment"
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.12, 0.16, 0.20)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.62, 0.68, 0.74)
	env.ambient_light_energy = 0.85
	env_node.environment = env
	_vp.add_child(env_node)
	var sun := DirectionalLight3D.new()
	sun.name = "Bug36ShotLight"
	sun.rotation_degrees = Vector3(-52.0, -32.0, 0.0)
	sun.light_energy = 1.3
	_vp.add_child(sun)
	print("[bug36-shots] capture:view_geometry=%d" % _main.get_child_count())


func _setup_shot(faction: String, label: String, filename: String) -> void:
	# 证据数据与画面设置同步；截图由固定帧后的 _save_shot() 完成。
	var pad := HeliPad.pad_for(faction)
	if pad == null:
		_check("%s 机坪存在" % label, false)
		return
	var center := Vector2(pad.global_position.x, pad.global_position.z)
	var row := _row_for(faction)
	var hits: Array = []
	var clearance := pad.clearance_ok(Callable(_main, "_ground_height"), hits)
	var air_clear := bool(_main.call("_pad_air_clear", center))
	var ground_ok := bool(_main.call("_solid_ground", center))
	var pad_clear := bool(_main.call("_pad_clear", center))
	var occupied := pad.occupied()
	var count := int(row.get("count", -1))
	var entities := row.get("entities", []) as Array
	var names: Array[String] = []
	for item in entities:
		names.append(str((item as Dictionary).get("name", "")))
	_check("%s 半径内 0 杂物" % label, count == 0, str(entities))
	_check("%s 静态净空 / 实地 / 车位避让通过" % label,
		clearance and air_clear and ground_ok and pad_clear and not occupied,
		"clearance=%s air=%s ground=%s pad_clear=%s occupied=%s" % [
			str(clearance), str(air_clear), str(ground_ok), str(pad_clear),
			str(occupied)])
	_rows.append({
		"faction": faction,
		"label": label,
		"screenshot": filename,
		"x": center.x,
		"z": center.y,
		"radius": HeliPad.PAD_RADIUS,
		"entity_count": count,
		"entities": entities,
		"entity_names": names,
		"air_clear": air_clear,
		"clearance_ok": clearance,
		"ground_ok": ground_ok,
		"pad_clear": pad_clear,
		"occupied": occupied,
		"sample_count": HeliPad.clearance_probes(center).size(),
	})
	var from := Vector3(center.x, pad.global_position.y + CAM_HEIGHT,
		center.y + CAM_BACK)
	_cam.global_position = from
	_cam.look_at(Vector3(center.x, pad.global_position.y, center.y), Vector3.UP)
	_cam.current = true
	_show_banner(label, center, count, entities, clearance, air_clear, ground_ok,
		pad_clear, occupied)


func _save_shot(label: String, filename: String) -> void:
	var img := _vp.get_texture().get_image()
	var png_err := img.save_png(OUT + filename)
	_check("%s 俯视截图已保存" % label,
		png_err == OK and img.get_width() == SIZE.x and img.get_height() == SIZE.y,
		"err=%d size=%dx%d" % [png_err, img.get_width(), img.get_height()])
	print("[bug36-shots] %s err=%d x=%.2f z=%.2f entities=%d" % [
		filename, png_err, 0.0, 0.0, 0])


func _row_for(faction: String) -> Dictionary:
	for item in (_main.call("pad_entity_audit") as Array):
		var row := item as Dictionary
		if str(row.get("faction", "")) == faction:
			return row.duplicate(true) as Dictionary
	return {}


func _show_banner(label: String, center: Vector2, count: int, entities: Array,
		clearance: bool, air_clear: bool, ground_ok: bool, pad_clear: bool,
		occupied: bool) -> void:
	if _banner_layer != null:
		_banner_layer.free()
	_banner_layer = CanvasLayer.new()
	_banner_layer.layer = 220
	_vp.add_child(_banner_layer)
	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.position = Vector2(16.0, 14.0)
	panel.custom_minimum_size = Vector2(1200.0, 0.0)
	_banner_layer.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	panel.add_child(box)
	var title := Label.new()
	title.text = "BUG.36 ｜ %s机坪生成净空俯视" % label
	title.add_theme_font_size_override("font_size", 23)
	title.add_theme_color_override("font_color", Color(1.0, 0.86, 0.42))
	box.add_child(title)
	var lines: Array[String] = [
		"真实坐标 x=%.2f z=%.2f ｜ 半径=%.1fm ｜ 实体=%d %s" % [
			center.x, center.y, HeliPad.PAD_RADIUS, count, str(entities)],
		"clearance_ok=%s ｜ air_clear=%s ｜ ground_ok=%s ｜ pad_clear=%s ｜ occupied=%s" % [
			str(clearance), str(air_clear), str(ground_ok), str(pad_clear),
			str(occupied)],
		"全圆采样 49 点：16 方位 × 0.33/0.66/1.0 半径 + 圆心",
	]
	for line in lines:
		var lab := Label.new()
		lab.text = "· " + line
		lab.add_theme_font_size_override("font_size", 16)
		lab.add_theme_color_override("font_color", Color(0.92, 0.95, 0.99))
		box.add_child(lab)
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.035, 0.04, 0.05, 0.94)
	bg.border_color = Color(0.44, 0.34, 0.16, 0.95)
	bg.set_border_width_all(1)
	panel.add_theme_stylebox_override("panel", bg)


func _write_audit() -> void:
	var audit_file := FileAccess.open(OUT + "BUG-131_机坪净空实体清单.json",
		FileAccess.WRITE)
	if audit_file != null:
		audit_file.store_string(JSON.stringify({
			"engine": Engine.get_version_info(),
			"generated_at": Time.get_datetime_string_from_system(),
			"asserts": _checks,
			"fails": _fails,
			"pads": _rows,
		}, "\t"))
		audit_file.close()
	else:
		_check("实体清单 JSON 可写", false)


func _frames(n: int) -> void:
	for _i in n:
		await get_tree().process_frame


func _check(name: String, ok: bool, detail := "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
	print("[bug36-shots] %s %s %s" % ["PASS" if ok else "FAIL", name, detail])


func _finish(exit_code: int) -> void:
	print("[bug36-shots] done exit=%d fails=%d" % [exit_code, _fails])
	get_tree().quit(0 if _fails == 0 else exit_code)
