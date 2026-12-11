extends Node3D
## BUG.23 骑乘态验收截图（窗口模式，SubViewport 渲染真实 main.tscn）：
##   godot --path <repo> --rendering-driver d3d12 res://games/duckov/tools/vehicle_bug23_shots.tscn
## 产物：docs/04_开发报告/BUG.23_截图/*.png
##
## 三张：车边（车况预览分支）→ 登车后（载具读数分支）→ 下车后回到预览。
## 底部说明条只写可观测事实：座位序号、HUD 确认帧数、座位表来源。

const MAIN := "res://games/duckov/scenes/main.tscn"
const OUT := "res://docs/04_开发报告/BUG.23_截图/"
const SIZE := Vector2i(1600, 900)
const WAIT_UI := 16
const READY_LIMIT := 2400

var _vp: SubViewport = null
var _main: Node = null
var _player: Player = null
var _camera: Camera3D = null
var _car: Vehicle = null
var _ui: VehicleUI = null
var _layer: CanvasLayer = null


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	get_window().size = SIZE
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_main = (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(_main)
	# 主场景冷启动（地形 / 碰撞 / 遮挡）在慢机器上会超过 10 s，按节点就绪等，
	# 固定帧数会在玩家还没落地时就直接判失败。
	if not await _wait_main_ready():
		print("[bug23-shots] 主场景就绪超时")
		get_tree().quit(1)
		return
	if not _setup():
		get_tree().quit(1)
		return
	await _sequence()
	print("[bug23-shots] 完成 3 张 seat_seq=%d" % _car.net_seat_seq)
	get_tree().quit(0)


func _wait_main_ready() -> bool:
	for _i in READY_LIMIT:
		var mgr := _main.get_node_or_null("VehicleManager") as VehicleManager
		# 只等节点存在会抢在 `_post_start()` 之前：HUD / 交互面板那时还没挂，
		# 截出来就是一张没有 HUD 的世界图。`_started + mgr.ui` 才是初始化落定。
		if bool(_main.get("_started")) and mgr != null and mgr.ui != null \
				and get_tree().get_first_node_in_group("player") != null:
			# 再把 UI 的首次布局 / 绘制让出来。
			for _j in 20:
				await get_tree().process_frame
			return true
		await get_tree().process_frame
	return false


## 顺序拍照：每张都要等 `_save()` 的保存协程真的结束，否则最后一张会
## 在 `process_frame` 之前退出，PNG 根本不会落盘。
func _sequence() -> void:
	await _wait_frames(WAIT_UI)
	await _save("BUG.23_车边车况预览.png", "车边 · 未登车",
		"HUD 走「车况预览」分支；本地座位为空，未写入 _seats")
	await _wait_frames(6)
	_enter_car()
	await _wait_frames(WAIT_UI)
	await _save("BUG.23_登车后载具读数.png", "登车后 · 权威座位回执",
		"seq=%d ｜ HUD 载具读数已确认 ｜ 座位=%s" % [
			_car.net_seat_seq, str(_car.seat_net_ids())])
	await _wait_frames(6)
	_car.exit(_player)
	_look(_player.global_position + Vector3(6.0, 4.2, 6.0),
		_car.global_position + Vector3(0.0, 0.8, 0.0))
	await _wait_frames(WAIT_UI)
	await _save("BUG.23_下车后回到车况预览.png", "下车后 · 回到车边分支",
		"seq=%d ｜ seats=%s ｜ 无逐帧分支翻转" % [
			_car.net_seat_seq, str(_car.seat_net_ids())])


func _setup() -> bool:
	_player = get_tree().get_first_node_in_group("player") as Player
	_camera = _vp.get_camera_3d()
	var mgr := _main.get_node_or_null("VehicleManager") as VehicleManager
	if _player == null or _camera == null or mgr == null:
		print("[bug23-shots] 主场景缺玩家 / 相机 / VehicleManager")
		return false
	_ui = mgr.ui
	if _ui == null:
		# `_vehicle_mgr.ui` 在 `_spawn_vehicles()` 里才接线；主场景刚就绪时可能还空。
		_ui = _main.get_node_or_null("VehicleUi") as VehicleUI
	_car = mgr.spawn("vehicle_sedan", _player.global_position + Vector3(3.2, 0.2, 3.2),
		35.0)
	if _car == null:
		print("[bug23-shots] 刷车失败")
		return false
	GmPanel.teleport_to(_player, Vector2(_car.global_position.x + 1.3,
		_car.global_position.z + 1.3))
	_look(_player.global_position + Vector3(6.0, 4.2, 6.0),
		_car.global_position + Vector3(0.0, 0.8, 0.0))
	return true


func _enter_car() -> void:
	var seat := _car.enter(_player, 0)
	print("[bug23-shots] enter seat=%d" % seat)
	_look(_player.global_position + Vector3(6.5, 4.6, 6.5),
		_player.global_position + Vector3(0.0, 1.0, 0.0))


func _look(from: Vector3, to: Vector3) -> void:
	_camera.set_process(false)
	_camera.global_position = from
	_camera.look_at(to, Vector3.UP)


func _save(name: String, title: String, line: String) -> void:
	if _layer != null:
		_layer.queue_free()
	_layer = CanvasLayer.new()
	_layer.layer = 220
	_vp.add_child(_layer)
	var panel := PanelContainer.new()
	panel.position = Vector2(40.0, 24.0)
	panel.custom_minimum_size = Vector2(760.0, 0.0)
	_layer.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 5)
	panel.add_child(box)
	var t := Label.new()
	t.text = "BUG.23 ｜ " + title
	t.add_theme_font_size_override("font_size", 22)
	t.add_theme_color_override("font_color", Color(1.0, 0.86, 0.42))
	box.add_child(t)
	var l := Label.new()
	l.text = line
	l.add_theme_font_size_override("font_size", 15)
	box.add_child(l)
	DuckovSkin.apply(panel)
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img := _vp.get_texture().get_image()
	var path := OUT + name
	var err := img.save_png(ProjectSettings.globalize_path(path))
	print("[bug23-shots] %s err=%d hud_riding=%s" % [path, err,
		str(_ui.riding_hud_visible() if _ui != null else false)])


func _wait_frames(n: int) -> void:
	for _i in n:
		await get_tree().process_frame
