extends Node
## 队伍物资面板验收（要出图，**不能加 --headless**）：
##   1) 面板能建起来、标题是"蓝队 · 队伍物资"；
##   2) 正文只出现本队数据（不出现橙队 id / "橙队"）；
##   3) 前线基地卡 ≥ 3 张（"可复活"至少 3 次）；
##   4) 开着时 UiGuard 认为鼠标归 UI；Esc 能关；
##   5) 出 1280×720 / 1920×1080 两张图。
##
## 用法：
##   godot --path D:\GodotProject\warducks --resolution 1280x720 \
##         res://games/duckov/tools/logi_team_ui_probe.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const PANEL_SCRIPT := "res://games/duckov/scripts/logistics/v2/team_logi_panel.gd"
## 主场景起飞要几帧（AI / 物理 / 后勤实体摆位）
const WARMUP := 90

var _vp: SubViewport = null
## 用 CanvasLayer 装（脚本是运行时挂上去的）：typed TeamLogiPanel 会在 set_script 前赋值失败
var _panel: CanvasLayer = null
var _frames := 0
var _step := 0
var _fails := 0
var _checks := 0


func _ready() -> void:
	_vp = SubViewport.new()
	_vp.size = Vector2i(1280, 720)
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_vp.add_child((load(MAIN) as PackedScene).instantiate())


func _process(_delta: float) -> void:
	_frames += 1
	if _frames < WARMUP:
		return
	match _step:
		0:
			_step = 1
			_await(3)
		1:
			_step = 2
			_open_panel()
			_await(3)
		2:
			_step = 3
			_check_ui()
			_save("res://games/duckov/tools/_team_logi_1280.png")
		3:
			_step = 4
			_vp.size = Vector2i(1920, 1080)
			_await(4)
		4:
			_step = 5
			_save("res://games/duckov/tools/_team_logi_1920.png")
			_check_close()
		5:
			_step = 6
			_press_l()
		6:
			_step = 7
			_check("L 键能打开队伍物资面板", TeamLogiPanel.is_open)
			_press_l()
		7:
			_step = 8
			_check("再按一次 L 收起", not TeamLogiPanel.is_open)
			_open_enemy()
			_await(4)
		8:
			_step = 9
			_check_enemy()
			_save("res://games/duckov/tools/_team_logi_enemy_1920.png")
			_close_enemy()
			_await(60)
		9:
			_step = 10
			_save("res://games/duckov/tools/_team_enemy_cluster.png")
			print("[team-ui] 断言 %d 条，失败 %d 条" % [_checks, _fails])
			get_tree().quit(0 if _fails == 0 else 1)


func _await(n: int) -> void:
	for _i in n:
		await get_tree().process_frame


func _open_panel() -> void:
	var player := get_tree().get_first_node_in_group("player")
	_check("主场景里有玩家", player != null)
	var bound := false
	if InputMap.has_action("team_logi"):
		for ev in InputMap.action_get_events("team_logi"):
			var k := ev as InputEventKey
			if k != null and (k.keycode == KEY_L or k.physical_keycode == KEY_L):
				bound = true
	_check("team_logi 键位绑在 L", bound)
	if player == null:
		return
	_panel = CanvasLayer.new()
	_panel.name = "TeamLogiPanelProbe"
	_panel.set_script(load(PANEL_SCRIPT))
	_vp.add_child(_panel)
	_check("面板节点能建起来", _panel is TeamLogiPanel)
	if _panel is TeamLogiPanel:
		_panel.call("_open", player)


func _check_ui() -> void:
	if _panel == null:
		_check("面板存在", false)
		return
	_check("面板开着", TeamLogiPanel.is_open and _panel.visible)
	_check("UiGuard 认为鼠标归 UI", UiGuard.mouse_taken())
	var text := _text(_panel)
	var title: Label = _panel.get("_title") as Label
	_check("标题是蓝队", "蓝队 · 队伍物资" in text, "" if title == null else title.text)
	_check("正文不出现橙队 id", not "_o" in text)
	_check("正文不出现橙队字样", not "橙队" in text)
	_check("前线基地卡 ≥ 3 张", text.count("可复活") >= 3,
		"%d 张" % text.count("可复活"))
	_check("有物资段", "本队物资" in text)
	_check("有缺口段", "缺口榜" in text)
	_check("有共享资源田段", "共享资源田" in text)
	_check("底部有操作提示", "到设施按 E" in text)


func _check_close() -> void:
	if _panel == null:
		return
	var ev := InputEventKey.new()
	ev.keycode = KEY_ESCAPE
	ev.pressed = true
	_panel.call("_unhandled_input", ev)
	_check("Esc 能关", not TeamLogiPanel.is_open and not _panel.visible)


## 切到橙队看同一块面板：标题变橙队、正文出现 *_o 站点、仍是 3 张前线卡。
func _open_enemy() -> void:
	var player := get_tree().get_first_node_in_group("player")
	if player == null or _panel == null:
		return
	# 先把人的阵营换成橙队，再开面板：面板读的是 FactionDefs.faction_of(player)
	FactionDefs.assign(player, FactionDefs.ENEMY)
	_panel.call("_open", player)


func _check_enemy() -> void:
	var text := _text(_panel)
	var title: Label = _panel.get("_title") as Label
	_check("橙队面板标题", "橙队 · 队伍物资" in text, "" if title == null else title.text)
	_check("橙队面板有橙队站点", "_o" in text)
	_check("橙队仍是 3 张前线卡", text.count("可复活") >= 3,
		"%d 张" % text.count("可复活"))
	var orange := 0
	var grounded := true
	for n in get_tree().get_nodes_in_group("logi_v2_site"):
		var s := n as Node3D
		if s == null or not str(s.get("site_id")).ends_with("_o"):
			continue
		orange += 1
		if s.global_position.y < -0.5:
			grounded = false
	_check("橙队 9 个站点实体都在场上", orange == 9, "%d 个" % orange)
	_check("橙队站点都落在地面上", grounded)


## 关面板、把玩家阵营还原成蓝队，再把人送到橙队厂区拍一张现场图。
func _close_enemy() -> void:
	var player := get_tree().get_first_node_in_group("player")
	if _panel != null:
		var ev := InputEventKey.new()
		ev.keycode = KEY_ESCAPE
		ev.pressed = true
		_panel.call("_unhandled_input", ev)
	_check("橙队面板也能关", not TeamLogiPanel.is_open)
	if player == null:
		return
	FactionDefs.assign(player, FactionDefs.ALLY)
	# 橙队厂区（refinery_safe_o 一带）：落在地面上方，让镜头跟过去
	player.global_position = Vector3(1730.0, 8.0, -200.0)


## 真按键：走 Input 动作映射（project.godot 里 team_logi = L），
## 和玩家按 L 是同一条路：player._just("team_logi") → TeamLogiPanel.toggle()
func _press_l() -> void:
	# 用 action_press：parse_input_event 的 just_pressed 会在同一帧就被清掉，
	# 等玩家下一次 _physics_process 时已经读不到了。
	Input.action_press("team_logi", 1.0)
	await get_tree().physics_frame
	await get_tree().physics_frame
	Input.action_release("team_logi")
	await get_tree().physics_frame


func _text(n: Node) -> String:
	var out := ""
	for c in n.get_children():
		if c is Label:
			out += (c as Label).text + "\n"
		out += _text(c)
	return out


func _check(desc: String, ok: bool, detail := "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
	print("[team-ui] [%s] %s ｜ %s" % ["PASS" if ok else "FAIL", desc, detail])


func _save(path: String) -> void:
	var img := _vp.get_texture().get_image()
	if img == null:
		_check("截图 %s" % path, false, "拿到空图")
		return
	img.save_png(path)
	print("[team-ui] 截图 %s（%dx%d）" % [path, img.get_width(), img.get_height()])
