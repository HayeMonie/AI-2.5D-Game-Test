class_name RescueHud
extends Control
const CombatHudPaint := preload("res://games/duckov/scripts/ui/raid_hud_paint.gd")
## 倒地 / 队友救助 HUD（S-80）。
##
## 全部现画，不复制计时：倒地时间和救助进度直接读服务器同步下来的
## `PlayerMedicalState`；本地只是把同一份状态画成压暗、倒计时、方向标和读条。

const PANEL_W := 430.0
const PANEL_H := 104.0

@onready var _font: Font = DuckovSkin.THEME.default_font

var _player: Player = null


func _ready() -> void:
	DuckovSkin.apply(self)
	mouse_filter = MOUSE_FILTER_IGNORE


func setup(player: Player) -> void:
	_player = player
	mouse_filter = MOUSE_FILTER_IGNORE
	if _player != null and _player.get_medical_state() != null:
		_player.get_medical_state().changed.connect(queue_redraw)
	queue_redraw()


func _process(_delta: float) -> void:
	# BUG.45：player.is_dead() 现在包含医疗 DEAD，死亡窗口也必须重绘，
	# 否则屏幕会残留上一帧的「倒地 · 等待救援」面板。
	if _player != null:
		queue_redraw()


func _draw() -> void:
	if _player == null or not is_instance_valid(_player):
		return
	var med := _player.get_medical_state()
	if med == null:
		return
	if med.is_dead():
		_draw_dead()
		return
	if med.is_downed():
		_draw_downed(med)
		return
	var active := _active_rescue_target()
	if active != null:
		_draw_rescue_progress(active)
	_mark_downed_allies()


func _draw_downed(med: PlayerMedicalState) -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.22, 0.02, 0.02, 0.40))
	var w := minf(PANEL_W, size.x - 40.0)
	var incoming := med.rescuer_id() > 0
	# BUG.58：确认态多占 46 px（一行提示 + 一条进度）。
	var h := PANEL_H + 46.0 + (56.0 if incoming else 0.0)
	# 放在屏幕上方，避免盖住中央的倒地角色；1080p 下也与底部体征条分开。
	var box := Rect2(Vector2((size.x - w) * 0.5, maxf(64.0, size.y * 0.12)),
		Vector2(w, h))
	_skin_box(&"panel", box)
	# V-58 ｜ 机载稳定：标题换文案，倒计时隐藏（冻结中——不复制计时，
	# 稳定与否直接读医疗状态机的同一个标记）。
	if med.is_stabilized():
		draw_rect(box, Color(0.30, 0.55, 0.85, 0.85), false, 2.0)
		_center_in(box, "已稳定（机载）", 34, Color(0.75, 0.9, 1.0), 42.0)
		_center_in(box, "落地卸载后按剩余时间继续倒计时 · 原地等待救援", 20,
			Color(0.85, 0.92, 1.0), 78.0)
		_draw_give_up(box, w)
		return
	draw_rect(box, Color(0.82, 0.25, 0.23, 0.85), false, 2.0)
	_center_in(box, "倒地", 34, Color(1.0, 0.72, 0.62), 42.0)
	_center_in(box, "%.1f s 后可确认死亡" % med.remaining(), 20,
		Color(1.0, 0.90, 0.82), 77.0)
	_center_in(box, "原地等待 · 队友靠近按 E 扶起 / X 除颤",
		16, Color(0.92, 0.84, 0.78), 100.0)
	_draw_give_up(box, w)
	if incoming:
		var how := "电击复苏" if med.rescue_mode == PlayerMedicalState.RescueMode.AED \
			else "扶起"
		_center_in(box, "%s 正在%s · %d%%" % [
			_name_by_id(med.rescuer_id()), how,
			int(round(med.rescue_progress * 100.0))],
			18, Color(1.0, 0.86, 0.68), 170.0)
		var bar := Rect2(box.position + Vector2(18.0, 180.0),
			Vector2(w - 36.0, 12.0))
		draw_rect(bar, Color(0.10, 0.11, 0.13, 0.92))
		draw_rect(Rect2(bar.position + Vector2(2.0, 2.0),
			Vector2((bar.size.x - 4.0) * med.rescue_progress, bar.size.y - 4.0)),
			Color(0.58, 0.88, 0.52))


## BUG.58：确认态只画读数。进度来自权威侧同一份长按计时（纯客户端
## 用本地输入位算一份镜像读数），HUD 不写状态、不发意图、不裁决。
func _draw_give_up(box: Rect2, w: float) -> void:
	_center_in(box, "长按 T 放弃救援 · 从复活点重生", 16,
		Color(0.95, 0.82, 0.66), 124.0)
	var bar := Rect2(box.position + Vector2(18.0, 134.0),
		Vector2(w - 36.0, 10.0))
	draw_rect(bar, Color(0.10, 0.11, 0.13, 0.92))
	var progress := 0.0
	if _player != null and is_instance_valid(_player) \
			and _player.has_method("give_up_progress"):
		progress = clampf(float(_player.call("give_up_progress")), 0.0, 1.0)
	draw_rect(Rect2(bar.position + Vector2(2.0, 2.0),
		Vector2((bar.size.x - 4.0) * progress, bar.size.y - 4.0)),
		Color(0.92, 0.55, 0.26))


## BUG.45：权威 DEAD 的纯表现。不复制计时、不写状态、不排复活。
func _draw_dead() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.20, 0.0, 0.0, 0.52))
	var w := minf(PANEL_W, size.x - 40.0)
	var box := Rect2(Vector2((size.x - w) * 0.5, maxf(64.0, size.y * 0.12)),
		Vector2(w, PANEL_H))
	_skin_box(&"panel", box)
	draw_rect(box, Color(0.70, 0.16, 0.15, 0.90), false, 2.0)
	_center_in(box, "已阵亡", 34, Color(1.0, 0.68, 0.62), 42.0)
	_center_in(box, "等待服务器部署 · 此期间不可移动 / 开火", 18,
		Color(0.92, 0.84, 0.78), 78.0)


func _draw_rescue_progress(target: Player) -> void:
	var med := target.get_medical_state()
	if med == null or not med.is_downed():
		return
	var w := minf(PANEL_W, size.x - 40.0)
	var box := Rect2(Vector2((size.x - w) * 0.5, size.y - 190.0),
		Vector2(w, 74.0))
	_skin_box(&"panel", box)
	var how := "除颤仪救助" if med.rescue_mode == PlayerMedicalState.RescueMode.AED \
		else "扶起队友"
	var title := "%s · %s" % [how, _name_of(target)]
	draw_string(_font, box.position + Vector2(14.0, 25.0), title,
		HORIZONTAL_ALIGNMENT_LEFT, -1, 18, DuckovSkin.color(&"text"))
	var bar := Rect2(box.position + Vector2(14.0, 38.0), Vector2(w - 28.0, 16.0))
	CombatHudPaint.bar(self, bar, med.rescue_progress, &"bar_amber")
	draw_string(_font, box.position + Vector2(14.0, 69.0),
		"移动 / 开火 / 受伤会中断 · %d%%" % int(round(med.rescue_progress * 100.0)),
		HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(0.86, 0.82, 0.80))


func _mark_downed_allies() -> void:
	var target := _nearest_downed_ally(RescueTuning.MARKER_RANGE)
	if target == null:
		return
	var cam := get_viewport().get_camera_3d() if get_viewport() != null else null
	if cam == null:
		return
	var world := target.global_position + Vector3(0.0, 1.35, 0.0)
	var screen := cam.unproject_position(world)
	var behind := cam.is_position_behind(world)
	var center := size * 0.5
	if behind:
		screen = center + (center - screen).normalized() * minf(size.length() * 0.30, 240.0)
	screen.x = clampf(screen.x, 36.0, size.x - 36.0)
	screen.y = clampf(screen.y, 48.0, size.y - 150.0)
	var d := _player.global_position.distance_to(target.global_position)
	var col := Color(0.95, 0.35, 0.30, 0.95)
	draw_circle(screen, 13.0, Color(0.08, 0.06, 0.06, 0.72))
	draw_arc(screen, 13.0, 0.0, TAU, 24, col, 2.0)
	draw_line(screen + Vector2(-6, 0), screen + Vector2(6, 0), col, 2.0)
	draw_line(screen + Vector2(0, -6), screen + Vector2(0, 6), col, 2.0)
	var text := "%s 倒地 %.0fm" % [_name_of(target), d]
	draw_string(_font, screen + Vector2(19.0, 6.0), text,
		HORIZONTAL_ALIGNMENT_LEFT, -1, 16, col)


func _active_rescue_target() -> Player:
	var direct := _player.get_rescue_target()
	if direct != null:
		return direct
	for node in NetService.players(get_tree()):
		var p := node as Player
		if p == null or p == _player or not is_instance_valid(p):
			continue
		var med := p.get_medical_state()
		if med != null and med.is_downed() and med.rescuer_id() == _player.net_id:
			return p
	return null


func _nearest_downed_ally(radius: float) -> Player:
	var best: Player = null
	var best_d := radius
	for node in NetService.players(get_tree()):
		var p := node as Player
		if p == null or p == _player or not is_instance_valid(p) or not p.is_downed():
			continue
		if FactionDefs.is_hostile(FactionDefs.faction_of(_player), FactionDefs.faction_of(p)):
			continue
		var d := _player.global_position.distance_to(p.global_position)
		if d <= best_d:
			best_d = d
			best = p
	return best


func _name_of(target: Player) -> String:
	if target.net_id > 0:
		return NetSession.player_name(target.net_id)
	return "队友"


func _name_by_id(net_id: int) -> String:
	return NetSession.player_name(net_id) if net_id > 0 else "队友"


func _center_in(box: Rect2, text: String, font_size: int, color: Color, y: float) -> void:
	var w := _font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	draw_string(_font, box.position + Vector2((box.size.x - w) * 0.5, y), text,
		HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, color)


func _skin_box(name: StringName, rect: Rect2) -> void:
	var sb := DuckovSkin.style(name)
	if sb != null:
		sb.draw(get_canvas_item(), rect)
	else:
		draw_rect(rect, Color(0.08, 0.09, 0.11, 0.92))
