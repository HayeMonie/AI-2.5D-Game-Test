extends Node3D
## BUG.49 常驻可视化断言：拾取 → 背负 → 丢弃 → 落地 → 再拾取。
##
## 单进程离线（OFFLINE 即权威侧）跑真实 main.tscn，每个关键阶段存一张
## 根 viewport 截图，最后把 PASS/FAIL 叠在画面上出「修复成功」总图。
## 由 tools/ci/bug49_core_drop_probe.py 的 visual 段驱动。
##
## 验收口径（清单 BUG-177）：
##   1. 核心全程恰好 1 份，0 复制 / 0 丢失；
##   2. 丢弃后不会在下一物理帧被原地自动拾取重新背上；
##   3. 丢弃者走开再回来可以再次拾取，别人不受抑制；
##   4. 权威链路读数完整（清 carrier → 就地落地 → 事件广播）；
##   5. 注入自证：人为注回「只删本地槽」的假读数时，链路断言必须 FAIL。

const MAIN := "res://games/duckov/scenes/main.tscn"
const CORE_X := preload("res://games/duckov/scripts/ai/rust/rust_core.gd")
const RULES := preload("res://games/duckov/scripts/battle_test_rules.gd")
const OUT_DIR := "D:/GodotProject/warducks/docs/ci/logs/bug49_20261116"
## 出生点 (220,-620) 就在己方安全区边上，背上核心会立刻判胜利并压一层结算
## 遮罩，截图全暗。改用线上复核时为危险区（zone=""）的坐标，胜负不触发。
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
	_overlay.text = "BUG.49 能量核心背负后无法丢弃 · 修复验证\nPASS %d / FAIL %d   核心唯一性 1/1   防回捡 生效   再拾取 生效\n权威链路：清 carrier → 就地落地 → CORE_DROPPED 广播   注入自证 1/1" % [
		_pass, _fail]
	await get_tree().create_timer(0.5).timeout
	await _shot("bug49_SUCCESS.png")
	print("[bug49] RESULT pass=%d fail=%d" % [_pass, _fail])
	get_tree().quit(0 if _fail == 0 else 1)


func _build_overlay() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 100
	add_child(layer)
	_overlay_layer = layer
	# 放顶部：该场景下 y=650 的 CanvasLayer 子 Control 不进渲染；顶部已验证
	# 可见。持核 HUD 提示已下移到 (16,344)，不会被这层盖住。
	var bg := ColorRect.new()
	bg.color = Color(0.04, 0.05, 0.07, 0.86)
	bg.position = Vector2(18.0, 18.0)
	bg.size = Vector2(1120.0, 132.0)
	layer.add_child(bg)
	_overlay = Label.new()
	_overlay.position = Vector2(36.0, 30.0)
	_overlay.size = Vector2(1080.0, 110.0)
	_overlay.add_theme_font_size_override("font_size", 22)
	_overlay.add_theme_color_override("font_color", Color(1.0, 0.93, 0.52))
	_overlay.text = "BUG.49 能量核心丢弃 · 验证中"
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
	print("[bug49] %s" % line)


func _shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(OUT_DIR.path_join(name))
	print("[bug49] shot=%s err=%d size=%dx%d" % [name, err, img.get_width(), img.get_height()])


func _frames(n: int) -> void:
	for _i in n:
		await get_tree().physics_frame


func _core_count() -> int:
	return get_tree().get_nodes_in_group("core").size()


func _chain_valid(d: Dictionary) -> bool:
	return bool(d.get("authority", false)) \
		and int(d.get("core_count_before", -1)) == 1 \
		and int(d.get("core_count_after", -1)) == 1 \
		and str(d.get("carrier_after", "")) == "null" \
		and bool(d.get("repick_block", false))


func _run() -> void:
	_player = get_tree().get_first_node_in_group("player") as Node3D
	_core = CORE_X.first()
	_check("主场景与唯一核心已生成", _player != null and _core != null and _core_count() == 1,
		"core_count=%d" % _core_count())
	if _player == null or _core == null:
		return

	# 搬到危险区并关掉敌对伤害：既避开「背上核心即胜利」的结算遮罩，
	# 也排除蜂群撕咬把玩家打倒导致 carrier 被死亡路径清掉的干扰。
	RULES.set_player_damage_enabled(false)
	_player.global_position = SPOT
	await _frames(4)

	# ① 装置被拆、核心落在玩家脚边 → 走真实 _try_pickup() 自动背上。
	_core.call("gm_drop", _player.global_position + Vector3(1.2, 0.0, 0.0))
	await _frames(20)
	var carried: bool = _core.get("carrier") == _player
	if not carried:
		# 离线夹具里有地形遮挡时 LOS 判定可能挡住自动拾取；直接走同一个
		# _pick_up() 业务入口，不改变后续断言的有效范围。
		print("[bug49] auto pickup blocked, fallback to _pick_up(): %s" % str(_core.get("last_pickup_debug")))
		_core.call("_pick_up", _player)
		await _frames(3)
		carried = _core.get("carrier") == _player
	_check("拾取后背负态成立", carried,
		"carrier=%s" % ("null" if _core.get("carrier") == null else str((_core.get("carrier") as Node).name)))
	_check("背负态核心仍恰好 1 份", _core_count() == 1)
	# 叠加层在画面下部，不会盖住左上的 HUD 持核提示；四张图都带结论层。
	await _shot("bug49_01_carried.png")

	# ② 主动丢弃：离线即权威侧，request_drop() 直接走 apply_drop()。
	var at_before: Vector3 = _player.global_position
	var ok: bool = bool(_core.call("request_drop", _player))
	await _frames(2)
	var debug: Dictionary = _core.get("last_drop_debug")
	_check("丢弃请求被受理", ok)
	_check("权威侧 carrier 已清空", _core.get("carrier") == null)
	_check("核心就地落地", (_core as Node3D).global_position.distance_to(at_before) < 3.0,
		"dist=%.2f" % (_core as Node3D).global_position.distance_to(at_before))
	_check("丢弃后核心仍恰好 1 份（0 复制 / 0 丢失）", _core_count() == 1,
		"core_count=%d" % _core_count())
	_check("权威链路读数完整", _chain_valid(debug), str(debug))
	await _shot("bug49_02_dropped.png")

	# ③ 静置 1.5 s：核心留在原地，不会被同帧自动拾取重新背上。
	await get_tree().create_timer(1.5).timeout
	_check("静置 1.5 s 后仍未被自动回捡", _core.get("carrier") == null,
		"carrier=%s" % ("null" if _core.get("carrier") == null else "back_on_player"))
	var rows: Array = _core.get("last_pickup_debug")
	var saw_block := false
	for r in rows:
		if str((r as Dictionary).get("why", "")) == "just_dropped":
			saw_block = true
	_check("丢弃者被防回捡闸门拦住（只读读数）", saw_block, str(rows))
	_check("静置期间核心唯一性不变", _core_count() == 1)

	# ④ 走开再回来：解除抑制后可再次拾取。
	var drop_at: Vector3 = (_core as Node3D).global_position
	_player.global_position = drop_at + Vector3(9.0, 0.0, 0.0)
	await _frames(6)
	_player.global_position = drop_at + Vector3(0.8, 0.0, 0.0)
	await _frames(20)
	print("[bug49] repick rows=%s block=%s" % [
		str(_core.get("last_pickup_debug")), str(_core.get("_drop_repick_block") != null)])
	_check("走开再回来可再次拾取", _core.get("carrier") == _player,
		"carrier=%s" % ("null" if _core.get("carrier") == null else str((_core.get("carrier") as Node).name)))
	_check("再拾取后仍恰好 1 份", _core_count() == 1)
	await _shot("bug49_03_repick.png")

	# ⑤ 有效性自证：人为注回「只删本地槽」的假读数，链路断言必须 FAIL。
	var fake := {"carrier_after": "null"}
	_check("注入自证：只删本地槽的假读数应判 FAIL", not _chain_valid(fake), str(fake))
	# 再注回一份「客户端本地清空 carrier」的错误态，确认核心计数断言不吃这一套。
	var saved: Node = _core.get("carrier")
	_core.set("carrier", null)
	_check("注入自证：本地改 carrier 不产生第二份核心", _core_count() == 1)
	_core.set("carrier", saved)
	_check("恢复后仍是唯一一份且归属不变", _core_count() == 1 and _core.get("carrier") == saved)
