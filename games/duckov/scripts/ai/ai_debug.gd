extends Node3D
## AID.2 / A-10 + AID.1 / A-06 调试可视化：
##   世界里：视锥（按状态着色）、噪声 POI 圈、最后看见点（×）、听到的点（○）、
##           选中的掩体（◆ + 连线）、焦点附近的烘焙掩体点（小绿方块）、导航网与路径（NavDebug）。
##   屏幕上：状态面板（每个单位的状态 / 原因 / 时长 / 察觉 / 导航 / 命中）+ 最近转移时间线。
##   回放：`play_record(dict)` 按录像把单位幽灵摆出来（10 Hz 插值），面板显示进度。
## F9 开关（同时改 AiWorld.debug_draw；不用 F8：那是 Godot 编辑器的"停止运行"，
## 从编辑器里跑会直接把游戏杀掉）；命令行 `--aid-debug` 开局即开。

const AiWorld := preload("res://games/duckov/scripts/ai/ai_world.gd")
const AiCover := preload("res://games/duckov/scripts/ai/ai_cover.gd")
const NavDebugScript := preload("res://games/duckov/scripts/nav/nav_debug.gd")
const NavServiceScript := preload("res://games/duckov/scripts/nav/nav_service.gd")

@export var show_panel := true
@export var show_cover_points := true
@export var focus: Node3D = null

var nav_debug: Node3D = null
var _im := ImmediateMesh.new()
var _mi: MeshInstance3D = null
var _panel: RichTextLabel = null
var _layer: CanvasLayer = null
var _panel_left := 0.0
var _replay: Dictionary = {}
var _replay_t := 0.0
var _ghosts := {}


func _ready() -> void:
	top_level = true
	global_transform = Transform3D()
	_mi = MeshInstance3D.new()
	_mi.mesh = _im
	_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.no_depth_test = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.render_priority = 121
	_mi.material_override = mat
	add_child(_mi)
	nav_debug = NavDebugScript.new()
	nav_debug.name = "NavDebug"
	add_child(nav_debug)
	_layer = CanvasLayer.new()
	_layer.layer = 90
	add_child(_layer)
	var bg := PanelContainer.new()
	# 左上角：主场景右上是小地图、左下是状态条，左上是空的
	bg.position = Vector2(12, 12)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.05, 0.06, 0.08, 0.72)
	sb.set_content_margin_all(8)
	sb.set_corner_radius_all(6)
	bg.add_theme_stylebox_override("panel", sb)
	_layer.add_child(bg)
	_panel = RichTextLabel.new()
	_panel.bbcode_enabled = true
	_panel.fit_content = true
	_panel.scroll_active = false
	_panel.custom_minimum_size = Vector2(430, 0)
	_panel.add_theme_font_size_override("normal_font_size", 12)
	_panel.add_theme_font_size_override("bold_font_size", 13)
	_panel.add_theme_font_size_override("mono_font_size", 12)
	bg.add_child(_panel)
	_apply_visible()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and (event as InputEventKey).pressed and not (event as InputEventKey).echo \
			and (event as InputEventKey).keycode == KEY_F9:
		set_enabled(not enabled())
		get_viewport().set_input_as_handled()


func enabled() -> bool:
	var w := AiWorld.of()
	return w != null and bool(w.get("debug_draw"))


func set_enabled(on: bool) -> void:
	var w := AiWorld.of()
	if w != null:
		w.set("debug_draw", on)
	_apply_visible()


func _apply_visible() -> void:
	var on := enabled()
	_mi.visible = on
	nav_debug.visible = on
	_layer.visible = on and show_panel


func _process(delta: float) -> void:
	var on := enabled()
	if _mi.visible != on:
		_apply_visible()
	if not on:
		return
	if focus != null and nav_debug.get("focus") == null:
		nav_debug.set("focus", focus)
	_im.clear_surfaces()
	var tris: Array = []
	var lines: Array = []
	var w := AiWorld.of()
	if w != null:
		for u in w.get("units") as Array:
			if is_instance_valid(u) and u.has_method("debug_info"):
				_draw_unit(u as Node3D, u.call("debug_info") as Dictionary, tris, lines)
	_draw_noise(lines)
	if show_cover_points:
		_draw_cover_points(tris)
	if not _replay.is_empty():
		_replay_t += delta
		_draw_replay(tris, lines)
	_flush(tris, lines)
	_panel_left -= delta
	if _panel_left <= 0.0 and show_panel:
		_panel_left = 0.25
		_refresh_panel()


# ---------------------------------------------------------------- 世界绘制

func _draw_unit(u: Node3D, d: Dictionary, tris: Array, lines: Array) -> void:
	var col: Color = d.get("color", Color.WHITE)
	var p := u.global_position + Vector3(0.0, 0.12, 0.0)
	var kind := str(d.get("kind", ""))
	if kind == "soldier":
		var r := float(d.get("eff_dist", 0.0))
		var half := float(d.get("half_angle", PI))
		var yaw := u.rotation.y
		var seg := 28
		var a0 := yaw - half
		var a1 := yaw + half
		var fill := Color(col, 0.07 if not bool(d.get("seeing", false)) else 0.14)
		var prev := p + Vector3(sin(a0), 0.0, cos(a0)) * r
		for i in range(1, seg + 1):
			var a := lerpf(a0, a1, float(i) / float(seg))
			var cur := p + Vector3(sin(a), 0.0, cos(a)) * r
			tris.append([p, prev, cur, fill])
			lines.append([prev, cur, Color(col, 0.8)])
			prev = cur
		if half < PI - 0.01:
			lines.append([p, p + Vector3(sin(a0), 0.0, cos(a0)) * r, Color(col, 0.8)])
			lines.append([p, p + Vector3(sin(a1), 0.0, cos(a1)) * r, Color(col, 0.8)])
		var ls: Vector3 = d.get("last_seen", Vector3.INF)
		if ls != Vector3.INF and str(d.get("state", "")) in ["COMBAT", "CHASE", "LOST", "SEARCH", "ALERT"]:
			_cross(lines, ls + Vector3(0, 0.15, 0), 0.6, Color(1.0, 0.95, 0.2))
		var hd: Vector3 = d.get("heard", Vector3.INF)
		if hd != Vector3.INF:
			_circle(lines, hd + Vector3(0, 0.15, 0), 0.8, Color(1.0, 0.55, 0.1), 16)
			lines.append([p, hd + Vector3(0, 0.15, 0), Color(1.0, 0.55, 0.1, 0.5)])
		var cv: Vector3 = d.get("cover", Vector3.INF)
		if cv != Vector3.INF:
			_diamond(tris, cv + Vector3(0, 0.2, 0), 0.45, Color(0.2, 1.0, 0.45, 0.95))
			lines.append([p, cv + Vector3(0, 0.2, 0), Color(0.2, 1.0, 0.45, 0.7)])
	else:
		_circle(lines, p, 0.9, col, 14)


func _draw_noise(lines: Array) -> void:
	for poi in NoiseBus.snapshot():
		var d := poi as Dictionary
		var r := minf(float(d["radius"]), 40.0)
		var c := Color(1.0, 0.45, 0.1, 0.25 + 0.6 * float(d["confidence"]))
		_circle(lines, (d["pos"] as Vector3) + Vector3(0, 0.2, 0), r, c, 48)
		_circle(lines, (d["pos"] as Vector3) + Vector3(0, 0.2, 0), 0.5, c, 10)


func _draw_cover_points(tris: Array) -> void:
	var c := _center()
	for e in AiCover.points_near(c, 45.0):
		var d := e as Dictionary
		var col := Color(0.25, 0.95, 0.4, 0.85) if bool(d["full"]) else Color(0.6, 0.95, 0.3, 0.7)
		_square(tris, (d["p"] as Vector3) + Vector3(0, 0.12, 0), 0.22, col)


func _center() -> Vector3:
	if focus != null and is_instance_valid(focus):
		return focus.global_position
	var ps := get_tree().get_nodes_in_group("player")
	if not ps.is_empty():
		return (ps[0] as Node3D).global_position
	var cam := get_viewport().get_camera_3d()
	return cam.global_position if cam != null else Vector3.ZERO


# ---------------------------------------------------------------- 回放

## 播一段录像（AiWorld.export_record / record_snapshot 的格式）
func play_record(rec: Dictionary) -> void:
	_replay = rec
	_replay_t = 0.0
	set_enabled(true)


func stop_replay() -> void:
	_replay = {}
	for k in _ghosts:
		(_ghosts[k] as Node).queue_free()
	_ghosts.clear()


func replay_active() -> bool:
	return not _replay.is_empty()


func _draw_replay(tris: Array, _lines: Array) -> void:
	var frames: Array = _replay.get("frames", []) as Array
	if frames.size() < 2:
		stop_replay()
		return
	var t0 := float((frames[0] as Dictionary)["t"])
	var tn := float((frames[frames.size() - 1] as Dictionary)["t"])
	var t := t0 + _replay_t
	if t > tn:
		stop_replay()
		return
	var i := 0
	while i < frames.size() - 2 and float((frames[i + 1] as Dictionary)["t"]) < t:
		i += 1
	var fa := frames[i] as Dictionary
	var fb := frames[i + 1] as Dictionary
	var k := clampf((t - float(fa["t"])) / maxf(float(fb["t"]) - float(fa["t"]), 0.001), 0.0, 1.0)
	var nxt := {}
	for row in fb["u"] as Array:
		nxt[str((row as Array)[0])] = row
	for row in fa["u"] as Array:
		var r := row as Array
		var id := str(r[0])
		var b: Array = nxt.get(id, r)
		var pa := Vector3(float(r[4]), float(r[5]), float(r[6]))
		var pb := Vector3(float(b[4]), float(b[5]), float(b[6]))
		var pos := pa.lerp(pb, k)
		var state := str(r[2])
		var col := Color(0.8, 0.8, 1.0)
		_square(tris, pos + Vector3(0, 0.3, 0), 0.45, Color(col, 0.6))
		var lab := _ghosts.get(id) as Label3D
		if lab == null:
			lab = Label3D.new()
			lab.billboard = BaseMaterial3D.BILLBOARD_ENABLED
			lab.no_depth_test = true
			lab.fixed_size = true
			lab.pixel_size = 0.0011
			lab.font_size = 22
			lab.modulate = Color(0.8, 0.85, 1.0)
			add_child(lab)
			_ghosts[id] = lab
		lab.global_position = pos + Vector3(0, 1.6, 0)
		lab.text = "回放 %s\n%s (%s)" % [str(r[1]), state, str(r[3])]


# ---------------------------------------------------------------- 面板

func _refresh_panel() -> void:
	var w := AiWorld.of()
	var svc := NavServiceScript.of()
	var s := PackedStringArray()
	s.append("[b]AID 调试[/b]  [color=#8a9]F9 开关[/color]")
	if w != null:
		var ws: Dictionary = w.call("stats")
		s.append("光照 %.2f%s · 难度 %s · 单位 %d · 思考 %d µs/次 · 录像 %d 帧" % [
			float(ws["light"]), "（强制）" if float(w.get("light_override")) >= 0.0 else "",
			str(w.get("difficulty")), int(ws["units"]), int(ws["avg_think_us"]), int(w.call("record_size"))])
	if svc != null:
		var ns: Dictionary = svc.call("stats")
		s.append("导航 鸭子 %d / 大型 %d / Boss %d 块 · 寻路 %d 次 均 %d µs · 重烘 %d · 网面 %d" % [
			int(ns.get("regions_duck", 0)), int(ns.get("regions_large", 0)), int(ns.get("regions_boss", 0)),
			int(ns["paths"]), int(ns["avg_path_us"]), int(ns["rebakes"]),
			int(nav_debug.call("polygons_drawn"))])
	else:
		s.append("[color=#f86]没有 NavService：寻路退回直线[/color]")
	if not _replay.is_empty():
		s.append("[color=#9cf]回放中 %.1f s[/color]" % _replay_t)
	s.append("[code]%-14s %-18s %5s %4s %-8s %s[/code]" % ["单位", "状态(原因)", "时长", "察觉", "导航", "中/发@散布"])
	if w != null:
		# 先列人形敌人（有完整状态机），锈潮只列"正在干事"的（有 POI / 有路径），其余合并成一行
		var rows: Array = []
		var idle_rust := 0
		for u in w.get("units") as Array:
			if not is_instance_valid(u) or not u.has_method("debug_info"):
				continue
			var d: Dictionary = u.call("debug_info")
			if str(d.get("kind", "")) == "rust" and str(d.get("cause", "")) == "" \
					and str(d.get("nav", "")) in ["", "idle", "fallback", "arrived"]:
				idle_rust += 1
				continue
			rows.append(d)
		rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			return (str(a.get("kind", "")) == "soldier") and str(b.get("kind", "")) != "soldier")
		var n := 0
		for d in rows:
			var col: Color = d.get("color", Color.WHITE)
			s.append("[color=#%s][code]%-14s %-18s %5.1f %3d%% %-8s %s[/code][/color]" % [col.to_html(false),
				str(d.get("name", "")).left(14), ("%s(%s)" % [d.get("state", ""), d.get("cause", "")]).left(18),
				float(d.get("since", 0.0)), int(round(float(d.get("awareness", 0.0)) * 100.0)),
				str(d.get("nav", "")).left(8), str(d.get("aim", ""))])
			n += 1
			if n >= 12:
				break
		if idle_rust > 0:
			s.append("[color=#c96][code]锈潮 %d 个闲逛中（没有 POI / 没在寻路）[/code][/color]" % idle_rust)
		var tr: Array = w.call("transitions")
		if not tr.is_empty():
			s.append("[b]最近转移[/b]")
			var now := Time.get_ticks_msec() * 0.001
			for i in range(maxi(tr.size() - 7, 0), tr.size()):
				var e := tr[i] as Dictionary
				s.append("[code]-%4.1fs %-12s %s → %s (%s)[/code]" % [now - float(e["t"]), str(e["name"]).left(12),
					str(e["from"]), str(e["to"]), str(e["cause"])])
	_panel.text = "\n".join(s)


# ---------------------------------------------------------------- 图元

func _flush(tris: Array, lines: Array) -> void:
	if not tris.is_empty():
		_im.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
		for t in tris:
			var a := t as Array
			_im.surface_set_color(a[3])
			_im.surface_add_vertex(a[0])
			_im.surface_add_vertex(a[1])
			_im.surface_add_vertex(a[2])
		_im.surface_end()
	if not lines.is_empty():
		_im.surface_begin(Mesh.PRIMITIVE_LINES)
		for l in lines:
			var a := l as Array
			_im.surface_set_color(a[2])
			_im.surface_add_vertex(a[0])
			_im.surface_add_vertex(a[1])
		_im.surface_end()


static func _circle(lines: Array, c: Vector3, r: float, col: Color, seg: int) -> void:
	var prev := c + Vector3(r, 0, 0)
	for i in range(1, seg + 1):
		var a := TAU * float(i) / float(seg)
		var cur := c + Vector3(cos(a) * r, 0, sin(a) * r)
		lines.append([prev, cur, col])
		prev = cur


static func _cross(lines: Array, c: Vector3, r: float, col: Color) -> void:
	lines.append([c + Vector3(-r, 0, -r), c + Vector3(r, 0, r), col])
	lines.append([c + Vector3(-r, 0, r), c + Vector3(r, 0, -r), col])


static func _diamond(tris: Array, c: Vector3, r: float, col: Color) -> void:
	var n := c + Vector3(0, 0, -r)
	var e := c + Vector3(r, 0, 0)
	var s := c + Vector3(0, 0, r)
	var w := c + Vector3(-r, 0, 0)
	tris.append([n, e, s, col])
	tris.append([n, s, w, col])


static func _square(tris: Array, c: Vector3, r: float, col: Color) -> void:
	var a := c + Vector3(-r, 0, -r)
	var b := c + Vector3(r, 0, -r)
	var d := c + Vector3(r, 0, r)
	var e := c + Vector3(-r, 0, r)
	tris.append([a, b, d, col])
	tris.append([a, d, e, col])
