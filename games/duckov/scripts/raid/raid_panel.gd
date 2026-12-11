extends Control
class_name RaidPanel
## 局末结算面板（SYS.1 · S-03 / S-43）：胜负画面 + 核心护送摘要 + 返回。
##
## 不自己判胜负 —— 胜负只有 `RaidService.resolve()` 一个入口，这里只是
## 订阅 `raid_resolved`，所以"重复交付会二次结算吗"这个问题在面板这一层
## 根本不存在（信号只发一次）。
##
## 三种结局共用一块板：己方胜 / 敌方胜（负）/ 未结算时按 Esc 打开的是
## **当前进度**，不是结局 —— 局内随时能看自己这一局打成什么样了。

## 面板开着的时候鼠标归 UI 用（和 `LogiPanel` 同一套约定）
static var is_open := false
static var current: RaidPanel = null

const HINT := "Esc / E 关闭 · 「再来一局」重开本局"
## 局内看进度的键：F3。结算自己会弹出来，这个键是给"我这局打成什么样了"用的。
const STATUS_KEY := KEY_F3
## 结局标题的颜色：胜 / 负 / 未结算
const COLOR_WIN := Color(0.62, 0.92, 0.60)
const COLOR_LOSE := Color(1.0, 0.52, 0.46)
const COLOR_IDLE := Color(0.62, 0.86, 1.0)

var _player: Node = null
var _svc: RaidService = null
var _title: Label = null
var _status: Label = null
var _rows: Label = null


func setup(player: Node) -> void:
	_player = player
	current = self
	build_ui()
	visible = false
	# 服务可能比本面板晚进树，晚一帧再挂
	_bind.call_deferred()


func build_ui() -> void:
	mouse_filter = MOUSE_FILTER_STOP
	var backdrop := ColorRect.new()
	backdrop.color = Color(0.03, 0.04, 0.06, 0.88)
	backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(backdrop)

	var root := VBoxContainer.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.offset_left = 40.0
	root.offset_top = 40.0
	root.offset_right = -40.0
	root.offset_bottom = -40.0
	root.add_theme_constant_override("separation", 10)
	add_child(root)

	_title = _label("局末结算", 30)
	root.add_child(_title)

	_status = _label("", 16)
	_status.modulate = COLOR_IDLE
	root.add_child(_status)

	_rows = _label("", 16)
	_rows.modulate = Color(0.90, 0.92, 0.96)
	root.add_child(_rows)

	var btn_row := HBoxContainer.new()
	btn_row.add_theme_constant_override("separation", 10)
	root.add_child(btn_row)

	var again := Button.new()
	again.text = "再来一局"
	again.pressed.connect(_on_again)
	btn_row.add_child(again)

	var close := Button.new()
	close.text = "关闭"
	close.pressed.connect(func() -> void: _close())
	btn_row.add_child(close)

	var hint := _label(HINT, 14)
	hint.modulate = Color(0.72, 0.75, 0.82)
	root.add_child(hint)


# ---------------------------------------------------------------- 开关

func _bind() -> void:
	_svc = RaidService.of(get_tree())
	if _svc == null:
		return
	if not _svc.raid_resolved.is_connected(_on_resolved):
		_svc.raid_resolved.connect(_on_resolved)
	if not _svc.round_reset.is_connected(_on_round_reset):
		_svc.round_reset.connect(_on_round_reset)


## 局内随时打开看进度（未结算 = 显示当前阶段与统计）
func open_status() -> bool:
	if _svc == null:
		_svc = RaidService.of(get_tree())
	if _svc == null:
		return false
	_refresh(false)
	_open()
	return true


func _on_resolved(who: String, st: Dictionary) -> void:
	_refresh(true, who, st)
	_open()


func _on_round_reset() -> void:
	_title.text = "局末结算"
	_status.text = ""
	_rows.text = ""
	_close()


func _refresh(done: bool, who := "", st := {}) -> void:
	if _svc == null:
		return
	if st.is_empty():
		st = _svc.stats()
	if not done:
		_title.text = "本局进度"
		_title.modulate = COLOR_IDLE
		_status.text = "阶段：%s —— %s" % [_svc.phase_label(), _svc.phase_hint()]
	else:
		# 专用服务器没有本机玩家；优先读广播里送达者的队伍，客户端本地
		# 替身到位时再按自己所属队伍判断，橙队获胜也能显示"胜利"。
		var mine := str(st.get("deliverer", ""))
		if mine == "" and _player != null and is_instance_valid(_player):
			mine = FactionDefs.faction_of(_player)
		if mine == "":
			mine = FactionDefs.ALLY
		var win := who == mine
		_title.text = "%s 胜利" % FactionDefs.display_name(who) if win else "%s 把核心送回去了 —— 本局失败" % FactionDefs.display_name(who)
		_title.modulate = COLOR_WIN if win else COLOR_LOSE
		_status.text = "核心已送达 %s 安全区" % FactionDefs.display_name(who)
	_rows.text = "\n".join(_svc.summary_lines(st))


func _open() -> void:
	visible = true
	is_open = true


func _close() -> void:
	visible = false
	is_open = false


## 结算面板自己弹（订阅 `raid_resolved`）；局内按 F3 看进度，开着时 Esc / E 关。
## 走 `_unhandled_input`：面板是 Control，UI 先吃，剩下的才轮到这里。
func _unhandled_input(event: InputEvent) -> void:
	if visible:
		if event.is_action_pressed("ui_cancel"):
			_close()
			get_viewport().set_input_as_handled()
			return
		var k := event as InputEventKey
		if k != null and k.pressed and not k.echo and k.keycode in [KEY_E, STATUS_KEY]:
			_close()
			get_viewport().set_input_as_handled()
		return
	var k2 := event as InputEventKey
	if k2 != null and k2.pressed and not k2.echo and k2.keycode == STATUS_KEY:
		if open_status():
			get_viewport().set_input_as_handled()


func _on_again() -> void:
	# S-43 的"返回流程"：重开本局（核心、统计、分区账都回到出厂状态）
	is_open = false
	get_tree().reload_current_scene()


func _label(text: String, size: int) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	return l
