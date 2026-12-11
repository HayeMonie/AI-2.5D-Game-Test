class_name EconomyPanel
extends Control
## 经济总览面板（SYS.6b · S-65 ~ S-75，F6 开关）。
##
## 一屏把"钱是怎么进的、怎么出去的"摊开，验收时肉眼能看的东西都在这一屏：
##   · 金币余额：只有 `Wallet` 一本账（S-64 / S-65）
##   · 战地分七路与局末分流系数：金币可衰减、经验不衰减（S-72）
##   · 供给系数：连续抛售同一品类后单价逐次下降（S-67）
##   · 运输三档报价：徒步 / 用车 / 全程穿雾（S-69）
##   · 赎回池：窗口内几件、头一件免费（S-71）
##   · 权限层：金币 + 解锁条件两级门槛，缺什么直说（S-68）
##   · 世界推进与赛季：密度、代数、重置前后金币对照（S-73 / S-74）
##   · 禁玩家交易 / 阵营公共库存的说明（S-75）
##
## 和 `RaidPanel` 一个路子：面板不持有状态，全是 `EconomyService` 的读数。

## 面板的键。F3 是结算进度、F9 是 AI 调试、` 是 GM，F6 空着。
const TOGGLE_KEY := KEY_F6
const HINT := "F6 开关 ｜ Esc 关闭"

static var is_open := false

var _player: Player = null
var _svc: EconomyService = null
var _net_id := 0
var _title: Label = null
var _wallet: Label = null
var _score_rows: Label = null
var _split: Label = null
var _supply: Label = null
var _transport: Label = null
var _redeem: Label = null
var _rights: Label = null
var _world: Label = null
var _note: Label = null
var _status: Label = null


func setup(player: Player) -> void:
	_player = player
	_net_id = 0 if player == null else player.net_id
	build_ui()
	visible = false
	_bind.call_deferred()


func build_ui() -> void:
	mouse_filter = MOUSE_FILTER_STOP
	var backdrop := ColorRect.new()
	backdrop.color = Color(0.03, 0.04, 0.06, 0.90)
	backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(backdrop)

	var root := VBoxContainer.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.offset_left = 40.0
	root.offset_top = 32.0
	root.offset_right = -40.0
	root.offset_bottom = -32.0
	root.add_theme_constant_override("separation", 6)
	add_child(root)

	_title = _label("金币与经济（WorldX 经济 v1）", 26)
	_title.modulate = Color(0.95, 0.84, 0.42)
	root.add_child(_title)

	_wallet = _label("", 18)
	root.add_child(_wallet)

	_score_rows = _label("", 15)
	root.add_child(_score_rows)

	_split = _label("", 15)
	root.add_child(_split)

	_supply = _label("", 15)
	root.add_child(_supply)

	_transport = _label("", 15)
	root.add_child(_transport)

	_redeem = _label("", 15)
	root.add_child(_redeem)

	_rights = _label("", 15)
	root.add_child(_rights)

	_world = _label("", 15)
	root.add_child(_world)

	_note = _label("", 13)
	_note.modulate = Color(0.72, 0.75, 0.82)
	root.add_child(_note)

	_status = _label("", 14)
	_status.modulate = Color(0.62, 0.86, 1.0)
	root.add_child(_status)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	root.add_child(row)
	for r in EconomyDefs.RIGHTS:
		var right_id := str(r)
		var b := Button.new()
		b.text = "买：%s" % EconomyDefs.right_name(right_id)
		b.pressed.connect(func() -> void: _on_buy_right(right_id))
		row.add_child(b)

	var row2 := HBoxContainer.new()
	row2.add_theme_constant_override("separation", 8)
	root.add_child(row2)
	var redeem_btn := Button.new()
	redeem_btn.text = "赎回第一件"
	redeem_btn.pressed.connect(_on_redeem)
	row2.add_child(redeem_btn)
	var settle_btn := Button.new()
	settle_btn.text = "局末结算"
	settle_btn.pressed.connect(_on_settle)
	row2.add_child(settle_btn)
	var season_btn := Button.new()
	season_btn.text = "赛季重置（锈潮反攻）"
	season_btn.pressed.connect(_on_season)
	row2.add_child(season_btn)
	var close_btn := Button.new()
	close_btn.text = "关闭"
	close_btn.pressed.connect(_close)
	row2.add_child(close_btn)

	var hint := _label(HINT, 13)
	hint.modulate = Color(0.66, 0.69, 0.76)
	root.add_child(hint)

	# GM：金币转化率覆盖（§9.1 说它是本作最重要的平衡旋钮，所以留个热开关）
	var row3 := HBoxContainer.new()
	row3.add_theme_constant_override("separation", 8)
	root.add_child(row3)
	row3.add_child(_label("GM 金币转化率：", 14))
	var gm_rates: Array[float] = [0.0, 1.0, 0.6, 0.35]
	for rate in gm_rates:
		var v := float(rate)
		var b := Button.new()
		b.text = "自动" if v == 0.0 else "×%.2f" % v
		b.pressed.connect(func() -> void: _on_gm_rate(v))
		row3.add_child(b)


# ---------------------------------------------------------------- 开关

func _bind() -> void:
	_svc = EconomyService.of(get_tree())
	if _svc == null:
		return
	if not _svc.changed.is_connected(_on_changed):
		_svc.changed.connect(_on_changed)
	if not _svc.settled.is_connected(_on_settled):
		_svc.settled.connect(_on_settled)
	_refresh()


func _on_changed() -> void:
	if visible:
		_refresh()


func _on_settled(payload: Dictionary) -> void:
	_status.text = "结算：战地分 %.0f → 金币 %d + 经验 %.0f（×%.2f / ×%.2f）" % [
		float(payload.get("score", 0.0)), int(payload.get("gold", 0)),
		float(payload.get("exp", 0.0)), float(payload.get("rate", 0.0)),
		float(payload.get("exp_rate", 0.0))]
	if visible:
		_refresh()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var k := event as InputEventKey
		if k.pressed and not k.echo and k.keycode == TOGGLE_KEY:
			_toggle()
			get_viewport().set_input_as_handled()
			return
	if visible and event.is_action_pressed("ui_cancel"):
		_close()
		get_viewport().set_input_as_handled()


func _toggle() -> void:
	if visible:
		_close()
	else:
		_open()


func _open() -> void:
	if _svc == null:
		_svc = EconomyService.of(get_tree())
	_refresh()
	visible = true
	is_open = true


func _close() -> void:
	visible = false
	is_open = false


## 出图 / 自检用：立刻重画一次（面板平时只在打开与服务变更时刷）。
func refresh_now() -> void:
	if is_instance_valid(self):
		_refresh()


## 出图 / 自检用：把一句话写到状态行上（那行平时是 GM 操作的回执）。
func status_text(text: String) -> void:
	if _status != null:
		_status.text = text


# ---------------------------------------------------------------- 读数

func _refresh() -> void:
	if _svc == null:
		_svc = EconomyService.of(get_tree())
	if _svc == null:
		_wallet.text = "没有经济服务在跑"
		return
	var lines := _svc.report(_net_id)
	_wallet.text = lines[0] if lines.size() > 0 else ""
	_split.text = lines[lines.size() - 2] if lines.size() > 2 else ""
	_world.text = lines[lines.size() - 1] if lines.size() > 1 else ""

	var rows := _svc.score_rows(_net_id)
	var parts: Array[String] = []
	for k in EconomyDefs.KINDS:
		parts.append("%s %.0f" % [EconomyDefs.kind_name(k), float(rows.get(k, 0.0))])
	_score_rows.text = "战地分：" + " ｜ ".join(parts)

	_supply.text = _supply_text()
	_transport.text = _transport_text()
	_redeem.text = _redeem_text()
	_rights.text = _rights_text()
	_note.text = "金币与物品不可交易；阵营公共库存（安全区总库）单笔上限见后勤表 —— 单机与多人同一道夹子"


func _supply_text() -> String:
	var parts: Array[String] = []
	for c in ItemDefs.Category.values():
		var f := _svc.supply_factor(c)
		var listed := _svc.listed_of(c)
		if listed > 0.01:
			parts.append("%s ×%.2f（上市 %.0f）" % [ItemDefs.category_name(c), f, listed])
	return "供给系数：" + ("、".join(parts) if not parts.is_empty() else "全品类 ×1.00（还没出货）")


func _transport_text() -> String:
	var from := Vector3.ZERO
	var to := Vector3(120.0, 0.0, 90.0)
	if _player != null:
		from = _player.global_position
		to = from + Vector3(160.0, 0.0, 120.0)
	var q := _svc.transport_quote(from, to, 10.0)
	return "运输报价（10 单位 / %.0f m，穿雾 %.0f%%）：徒步 %d ｜ 用车 %d ｜ 全程穿雾 %d ｜ 核心护送 %d" % [
		float(q.get("distance", 0.0)), float(q.get("fog", 0.0)) * 100.0,
		int(q.get("foot", 0.0)), int(q.get("vehicle", 0)),
		int(q.get("fog_full", 0)), int(q.get("core", 0.0))]


func _redeem_text() -> String:
	var offers := _svc.redeem_offers(_net_id)
	if offers.is_empty():
		return "赎回池：空（装备没进锈潮池，或窗口已过）"
	var parts: Array[String] = []
	for o in offers:
		parts.append("%s G%d %d 金币%s" % [
			str(o.get("item_id", "")), int(o.get("gen", 0)), int(o.get("price", 0)),
			"（免费额度）" if bool(o.get("free", false)) else ""])
	return "赎回池 %d 件：" % offers.size() + "、".join(parts)


func _rights_text() -> String:
	var parts: Array[String] = []
	for r in EconomyDefs.RIGHTS:
		var right_id := str(r)
		var c := _svc.check_right(_net_id, right_id)
		var tag := "已解锁" if _svc.has_right(right_id) \
			else ("可买" if bool(c.get("ok", false)) else str(c.get("reason", "")))
		parts.append("%s %d（%s）" % [
			EconomyDefs.right_name(right_id), EconomyDefs.right_cost(right_id), tag])
	return "权限层：" + " ｜ ".join(parts)


# ---------------------------------------------------------------- 按钮

func _on_buy_right(right_id: String) -> void:
	if _svc == null:
		return
	var r := _svc.buy_right(_net_id, right_id)
	var extra := ""
	if not bool(r.get("ok", false)):
		extra = str(r.get("reason", ""))
	_status.text = "买 %s：%s %s" % [
		EconomyDefs.right_name(right_id), "成交" if bool(r.get("ok", false)) else "买不到", extra]
	_refresh()


func _on_redeem() -> void:
	if _svc == null:
		return
	var r := _svc.redeem(_net_id, 0)
	_status.text = "赎回：%s" % ("成交（花了 %d）" % int(r.get("price", 0))
		if bool(r.get("ok", false)) else str(r.get("reason", "")))
	_refresh()


func _on_settle() -> void:
	if _svc == null:
		return
	var p := _svc.settle(_net_id)
	_on_settled(p)


func _on_season() -> void:
	if _svc == null:
		return
	var p := _svc.reset_season()
	_status.text = "赛季 %d：密度 %.0f、代数下限 +%d ｜ 金币 %d → %d（不清零）" % [
		int(p.get("season", 0)), float(p.get("density", 0.0)), int(p.get("gen_floor", 0)),
		int(p.get("gold_before", 0)), int(p.get("gold_after", 0))]
	_refresh()


## `0.0` = 关掉覆盖，回到装备 / 账号那两条衰减曲线。
func _on_gm_rate(rate: float) -> void:
	EconomyService.gm_gold_rate = -1.0 if rate <= 0.0 else rate
	if _svc != null:
		_status.text = "金币转化率：%s（下一次结算生效）" % (
			"按装备 / 账号自动" if rate <= 0.0 else "×%.2f" % rate)
	_refresh()


# ---------------------------------------------------------------- 小工具

func _label(text: String, size: int) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	# 面板一行常常写满（权限层那三列尤其长），超宽就折行，别糊在屏幕外
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return l
