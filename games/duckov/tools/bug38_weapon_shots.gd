extends Node3D
## BUG.38 截图：真实 Player + InventoryComponent + Weapon。先按权威装备
## 建立 M4 / Vector / 近战三槽，再逐槽截图；最后把默认三件套同时摆出来，
## 作为「三把武器并存必须 FAIL」的缺陷注回对照（非当前代码状态）。

const OUT := "res://docs/04_开发报告/BUG_20261113_BUG38_截图/"
const PLAYER_SCENE := preload("res://games/duckov/scenes/player.tscn")
const WEAPON_SCENE := preload("res://games/duckov/scenes/weapon.tscn")
const STARTING_KIT := preload("res://games/duckov/scripts/starting_kit.gd")
const SIZE := Vector2i(1280, 720)

var _player: Player = null
var _weapon: Weapon = null
var _cam: Camera3D = null
var _layer: CanvasLayer = null
var _status: Label = null
var _neg_root: Node3D = null
var _asserts := 0
var _failures := 0


func _ready() -> void:
	print("[bug38-shots] 开始截图")
	var guard := Timer.new()
	guard.wait_time = 30.0
	guard.one_shot = true
	guard.timeout.connect(func() -> void:
		push_error("[bug38-shots] 超时退出")
		get_tree().quit(1))
	add_child(guard)
	guard.start()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	ItemDefs.boot()
	ItemRegistry.reload()
	RescueTuning.boot()
	_build_stage()
	_build_player()
	_build_overlay()
	DisplayServer.window_set_size(SIZE)
	await _frames(6)
	await _shot_positive("BUG-38_修复后_1_M4主武器", ItemDefs.EquipSlot.PRIMARY)
	await _shot_positive("BUG-38_修复后_2_Vector副武器", ItemDefs.EquipSlot.SECONDARY)
	await _shot_positive("BUG-38_修复后_3_近战切肉刀", ItemDefs.EquipSlot.MELEE)
	await _shot_negative()
	print("[bug38-shots] 完成 4 张 断言=%d 失败=%d" % [_asserts, _failures])
	get_tree().quit(1 if _failures > 0 else 0)


func _build_stage() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.045, 0.055, 0.07)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.62, 0.70, 0.82)
	env.ambient_light_energy = 1.15
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-35.0, 38.0, 0.0)
	key.light_energy = 2.2
	add_child(key)
	var fill := DirectionalLight3D.new()
	fill.rotation_degrees = Vector3(-15.0, -145.0, 0.0)
	fill.light_energy = 0.9
	fill.light_color = Color(0.62, 0.76, 1.0)
	add_child(fill)
	var floor_mesh := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(12.0, 12.0)
	floor_mesh.mesh = plane
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.11, 0.13, 0.16)
	mat.roughness = 0.88
	floor_mesh.material_override = mat
	add_child(floor_mesh)
	_cam = Camera3D.new()
	_cam.fov = 32.0
	_cam.position = Vector3(2.1, 1.55, 3.4)
	add_child(_cam)
	_cam.look_at(Vector3(0.0, 0.88, 0.1), Vector3.UP)
	_cam.current = true


func _build_player() -> void:
	_player = PLAYER_SCENE.instantiate() as Player
	_player.name = "Bug38Player"
	_player.position = Vector3(0.0, 0.0, 0.0)
	add_child(_player)
	var inv := _player.get_inventory()
	STARTING_KIT.seed(inv)
	# 复现单里的 2 号是 Vector：把默认 TOZ 换成 Vector，同时保留近战刀。
	var vec := ItemRegistry.item_by_id("wpn_vector9")
	if vec != null:
		inv.pickup(vec, 1)
		var at := inv.backpack.first_index_of(vec)
		if at >= 0:
			inv.equip_cell(at, ItemDefs.EquipSlot.SECONDARY)
	_weapon = _player.get_weapon()
	_weapon.setup_from_equipment(inv.equipment, ItemDefs.EquipSlot.PRIMARY)
	_weapon.set_holstered(false)
	_player.set_physics_process(false)


func _build_overlay() -> void:
	_layer = CanvasLayer.new()
	_layer.layer = 10
	add_child(_layer)
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_layer.add_child(root)
	var card := PanelContainer.new()
	card.position = Vector2(24, 20)
	card.custom_minimum_size = Vector2(SIZE.x - 48, 102)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	card.add_child(box)
	root.add_child(card)
	var title := Label.new()
	title.text = "BUG.38 联机角色三把武器 · 权威装备槽对照"
	title.add_theme_font_size_override("font_size", 23)
	title.add_theme_color_override("font_color", Color(1.0, 0.84, 0.34))
	box.add_child(title)
	_status = Label.new()
	_status.add_theme_font_size_override("font_size", 15)
	_status.add_theme_color_override("font_color", Color(0.86, 0.93, 0.98))
	box.add_child(_status)
	var foot := Label.new()
	foot.text = "口径：3 个装备槽是正常配装；任意时刻只允许 1 个 Weapon 节点、1 把当前生效武器。"
	foot.add_theme_font_size_override("font_size", 13)
	foot.add_theme_color_override("font_color", Color(0.70, 0.80, 0.90))
	box.add_child(foot)
	DuckovSkin.apply(card)


func _shot_positive(key: String, slot: int) -> void:
	_weapon.select_slot(slot)
	var report := _report()
	_status.text = "当前槽=%d ｜ %s ｜ builds=%d ｜ Weapon 节点=%d ｜ 可见枪身=%d ｜ 装备槽=%s" % [
		slot, str(report["name"]), int(report["builds"]), int(report["nodes"]),
		int(report["visible"]), str(report["ids"])]
	_status.add_theme_color_override("font_color", Color(0.72, 0.96, 0.76))
	await _frames(4)
	await RenderingServer.frame_post_draw
	_check("槽 %d 仅 1 个 Weapon 节点 / 1 把可见枪" % slot,
		int(report["builds"]) == 3 and int(report["nodes"]) == 1
		and int(report["visible"]) == 1, str(report))
	_save(key)


func _shot_negative() -> void:
	_weapon.visible = false
	_neg_root = Node3D.new()
	_neg_root.name = "InjectedThreeGuns"
	add_child(_neg_root)
	var ids := ["m4", "vector9", "toz66"]
	var names := ["1 M4", "2 Vector", "3 TOZ-66"]
	for i in ids.size():
		var w := WEAPON_SCENE.instantiate() as Weapon
		var one: Array[String] = [str(ids[i])]
		w.loadout_ids = one
		w.position = Vector3(-1.15 + 1.15 * i, 1.0, 0.0)
		w.rotation_degrees = Vector3(0.0, -18.0, 0.0)
		_neg_root.add_child(w)
		var lab := Label3D.new()
		lab.text = str(names[i])
		lab.font_size = 42
		lab.position = w.position + Vector3(0.0, 0.65, 0.0)
		lab.modulate = Color(1.0, 0.38, 0.30)
		lab.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		_neg_root.add_child(lab)
	_status.text = "缺陷注回：三把枪同时可见 / 3 个 Weapon 节点 → 断言必须 FAIL（当前交付代码不会出现此状态）"
	_status.add_theme_color_override("font_color", Color(1.0, 0.42, 0.34))
	_cam.position = Vector3(0.0, 1.7, 4.2)
	_cam.look_at(Vector3(0.0, 1.15, 0.0), Vector3.UP)
	await _frames(6)
	await RenderingServer.frame_post_draw
	var nodes := 0
	for child in _neg_root.get_children():
		if child is Weapon:
			nodes += 1
	var visible := 0
	for node in _neg_root.find_children("Gun", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi != null and mi.is_visible_in_tree() and mi.mesh != null:
			visible += 1
	_check("缺陷注回确实出现 3 节点 / 3 把可见枪，且判据拒绝",
		nodes == 3 and visible == 3 and not _accept_shape(visible, nodes, 3, 3),
		"nodes=%d visible=%d" % [nodes, visible])
	_save("BUG-38_缺陷注回_三把武器并存_FAIL")


func _report() -> Dictionary:
	var gun := _weapon.get_node_or_null("Model/Gun") as MeshInstance3D
	var visible := 1 if gun != null and gun.is_visible_in_tree() and gun.mesh != null else 0
	for node in _player.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi != null and str(mi.name).begins_with("MachineGun") \
				and mi.is_visible_in_tree() and mi.mesh != null:
			visible += 1
	var ids: Array = []
	for slot in [ItemDefs.EquipSlot.PRIMARY, ItemDefs.EquipSlot.SECONDARY,
			ItemDefs.EquipSlot.MELEE]:
		var s := _player.get_inventory().equipment.get_stack(int(slot))
		ids.append("" if s == null or s.data == null else s.data.id)
	return {
		"name": _weapon.get_weapon_name(), "builds": _weapon.get_builds().size(),
		"nodes": _player.find_children("Weapon", "Node3D", true, false).size(),
		"visible": visible, "ids": ids,
	}


func _save(key: String) -> void:
	var img := get_viewport().get_texture().get_image()
	var path := OUT + key + ".png"
	var err := img.save_png(path)
	print("[bug38-shots] %s err=%d size=%dx%d" % [path, err,
		img.get_width(), img.get_height()])
	_check("截图落盘 %s" % key, err == OK and img.get_width() == SIZE.x
		and img.get_height() == SIZE.y, "err=%d size=%dx%d" % [
			err, img.get_width(), img.get_height()])


func _accept_shape(visible: int, nodes: int, active: int, builds: int) -> bool:
	return visible <= 1 and nodes == 1 and active <= 1 and builds <= 3


func _check(title: String, ok: bool, detail := "") -> void:
	_asserts += 1
	if not ok:
		_failures += 1
	print("[bug38-shots] %-48s %s %s" % [title, "PASS" if ok else "FAIL", detail])


func _frames(n: int) -> void:
	for _i in n:
		await get_tree().process_frame
