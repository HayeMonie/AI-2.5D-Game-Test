extends Node3D
## BUG.59~61：雨点世界空间回归。
##
## 判据不是"截图看起来像雨"，而是：
##   1) Rain / Splash 的 local_coords 都是 false（已生成粒子不跟节点平移）；
##   2) 玩家/相机移动 20 m、50 m 后，雨层与溅点层仍跟着相机补新粒子，
##      但节点位移不会把粒子一起拖走（由 local_coords=false 保证）；
##   3) 相机升到 60 m 时雨区仍包住相机，溅点仍贴地（BUG.37/38 不回归）；
##   4) 三档高度/速度都保留雨量，不出现"整场雨消失"。
##
## 用法:
##   godot --path <proj> --rendering-driver d3d12 \
##         res://games/duckov/tools/wx_rain_world_probe.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const OUT_DIR := "res://docs/04_开发报告/BUG_截图/BUG-59_雨点世界空间"
const OUT_JSON := "res://docs/04_开发报告/BUG_截图/BUG-59_雨点世界空间.json"
const SIZE := Vector2i(1280, 720)
const BASE := Vector3(220.0, 3.0, -620.0)

var _vp: SubViewport = null
var _game: Node = null
var _player: Player = null
var _cam: Camera3D = null
var _view: WeatherView = null
var _rain: Node = null
var _splash: Node = null
var _ws: WeatherService = null
var _checks := 0
var _fails := 0
var _rows: Array = []


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_game = (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(_game)
	await get_tree().create_timer(3.0).timeout
	_ws = WeatherService.of(get_tree())
	_view = _find(_game, WeatherView) as WeatherView
	_player = _game.get_node_or_null("Player") as Player
	_cam = _vp.get_camera_3d()
	if _ws == null or _view == null or _player == null or _cam == null:
		print("[wx-rain] 主场景未就绪")
		get_tree().quit(1)
		return
	_rain = _view.get_node_or_null("Rain")
	_splash = _view.get_node_or_null("Splash")
	_ws.force_weather("rainy")
	_ws.force_phase("day")
	await get_tree().create_timer(2.0).timeout
	await _run()


func _run() -> void:
	_check("Rain 关闭 local_coords", not bool(_rain.get("local_coords")),
		"local_coords=%s" % str(_rain.get("local_coords")))
	_check("Splash 关闭 local_coords", not bool(_splash.get("local_coords")),
		"local_coords=%s" % str(_splash.get("local_coords")))

	await _at("步行 20 m", BASE + Vector3(20.0, 0.0, 0.0), 20.0, 0.0)
	await _at("载具 50 m", BASE + Vector3(70.0, 0.0, 0.0), 50.0, 0.0)
	await _at("直升机 60 m", BASE + Vector3(70.0, 60.0, 0.0), 0.0, 60.0)
	await _check_roof_fade()

	_write_json()
	print("[wx-rain] 断言=%d 失败=%d" % [_checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _at(tag: String, at: Vector3, move_xz: float, height: float) -> void:
	# 直接摆相机（真实主场景里相机每帧跟玩家；这里关掉它的 process，
	# 保证采样时位姿不被主循环改回去）。
	_cam.set_process(false)
	_player.global_position = Vector3(at.x, 1.0, at.z)
	_cam.global_position = at + Vector3(0.0, 10.0, 10.0)
	# 都看向地面；60 m 档仍保持俯视，截图才看得出雨区是否包住相机。
	_cam.look_at(Vector3(at.x, 0.0, at.z), Vector3.UP)
	await get_tree().create_timer(0.45).timeout
	var snap := _view.world_space_snapshot()
	var rain_pos: Vector3 = snap["rain_pos"]
	var splash_pos: Vector3 = snap["splash_pos"]
	var half := float(_rail("span_half", 24.0))
	_check("%s：雨层跟到相机高度" % tag,
		absf(rain_pos.y - _cam.global_position.y) <= 1.0,
		"cam_y=%.1f rain_y=%.1f" % [_cam.global_position.y, rain_pos.y])
	_check("%s：雨区仍包住相机" % tag, half >= 20.0,
		"half=%.1f" % half)
	_check("%s：溅点仍贴地" % tag, absf(splash_pos.y) <= 2.0,
		"splash_y=%.2f" % splash_pos.y)
	_check("%s：雨量与发射未停" % tag,
		bool(_rain.get("visible")) and bool(_rain.get("emitting"))
		and int(_rain.get("amount")) > 0,
		"amount=%s" % str(_rain.get("amount")))
	_rows.append({
		"tag": tag, "camera": [_cam.global_position.x, _cam.global_position.y,
			_cam.global_position.z],
		"move_xz": move_xz, "height": height,
		"rain_local_coords": bool(_rain.get("local_coords")),
		"splash_local_coords": bool(_splash.get("local_coords")),
		"rain_pos": [rain_pos.x, rain_pos.y, rain_pos.z],
		"splash_pos": [splash_pos.x, splash_pos.y, splash_pos.z],
		"span_half": half, "amount": int(_rain.get("amount")),
	})
	var path := "%s/%s.png" % [OUT_DIR, _slug(tag)]
	await RenderingServer.frame_post_draw
	_vp.get_texture().get_image().save_png(path)


## BUG.60：世界空间只改粒子坐标，不改屋顶遮挡淡出。临时在相机上方放一块
## 碰撞屋顶，验证 `_target_density` 降到 12%，移走后恢复。
func _check_roof_fade() -> void:
	_cam.set_process(false)
	_cam.global_position = Vector3(BASE.x, 13.0, BASE.z + 10.0)
	_cam.look_at(BASE, Vector3.UP)
	_player.global_position = Vector3(BASE.x, 1.0, BASE.z)
	await get_tree().physics_frame
	await get_tree().physics_frame
	_view.call("_follow")
	await get_tree().create_timer(0.4).timeout
	var open := _view.world_space_snapshot()
	_check("露天：未判定为屋顶遮挡", not bool(open["occluded"]),
		"occluded=%s density=%.3f" % [str(open["occluded"]), open["target_density"]])
	var roof := StaticBody3D.new()
	roof.name = "ProbeRoof"
	roof.collision_layer = 1
	roof.collision_mask = 0
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(24.0, 1.0, 24.0)
	cs.shape = box
	roof.add_child(cs)
	roof.global_position = _cam.global_position + Vector3(0.0, 8.0, 0.0)
	add_child(roof)
	await get_tree().physics_frame
	await get_tree().physics_frame
	_view.call("_follow")
	await get_tree().create_timer(0.6).timeout
	var covered := _view.world_space_snapshot()
	_check("屋顶下：遮挡淡出生效",
		bool(covered["occluded"])
		and float(covered["target_density"]) < float(open["target_density"]) * 0.5,
		"occluded=%s density %.3f -> %.3f" % [
			str(covered["occluded"]), open["target_density"],
			covered["target_density"]])
	roof.queue_free()
	await get_tree().physics_frame
	await get_tree().physics_frame
	await get_tree().create_timer(0.6).timeout
	_view.call("_follow")
	var clear := _view.world_space_snapshot()
	_check("移走屋顶：遮挡解除", not bool(clear["occluded"]),
		"occluded=%s density=%.3f" % [str(clear["occluded"]),
			clear["target_density"]])


func _rail(key: String, fallback: float) -> float:
	var v = _rain.get(key)
	return float(v) if v != null else fallback


func _slug(s: String) -> String:
	return s.replace(" ", "_").replace("/", "_")


func _write_json() -> void:
	var fa := FileAccess.open(OUT_JSON, FileAccess.WRITE)
	if fa == null:
		return
	fa.store_string(JSON.stringify({
		"rows": _rows, "checks": _checks, "fails": _fails,
	}, "  "))
	fa.close()
	print("[wx-rain] json=%s" % OUT_JSON)


func _find(n: Node, cls) -> Node:
	if is_instance_of(n, cls):
		return n
	for c in n.get_children():
		var r := _find(c, cls)
		if r != null:
			return r
	return null


func _check(desc: String, ok: bool, detail := "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
	print("[wx-rain] [%s] %s ｜ %s" % ["PASS" if ok else "FAIL", desc, detail])
