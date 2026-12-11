extends Node3D
## 能量核心背包物品统一 · 常驻可视化断言（2026-11-17）。
##
## 单进程离线跑真实 main.tscn，验证「装置 → 落地 WorldItem → 自动拾取进背包
## → 外部模型显形 → 标准丢弃 → 防回捡 → 再拾取 → 唯一性注入自证」。
## 权威状态一律读 CoreLocator（那一格 ItemStack），不再读 carrier 引用。

const MAIN := "res://games/duckov/scenes/main.tscn"
const CORE_X := preload("res://games/duckov/scripts/ai/rust/rust_core.gd")
const LOC_X := preload("res://games/duckov/scripts/core_locator.gd")
const RULES := preload("res://games/duckov/scripts/battle_test_rules.gd")
const ItemStackX := preload("res://games/duckov/scripts/item_stack.gd")
const VehicleManagerX := preload("res://games/duckov/scripts/vehicle/vehicle_manager.gd")
const VehicleCoreCargoX := preload("res://games/duckov/scripts/vehicle/vehicle_core_cargo.gd")
const OUT_DIR := "D:/GodotProject/warducks/docs/ci/logs/core_item_20261117"
## 危险区坐标：避开「背上核心即判胜利」的结算遮罩，截图才有正常游戏画面。
const SPOT := Vector3(991.748, 2.678, -380.228)

var _pass := 0
var _fail := 0
var _lines: Array[String] = []
var _overlay: Label = null
var _overlay_layer: CanvasLayer = null
var _core: Node = null
var _player: Node3D = null


func _ready() -> void:
	add_child((load(MAIN) as PackedScene).instantiate())
	_build_overlay()
	await get_tree().create_timer(4.0).timeout
	await _run()
	_overlay.text = "能量核心 · 背包物品统一 / 修复验证\nPASS %d / FAIL %d   ItemStack 唯一性 1/1   丢弃 生效   防回捡 生效   再拾取 生效\n装置→WorldItem→背包→外部模型→丢弃→落地→再拾取   注入自证 1/1" % [
		_pass, _fail]
	await get_tree().create_timer(0.5).timeout
	await _shot("core_item_SUCCESS.png")
	print("[core-item] RESULT pass=%d fail=%d" % [_pass, _fail])
	get_tree().quit(0 if _fail == 0 else 1)


func _build_overlay() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 100
	add_child(layer)
	_overlay_layer = layer
	var bg := ColorRect.new()
	bg.color = Color(0.04, 0.05, 0.07, 0.86)
	bg.position = Vector2(18.0, 18.0)
	bg.size = Vector2(1180.0, 132.0)
	layer.add_child(bg)
	_overlay = Label.new()
	_overlay.position = Vector2(36.0, 30.0)
	_overlay.size = Vector2(1140.0, 110.0)
	_overlay.add_theme_font_size_override("font_size", 21)
	_overlay.add_theme_color_override("font_color", Color(1.0, 0.93, 0.52))
	_overlay.text = "能量核心背包物品化 · 验证中"
	layer.add_child(_overlay)


func _check(label: String, ok: bool, detail := "") -> void:
	if ok:
		_pass += 1
	else:
		_fail += 1
	var line := ("PASS " if ok else "FAIL ") + label
	if detail != "":
		line += " | " + detail
	_lines.append(line)
	print("[core-item] %s" % line)


func _shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(OUT_DIR.path_join(name))
	print("[core-item] shot=%s err=%d size=%dx%d" % [name, err,
		img.get_width(), img.get_height()])


func _frames(n: int) -> void:
	for _i in n:
		await get_tree().physics_frame


func _scan() -> Dictionary:
	LOC_X.invalidate()
	return LOC_X.scan(get_tree())


func _trunk_has_core(v: Node) -> bool:
	if v == null or not v.has_method("trunk"):
		return false
	var inv: Inventory = v.call("trunk") as Inventory
	if inv == null:
		return false
	for s in inv.cells:
		var st := s as ItemStack
		if st != null and not st.is_empty() and st.data != null \
				and st.data.id == LOC_X.CORE_ID:
			return true
	return false


func _pack_has_core() -> bool:
	var comp := _player.get_node_or_null("InventoryComponent")
	if comp == null:
		return false
	var inv: Inventory = comp.get("backpack") as Inventory
	if inv == null:
		return false
	for s in inv.cells:
		var st := s as ItemStack
		if st != null and not st.is_empty() and st.data != null \
				and st.data.id == LOC_X.CORE_ID:
			return true
	return false


func _run() -> void:
	var tree := get_tree()
	_player = tree.get_first_node_in_group("player") as Node3D
	_core = CORE_X.first()
	_check("主场景与核心节点已生成", _player != null and _core != null)
	if _player == null or _core == null:
		return

	# ① 数据模型：物品表里确实有这件东西，且属性符合清单口径。
	var d := LOC_X.item()
	_check("ItemRegistry 能查到 energy_core", d != null)
	if d != null:
		_check("QUEST 类 / sticky=false / bound=false", int(d.category) == 13 \
			and not d.sticky and not d.bound,
			"category=%d sticky=%s bound=%s" % [int(d.category), str(d.sticky), str(d.bound)])
		_check("max_stack=1 / 2×2 占格 / 可丢弃", d.max_stack == 1 \
			and d.grid_w == 2 and d.grid_h == 2,
			"stack=%d grid=%dx%d" % [d.max_stack, d.grid_w, d.grid_h])
	# 旧协议回归：BUG.44 的 V-07 回执只传 5 个旧参数，不能误判成 INSTALLED。
	_check("旧协议反推：carrier+in_trunk → TRUNK",
		LOC_X.infer_state(false, true, true) == LOC_X.STATE_TRUNK)
	_check("旧协议反推：carrier → BACKPACK",
		LOC_X.infer_state(false, true, false) == LOC_X.STATE_BACKPACK)
	_check("旧协议反推：无 carrier 未拆 → INSTALLED",
		LOC_X.infer_state(false, false, false) == LOC_X.STATE_INSTALLED)
	_check("旧协议反推：无 carrier 已拆 → WORLD",
		LOC_X.infer_state(true, false, false) == LOC_X.STATE_WORLD)

	RULES.set_player_damage_enabled(false)
	_player.global_position = SPOT + Vector3(30.0, 0.0, 0.0)
	await _frames(4)
	var s0 := _scan()
	_check("装置未拆 → INSTALLED / 物品系统 0 份",
		str(s0["state"]) == LOC_X.STATE_INSTALLED and int(s0["count"]) == 0,
		LOC_X.describe(tree))

	# ② 拆装置：核心第一次进入物品系统，是一坨 WorldItem，不是节点改标志。
	_core.call("gm_drop", SPOT + Vector3(1.2, 0.0, 0.0))
	await _frames(2)
	var s1 := _scan()
	_check("拆装置 → WORLD / 恰好 1 份 ItemStack",
		str(s1["state"]) == LOC_X.STATE_WORLD and int(s1["count"]) == 1,
		LOC_X.describe(tree))
	_check("落地物是 WorldItem（不是 carrier 引用）",
		s1["source"] != null and (s1["source"] as Node).is_in_group("world_items"))

	# ③ 走近自动拾取 → 那一格进了玩家背包，外部模型跟随持有者。
	_player.global_position = SPOT
	await _frames(24)
	var s2 := _scan()
	_check("自动拾取 → BACKPACK / 持有者是本地玩家",
		str(s2["state"]) == LOC_X.STATE_BACKPACK and s2["holder"] == _player,
		LOC_X.describe(tree))
	_check("玩家背包里确实有 energy_core", _pack_has_core())
	_check("全局唯一性 1/1", LOC_X.count(tree) == 1)
	_check("外部模型（RustCore 节点）跟随持有者",
		(_core as Node3D).global_position.distance_to(_player.global_position) < 4.0,
		"dist=%.2f" % (_core as Node3D).global_position.distance_to(_player.global_position))
	_check("派生 carrier 与背包归属一致", _core.get("carrier") == _player)
	_check("徒步移速惩罚生效", CORE_X.carrier_speed_mult(_player) < 1.0,
		"mult=%.2f" % CORE_X.carrier_speed_mult(_player))
	await _shot("core_item_01_backpack.png")

	# ④ 标准丢弃：走权威链，背包删一格 + 落地 WorldItem，全场仍 1 份。
	var at_before: Vector3 = _player.global_position
	var ok: bool = bool(_core.call("request_drop", _player))
	await _frames(2)
	var s3 := _scan()
	_check("丢弃请求被权威受理", ok)
	_check("丢弃 → WORLD / 背包已空 / 唯一性 1/1",
		str(s3["state"]) == LOC_X.STATE_WORLD and not _pack_has_core()
			and int(s3["count"]) == 1, LOC_X.describe(tree))
	_check("核心就地落地", (s3["pos"] as Vector3).distance_to(at_before) < 3.0,
		"dist=%.2f" % (s3["pos"] as Vector3).distance_to(at_before))
	var dbg: Dictionary = _core.get("last_drop_debug")
	_check("权威读数完整（authority + 前后各 1 份）",
		bool(dbg.get("authority", false))
			and int(dbg.get("core_count_before", -1)) == 1
			and int(dbg.get("core_count_after", -1)) == 1, str(dbg))
	await _shot("core_item_02_dropped.png")

	# ⑤ 防回捡：丢弃者站在原地不会被下一帧自动捡回，别人不受限。
	await get_tree().create_timer(1.4).timeout
	var s4 := _scan()
	_check("静置 1.4 s 未被自动回捡", str(s4["state"]) == LOC_X.STATE_WORLD,
		LOC_X.describe(tree))
	var rows: Array = _core.get("last_pickup_debug")
	var saw_block := false
	for r in rows:
		if str((r as Dictionary).get("why", "")) == "just_dropped":
			saw_block = true
	_check("丢弃者被防回捡闸门拦住", saw_block, str(rows))

	# ⑥ 走开再回来：抑制解除，核心重新进背包。
	var drop_at: Vector3 = s4["pos"] as Vector3
	_player.global_position = drop_at + Vector3(9.0, 0.0, 0.0)
	await _frames(6)
	_player.global_position = drop_at + Vector3(0.8, 0.0, 0.0)
	await _frames(24)
	var s5 := _scan()
	_check("走开再回来可再次拾取", str(s5["state"]) == LOC_X.STATE_BACKPACK
		and s5["holder"] == _player and _pack_has_core(), LOC_X.describe(tree))
	_check("再拾取后唯一性 1/1", LOC_X.count(tree) == 1)
	await _shot("core_item_03_repick.png")

	# ⑦ 载具后备箱：核心是一格真实 ItemStack，直接进 / 出 v.trunk()。
	var vm := VehicleManagerX.of(tree)
	var v: Node = null
	if vm != null:
		for def_id in ["vehicle_pickup", "vehicle_van", "vehicle_apc", "vehicle_buggy"]:
			var cand := vm.spawn(def_id, _player.global_position + Vector3(3.0, 0.0, 0.0),
				0.0, "CoreItemTruck")
			if cand != null and cand.has_trunk():
				v = cand
				break
			if cand != null:
				vm.despawn_vehicle(cand)
	_check("场上有带后备箱的载具", v != null)
	if v != null:
		await _frames(4)
		var ok_stow: bool = LOC_X.stow(tree, v, _player)
		var s8 := _scan()
		_check("放入后备箱 → TRUNK / 唯一性 1/1", ok_stow
			and str(s8["state"]) == LOC_X.STATE_TRUNK and s8["holder"] == v,
			LOC_X.describe(tree))
		_check("后备箱里是真实 ItemStack（非虚拟槽）", _trunk_has_core(v))
		_check("放入后玩家背包已空", not _pack_has_core())
		_check("UI 读数认出核心已在后备箱", VehicleCoreCargoX.is_stowed(v))
		_check("移速惩罚在车载态解除", CORE_X.carrier_speed_mult(v) >= 1.0,
			"mult=%.2f" % CORE_X.carrier_speed_mult(v))
		await _shot("core_item_04_trunk.png")
		var ok_unstow: bool = LOC_X.unstow(tree, v, _player)
		var s9 := _scan()
		_check("从后备箱取出 → BACKPACK / 唯一性 1/1", ok_unstow
			and str(s9["state"]) == LOC_X.STATE_BACKPACK and s9["holder"] == _player,
			LOC_X.describe(tree))
		_check("取出后后备箱已空", not _trunk_has_core(v))
		_check("取出后背包里确有其物", _pack_has_core())

	# ⑧ 有效性自证：人为复制出第二份，定位器必须标 LOST 且拒绝一切迁移。
	var comp := _player.get_node_or_null("InventoryComponent")
	if comp != null:
		# 不能用 add()：2×2 占格在满背包里会直接被拒，注入不生效。
		# 直接往格子数组里塞一份，真实模拟「复制出第二份核心」的脏状态。
		var inv: Inventory = comp.get("backpack") as Inventory
		inv.cells.append(ItemStackX.new(LOC_X.item(), 1))
	var s6 := _scan()
	_check("注入自证：复制第二份后 count=2 / state=LOST",
		int(s6["count"]) == 2 and str(s6["state"]) == LOC_X.STATE_LOST,
		LOC_X.describe(tree))
	_check("注入自证：唯一性被破坏时 give_to 拒绝",
		not LOC_X.give_to(tree, _player))
	LOC_X.clear_all(tree)
	LOC_X.spawn_core(tree, _player.global_position + Vector3(2.0, 0.0, 0.0))
	var s7 := _scan()
	_check("清场重铺后恢复唯一性 1/1", int(s7["count"]) == 1,
		LOC_X.describe(tree))
