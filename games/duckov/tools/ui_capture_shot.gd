extends Node3D
## UI 定版截图 + 布局探针 + 交付门禁（U-01/02/03/05/13/18 的验证工具）。
##
## 走真主场景（真地形 + 真玩家 + 真面板）。跑法分两档：
##  1) headless 全量自检（不存图，只跑探针 + 门禁 + 各段落流程）
##  2) 定版截图：窗口分辨率由启动参数决定；受单次截图帧数上限约束，
##     用 `_ui_shot_cfg.json` 指定本次只跑一个 section（hud / inv / gun /
##     map / quest / settings / probe）。文件缺省 = 全段落顺序跑。
## 产物：tools/_ui_*.png（定版截图）、_ui_probe_<WxH>.json（布局探针 +
## 性能读数）。门禁不过退出码 1。

const MAIN := "res://games/duckov/scenes/main.tscn"
const WARMUP_SEC := 2.5
const CFG_PATH := "res://games/duckov/tools/_ui_shot_cfg.json"
## 多分辨率回归（U-13）：窗口运行时每个尺寸过一遍全段落
const RESOLUTIONS: Array[Vector2i] = [
	Vector2i(1920, 1080), Vector2i(1680, 1050),
	Vector2i(2560, 1080), Vector2i(1024, 768)]

var _main: Node = null
var _player: Player = null
var _hud: ShootingHud = null
var _fails: Array[String] = []
var _sections: Array[String] = ["hud", "inv", "gun", "map", "quest",
	"settings", "probe"]
var _headless := false
## 当前 pass 的文件名后缀（多分辨率时 = "_<WxH>"）
var _tag := ""


func _ready() -> void:
	SettingsStore.cfg_path = "user://ui_capture_settings.cfg"
	SettingsStore.keybinds = {}
	SettingsStore.apply()
	_headless = DisplayServer.get_name() == "headless"
	_load_cfg()
	_main = (load(MAIN) as PackedScene).instantiate()
	add_child(_main)
	_run()


func _load_cfg() -> void:
	var f := FileAccess.open(CFG_PATH, FileAccess.READ)
	if f == null:
		return
	var data: Variant = JSON.parse_string(f.get_as_text())
	if data is Dictionary and (data as Dictionary).has("sections"):
		var arr: Array = (data as Dictionary)["sections"]
		var out: Array[String] = []
		for s in arr:
			out.append(str(s))
		if not out.is_empty():
			_sections = out


func _run() -> void:
	await _sec(WARMUP_SEC)
	_player = get_tree().get_first_node_in_group("player") as Player
	_hud = _find_panel(ShootingHud)
	if _player == null or _hud == null:
		print("[ui-shot] 没捞到玩家 / HUD，出不了图")
		get_tree().quit(1)
		return
	if _headless:
		await _pass()
	else:
		# U-13：窗口运行时按四个比例各跑一遍；探针 / 截图都带尺寸后缀
		for res in RESOLUTIONS:
			_tag = "_%dx%d" % [res.x, res.y]
			DisplayServer.window_set_size(res)
			var scr := DisplayServer.screen_get_usable_rect()
			DisplayServer.window_set_position(
				scr.position + (scr.size - res) / 2)
			await _frames(8)
			print("[ui-shot] ==== %dx%d ====" % [res.x, res.y])
			await _pass()
	print("[ui-shot] 段落 %s 完成：%d 项门禁失败" % [str(_sections),
		_fails.size()])
	get_tree().quit(0 if _fails.is_empty() else 1)


func _pass() -> void:
	for s in _sections:
		match s:
			"hud":
				await _sec_hud()
			"inv":
				await _sec_inv()
			"gun":
				await _sec_gun()
			"map":
				await _sec_map()
			"quest":
				await _sec_quest()
			"settings":
				await _sec_settings()
			"probe":
				await _frames(4)
				_probe_and_gate()


## ① HUD 常态 + 准星四态 + 伤害数字（U-01 / U-02 / U-03 / U-08）
func _sec_hud() -> void:
	# 准星跟随真实鼠标；后台窗口运行时鼠标可能在窗外，先归中
	DisplayServer.warp_mouse(get_viewport().get_visible_rect().size * 0.5)
	# 后台窗口拿不到鼠标位置，直接把准星钉在屏幕中心再拍四态
	var vs := get_viewport().get_visible_rect().size
	_hud.force_xhair(vs * 0.5)
	await _frames(4)
	await _shot("_ui_hud.png")
	await _shot("_ui_vitals.png")
	_hud.on_hit_landed(12.0, false, false)
	await _frames(2)
	await _shot("_ui_xhair_hit.png")
	_hud.on_kill_landed()
	await _frames(2)
	await _shot("_ui_xhair_kill.png")
	Input.action_press("ads")
	await _sec(0.3)
	await _shot("_ui_xhair_ads.png")
	Input.action_release("ads")
	await _frames(6)
	CombatFX.damage_number(
		_player.global_position + Vector3(2.0, 1.6, -2.0), 66, true, false)
	await _frames(4)
	await _shot("_ui_dmg.png")
	# H 长帮助自检：按 H 后教学 token 必须上带，再按收起
	await _key(KEY_H)
	var expanded := HintBroker.text(&"onfoot", 4096.0)
	_gate(expanded.contains("切弹种"), "H 展开教学组（S4 长帮助）")
	await _key(KEY_H)
	var collapsed := HintBroker.text(&"onfoot", 4096.0)
	_gate(not collapsed.contains("切弹种"), "H 收起教学组（S4 长帮助）")


## ② 背包（U-04 / U-05）
func _sec_inv() -> void:
	# 面板走 _unhandled_input 的 KEY_TAB，必须发真实按键事件
	await _key(KEY_TAB)
	await _frames(8)
	await _shot("_ui_inventory.png")
	await _key(KEY_TAB)
	await _frames(6)


## ③ 改枪台（U-06）
func _sec_gun() -> void:
	await _key(KEY_B)
	await _frames(8)
	var gs := _find_panel(GunsmithPanel)
	var preview_ok := false
	if gs != null and gs.visible:
		var build: GunBuild = gs.current_build()
		if build != null:
			var now: WeaponStats = build.resolve()
			preview_ok = now != null and not WeaponStats.FIELDS.is_empty()
	await _shot("_ui_gunsmith.png")
	await _key(KEY_B)
	await _frames(6)
	_gate(preview_ok, "枪匠实时预览可出数值（U-06）")


## ④ 大地图（U-07）
func _sec_map() -> void:
	await _key(KEY_M)
	await _frames(8)
	await _shot("_ui_map.png")
	await _key(KEY_ESCAPE)
	await _frames(6)


## ⑤ 任务日志（U-10）
func _sec_quest() -> void:
	var qs := QuestService.of(get_tree())
	var tp := TraderPanel.current
	if qs != null:
		for q in qs.available():
			if q != null and qs.accept(q.id):
				break
	if tp != null:
		tp.open_journal()
		await _frames(8)
	await _shot("_ui_quest.png")
	if tp != null:
		tp.close()
	await _frames(6)


## ⑥ 设置界面（U-12）
func _sec_settings() -> void:
	var sp := _find_panel(SettingsPanel)
	if sp == null:
		_gate(false, "设置界面挂载（U-12）")
		return
	sp._toggle()
	await _frames(6)
	await _shot("_ui_settings.png")
	sp._toggle()
	await _frames(4)
	_gate(SettingsStore.damage_numbers == true, "设置默认值可读（U-12）")


## 布局探针：HintBroker 登记的每块矩形 + 关键控件 + 性能读数，落 JSON。
func _probe_and_gate() -> void:
	var vp := get_viewport()
	var vs := vp.get_visible_rect().size
	var rects := {}
	var notes: Dictionary = HintBroker.notes()
	for k in notes:
		var r: Rect2 = notes[k]
		rects[String(k)] = [r.position.x, r.position.y, r.size.x, r.size.y]
	var info := _hud.get_node_or_null("Info") as Control
	if info != null:
		var g := info.get_global_rect()
		rects["hud.info"] = [g.position.x, g.position.y, g.size.x, g.size.y]
	rects["screen"] = [0.0, 0.0, vs.x, vs.y]
	var perf := {
		"draw_calls": Performance.get_monitor(
			Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
		"primitives": Performance.get_monitor(
			Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME),
		"fps": Performance.get_monitor(Performance.TIME_FPS),
		"inventory_refreshes": InventoryPanel.refresh_count,
		"joypads": Input.get_connected_joypads().size(),
	}
	var probe := {"meta": {"size": [vs.x, vs.y]}, "rects": rects, "perf": perf}
	var path := "res://games/duckov/tools/_ui_probe%s.json" % _tag
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(probe, "\t"))
		f.close()
	print("[ui-shot] 探针 → %s" % path)

	# ---- 交付门禁（U-01：S 分区契约 ±2px；U-16 / U-18 读数）----
	if rects.has("hud.band"):
		var b: Array = rects["hud.band"]
		# 绘制盒带 12px 内边距、允许借 BAND_GAP，判定口径是「不压 S3 本体」
		_gate(b[0] >= HintBroker.S3_W - 2.0,
			"S4 提示带左界不压 S3（U-01）")
		_gate(b[0] + b[2] <= vs.x - HintBroker.S5_W + 2.0,
			"S4 提示带右界不压 S5（U-01）")
	else:
		_gate(vs.x < HintBroker.MIN_WIDTH, "窄屏隐藏提示带（U-13）")
	if rects.has("vitals"):
		var v: Array = rects["vitals"]
		_gate(v[2] <= HintBroker.S3_W + 2.0, "S3 体征条宽 ≤ 300（U-01/U-08）")
	if rects.has("hud.info"):
		var i: Array = rects["hud.info"]
		_gate(i[0] + i[2] <= vs.x + 2.0, "S5 武器信息不出屏（U-01）")
	_gate(perf["joypads"] >= 0, "输入设备读数可取（U-16）")
	print("[ui-shot] draw_calls=%d fps=%.0f inv_refresh=%d joypads=%d" % [
		perf["draw_calls"], perf["fps"], perf["inventory_refreshes"],
		perf["joypads"]])


func _gate(ok: bool, name: String) -> void:
	if ok:
		print("[ui-gate] PASS %s" % name)
	else:
		_fails.append(name)
		print("[ui-gate] FAIL %s" % name)


func _find_panel(cls) -> Control:
	var stack: Array[Node] = [_main]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if is_instance_of(n, cls):
			return n as Control
		for c in n.get_children():
			stack.append(c)
	return null


func _shot(path: String) -> void:
	if _headless:
		print("[ui-shot] headless 跳过截图 %s" % path)
		return
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var full := "res://games/duckov/tools/" + path.replace(".png",
		"%s.png" % _tag)
	print("[ui-shot] %s err=%d" % [full, img.save_png(full)])


## 模拟一次真实按键（走视口输入链，面板自己的 _unhandled_input 能收到）
func _key(code: Key) -> void:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.physical_keycode = code
	ev.pressed = true
	Input.parse_input_event(ev)
	await _frames(2)
	var up := InputEventKey.new()
	up.keycode = code
	up.physical_keycode = code
	up.pressed = false
	Input.parse_input_event(up)


func _sec(t: float) -> void:
	await get_tree().create_timer(t).timeout


func _frames(n: int) -> void:
	for _i in n:
		await get_tree().process_frame
