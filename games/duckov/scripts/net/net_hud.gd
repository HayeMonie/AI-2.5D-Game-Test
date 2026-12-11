class_name NetHud
extends CanvasLayer
## 联机 HUD（NET-20 / NET-21 / NET-22）：玩家列表、头顶名牌、聊天与快捷 ping、
## 断线 / 重连提示。由 `NetService.boot` 只在联机角色下挂载 ——
## 离线单机整层不存在，界面与现版完全一致。
##
## 全程序化构建（和 `net_team_pick` 一个路子），皮肤走 `DuckovSkin`。

const MAIN_MENU := "res://games/duckov/scenes/main_menu.tscn"
const RaidHudLayout := preload("res://games/duckov/scripts/ui/raid_hud_layout.gd")
const RaidHudBroker := preload("res://games/duckov/scripts/ui/hint_broker.gd")
const RaidHudGuard := preload("res://games/duckov/scripts/ui_guard.gd")
const CHAT_LINES := 6
const CHAT_TTL := 10.0
const PING_TTL := 8.0
## 建连 / 入场卡住多久后给出明确提示，避免玩家对着空场景等选队。
const JOIN_WARN_SEC := 5.0
const JOIN_RETRY_SEC := 5.0

var _net: NetService = null
## 聊天日志（最后 N 条），每条带倒计时
var _chat_rows: Array = []
var _chat_box: VBoxContainer = null
var _chat_input: LineEdit = null
var _list_box: VBoxContainer = null
var _list_panel: PanelContainer = null
var _list_toggle: Button = null
var _list_scroll: ScrollContainer = null
var _list_tick := 0.0
var _name_tick := 0.0
## net_id -> Label3D（头顶名牌）
var _name_tags: Dictionary = {}
## 世界 ping 标记（带倒计时）
var _pings: Array = []
## 断线 / 重连横幅
var _banner: Label = null
var _menu_at := 0.0
var _join_dialog: PanelContainer = null
var _join_label: Label = null
var _join_retry_at := 0
var _join_failed := false
var _join_wrap: CenterContainer = null


func _ready() -> void:
	layer = 90
	_net = get_parent() as NetService
	if _net == null:
		queue_free()
		return
	_net.event_received.connect(_on_event)
	var sess := _session()
	if sess != null:
		sess.disconnected.connect(_on_disconnected)
		sess.session_error.connect(_on_session_error)
		sess.roster_changed.connect(_refresh_list)
		if sess.has_signal("join_progress"):
			sess.join_progress.connect(_on_join_progress)
	_build_list()
	_build_chat()
	_build_banner()
	_build_join_dialog()


func _session() -> Node:
	return get_node_or_null("/root/NetSession")


# ---------------------------------------------------------------- 玩家列表（NET-20）

func _build_list() -> void:
	_list_panel = PanelContainer.new()
	add_child(_list_panel)
	_list_panel.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_list_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	var column := VBoxContainer.new()
	_list_panel.add_child(column)
	_list_toggle = Button.new()
	_list_toggle.focus_mode = Control.FOCUS_NONE
	_list_toggle.toggle_mode = true
	_list_toggle.toggled.connect(_toggle_roster)
	column.add_child(_list_toggle)
	_list_scroll = ScrollContainer.new()
	_list_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_list_scroll.hide()
	column.add_child(_list_scroll)
	_list_box = VBoxContainer.new()
	_list_box.add_theme_constant_override("separation", 2)
	_list_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list_scroll.add_child(_list_box)
	get_viewport().size_changed.connect(_layout_roster)
	_layout_roster()
	_refresh_list()


func _layout_roster() -> void:
	var view := get_viewport().get_visible_rect().size
	var map := RaidHudLayout.map_rect(view)
	var width := 240.0 if _list_toggle.button_pressed else map.size.x
	_list_panel.custom_minimum_size.x = width
	_list_panel.offset_left = map.end.x - view.x - width
	_list_panel.offset_right = map.end.x - view.x
	_list_panel.offset_top = map.end.y + maxf(42.0 * RaidHudLayout.scale_for(view), 36.0)
	_list_panel.reset_size()


func _toggle_roster(open: bool) -> void:
	_list_scroll.visible = open
	_layout_roster()
	_refresh_list()


func _refresh_list() -> void:
	if _list_box == null:
		return
	var sess := _session()
	if sess == null:
		return
	_list_toggle.text = "%s 玩家（%d）" % ["▴" if _list_toggle.button_pressed else "▾", sess.roster.size()]
	if not _list_toggle.button_pressed:
		return
	_list_scroll.custom_minimum_size.y = clampf(sess.roster.size() * 21.0, 21.0, 107.0)
	for c in _list_box.get_children():
		_list_box.remove_child(c)
		c.queue_free()
	for id in sess.roster:
		var row := sess.roster[id] as Dictionary
		var p := _net.avatar(int(id))
		var status := "入场中"
		if p != null and is_instance_valid(p):
			if p.is_dead():
				status = "阵亡"
			elif p.has_method("is_downed") and bool(p.call("is_downed")):
				status = "倒地"
			else:
				status = "存活"
		var ping := -1
		if int(id) == sess.local_id:
			ping = sess.ping_ms
		elif sess.has_method("rtt_of"):
			ping = sess.call("rtt_of", int(id))
		var l := Label.new()
		l.add_theme_font_size_override("font_size", 13)
		l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		l.text = "%s ｜ %s ｜ %s ｜ %s" % [
			str(row.get("name", "?")), FactionDefs.display_name(str(row.get("faction", ""))),
			("·" if ping < 0 else "%dms" % ping), status]
		_list_box.add_child(l)


# ---------------------------------------------------------------- 名牌（NET-20）

func _process(delta: float) -> void:
	if _list_panel != null:
		_list_panel.visible = not RaidHudGuard.mouse_taken()
		if _list_panel.visible:
			RaidHudBroker.note(&"net.roster", _list_panel.get_global_rect())
		else:
			RaidHudBroker.clear_note(&"net.roster")
	_tick_chat(delta)
	_tick_pings()
	_tick_banner(delta)
	_tick_join(delta)
	_name_tick += delta
	if _name_tick < 0.4:
		return
	_name_tick = 0.0
	_refresh_name_tags()
	_refresh_list()


func _exit_tree() -> void:
	RaidHudBroker.clear_note(&"net.roster")


func _refresh_name_tags() -> void:
	if _net == null:
		return
	var sess := _session()
	var alive_ids := {}
	for p in _net.avatar_list():
		if p == null or not is_instance_valid(p) or not (p is Player):
			continue
		var pl := p as Player
		if pl.net_role == NetDefs.Avatar.LOCAL:
			continue
		alive_ids[pl.net_id] = true
		var tag := _name_tags.get(pl.net_id) as Label3D
		if tag == null or not is_instance_valid(tag):
			tag = Label3D.new()
			tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
			tag.no_depth_test = true
			tag.fixed_size = false
			tag.pixel_size = 0.004
			tag.font_size = 40
			tag.outline_size = 8
			tag.position = Vector3(0.0, 2.35, 0.0)
			pl.add_child(tag)
			_name_tags[pl.net_id] = tag
		var who_name := ""
		var faction := ""
		if sess != null:
			who_name = str(sess.player_name(pl.net_id))
			faction = str(sess.faction_of(pl.net_id))
		tag.text = "%s  [%d%%]" % [who_name, roundi(pl.health_ratio() * 100.0)]
		tag.modulate = Color(0.55, 0.75, 1.0) if faction == NetDefs.TEAM_BLUE else Color(1.0, 0.62, 0.5)
	# 人走了牌子跟着走
	for id in _name_tags.keys():
		if not alive_ids.has(int(id)):
			# 名牌挂在玩家节点下，玩家先 queue_free 时这里的值可能已是 freed
			# Object；先判有效再强转，别在断线当帧制造第二个脚本错误。
			var raw: Variant = _name_tags[id]
			if is_instance_valid(raw) and raw is Label3D:
				(raw as Label3D).queue_free()
			_name_tags.erase(id)


# ---------------------------------------------------------------- 聊天（NET-21）

func _build_chat() -> void:
	var wrap := Control.new()
	wrap.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	wrap.position = Vector2(16.0, -220.0)
	add_child(wrap)
	_chat_box = VBoxContainer.new()
	_chat_box.add_theme_constant_override("separation", 1)
	wrap.add_child(_chat_box)
	_chat_input = LineEdit.new()
	_chat_input.placeholder_text = "回车聊天，Esc 收起"
	_chat_input.visible = false
	_chat_input.max_length = NetDefs.CHAT_MAX
	_chat_input.custom_minimum_size = Vector2(340.0, 0.0)
	_chat_input.text_submitted.connect(func(t: String) -> void:
		_send_chat(t))
	wrap.add_child(_chat_input)


func _send_chat(t: String) -> void:
	_chat_input.visible = false
	_chat_input.text = ""
	if t.strip_edges() != "" and _net != null:
		_net.request_chat(t)


func _tick_chat(delta: float) -> void:
	if _chat_rows.is_empty():
		return
	var expired := false
	for row in _chat_rows:
		var r := row as Dictionary
		r["ttl"] = float(r.get("ttl", 0.0)) - delta
		if float(r.get("ttl", 0.0)) <= 0.0:
			expired = true
	if expired:
		_chat_rows = _chat_rows.filter(func(row: Variant) -> bool:
			return float((row as Dictionary).get("ttl", 0.0)) > 0.0)
		_redraw_chat()


func _push_chat(text: String) -> void:
	_chat_rows.append({"text": text, "ttl": CHAT_TTL})
	while _chat_rows.size() > CHAT_LINES:
		_chat_rows.pop_front()
	_redraw_chat()


func _redraw_chat() -> void:
	if _chat_box == null:
		return
	for c in _chat_box.get_children():
		c.queue_free()
	for row in _chat_rows:
		var l := Label.new()
		l.add_theme_font_size_override("font_size", 13)
		l.text = str((row as Dictionary).get("text", ""))
		_chat_box.add_child(l)


func _input(event: InputEvent) -> void:
	if _chat_input != null and _chat_input.visible:
		if event is InputEventKey and event.pressed and (event as InputEventKey).keycode == KEY_ESCAPE:
			_chat_input.visible = false
			get_viewport().set_input_as_handled()
		return
	if event is InputEventKey and event.pressed and not event.is_echo():
		var k := (event as InputEventKey).keycode
		if k == KEY_ENTER:
			_chat_input.visible = true
			_chat_input.grab_focus()
			get_viewport().set_input_as_handled()
		elif k == KEY_V and _net != null:
			_net.request_ping(0)
			get_viewport().set_input_as_handled()


## 世界内 ping 标记（NET-21）：8 s 自动消失。
func _spawn_ping(pos: Vector3, tag: int, from_name: String) -> void:
	var main := get_tree().current_scene
	if main == null or tag < 0 or tag >= NetDefs.PING_TAGS.size():
		return
	var l := Label3D.new()
	l.text = "[Ping] %s（%s）" % [NetDefs.PING_TAGS[tag], from_name]
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.no_depth_test = true
	l.pixel_size = 0.006
	l.font_size = 48
	l.outline_size = 10
	l.modulate = Color(1.0, 0.9, 0.3)
	main.add_child(l)
	l.global_position = pos + Vector3(0.0, 1.6, 0.0)
	_pings.append({"node": l, "born": Time.get_ticks_msec()})


func _tick_pings() -> void:
	if _pings.is_empty():
		return
	var now := Time.get_ticks_msec()
	var keep: Array = []
	for row in _pings:
		var r := row as Dictionary
		if now - int(r.get("born", now)) > int(PING_TTL * 1000.0):
			var n := r.get("node") as Node3D
			if n != null and is_instance_valid(n):
				n.queue_free()
			continue
		keep.append(row)
	_pings = keep


# ---------------------------------------------------------------- 断线 / 重连（NET-22）

func _build_banner() -> void:
	_banner = Label.new()
	_banner.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_banner.position = Vector2(-260.0, 120.0)
	_banner.custom_minimum_size = Vector2(520.0, 0.0)
	_banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_banner.add_theme_font_size_override("font_size", 20)
	_banner.add_theme_color_override("font_color", Color(1.0, 0.85, 0.4))
	_banner.visible = false
	add_child(_banner)


func _build_join_dialog() -> void:
	var wrap := CenterContainer.new()
	wrap.set_anchors_preset(Control.PRESET_FULL_RECT)
	wrap.mouse_filter = Control.MOUSE_FILTER_STOP
	wrap.visible = false
	add_child(wrap)
	_join_wrap = wrap
	_join_dialog = PanelContainer.new()
	wrap.add_child(_join_dialog)
	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(560.0, 0.0)
	box.add_theme_constant_override("separation", 12)
	_join_dialog.add_child(box)
	var title := Label.new()
	title.text = "正在进入联机对局"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 24)
	box.add_child(title)
	_join_label = Label.new()
	_join_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_join_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_join_label.custom_minimum_size = Vector2(520.0, 64.0)
	box.add_child(_join_label)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 12)
	box.add_child(row)
	var retry := Button.new()
	retry.text = "重试"
	retry.pressed.connect(_on_join_retry)
	row.add_child(retry)
	var menu := Button.new()
	menu.text = "返回主菜单"
	menu.pressed.connect(_on_join_menu)
	row.add_child(menu)


func _on_join_progress(stage: String, elapsed: float) -> void:
	if _net == null or _net.role != NetDefs.Role.CLIENT:
		return
	if _net.local_player() != null or not get_tree().get_nodes_in_group("TeamPick").is_empty():
		_hide_join_dialog()
		return
	if _join_failed:
		return
	if elapsed < JOIN_WARN_SEC:
		return
	if _join_dialog == null or _join_label == null:
		return
	if _join_wrap != null:
		_join_wrap.visible = true
	# BUG.60: print the target address. "Cannot reach server" is useless when
	# the launcher silently pointed the client at 127.0.0.1 on a machine that
	# has no dedicated server.
	var target := ""
	var sess := _session()
	if sess != null and sess.has_method("cli_host"):
		target = "\n目标：%s:%d" % [sess.call("cli_host"), sess.call("cli_port")]
	match stage:
		"handshake":
			_join_label.text = "已连接服务器，正在核对版本和玩家信息（%.0f 秒）。\n服务器没有回应时，请检查服务端 UDP 端口。" % elapsed
		"waiting_spawn":
			_join_label.text = "已进入服务器，正在等待阵营选择或角色出生（%.0f 秒）。\n可点击重试重新请求入场。" % elapsed
		_:
			_join_label.text = "正在连接服务器（%.0f 秒）。\n请确认入口地址和 UDP 端口可达。%s" % [elapsed, target]


func _tick_join(_delta: float) -> void:
	if _join_failed or _join_wrap == null or not _join_wrap.visible:
		return
	if _net != null and _net.local_player() != null:
		_hide_join_dialog()
		return
	if not get_tree().get_nodes_in_group("TeamPick").is_empty():
		_hide_join_dialog()
		return
	var now := Time.get_ticks_msec()
	if now < _join_retry_at:
		return
	_join_retry_at = now + int(JOIN_RETRY_SEC * 1000.0)
	# 服务器首个选队 RPC 可能早于客户端场景进树，30 秒兜底也可能已先建
	# 蓝队替身。这里只补出本地面板，阵营仍由服务器 `_srv_pick` 裁决。
	if _net != null and _net.has_method("request_team_pick"):
		_net.call("request_team_pick")


func _hide_join_dialog() -> void:
	if _join_wrap != null:
		_join_wrap.visible = false
	_join_failed = false


func _on_join_retry() -> void:
	_join_failed = false
	_join_retry_at = 0
	var sess := _session()
	if sess != null and sess.has_method("retry_join"):
		sess.call("retry_join")
	else:
		if sess != null:
			sess.call("leave")
		get_tree().change_scene_to_file(MAIN_MENU)


func _on_join_menu() -> void:
	var sess := _session()
	if sess != null:
		sess.call("leave")
		if sess.has_method("clear_cli_role"):
			sess.call("clear_cli_role")
	get_tree().change_scene_to_file(MAIN_MENU)


func _on_disconnected(reason: String) -> void:
	if reason == "kicked":
		return
	_join_failed = true
	if _join_wrap != null and _join_label != null:
		_join_wrap.visible = true
		_join_label.text = "与服务器断开，正在尝试重连。若服务器入口已关闭，请返回主菜单。"
	if reason == "host_left" and _banner != null:
		_banner.visible = true
		_banner.text = "与主机断开 —— 60 秒内自动重连（背包与金币会保留）"


func _on_session_error(_code: int, msg: String) -> void:
	_join_failed = true
	_menu_at = 0.0
	if _banner != null:
		_banner.visible = true
		_banner.text = "%s —— 请检查服务器后重试" % msg
	if _join_wrap != null and _join_label != null:
		_join_wrap.visible = true
		_join_label.text = "%s\n请确认客户端与服务端协议一致，或点击重试。" % msg


func _tick_banner(delta: float) -> void:
	if _banner == null or not _banner.visible:
		return
	var sess := _session()
	if sess != null and int(sess.get("state")) == 3:
		# RECONNECTING：跟着会话层的窗口倒计时走
		var left := float(sess.call("reconnect_left"))
		_banner.text = "与主机断开 —— %.0f 秒内自动重连（背包与金币会保留）" % left
	if _menu_at > 0.0:
		_menu_at -= delta
		if _menu_at <= 0.0:
			# 回菜单前清掉待进场角色，否则菜单会立刻再自动进一局。
			if sess != null and sess.has_method("clear_cli_role"):
				sess.call("clear_cli_role")
			get_tree().change_scene_to_file(MAIN_MENU)


# ---------------------------------------------------------------- 事件表现

func _on_event(kind: int, args: Array) -> void:
	match kind:
		NetDefs.WorldEvent.CHAT:
			if args.size() >= 3:
				_push_chat("%s：%s" % [str(args[1]), str(args[2])])
		NetDefs.WorldEvent.PING_MARK:
			if args.size() >= 3:
				var sess := _session()
				var who := str(args[0])
				if sess != null:
					who = sess.player_name(int(args[0]))
				_spawn_ping(args[1] as Vector3, int(args[2]), who)
		NetDefs.WorldEvent.STORM_WARN:
			if args.size() >= 1:
				_push_chat("⚠ 风暴预警：等级 %d 正在逼近" % int(args[0]))
		NetDefs.WorldEvent.VEHICLE_EVENT:
			if args.size() >= 3:
				var verb := int(args[1])
				var sess := _session()
				var who: String = sess.player_name(int(args[2])) if sess != null else "玩家"
				var what: String = ["登车", "换座", "下车"][clampi(verb, 0, 2)]
				_push_chat("%s %s（%s）" % [who, what, str(args[0])])
		NetDefs.WorldEvent.REVIVE:
			if args.size() >= 3:
				var sess := _session()
				var rescuer := str(args[0])
				var victim := str(args[1])
				if sess != null:
					rescuer = sess.player_name(int(args[0]))
					victim = sess.player_name(int(args[1]))
				var how := "用电击救起" if int(args[2]) == 1 else "扶起了"
				_push_chat("%s %s %s" % [rescuer, how, victim])
