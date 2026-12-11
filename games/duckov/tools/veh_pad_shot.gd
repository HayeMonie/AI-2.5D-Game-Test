extends Node3D
## V-56 ｜ 机坪 / 卸载点的肉眼验收截图（row 40 的机坪实体 + row 42 的卸载门禁）。
##
## 三张：
##   机坪_蓝队安全区      站在蓝队安全区里看整块机坪
##   直升机停在机坪上     直升机停在机坪圆心（机坪 = 生成点）
##   野外卸载被拒         野外接地的直升机 + HUD 拒绝卸载的提示
## 出图落在 `games/duckov/tools/_veh_pad_*.png`（`docs/` 那个目录在本机的 ACL
## 下连引擎也写不进去，报告里改成按相对路径引用这三张）。
## 出图前把天气钉成晴天白天、把教学弹窗跳掉 —— 验收看的是机坪，
## 不是雨丝和引导文案（雨 / 雾的验收在 SYS.9 那边）。
## 无头跑不出画面，必须带渲染驱动：
##   godot --rendering-driver d3d12 --path <proj> --resolution 1280x720 \
##         res://games/duckov/tools/veh_pad_shot.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const SIZE := Vector2i(1280, 720)
## main 起世界要几帧（车 / 地标 / 安全区都是延迟摆的）
const WARMUP := 150
const HELI := "vehicle_heli_transport"
const OUT_DIR := "res://games/duckov/tools/"

var _vp: SubViewport = null
var _game: Node = null
var _player: Player = null
var _vm: VehicleManager = null
var _pad: HeliPad = null
var _frames := 0
var _step := 0
var _done := false
var _busy := false


func _ready() -> void:
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_game = (load(MAIN) as PackedScene).instantiate()
	_vp.add_child(_game)
	_player = _game.get_node("Player") as Player
	_vm = _game.get_node("VehicleManager") as VehicleManager


func _process(_delta: float) -> void:
	_frames += 1
	if _frames < WARMUP or _done or _busy:
		return
	_busy = true
	if _step == 0:
		await _calm_down()
		await _shot_pad()
	elif _step == 1:
		await _shot_heli()
	elif _step == 2:
		await _shot_block()
	if _step >= 2:
		_done = true
	_step += 1
	_busy = false
	if _done:
		get_tree().quit(0)


## 钉天气（晴 / 白天）+ 跳掉教学弹窗
func _calm_down() -> void:
	var ws := WeatherService.of(_game.get_tree())
	if ws != null:
		ws.force_weather("sunny")
		ws.force_phase("day")
	var tut := _game.get_node_or_null("TutorialManager")
	if tut != null:
		for _i in 40:
			if not bool(tut.call("is_running")):
				break
			tut.call("skip_current")
	# 天气是逐帧平滑过去的（速率 dt×5），两帧看不出变化；教学弹窗也是下一帧才收
	await _wait(120)


## 蓝队安全区里那块机坪：站远一点，让整块进画面
func _shot_pad() -> void:
	var c := FactionDefs.safe_circle(FactionDefs.ALLY)
	_pad = HeliPad.nearest(Vector3(float(c.get("x", 0.0)), 0.0, float(c.get("z", 0.0))))
	if _pad == null:
		print("[pad-shot] 场景里没有机坪")
		return
	print("[pad-shot] pad at %s faction=%s" % [str(_pad.global_position), _pad.faction])
	_stand(_pad.global_position + Vector3(14.0, 1.0, 14.0))
	_save(OUT_DIR + "_veh_pad_01_overview.png")


## 机坪是直升机的生成点：刷一台落在圆心，验证它确实站在坪上
func _shot_heli() -> void:
	if _pad == null:
		return
	print("[pad-shot] 刷车前坪上停着 %d 台 %s" % [_pad.parked().size(),
		str(_pad.parked().map(func(n: Node) -> String: return n.name))])
	var v := _vm.spawn(HELI, _pad.spawn_point(), 0.0)
	if v == null:
		print("[pad-shot] 刷直升机失败")
		return
	_stand(_pad.global_position + Vector3(12.0, 1.0, 12.0))
	print("[pad-shot] heli %s 距坪心 %.2f m alt=%.2f on_pad=%s 卸载点=%s" % [
		str(v.global_position), _pad.distance_to(v.global_position), v.altitude(),
		str(HeliPad.on_pad(v.global_position)),
		VehicleMedevac.unload_spot_reason(v)])
	_save(OUT_DIR + "_veh_pad_02_heli.png")


## 野外（安全区外、机坪外）接地：卸载门禁挡住，HUD 给出同一条文案
func _shot_block() -> void:
	# 野外也要站得住：全图地面只覆盖约 11%，逐个候选点打射线找一块实地，
	# 并且必须真的在安全区 / 机坪之外，否则门禁不会响。
	var far := Vector3.ZERO
	if _pad != null:
		for o in [Vector2(0.0, 260.0), Vector2(220.0, 160.0), Vector2(-200.0, -180.0),
				Vector2(160.0, -220.0), Vector2(-240.0, 120.0)]:
			var p := _pad.global_position + Vector3(o.x, 0.0, o.y)
			if RaidZone.in_safe(p) or HeliPad.on_pad(p):
				continue
			var gy := _ground_y_at(p)
			if gy > -1.0e8:
				far = Vector3(p.x, gy, p.z)
				break
	if far == Vector3.ZERO:
		print("[pad-shot] 没找到站得住的野外点")
		return
	var v := _vm.spawn(HELI, far, 0.0)
	if v == null:
		print("[pad-shot] 刷野外直升机失败")
		return
	_stand(far + Vector3(9.0, 1.0, 9.0))
	var why := VehicleMedevac.unload_spot_reason(v)
	# 走载具层真实的那条提示通道（J 键按下去也是它）
	_vm.call("_say_supply", why)
	print("[pad-shot] 野外直升机 %s 提示：%s" % [str(v.global_position), why])
	await _two_frames()
	_save(OUT_DIR + "_veh_pad_03_block.png")


## 这个 XZ 上的地面高度（往下打一条长射线）；打不到就返回一个极小值。
## 跟主场景摆机坪用的是同一条判据：机坪要站得住，截图里的"野外直升机"也要。
func _ground_y_at(p: Vector3) -> float:
	var space: PhysicsDirectSpaceState3D = _game.get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(
		Vector3(p.x, 400.0, p.z), Vector3(p.x, -300.0, p.z), 1)
	q.collide_with_bodies = true
	var hit: Dictionary = space.intersect_ray(q)
	if hit.is_empty():
		return -1.0e9
	return (hit["position"] as Vector3).y


## 把人挪过去，等画面跟上（相机是子节点，晚一帧）
func _stand(at: Vector3) -> void:
	if _player == null:
		return
	_player.global_position = at
	await _two_frames()
	await _two_frames()
	await _two_frames()


func _two_frames() -> void:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw


func _save(path: String) -> void:
	var img := _vp.get_texture().get_image()
	print("[pad-shot] %s err=%d" % [path, img.save_png(path)])
func _wait(n: int) -> void:
	for _i in n:
		await RenderingServer.frame_post_draw
