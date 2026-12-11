extends Node3D
## BUG.55 ｜ 核心已挂载载具但后备箱判定未入箱且无法取回 · 常驻断言 + 可视化取证。
##
## 真实 main.tscn 单进程跑权威侧，覆盖两条玩家入口：
##   V-55 H 键挂载（VehicleCoreMount） / BUG.44 后备箱按钮（VehicleCoreCargo）。
## 三处读数必须同帧一致：外部模型归属、后备箱 T 列真实 ItemStack、面板状态文字。
## 断言口径全部读 CoreLocator（那一格 ItemStack），不读 carrier 派生缓存。
##
## 末段是客户端镜像回执取证：模拟 V-07 可靠快照只传 5 个旧参数时的落地结果，
## 以及「只改挂载表现」的注回自证（断言必须能识别出伪造状态）。

const MAIN := "res://games/duckov/scenes/main.tscn"
const CORE_X := preload("res://games/duckov/scripts/ai/rust/rust_core.gd")
const LOC_X := preload("res://games/duckov/scripts/core_locator.gd")
const RULES := preload("res://games/duckov/scripts/battle_test_rules.gd")
const VehicleManagerX := preload("res://games/duckov/scripts/vehicle/vehicle_manager.gd")
const VehicleCoreCargoX := preload("res://games/duckov/scripts/vehicle/vehicle_core_cargo.gd")
const VehicleCoreMountX := preload("res://games/duckov/scripts/vehicle/vehicle_core_mount.gd")
const NetDefsX := preload("res://games/duckov/scripts/net/net_defs.gd")
const OUT_DIR := "D:/GodotProject/warducks/docs/ci/logs/bug55"
## 危险区坐标：避开「背上核心即判胜利」的结算遮罩，截图才有正常游戏画面。
const SPOT := Vector3(991.748, 2.678, -380.228)

var _pass := 0
var _fail := 0
var _lines: Array[String] = []
var _overlay: Label = null
var _core: Node = null
var _player: Node3D = null
var _v: Node = null


func _ready() -> void:
	add_child((load(MAIN) as PackedScene).instantiate())
	_build_overlay()
	await get_tree().create_timer(4.0).timeout
	await _run()
	_overlay.text = "BUG.55 核心 / 载具后备箱 三处读数一致性\nPASS %d / FAIL %d\n唯一权威 = CoreLocator 那一格 ItemStack\n挂载 H / 放入 / 取回 / 客户端回执 / 注回自证" % [
		_pass, _fail]
	await get_tree().create_timer(0.5).timeout
	await _shot("bug55_SUCCESS.png")
	print("[bug55] RESULT pass=%d fail=%d" % [_pass, _fail])
	print("[bug55] 断言=%d 失败=%d" % [_pass + _fail, _fail])
	get_tree().quit(0 if _fail == 0 else 1)


func _build_overlay() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 100
	add_child(layer)
	var bg := ColorRect.new()
	bg.color = Color(0.04, 0.05, 0.07, 0.86)
	bg.position = Vector2(18.0, 18.0)
	bg.size = Vector2(1180.0, 150.0)
	layer.add_child(bg)
	_overlay = Label.new()
	_overlay.position = Vector2(36.0, 30.0)
	_overlay.size = Vector2(1140.0, 128.0)
	_overlay.add_theme_font_size_override("font_size", 20)
	_overlay.add_theme_color_override("font_color", Color(1.0, 0.93, 0.52))
	_overlay.text = "BUG.55 取证中"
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
	print("[bug55] %s" % line)


func _shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(OUT_DIR.path_join(name))
	print("[bug55] shot=%s err=%d size=%dx%d" % [name, err,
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


func _say(text: String) -> void:
	_overlay.text = text


func _run() -> void:
	var tree := get_tree()
	_player = tree.get_first_node_in_group("player") as Node3D
	_core = CORE_X.first()
	_check("主场景 / 玩家 / 核心节点就绪", _player != null and _core != null)
	if _player == null or _core == null:
		return
	RULES.set_player_damage_enabled(false)

	# ① 准备：拆装置 → 落地 WorldItem → 走近自动拾取进背包。
	_player.global_position = SPOT + Vector3(30.0, 0.0, 0.0)
	await _frames(4)
	_core.call("gm_drop", SPOT + Vector3(1.2, 0.0, 0.0))
	await _frames(2)
	_player.global_position = SPOT
	await _frames(24)
	var s1 := _scan()
	_check("准备态：核心在玩家背包（唯一性 1/1）",
		str(s1["state"]) == LOC_X.STATE_BACKPACK and s1["holder"] == _player \
			and int(s1["count"]) == 1, LOC_X.describe(tree))
	_say("BUG.55 ① 准备态 / 核心在背包\nstate=%s count=%d" % [
		str(s1["state"]), int(s1["count"])])
	await _shot("bug55_01_backpack.png")

	# ② 生成带后备箱的载具。
	var vm := VehicleManagerX.of(tree)
	if vm != null:
		for def_id in ["vehicle_pickup", "vehicle_van", "vehicle_apc", "vehicle_buggy"]:
			var cand := vm.spawn(def_id, _player.global_position + Vector3(3.0, 0.0, 0.0),
				0.0, "Bug55Truck")
			if cand != null and cand.has_trunk():
				_v = cand
				break
			if cand != null:
				vm.despawn_vehicle(cand)
	_check("场上有带后备箱的载具", _v != null)
	if _v == null:
		return
	await _frames(4)

	# ③ V-55 H 键挂载链：读条完成后，三处读数必须同帧一致。
	var why := VehicleCoreMountX.start_load(_v, _player)
	_check("H 键挂载读条可发起", why == "", why)
	VehicleCoreMountX.tick(_v, 1.6)
	await _frames(2)
	var s2 := _scan()
	var st2 := str(s2["state"])
	var stowed2 := VehicleCoreCargoX.is_stowed(_v)
	var mounted2 := VehicleCoreMountX.is_mounted(_v)
	var in_cells2 := _trunk_has_core(_v)
	var btn2 := VehicleCoreCargoX.button_text(_v)
	var label2 := VehicleCoreCargoX.slot_text(_v)
	_check("H 挂载 → 权威态 TRUNK / 持有者是这台车",
		st2 == LOC_X.STATE_TRUNK and s2["holder"] == _v, LOC_X.describe(tree))
	_check("H 挂载 → 后备箱 T 列确有核心 ItemStack", in_cells2, str(in_cells2))
	_check("H 挂载 → 面板判定已在后备箱", stowed2 and label2.contains("已在后备箱"), label2)
	_check("H 挂载 → HUD 挂载指示与权威态一致", mounted2 == stowed2,
		"mounted=%s stowed=%s" % [str(mounted2), str(stowed2)])
	_check("H 挂载 → 按钮切为取出（放入/取回互斥）", btn2 == "取出能量核心", btn2)
	_check("H 挂载 → 核心唯一性 1/1", int(s2["count"]) == 1, str(int(s2["count"])))
	_say("BUG.55 ② H 键挂载后 / 三处读数\nstate=%s count=%d / T列=%s / 面板=%s / HUD=%s / 按钮=%s" % [
		st2, int(s2["count"]), str(in_cells2), label2, str(mounted2), btn2])
	await _shot("bug55_02_mounted.png")

	# ④ 取回链：按钮走权威意图，核心必须离开后备箱且唯一性守恒。
	var why3: String = VehicleCoreCargoX.apply(_v, _player, false)
	await _frames(2)
	var s3 := _scan()
	var stowed3 := VehicleCoreCargoX.is_stowed(_v)
	var btn3 := VehicleCoreCargoX.button_text(_v)
	_check("取回被权威受理", why3 == "", why3)
	_check("取回 → 后备箱已清空 / 面板未入箱",
		not _trunk_has_core(_v) and not stowed3, VehicleCoreCargoX.slot_text(_v))
	_check("取回 → 核心落到地面或回到背包（不消失）",
		int(s3["count"]) == 1 and (str(s3["state"]) == LOC_X.STATE_WORLD \
			or str(s3["state"]) == LOC_X.STATE_BACKPACK), LOC_X.describe(tree))
	_check("取回 → 按钮回到放入（互斥显隐）", btn3 == "放入能量核心", btn3)
	_check("取回 → 取回入口不再可用（无目标）",
		VehicleCoreCargoX.reason_to_unstow(_v, _player).contains("没有核心"),
		VehicleCoreCargoX.reason_to_unstow(_v, _player))
	_say("BUG.55 ③ 取回后\nstate=%s count=%d / T列=%s / 按钮=%s" % [
		str(s3["state"]), int(s3["count"]), str(_trunk_has_core(_v)), btn3])
	await _shot("bug55_03_unstowed.png")

	# ④b 用户截图场景：运输直升机 4 格货舱。旧实现 Inventory.new(4, 4) 是
	# 1 行 4 列，核心 2×2 需要 2 行 → 四格全空仍报「核心装车失败」。
	var heli := vm.spawn("vehicle_heli_transport",
		_player.global_position + Vector3(-3.0, 0.0, 0.0), 0.0, "Bug55Heli")
	_check("运输直升机已生成", heli != null)
	if heli != null:
		await _frames(4)
		var hi: Inventory = heli.trunk()
		_check("运输直升机后备箱 4 格 / 2 列（不再是 1 行 4 列）",
			hi != null and hi.capacity == 4 and hi.columns == 2 and hi.rows() == 2,
			"cap=%d cols=%d rows=%d" % [hi.capacity, hi.columns, hi.rows()] \
				if hi != null else "null")
		var whyh: String = VehicleCoreCargoX.apply(heli, _player, true)
		_check("点「放入能量核心」不再报核心装车失败", whyh == "", whyh)
		var sh := _scan()
		_check("直升机态 TRUNK / 面板已入箱 / 唯一性 1/1",
			str(sh["state"]) == LOC_X.STATE_TRUNK and sh["holder"] == heli \
				and VehicleCoreCargoX.is_stowed(heli) and int(sh["count"]) == 1,
			LOC_X.describe(tree))
		_check("直升机 T 列确有核心 ItemStack", _trunk_has_core(heli))
		_say("BUG.55R 运输直升机 4 格货舱\nT列=%s / 面板=%s / 按钮=%s / state=%s" % [
			str(_trunk_has_core(heli)), VehicleCoreCargoX.slot_text(heli),
			VehicleCoreCargoX.button_text(heli), str(sh["state"])])
		await _shot("bug55_06_heli_stowed.png")
		VehicleCoreCargoX.apply(heli, _player, false)

	# ⑤ 注回自证：人为「只改挂载表现」（写派生 carrier/in_trunk，不动权威栈），
	#    三处读数必须都不认这份伪造状态 —— 这是 BUG.55 的根因形态。
	LOC_X.clear_all(tree)
	LOC_X.invalidate()
	_core.set_physics_process(false)
	_core.set("carrier", _v)
	_core.set("in_trunk", true)
	var injected_stowed := VehicleCoreCargoX.is_stowed(_v)
	var injected_mounted := VehicleCoreMountX.is_mounted(_v)
	var injected_btn := VehicleCoreCargoX.button_text(_v)
	_check("注回自证：只改挂载表现时面板不认已入箱", not injected_stowed,
		"stowed=%s" % str(injected_stowed))
	_check("注回自证：只改挂载表现时 HUD 不认已挂载", not injected_mounted,
		"mounted=%s" % str(injected_mounted))
	_check("注回自证：伪造态下按钮仍是放入，不会出现取回幽灵入口",
		injected_btn == "放入能量核心", injected_btn)
	_check("注回自证：权威栈里核心为 0 份（唯一性不被表现伪造）",
		int(_scan()["count"]) == 0, str(int(_scan()["count"])))
	_say("BUG.55 ④ 注回自证 / 只改挂载表现\n面板认入箱=%s / HUD认挂载=%s / 按钮=%s / 权威栈=%d" % [
		str(injected_stowed), str(injected_mounted), injected_btn, int(_scan()["count"])])
	await _shot("bug55_04_injection.png")
	_core.set("carrier", null)
	_core.set("in_trunk", false)
	_core.set_physics_process(true)

	# ⑥ 客户端镜像回执：把本进程临时切成纯客户端口径，重放 V-07 旧 5 参回执。
	#    这一段会改写本地背包镜像，刻意放最后，不影响前面的权威链路断言。
	var ns := tree.get_first_node_in_group("net_service")
	_check("取证环境能拿到联机服务节点", ns != null)
	if ns != null:
		var saved_role: int = int(ns.get("role"))
		var pos: Vector3 = (_v as Node3D).global_position
		# 先造一份权威态放进本地镜像（standalone 直接写）。
		LOC_X.invalidate()
		_core.call("gm_drop", SPOT + Vector3(1.0, 0.0, 0.0))
		await _frames(2)
		_check("回执取证准备：本地镜像有 1 份核心", int(_scan()["count"]) == 1,
			LOC_X.describe(tree))

		# 6a 旧协议「放入」回执：carrier=车 / in_trunk=true → 应反推 TRUNK。
		ns.set("role", NetDefsX.Role.CLIENT)
		_core.call("net_apply_state", false, _v, pos, "", true)
		var a := _scan()
		_check("旧 5 参放入回执 → 镜像 TRUNK / 恰好 1 份",
			str(a["state"]) == LOC_X.STATE_TRUNK and int(a["count"]) == 1,
			LOC_X.describe(tree))
		ns.set("role", saved_role)

		# 6b 旧协议「取出」回执：carrier=null / is_destroyed=false，
		#     旧反推会判成 INSTALLED，把刚同步好的镜像整份清掉。
		ns.set("role", NetDefsX.Role.CLIENT)
		_core.call("net_apply_state", false, null, pos, "", false)
		var b := _scan()
		_check("旧 5 参取出回执 → 不得把镜像清成 INSTALLED / LOST",
			int(b["count"]) == 1 and str(b["state"]) != LOC_X.STATE_INSTALLED \
				and str(b["state"]) != LOC_X.STATE_LOST, LOC_X.describe(tree))
		ns.set("role", saved_role)

		# 6c 显式四态 + 找不到的 holder：镜像仍不得凭空丢失。
		ns.set("role", NetDefsX.Role.CLIENT)
		_core.call("net_apply_state", false, null, pos, "", true,
			LOC_X.STATE_TRUNK, "NoSuchVehicle")
		var c := _scan()
		_check("holder 找不到时客户端镜像不丢核心（有兜底）",
			int(c["count"]) == 1, LOC_X.describe(tree))
		ns.set("role", saved_role)
		_say("BUG.55 ⑤ 客户端回执\n放入=%s / 取出=%s / holder缺失=%s（三者均须 1 份）" % [
			LOC_X.describe(tree), str(int(b["count"])), str(int(c["count"]))])
		await _shot("bug55_05_remote_receipt.png")
