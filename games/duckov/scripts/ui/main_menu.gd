extends Control
## 主菜单（NET-04 / NET-05 v1）：昵称、创建主机（端口 / 人数上限）、加入（IP / 端口）、
## 单机开始。连接进度与失败提示（超时 / 版本不符 / 起服失败）都写在状态行。
##
## v1 的"选图"是主机侧预留（图 id 走 LevelConfig 注册表，当前构建只有 level34
## 一张可玩主图），大厅就绪门槛在 NET-23 的 mp_smoke 里用注册表断言覆盖。
##
## CLI 直连照旧兼容：--server / --listen / --client=IP --port=N 带上即自动开始，
## 工具场景与自检（net_smoke / mp_smoke）不受主菜单影响。

const GAME_SCENE := "res://games/duckov/scenes/main.tscn"
const FORKLAND_SCENE := "res://games/duckov/data/levels/forkland_raid.tscn"
const JOIN_TIMEOUT := 10.0

var _status: Label = null
var _name_edit: LineEdit = null
var _host_port: SpinBox = null
var _host_max: SpinBox = null
var _join_host: LineEdit = null
var _join_port: SpinBox = null
var _busy := false


func _ready() -> void:
	DuckovSkin.apply(self)
	var session := _session()
	if session != null and session.has_method("has_cli_role") and bool(session.call("has_cli_role")):
		# CLI 直连：不等 UI，直接按参数走（工具 / 自检路径）。
		_start_by_cli()
		return
	_build()


func _session() -> Node:
	return get_node_or_null("/root/NetSession")

func _game_scene() -> String:
	var map_id := str(ProjectSettings.get_setting("raid/default_map", "forkland"))
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--raid-map="):
			map_id = arg.trim_prefix("--raid-map=")
	return GAME_SCENE if map_id == "world" else FORKLAND_SCENE


func _build() -> void:
	var wrap := CenterContainer.new()
	wrap.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(wrap)
	var panel := PanelContainer.new()
	wrap.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	box.custom_minimum_size = Vector2(420.0, 0.0)
	panel.add_child(box)

	var title := Label.new()
	title.text = "逃离鸭科夫 · Warducks"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 30)
	box.add_child(title)
	var ver := Label.new()
	ver.text = "联机协议 v%d（Godot ENet · 主机权威）" % NetDefs.PROTOCOL_VERSION
	ver.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	ver.modulate = Color(1.0, 1.0, 1.0, 0.6)
	box.add_child(ver)

	var name_row := HBoxContainer.new()
	box.add_child(name_row)
	name_row.add_child(_label("昵称"))
	_name_edit = LineEdit.new()
	_name_edit.max_length = 16
	_name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var session := _session()
	if session != null:
		_name_edit.text = str(session.get("nickname"))
	name_row.add_child(_name_edit)

	_status = Label.new()
	_status.custom_minimum_size = Vector2(0.0, 26.0)
	_status.modulate = Color(1.0, 0.85, 0.4)
	box.add_child(_status)

	var offline := Button.new()
	offline.text = "单机开始"
	offline.pressed.connect(_on_offline)
	box.add_child(offline)

	box.add_child(HSeparator.new())
	box.add_child(_label("创建主机"))
	var host_row := HBoxContainer.new()
	box.add_child(host_row)
	host_row.add_child(_label("端口"))
	_host_port = _spin(1024, 65535, 7777)
	host_row.add_child(_host_port)
	host_row.add_child(_label("人数上限"))
	_host_max = _spin(2, 20, 12)
	host_row.add_child(_host_max)
	var host_btn := Button.new()
	host_btn.text = "创建主机"
	host_btn.pressed.connect(_on_host)
	box.add_child(host_btn)

	box.add_child(HSeparator.new())
	box.add_child(_label("加入"))
	var join_row := HBoxContainer.new()
	box.add_child(join_row)
	join_row.add_child(_label("IP"))
	_join_host = LineEdit.new()
	_join_host.text = "127.0.0.1"
	_join_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	join_row.add_child(_join_host)
	join_row.add_child(_label("端口"))
	_join_port = _spin(1024, 65535, 7777)
	join_row.add_child(_join_port)
	var join_btn := Button.new()
	join_btn.text = "加入"
	join_btn.pressed.connect(_on_join)
	box.add_child(join_btn)


func _label(t: String) -> Label:
	var l := Label.new()
	l.text = t
	return l


func _spin(lo: int, hi: int, val: int) -> SpinBox:
	var s := SpinBox.new()
	s.min_value = lo
	s.max_value = hi
	s.value = val
	return s


func _save_name() -> void:
	var session := _session()
	if session == null or _name_edit == null:
		return
	session.set("nickname", _name_edit.text.strip_edges())
	session.call("_save_profile")


func _lock_ui(busy: bool, msg := "") -> void:
	_busy = busy
	if _status != null:
		_status.text = msg


func _on_offline() -> void:
	if _busy:
		return
	_save_name()
	var session := _session()
	if session != null:
		session.call("reset")
	# _ready 期间直接切场景会触发 "Parent node is busy adding/removing children"。
	get_tree().change_scene_to_file.call_deferred(_game_scene())


func _on_host() -> void:
	if _busy:
		return
	_save_name()
	var session := _session()
	if session == null:
		return
	_lock_ui(true, "正在创建主机…")
	# 角色先登记，切进主场景后再由 NetService 起服。连接 / 起服的时机必须晚于
	# `Main/NetService` 进树，否则对方的 RPC 会打到不存在的节点路径上。
	session.call("begin_menu_host", int(_host_port.value))
	get_tree().change_scene_to_file(_game_scene())


func _on_join() -> void:
	if _busy:
		return
	_save_name()
	var session := _session()
	if session == null:
		return
	var host := _join_host.text.strip_edges()
	if host == "":
		_lock_ui(true, "IP 不能为空")
		_busy = false
		return
	_lock_ui(true, "正在加入 %s:%d …" % [host, int(_join_port.value)])
	session.call("begin_menu_join", host, int(_join_port.value))
	get_tree().change_scene_to_file(_game_scene())


## 轮询等 welcome（拿到 net_id 才算入会）。超时 / 报错回状态行。
func _wait_welcome() -> void:
	var session := _session()
	var deadline := Time.get_ticks_msec() + int(JOIN_TIMEOUT * 1000.0)
	while Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
		if session == null:
			return
		if int(session.get("state")) == 4:
			_lock_ui(true, str(session.get("last_error")))
			_busy = false
			return
		if int(session.get("local_id")) > 0:
			get_tree().change_scene_to_file(_game_scene())
			return
	if session != null:
		session.call("leave")
	var msg := "连接超时：主机没应答（地址 / 端口对吗？）"
	push_error("[menu] %s" % msg)
	_lock_ui(true, msg)
	_busy = false


func _start_by_cli() -> void:
	# CLI 指定了角色：先切主场景，起服 / 连接交给 NetService 在节点树就绪后做。
	# 在菜单里直接 join 会让服务器第一包 RPC 打到不存在的 `Main/NetService`，
	# Godot 会丢包并断开连接（"Requested node was not found"）。
	# _ready 期间直接切场景会触发 "Parent node is busy adding/removing children"。
	get_tree().change_scene_to_file.call_deferred(_game_scene())
