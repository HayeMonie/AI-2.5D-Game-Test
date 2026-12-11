extends Node
## BUG.48 实机取证：真实联机客户端 + GM 面板按钮 + Godot 视口自截图。
##
## 两种运行方式（与 bug40_join_shot.gd 同构）：
## 1) 工具场景作 current_scene：Godot 直启本 .tscn，脚本把 main.tscn
##    deferred 挂到 /root/Main —— 联机 RPC 依赖两端节点绝对路径一致。
##    root 在 _ready 期间正忙，直接 add_child 会被拒（Godot 报错建议
##    add_child.call_deferred）。
## 2) 桌面包 autoload：临时把本脚本登记进 project.godot 的 [autoload]，
##    再用 join_game.bat 启动；只有环境变量 WARDUCKS_BUG48=1 才激活，
##    其它同机 Godot 进程（含其它 agent 的验证客户端）立刻 queue_free。
##
## 产物：docs/04_开发报告/BUG48_截图/ 下每个阶段 1 张全屏 + 2 张特写、
## 1 张「修复成功」总图，以及 report.json。不修改任何产品逻辑。

const MAIN := "res://games/duckov/scenes/main.tscn"
const OUT_DIR := "D:/GodotProject/warducks/docs/04_开发报告/BUG48_截图"

var _panel: GmPanel = null
var _net: NetService = null
var _scroll: ScrollContainer = null
var _report := {}
var _pass := 0
var _fail := 0
var _handled_picks := {}
var _gui := false
var _overlay: Label = null
var _bg: ColorRect = null


func _ready() -> void:
	_gui = DisplayServer.get_name() != "headless"
	var armed := OS.get_environment("WARDUCKS_BUG48") == "1"
	if get_tree().current_scene != self and not armed:
		# autoload 休眠：不影响同机其它 Godot 进程。
		queue_free()
		return
	DirAccess.make_dir_recursive_absolute(OUT_DIR)
	if get_tree().current_scene == self:
		var m := (load(MAIN) as PackedScene).instantiate()
		m.name = "Main"
		get_tree().root.add_child.call_deferred(m)
		await get_tree().create_timer(0.4).timeout
	_log("mode=%s gui=%s" % [
		"scene" if get_tree().current_scene == self else "autoload", str(_gui)])
	_run.call_deferred()


func _log(s: String) -> void:
	print("[gm-hp-visual] %s" % s)


# ---------------------------------------------------------------- 就绪等待


func _walk_panel(n: Node) -> GmPanel:
	if n is GmPanel:
		return n as GmPanel
	for c in n.get_children():
		var r := _walk_panel(c)
		if r != null:
			return r
	return null


func _walk_scroll(n: Node) -> ScrollContainer:
	if n is ScrollContainer:
		return n as ScrollContainer
	for c in n.get_children():
		var r := _walk_scroll(c)
		if r != null:
			return r
	return null


func _auto_pick_team() -> void:
	# 按实例处理，不设一次性标志：服务器可能二次弹出选队面板，残留的面板会
	# 盖住截图中央。发出 picked 后直接 queue_free（直接 emit 不会走 UI 自己的
	# _choose()，那里面才有 queue_free）。
	for ui in get_tree().get_nodes_in_group("TeamPick"):
		if not is_instance_valid(ui) or _handled_picks.has(ui.get_instance_id()):
			continue
		_handled_picks[ui.get_instance_id()] = true
		if ui.has_signal("picked"):
			ui.emit_signal("picked", "ally")
		ui.queue_free()
		_log("team picked ally, ui removed id=%d" % ui.get_instance_id())


func _clear_team_pick() -> void:
	for ui in get_tree().get_nodes_in_group("TeamPick"):
		if is_instance_valid(ui):
			ui.queue_free()


func _wait_ready() -> bool:
	var deadline := Time.get_ticks_msec() + 90000
	var last := Time.get_ticks_msec() - 6000
	while Time.get_ticks_msec() < deadline:
		_auto_pick_team()
		_net = NetService.of(get_tree())
		if _panel == null or not is_instance_valid(_panel):
			_panel = _walk_panel(get_tree().root)
		if _panel != null and not _panel.visible:
			_panel._toggle()
		# 只等联机链路与本地面板。_give_authorized 只是 gm.roster 只读探针的
		# 展示态，self.hp 的 IP 白名单由 ServerGm.execute_client 独立校验；
		# 真正的权限证据是后面的扣/加血权威回执，而不是这个展示位。
		if _net != null and _net.local_player() != null and _panel != null:
			return true
		if Time.get_ticks_msec() - last > 5000:
			last = Time.get_ticks_msec()
			_log("WAIT t=%ds net=%s player=%s panel=%s auth=%s path=%s teampick=%s" % [
				Time.get_ticks_msec() / 1000, str(_net != null),
				str(_net.local_player() != null if _net != null else false),
				str(_panel != null),
				str(_panel._give_authorized if _panel != null else false),
				str(_net.get_path()) if _net != null else "-",
				str(get_tree().root.get_node_or_null("TeamPick") != null)])
		await get_tree().create_timer(0.25).timeout
	return false


# ---------------------------------------------------------------- 主流程


func _run() -> void:
	if not await _wait_ready():
		_finish("not_ready")
		return
	_scroll = _walk_scroll(_panel)
	if _scroll != null:
		_scroll.scroll_vertical = 0
	await get_tree().create_timer(1.5).timeout
	var a := _panel._attr()
	if a == null or a.health == null:
		_finish("no_attributes")
		return
	var hp0 := float(a.health.current_health)
	_report["hp_before"] = hp0
	_report["max_health"] = float(a.health.max_health())
	_report["role"] = int(_net.role)
	_report["net_path"] = str(_net.get_path())
	_report["net_id"] = int(_net.local_player().net_id)
	_report["gm_authorized"] = _panel._give_authorized
	_report["gm_permission"] = _panel._gm_status.text if _panel._gm_status != null else ""
	_check("初始满血 200 / 200", is_equal_approx(hp0, 200.0), "hp=%.1f" % hp0)
	_check("GM 面板未被服务器拒绝", not str(_report["gm_permission"]).contains("被拒绝"),
		str(_report["gm_permission"]))
	_check("RPC 节点路径与服务器一致", str(_report["net_path"]) == "/root/Main/NetService",
		str(_report["net_path"]))
	_report["status_initial"] = _panel._status.text
	await _shot("01_初始_HP", "初始")

	# 扣血：客户端只发 self.hp，权威结算后由状态包推回。
	# 状态包可能先于 gm_result 回执到达（低 FPS 下尤甚），所以显式等回执文本。
	_panel._gm_hp(-20.0)
	await _wait_hp(hp0 - 20.0)
	await _wait_notice("扣血")
	var hp1 := float(a.health.current_health)
	_report["hp_after_damage"] = hp1
	_report["notice_damage"] = _panel._notice.text
	_report["status_damage"] = _panel._status.text
	_check("扣血 20 生效 200 → 180", is_equal_approx(hp1, hp0 - 20.0), "hp=%.1f" % hp1)
	_check("扣血回执落在 GM 面板", str(_report["notice_damage"]).contains("180"),
		str(_report["notice_damage"]))
	_check("HUD 状态行同帧跟随", str(_report["status_damage"]).contains("180"),
		str(_report["status_damage"]).substr(0, 40))
	await _shot("02_扣血20生效", "扣血")

	# 稳定性：60+ 个 30 Hz 权威状态包之后不得被回退。
	await get_tree().create_timer(2.2).timeout
	var hp1b := float(a.health.current_health)
	_check("60+ 权威状态包后血量不回退", is_equal_approx(hp1b, hp0 - 20.0),
		"hp=%.1f" % hp1b)

	# 加血：同一权威入口，回满上限。
	_panel._gm_hp(20.0)
	await _wait_hp(hp0)
	await _wait_notice("加血")
	# GM 面板状态行每 0.2 s 才刷一次，低 FPS 下会落后于权威血量；等它跟上
	# 再记录，避免 report 里出现「HP 已回 200、状态行仍写 180」的假矛盾。
	await _wait_status("HP %.0f / %.0f" % [hp0, _report["max_health"]])
	var hp2 := float(a.health.current_health)
	_report["hp_after_heal"] = hp2
	_report["notice_heal"] = _panel._notice.text
	_report["status_heal"] = _panel._status.text
	_check("加血 20 生效 180 → 200", is_equal_approx(hp2, hp0), "hp=%.1f" % hp2)
	_check("加血回执落在 GM 面板", str(_report["notice_heal"]).contains("200"),
		str(_report["notice_heal"]))
	_check("加血后 HUD 状态行刷新到 200",
		str(_report["status_heal"]).begins_with("HP %.0f / %.0f" % [hp0, _report["max_health"]]),
		str(_report["status_heal"]).substr(0, 24))
	await _shot("03_加血20生效", "加血")

	# gm.roster 只读授权探针可能晚于入场，最终态单独复核一次。
	_report["gm_authorized"] = _panel._give_authorized
	_report["gm_permission"] = _panel._gm_status.text if _panel._gm_status != null else ""
	_check("联机 GM 白名单最终已授权", _panel._give_authorized,
		str(_report["gm_permission"]))
	_show_overlay()
	await get_tree().create_timer(0.4).timeout
	await _shot("04_修复成功总图", "总结")
	_finish("done")


func _hp() -> float:
	return float(_panel._attr().health.current_health)


func _wait_hp(target: float) -> void:
	var deadline := Time.get_ticks_msec() + 12000
	while Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
		if is_equal_approx(_hp(), target):
			return
	_log("WAIT_HP timeout target=%.1f now=%.1f" % [target, _hp()])


func _wait_notice(verb: String) -> void:
	var deadline := Time.get_ticks_msec() + 12000
	while Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
		var t := str(_panel._notice.text)
		if t.contains(verb) and t.contains("生效"):
			return
	_log("WAIT_NOTICE timeout verb=%s notice=%s" % [verb, str(_panel._notice.text)])


func _wait_status(prefix: String) -> void:
	var deadline := Time.get_ticks_msec() + 10000
	while Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
		if str(_panel._status.text).begins_with(prefix):
			return
	_log("WAIT_STATUS timeout prefix=%s status=%s" % [prefix,
		str(_panel._status.text).substr(0, 24)])


func _check(label: String, ok: bool, detail := "") -> void:
	if ok:
		_pass += 1
	else:
		_fail += 1
	_log("%s %s | %s" % ["PASS" if ok else "FAIL", label, detail])


# ---------------------------------------------------------------- 截图


func _shot(stem: String, _stage: String) -> void:
	if not _gui:
		return
	_clear_team_pick()
	await get_tree().process_frame
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	if img == null or img.is_empty():
		_log("shot FAILED empty: %s" % stem)
		return
	var w := img.get_width()
	var h := img.get_height()
	var err := img.save_png(OUT_DIR + "/" + stem + ".png")
	_log("shot=%s err=%d size=%dx%d" % [stem, err, w, h])
	# 左下 HUD（生命条 / 数值）特写：从 74% 高度一直到底边。
	var hy := int(h * 0.74)
	var hud := img.get_region(Rect2i(0, hy, mini(430, w), h - hy))
	hud.resize(hud.get_width() * 2, hud.get_height() * 2, Image.INTERPOLATE_LANCZOS)
	hud.save_png(OUT_DIR + "/" + stem + "_HUD特写.png")
	# 右侧 GM 面板固定 430 px 宽：裁 450 px 留左余量，高度取 78% 才包得住
	# 「GM 权限 / HP 状态行 / 扣血加血回执 / 按钮」四段证据。
	var gx := maxi(w - 450, 0)
	var gm := img.get_region(Rect2i(gx, 0, w - gx, int(h * 0.78)))
	gm.resize(gm.get_width() * 2, gm.get_height() * 2, Image.INTERPOLATE_LANCZOS)
	gm.save_png(OUT_DIR + "/" + stem + "_GM面板特写.png")


func _show_overlay() -> void:
	if not _gui:
		return
	var layer := CanvasLayer.new()
	layer.layer = 250
	get_tree().root.add_child(layer)
	# 横幅只占左半屏：GM 面板是右侧 430 px 宽，不能被结论条压住。
	var sz := get_viewport().get_visible_rect().size
	var bx := 16.0
	var by := 14.0
	var bw := minf(670.0, sz.x * 0.56)
	_bg = ColorRect.new()
	_bg.color = Color(0.04, 0.05, 0.07, 0.90)
	_bg.position = Vector2(bx, by)
	_bg.size = Vector2(bw, 96.0)
	layer.add_child(_bg)
	_overlay = Label.new()
	_overlay.position = Vector2(bx + 14.0, by + 8.0)
	_overlay.size = Vector2(bw - 28.0, 82.0)
	_overlay.add_theme_font_size_override("font_size", 16)
	_overlay.add_theme_color_override("font_color", Color(1.0, 0.93, 0.55))
	_overlay.text = "BUG.48  GM 扣血 / 加血 · 修复成功\n" \
		+ "200 → 180 → 200   |   PASS %d / FAIL %d   |   60+ 状态包不回退\n" % [_pass, _fail] \
		+ "self.hp → apply_gm_hp_delta → 权威快照刷新 HUD"
	layer.add_child(_overlay)


# ---------------------------------------------------------------- 收尾


func _finish(reason: String) -> void:
	_report["reason"] = reason
	_report["pass"] = _pass
	_report["fail"] = _fail
	_report["gui"] = _gui
	var f := FileAccess.open(OUT_DIR + "/report.json", FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(_report, "\t"))
		f.close()
	_log("report=%s" % str(_report))
	_log("RESULT pass=%d fail=%d" % [_pass, _fail])
	get_tree().quit(0 if _fail == 0 and reason == "done" else 1)
