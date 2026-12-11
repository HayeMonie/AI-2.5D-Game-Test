extends Node3D
## BUG.58 状态实拍（轻量实拍，非插画）：正式 Player + RescueHud 组件，
## 依次拍 DOWNED → 长按确认 → 完整死亡链复活 ACTIVE → 联机 DEAD 窗口表现。
## 不加载主图，避免关卡加载噪声；用视口纹理直接出 PNG。
##
## 必须非 headless 跑（要视口纹理）：
##   godot...exe --path <工程> res://games/duckov/tools/bug58_state_shot.tscn
## 产物：docs/04_开发报告/BUG58_截图/BUG58_状态_0*.png

const PLAYER_SCENE := preload("res://games/duckov/scenes/player.tscn")
const RESCUE_HUD_SCENE := preload("res://games/duckov/scenes/rescue_hud.tscn")
const OUT_DIR := "D:/GodotProject/warducks/docs/04_开发报告/BUG58_截图"

var _p: Player = null
var _p2: Player = null
var _panel: RescueHud = null


func _ready() -> void:
	ItemDefs.boot()
	ItemRegistry.reload()
	RescueTuning.boot()
	DirAccess.make_dir_recursive_absolute(OUT_DIR)
	_build_world()
	_p = _spawn_player(Vector3.ZERO, 58)
	_p2 = _spawn_player(Vector3(3.2, 0.0, 0.0), 59)
	_p2.visible = false
	var hud_layer := RESCUE_HUD_SCENE.instantiate()
	add_child(hud_layer)
	_panel = hud_layer.get_node("Panel") as RescueHud
	_panel.setup(_p)
	await _sec(0.8)

	# 01：真实倒地（首次致死伤 → DOWNED）
	_p.get_attributes().hit(9999.0)
	await _sec(0.4)
	_snap("01_DOWNED")
	await _shot("BUG58_状态_01_DOWNED.png")

	# 02：长按 T 的确认态（约 58% 进度，未达阈值不触发死亡）
	Input.action_press("give_up_death")
	for _i in 14:
		_p._tick_give_up(0.05)
	_panel.queue_redraw()
	await _sec(0.25)
	_snap("02_长按确认")
	await _shot("BUG58_状态_02_长按确认.png")

	# 03：继续长按 → 权威裁决 → 完整 DEAD 链 → 复活点 ACTIVE
	for _i in 20:
		_p._tick_give_up(0.05)
	Input.action_release("give_up_death")
	_p._tick_give_up(0.05)
	await _sec(0.4)
	_snap("03_复活后ACTIVE")
	await _shot("BUG58_状态_03_复活后ACTIVE.png")

	# 04：联机 5 秒 DEAD 窗口的纯表现（单机事务会立刻复活，拍不到这个窗口；
	#     用第二个替身直接镜像权威终态，只验 HUD 文案 / 红色压暗 / 输入锁）。
	_p.visible = false
	_p2.visible = true
	var med2 := _p2.get_medical_state()
	med2.enter_downed()
	med2.converge_to_dead()
	_p2._mark_health_final_dead()
	_p2._mirror_final_death()
	_panel.setup(_p2)
	_panel.queue_redraw()
	await _sec(0.4)
	_snap("04_DEAD窗口")
	await _shot("BUG58_状态_04_DEAD窗口.png")
	get_tree().quit(0)


func _spawn_player(pos: Vector3, id: int) -> Player:
	var p := PLAYER_SCENE.instantiate() as Player
	p.stock_vehicle_supplies = false
	p.keep_equipment_on_death = true
	p.downed_enabled = true
	p.net_id = id
	p.position = pos
	add_child(p)
	p.add_to_group(NetDefs.GROUP_LOCAL)
	p.add_to_group(NetDefs.GROUP_AVATAR)
	# 手动推进 _tick_give_up，帧循环不重复计时。
	p.set_process(false)
	p.set_physics_process(false)
	var med := p.get_medical_state()
	if med != null:
		med.set_process(false)
	return p


func _build_world() -> void:
	var cam := Camera3D.new()
	cam.fov = 48.0
	add_child(cam)
	cam.look_at_from_position(Vector3(4.8, 3.8, 5.2),
		Vector3(0.8, 0.8, 0.0), Vector3.UP)
	cam.current = true
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-58.0, -28.0, 0.0)
	sun.light_energy = 1.4
	add_child(sun)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.22, 0.25, 0.24)
	mat.roughness = 0.95
	var floor := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(18.0, 18.0)
	floor.mesh = plane
	floor.material_override = mat
	floor.position.y = -0.02
	add_child(floor)
	var wall := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(8.0, 2.4, 0.4)
	wall.mesh = box
	wall.material_override = mat
	wall.position = Vector3(0.0, 1.2, -4.5)
	add_child(wall)


func _snap(tag: String) -> void:
	var p := _p2 if not _p.visible else _p
	var med := p.get_medical_state()
	print("[bug58-shot] tag=%s state=%d progress=%.2f hp=%.2f playerDead=%s locked=%s" % [
		tag, int(med.body_state), p.give_up_progress(), p.health_ratio(),
		str(p.is_dead()), str(PlayerMedicalLock.is_player_locked(p))])


func _shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	var tex := get_viewport().get_texture()
	if tex == null:
		print("[bug58-shot] no viewport texture")
		return
	var img := tex.get_image()
	var path := OUT_DIR + "/" + name
	var err := img.save_png(path)
	print("[bug58-shot] shot=%s err=%d size=%s" % [path, err, str(img.get_size())])


func _sec(t: float) -> void:
	var end := Time.get_ticks_msec() + int(t * 1000.0)
	while Time.get_ticks_msec() < end:
		await get_tree().process_frame
