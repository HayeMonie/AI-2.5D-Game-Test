extends "res://games/duckov/tools/bug30r_shots.gd"
## 后备箱布局回归（验收 V-01 / V-02 / V-03）：真实 main.tscn + 真实 VehicleUI，
## 三种视口各打开一次后备箱，断言面板尺寸公式与"不出血"，并各留一张截图。
## 需要真实渲染驱动；--headless 下取不到 SubViewport 纹理。
## 命令：godot --path <repo> --rendering-driver d3d12 --resolution 1080x675
##        res://games/duckov/tools/trunk_layout_shots.tscn
## 输出：user://trunk_layout_shots/，不写项目目录。

const SIZES := [Vector2i(960, 540), Vector2i(1080, 675), Vector2i(1600, 900)]
const SHOT_DIR := "user://trunk_layout_shots"


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(SHOT_DIR))
	_vp = SubViewport.new()
	_vp.size = Vector2i(1080, 675)
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_main = (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(_main)
	await _frames(WARMUP)
	_player = get_tree().get_first_node_in_group("player") as Player
	_ui = _main.get_node_or_null("VehicleUi") as VehicleUI
	if _player == null or _ui == null:
		print("[trunk-layout] FAIL main.tscn not ready")
		get_tree().quit(1)
		return
	_v = _spawn_vehicle()
	_stock_ammo()
	_close_panels()
	_hide_game_ui(true)
	_ui.visible = true
	_show_canvas_of(_ui)
	for s in SIZES:
		await _shot_at(s as Vector2i)
	print("[trunk-layout] 完成 %d 张 失败=%d" % [SIZES.size(), _failures])
	get_tree().quit(1 if _failures > 0 else 0)


func _shot_at(s: Vector2i) -> void:
	_vp.size = s
	_ui.open_trunk(_v)
	await _frames(FRAMES)
	var panel := _ui.get("_trunk_panel") as Control
	var r := panel.get_global_rect()
	var inside := r.position.x >= 0.0 and r.position.y >= 0.0 \
		and r.end.x <= float(s.x) and r.end.y <= float(s.y)
	var want_w := minf(880.0, float(s.x) - 64.0)
	var want_h := minf(560.0, float(s.y) - 64.0)
	var fit := absf(r.size.x - want_w) <= 1.0 and absf(r.size.y - want_h) <= 1.0
	print("[trunk-layout] viewport=%dx%d panel=(%.0f,%.0f %.0fx%.0f) want=%.0fx%.0f inside=%s fit=%s" % [
		s.x, s.y, r.position.x, r.position.y, r.size.x, r.size.y,
		want_w, want_h, str(inside), str(fit)])
	if not inside or not fit:
		_failures += 1
	var tex := _vp.get_texture()
	var img := tex.get_image() if tex != null else null
	if img == null:
		print("[trunk-layout] FAIL 取不到 SubViewport 纹理；去掉 --headless 并指定 --rendering-driver")
		_failures += 1
		_ui.close_trunk()
		return
	var p := ProjectSettings.globalize_path("%s/%dx%d.png" % [SHOT_DIR, s.x, s.y])
	var err := img.save_png(p)
	print("[trunk-layout] shot=%s err=%d" % [p, err])
	if err != OK:
		_failures += 1
	_ui.close_trunk()
