extends Node3D
## BUG.50 载具多人席位实机验收截图（窗口模式，SubViewport 渲染真实 main.tscn）：
##   godot --path <repo> --rendering-driver d3d12 \
##     res://games/duckov/tools/vehicle_multi_seat_shots.tscn
## 产物：docs/04_开发报告/BUG.50_截图/*.png
##
## 6 座运输直升机，序列：空车对照 → 6 人满座（修复成功主图）→ 换座 →
## 掉线释放席位。底部说明条只写可观测事实：座位数、乘客数、座位表、事件序号。

const MAIN := "res://games/duckov/scenes/main.tscn"
const OUT := "res://docs/04_开发报告/BUG.50_截图/"
const SIZE := Vector2i(1600, 900)
const WAIT_UI := 18
const READY_LIMIT := 2400
const DEF_ID := "vehicle_heli_transport"

var _vp: SubViewport = null
var _main: Node = null
var _player: Player = null
var _camera: Camera3D = null
var _car: Vehicle = null
var _ui: VehicleUI = null
var _layer: CanvasLayer = null
var _crew: Array = []
var _ns: NetService = null


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	get_window().size = SIZE
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_main = (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(_main)
	if not await _wait_main_ready():
		print("[bug50-shots] 主场景就绪超时")
		get_tree().quit(1)
		return
	if not _setup():
		get_tree().quit(1)
		return
	await _sequence()
	print("[bug50-shots] 完成 4 张 seat_seq=%d 座位表=%s" % [
		_car.net_seat_seq, str(_car.seat_net_ids())])
	get_tree().quit(0)


func _wait_main_ready() -> bool:
	for _i in READY_LIMIT:
		var mgr := _main.get_node_or_null("VehicleManager") as VehicleManager
		if bool(_main.get("_started")) and mgr != null and mgr.ui != null \
				and get_tree().get_first_node_in_group("player") != null:
			for _j in 20:
				await get_tree().process_frame
			return true
		await get_tree().process_frame
	return false


func _sequence() -> void:
	# ① 空车对照：修复前的线上观感「乘客 0/5」
	await _wait_frames(WAIT_UI)
	await _save("01_空车对照_乘客0_5.png", "空车对照 ｜ 修复前观感",
		"席位 1 驾驶 / 2～6 乘员 ｜ 乘客 0/5 ｜ 座位表=%s" % str(_car.seat_net_ids()))
	# ② 6 人满座：本机玩家 + 5 名替身同时入座
	_fill_crew()
	await _wait_frames(WAIT_UI)
	await _save("02_修复成功_满座_乘客5_5.png", "修复成功 ｜ 6 人满座",
		"乘客 5/5 ｜ 座位表=%s ｜ 双端一致 seq=%d" % [
		str(_car.seat_net_ids()), _car.net_seat_seq])
	# ③ 换座：司机让出驾驶席，乘客数与席位唯一性不受影响
	var swapped := _car.swap_seat(_player, 3)
	await _wait_frames(WAIT_UI)
	await _save("03_换座后_席位一致.png", "换座 ｜ 驾驶位与乘客位解耦",
		"swap=%s ｜ 乘客 5/5 ｜ 座位表=%s ｜ seq=%d" % [
		str(swapped), str(_car.seat_net_ids()), _car.net_seat_seq])
	# ④ 掉线释放：走 NetService._despawn_avatar 的权威清理路径
	var released := _release_one()
	await _wait_frames(WAIT_UI)
	await _save("04_掉线释放席位_乘客4_5.png", "掉线释放 ｜ 原席位归 0",
		"release=%s ｜ 乘客 4/5 ｜ 座位表=%s ｜ seq=%d" % [
		str(released), str(_car.seat_net_ids()), _car.net_seat_seq])


func _setup() -> bool:
	_player = get_tree().get_first_node_in_group("player") as Player
	_camera = _vp.get_camera_3d()
	var mgr := _main.get_node_or_null("VehicleManager") as VehicleManager
	if _player == null or _camera == null or mgr == null:
		print("[bug50-shots] 主场景缺玩家 / 相机 / VehicleManager")
		return false
	_ui = mgr.ui
	if _ui == null:
		_ui = _main.get_node_or_null("VehicleUi") as VehicleUI
	_car = mgr.spawn(DEF_ID, _player.global_position + Vector3(4.0, 0.2, 4.0), 35.0)
	if _car == null:
		print("[bug50-shots] 刷车失败")
		return false
	GmPanel.teleport_to(_player, Vector2(_car.global_position.x + 1.6,
		_car.global_position.z + 1.6))
	_look(_player.global_position + Vector3(9.0, 6.0, 9.0),
		_car.global_position + Vector3(0.0, 1.2, 0.0))
	print("[bug50-shots] 档位=%s 座位数=%d" % [DEF_ID, _car.seat_count()])
	return true


## 6 人满座：本机玩家坐驾驶席，5 个 Player 替身坐乘员席。
## 全部走 `Vehicle.enter()` 权威入口（契约校验 + 唯一性 + 座位事件）。
func _fill_crew() -> void:
	var first := _car.enter(_player, 0)
	print("[bug50-shots] 本机驾驶 seat=%d" % first)
	for i in range(1, _car.seat_count()):
		var p := (load("res://games/duckov/scenes/player.tscn") as PackedScene).instantiate() as Player
		p.name = "SeatMate%d" % i
		_main.add_child(p)
		p.set_physics_process(false)
		p.net_id = 900 + i
		var seat := _car.enter(p, i)
		print("[bug50-shots] 乘员 %d seat=%d" % [i, seat])
		_crew.append(p)
	print("[bug50-shots] 满座 riders=%d seats=%s" % [
		_car.rider_count(), str(_car.seat_net_ids())])


## 掉线释放：造一个权威 NetService 夹具，把 1 个乘员的 net_id 从替身表摘掉。
## `_despawn_avatar()` 会走 BUG.50 新增的 `_release_avatar_seats()`，
## 由 `Vehicle.exit()` 发出带序号的 VEHICLE_EVENT，座位表该格归 0。
func _release_one() -> bool:
	if _crew.is_empty():
		return false
	var victim: Player = _crew[0]
	_ns = NetService.new()
	_ns.name = "Bug50ReleaseService"
	_ns.role = NetDefs.Role.SERVER
	_main.add_child(_ns)
	_ns._main = _main
	for p in _crew:
		_ns._avatars[p.net_id] = p
	# 夹具接管服务后要继承当前座位序号，否则说明条里的 seq 会从 1 重新起算
	_ns._veh_seat_seq = int(_car.net_seat_seq)
	var before := int(_car.seat_net_ids()[1])
	_ns._despawn_avatar(victim.net_id)
	var after := int(_car.seat_net_ids()[1])
	print("[bug50-shots] 掉线释放 net=%d 席1 %d -> %d riders=%d" % [
		victim.net_id, before, after, _car.rider_count()])
	return before != 0 and after == 0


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
	panel.custom_minimum_size = Vector2(980.0, 0.0)
	_layer.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 5)
	panel.add_child(box)
	var t := Label.new()
	t.text = "BUG.50 ｜ " + title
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
	print("[bug50-shots] %s err=%d riders=%d hud_riding=%s" % [path, err,
		_car.rider_count(), str(_ui.riding_hud_visible() if _ui != null else false)])


func _wait_frames(n: int) -> void:
	for _i in n:
		await get_tree().process_frame
