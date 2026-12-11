extends Node3D
## BUG.45 状态截图（轻量实拍，非插画）：正式 Player + RescueHud 组件，
## 依次拍 DOWNED → 补杀 DEAD → 复活 ACTIVE 三态，用来核对修复后
## 「已阵亡」面板、倒地姿态与输入锁读数。不加载主图，避免关卡加载噪声。
##
## 必须非 headless 跑（要视口纹理）：
##   godot...exe --path <工程> res://games/duckov/tools/bug45_state_shot.tscn
## 产物：docs/04_开发报告/BUG45_截图/BUG45_状态_0*.png

const PLAYER_SCENE := preload("res://games/duckov/scenes/player.tscn")
const RESCUE_HUD_SCENE := preload("res://games/duckov/scenes/rescue_hud.tscn")
const OUT_DIR := "D:/GodotProject/warducks/docs/04_开发报告/BUG45_截图"

var _p: Player = null


func _ready() -> void:
	ItemDefs.boot()
	ItemRegistry.reload()
	RescueTuning.boot()
	DirAccess.make_dir_recursive_absolute(OUT_DIR)
	_build_world()
	_p = PLAYER_SCENE.instantiate() as Player
	_p.stock_vehicle_supplies = false
	_p.net_id = 45
	_p.position = Vector3.ZERO
	add_child(_p)
	_p.add_to_group(NetDefs.GROUP_LOCAL)
	_p.add_to_group(NetDefs.GROUP_AVATAR)
	var hud_layer := RESCUE_HUD_SCENE.instantiate()
	add_child(hud_layer)
	var panel := hud_layer.get_node("Panel") as RescueHud
	panel.setup(_p)
	await _sec(0.8)
	# 断开完整死亡事务：单机 _finalize_death() 会立刻落尸复活，DEAD 窗口
	# 停留不住，拍不到「已阵亡」面板。联机下这个窗口由主机 5 s 裁决。
	var med := _p.get_medical_state()
	var death_cb := Callable(_p, "_finalize_death")
	for c in med.final_death_requested.get_connections():
		if (c as Dictionary).get("callable") == death_cb:
			med.final_death_requested.disconnect(death_cb)
			break

	_p.get_attributes().hit(9999.0)
	await _sec(0.4)
	_snap("DOWNED", med)
	await _shot("BUG45_状态_01_DOWNED.png")

	for i in 8:
		if med.is_dead():
			break
		_p.get_attributes().hit(200.0)
		await get_tree().process_frame
	# 权威死亡真值收口（联机由 _finalize_death 调用）
	_p._mark_health_final_dead()
	await _sec(0.5)
	_snap("DEAD", med)
	await _shot("BUG45_状态_02_DEAD.png")

	# 完整复活事务：血量 / 状态机 / 姿态一起收口
	_p.get_attributes().health.revive(1.0)
	med.begin_player_respawn()
	med.reset_after_respawn()
	_p.on_revived_pose()
	await _sec(0.5)
	_snap("ACTIVE", med)
	await _shot("BUG45_状态_03_复活后ACTIVE.png")
	get_tree().quit(0)


func _build_world() -> void:
	var cam := Camera3D.new()
	cam.fov = 48.0
	add_child(cam)
	cam.look_at_from_position(Vector3(4.8, 3.8, 5.2), Vector3(0.4, 0.8, 0.0), Vector3.UP)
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


func _snap(tag: String, med: PlayerMedicalState) -> void:
	var h := _p.get_attributes().health
	print("[bug45-shot] tag=%s state=%d hp=%.1f healthDead=%s downedHealth=%s playerDead=%s locked=%s" % [
		tag, int(med.body_state), h.current_health, str(h.is_dead), str(h.downed),
		str(_p.is_dead()), str(PlayerMedicalLock.is_player_locked(_p))])


func _shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	var tex := get_viewport().get_texture()
	if tex == null:
		print("[bug45-shot] no viewport texture")
		return
	var img := tex.get_image()
	var path := OUT_DIR + "/" + name
	var err := img.save_png(path)
	print("[bug45-shot] shot=%s err=%d size=%s" % [path, err, str(img.get_size())])


func _sec(t: float) -> void:
	var end := Time.get_ticks_msec() + int(t * 1000.0)
	while Time.get_ticks_msec() < end:
		await get_tree().process_frame
