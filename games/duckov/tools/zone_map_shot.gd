extends Node3D
## 四层同心分区 + 两颗阵营安全区的大地图肉眼验收。
## 不碰 main.tscn（它正在被别的改动折腾），只把 player.tscn + map_ui.tscn
## 放进离屏视口，自己把世界分区表灌进 `ZoneMap`、把 `faction.tres` 灌进
## `FactionDefs`，然后按 M 开大地图截两张：
##   _zone_map_big.png   开图默认 2.0 倍（贴着出生点/己方安全区）
##   _zone_map_all.png   滚轮缩到 1.0 倍（整张世界，四层同心环全在画面里）
## 用法：godot --path D:\GodotProject\warducks res://games/duckov/tools/zone_map_shot.tscn

const PLAYER_SCENE := "res://games/duckov/scenes/player.tscn"
const MAP_SCENE := "res://games/duckov/scenes/map_ui.tscn"
const LM_SCRIPT := "res://games/duckov/scripts/world/zone_landmarks.gd"
const WORLD_ZONES := "res://games/duckov/data/rust_zones_world.tres"
const SIZE := Vector2i(1280, 720)
const WARMUP := 20
## 每步之间等几帧：开图/缩放都是靠 `queue_redraw`，得让视口真的吐一帧出来。
const SETTLE := 4

var _vp: SubViewport = null
var _panel: MapHud = null
var _player: Player = null


func _ready() -> void:
	# 大地图画什么，全看这两张表：分区表 + 阵营表。main.gd 是靠场景属性
	# `zone_layout` 灌的，这里没有 main，就手动灌同一份，别让工具画空图。
	ZoneMap.load_from(WORLD_ZONES)
	FactionDefs.reload()
	print("[zshot] zones=%s spawn=%s ally=%s enemy=%s" % [
		str(ZoneMap.ids()), str(ZoneMap.spawn()),
		str(FactionDefs.safe_circle(FactionDefs.ALLY)),
		str(FactionDefs.safe_circle(FactionDefs.ENEMY))])

	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)

	_player = (load(PLAYER_SCENE) as PackedScene).instantiate() as Player
	_player.global_position = ZoneMap.spawn()
	_vp.add_child(_player)

	# 地标：大地图上那四个形状就是它们。这里没有 main.gd，手动建一遍，
	# 否则截出来的图只有分区环、没有地标图标和图例。
	var lm: Node3D = (load(LM_SCRIPT) as GDScript).new() as Node3D
	lm.name = "ZoneLandmarks"
	lm.set("ground_fn", Callable(self, "_flat_ground"))
	_vp.add_child(lm)
	lm.call("build")
	print("[zshot] landmarks=%s" % str(lm.call("landmark_count")))

	var ui := (load(MAP_SCENE) as PackedScene).instantiate()
	_vp.add_child(ui)
	_panel = ui.get_node("Panel") as MapHud
	_panel.setup(_player)
	_run()


## 全程一条协程走完。别挪回 `_process`：`await` 只挂起那一次调用，下一帧
## `_process` 照样被重新进入，几个 step 会挤在同一帧里互相踩（map_test2 那套
## 写法在离屏视口下就是这么丢帧的）。
func _run() -> void:
	await _wait(WARMUP)
	_report("mini")
	_push_key(KEY_M)
	await _wait(SETTLE)
	_report("big")
	_save("res://games/duckov/tools/_zone_map_big.png")
	for _i in 3:
		_push_wheel(Vector2(640.0, 360.0), MOUSE_BUTTON_WHEEL_DOWN)
	await _wait(SETTLE)
	_report("all")
	_save("res://games/duckov/tools/_zone_map_all.png")
	get_tree().quit(0)


func _report(tag: String) -> void:
	print("[zshot] %s: open=%s zoom=%.3f pan=%s" % [
		tag, str(_panel.is_open), _panel._zoom, str(_panel._pan)])


func _push_key(keycode: int) -> void:
	var down := InputEventKey.new()
	down.keycode = keycode
	down.physical_keycode = keycode
	down.pressed = true
	_vp.push_input(down)
	var up := InputEventKey.new()
	up.keycode = keycode
	up.physical_keycode = keycode
	up.pressed = false
	_vp.push_input(up)


func _push_wheel(at: Vector2, button: int) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = button
	ev.pressed = true
	ev.position = at
	ev.global_position = at
	_vp.push_input(ev)


func _save(path: String) -> void:
	var img := _vp.get_texture().get_image()
	print("[zshot] %s err=%d" % [path, img.save_png(path)])


## 离屏视口里没有地形，地标按 y=0 落地就行。
func _flat_ground(_p: Vector3) -> float:
	return 0.0


func _wait(n: int) -> void:
	for _i in n:
		# 用 scene tree 的帧信号，不用 `RenderingServer.frame_post_draw`：
		# 无头视口不一定吐 draw 信号，那个 await 会永远挂住。
		await get_tree().process_frame
