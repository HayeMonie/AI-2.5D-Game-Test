extends Control
class_name ShootingHud
const Layout := preload("res://games/duckov/scripts/ui/raid_hud_layout.gd")
const Paint := preload("res://games/duckov/scripts/ui/raid_hud_paint.gd")
const WeaponView := preload("res://games/duckov/scripts/ui/raid_weapon_hud.gd")
const PromptView := preload("res://games/duckov/scripts/ui/raid_hud_prompt.gd")
const BuildingFocus := preload("res://games/duckov/scripts/level/building_interaction_focus.gd")
var _building_focus:=BuildingFocus.new()
const ReticleView := preload("res://games/duckov/scripts/ui/raid_hud_reticle.gd")
const ScopeDefs := preload("res://games/duckov/scripts/vehicle/vehicle_defs.gd")
const GearSlotsX := preload("res://games/duckov/scripts/item_defs.gd")
## 射击 HUD：跟随鼠标的准星 + 实时散布圈 + 弹药 / 换弹进度 / 命中标记。
## 散布圈半径是把当前散布半角投影到准星与角色之间的距离上算出来的，
## 所以枪越飘圈越大、走得越快圈越大、右键瞄准立刻收紧，和鸭科夫的准星逻辑一致。

## 击杀标记的显示时长（U-02）
const KILL_MARK_TIME := 0.5
const HINT_ACTIONS := {
	"射击": &"fire", "瞄准": &"ads", "换弹": &"reload", "切弹种": &"switch_ammo",
	"切模式": &"fire_mode", "改枪台": &"gunsmith", "手册": &"manual", "背包": &"inventory",
	"队伍物资": &"team_logi", "翻滚": &"dodge", "手枪": &"weapon_sidearm",
}

@onready var _info: Label = $Info

var _player: Player = null
var _weapon: Weapon = null
var _camera: Camera3D = null
var keep_projected_prompt_clear_of_player := false
var _hit_time := 0.0
var _hit_crit := false
## 击杀反馈（U-02）：击杀瞬间红痕 + 红圈闪一下，比命中标记更醒目
var _kill_time := 0.0
var _flash_time := 0.0
var _flash_total := 0.0
## 准星的平滑位置（F-13）：鼠标是硬输入，准星追它但带一点惯性，
## 甩枪时那一小段"跟不太上"就是俯视射击的手感来源。
var _xhair_pos := Vector2.ZERO
var _xhair_ready := false
## 平滑后的准星半径（像素）。散布变了不会一帧跳到位。
var _xhair_r := 12.0
## 截图 / 回归工具钉位开关：true 时准星不跟鼠标（后台窗口拿不到鼠标位置）
var _xhair_locked := false
## 命中后向外弹一下的系数（F-30）：命中瞬间 >1，按 CROSSHAIR_HIT_DECAY 收回 1。
var _hit_expand := 1.0
## 交互提示（S6）：走近尸体 / 箱子时那行"按 E 搜索 …"。
## 由 player 每帧写，走开就写成空串（空串不画）。
## 这一行同时是 HintBroker 的 INTERACT 来源，全屏只有它能画居中提示。
var _prompt := ""
## BUG-226：E 交互候选列表 + 当前选中项（由 player._update_prompt() 每帧写）。
## 元素 {kind, node, label, priority}；只影响绘制，不进协议、不落账（C3/C4）。
var _e_options: Array = []
var _e_selected := 0
## 倒地时只显示这一行：原地等待、救援键位，不出现爬行 / 呼救旧文案。
const DOWNED_PROMPT := "原地等待 · 队友靠近按 E 扶起 / X 除颤"
## BUG.45：补杀 / 倒计时归零后的权威终态，不能继续显示「等待救援」。
const DEAD_PROMPT := "已阵亡 · 正在等待部署"
## 区域提示（S-36）：人在安全区 / 主战场 / 野外。由 player 每帧写。
var _zone_hint := ""
## S-61：天气读数与风暴预警。状态每帧从 WeatherService 读，图标按 key 取；
## Storm_I 的全屏提示每次进风暴只弹一次（回 0 阶复位），停 2.5 s 自己淡掉。
const WX_ICON_DIR := "res://games/duckov/art/ui/weather/"
const WX_ICONS := {
	"sunny": "wx_icon_sunny.png", "cloudy": "wx_icon_cloudy.png",
	"rainy": "wx_icon_rainy.png",
	"storm_i": "wx_icon_storm.png", "storm_ii": "wx_icon_storm.png",
	"snow": "wx_icon_cloudy.png",
}
const WX_LABELS := {
	"sunny": "晴", "cloudy": "阴", "rainy": "雨",
	"storm_i": "风暴Ⅰ", "storm_ii": "风暴Ⅱ", "snow": "雪",
}
const WX_PHASES := {"day": "白天"}
const STORM_BANNER_TIME := 2.5
var _wx_weather := ""
var _wx_phase := ""
var _storm_warned := false
var _storm_banner_left := 0.0
var _wx_icon_cache: Dictionary = {}


func _ready() -> void:
	visibility_changed.connect(func():if not is_visible_in_tree():_building_focus.clear())
	tree_exiting.connect(_building_focus.clear)
	DuckovSkin.apply(self)
	_register_hints()
	_info.hide()


## HUD 只声明徒步这一组键位（S4 的 onfoot 上下文）。驾驶那组由 vehicle_ui
## 注册，背包 / 改枪 / 据点那几组由各面板自己注册 —— 谁的地盘谁声明，
## 不再拼成一条常驻长串压在屏幕底部。
func _register_hints() -> void:
	HintBroker.register(&"hud", HintBroker.Prio.CONTEXT, &"onfoot", [
		"左键 射击", "右键 瞄准", "R 换弹", "1/2/3 切换武器", "H 更多操作"])
	HintBroker.register(&"hud", HintBroker.Prio.TUTORIAL, &"onfoot", [
		"Q 切弹种", "F 切模式", "B 改枪台", "8 手枪", "空格 翻滚", "G 补给", "L 队伍物资",
		"P 手册", "H 更多操作"])
	# U-16：手柄接通时提示带自动切到这一组
	HintBroker.register_pad(&"hud", HintBroker.Prio.CONTEXT, &"onfoot", [
		"RT 射击", "LT 瞄准", "X 换弹", "LB/RB 切换武器", "Y 背包", "SELECT 地图"])
	HintBroker.register_pad(&"hud", HintBroker.Prio.TUTORIAL, &"onfoot", [
		"Q 切弹种", "F 切模式", "B 改枪台", "A 翻滚", "G 补给", "L 队伍物资",
		"P 手册", "H 更多操作"])


func setup(player: Player, weapon: Weapon, camera: Camera3D) -> void:
	_player = player
	_weapon = weapon
	_camera = camera
	mouse_filter = MOUSE_FILTER_IGNORE


## H 键：徒步 / 驾驶上下文的「H 更多操作」长帮助开关（S4 提示带）。
## 全屏面板开着时 H 归面板自己（它们各自消费），这里让位。
func _unhandled_input(event: InputEvent) -> void:
	if _player != null and _player.is_downed():
		return
	if event is InputEventKey:
		var k := event as InputEventKey
		if k.pressed and not k.echo and k.keycode == KEY_H \
				and not UiGuard.mouse_taken():
			HintBroker.toggle_tutorial()
			queue_redraw()
			get_viewport().set_input_as_handled()


## 交互提示的唯一入口：player 走近能搜 / 能捡的东西时写进来，走开清空。
func set_prompt(text: String) -> void:
	if _player != null and _player.is_downed() and text != DOWNED_PROMPT:
		text = DOWNED_PROMPT
	# BUG.45：DEAD 期间不许被其它来源的交互提示覆盖成「可操作」文案。
	if _player != null and _player.is_dead() and text != DEAD_PROMPT:
		text = DEAD_PROMPT
	if text == _prompt:
		return
	_prompt = text
	# S6 交给 Broker 仲裁：player 每帧写（没目标就写空串），载具那边事件式写，
	# 两个来源各占一个槽，取的时候挑优先级最高的非空那条，不会互相擦掉。
	HintBroker.set_interact(&"player", text, 1)
	queue_redraw()


## BUG-226：E 候选列表 + 选中项的唯一写入口（player 每帧写，无目标写空数组）。
## 只存一份绘制状态；_process() 每帧 queue_redraw()，这里不再额外触发。
func set_interact_options(options: Array, selected: int) -> void:
	_e_options = options
	_e_selected = selected
	if not is_instance_valid(_player) or not is_visible_in_tree() or _player.is_manual_locked() or UiGuard.fire_blocked() or _player.get("_search")!=null:
		_building_focus.clear()
	else:
		_building_focus.show_target(_player,selected_interaction_node() as Node3D)


func selected_interaction_node() -> Node:
	if _e_selected < 0 or _e_selected >= _e_options.size():
		return null
	var target: Variant = _e_options[_e_selected].get("node")
	return target if is_instance_valid(target) else null


## 区域提示的唯一入口（S-36）。安全区里顺带写清"区内不可攻击、卸货要去设施
## 交互点"，免得玩家站在母基地里对着空气按 E。
func set_zone_hint(text: String) -> void:
	if text == _zone_hint:
		return
	_zone_hint = text
	queue_redraw()


## 锈蚀 0~1（S3）。两个来源（被咬 / 锈雾）都攒在同一个值上，所以读数也只是一条。
func _rust_ratio() -> float:
	return 0.0 if _player == null else _player.rust_ratio()


## 命中标记：Shootable.damaged 会带上 (伤害, 暴击, 弱点) 三个参数，这里只用到"打中了"这件事。
func on_hit_landed(_amount := 0.0, crit := false, _weak := false) -> void:
	_hit_time = 0.18
	_hit_crit = crit
	_hit_expand = maxf(_hit_expand, FeelTuning.CROSSHAIR_HIT_EXPAND)


## 击杀反馈入口：Shootable.killed 接到这里（main._setup_hud 接线）
func on_kill_landed() -> void:
	_kill_time = KILL_MARK_TIME
	_hit_expand = maxf(_hit_expand, FeelTuning.CROSSHAIR_HIT_EXPAND * 1.6)


func on_flash(duration: float) -> void:
	_flash_time = maxf(_flash_time, duration)
	_flash_total = maxf(_flash_total, duration)


## 截图 / 回归工具用：把准星钉在指定屏幕位置，不再跟随鼠标
func force_xhair(pos: Vector2) -> void:
	_xhair_locked = true
	_xhair_ready = true
	_xhair_pos = pos
	_xhair_r = clampf(_spread_radius_px(), FeelTuning.CROSSHAIR_MIN_PX,
		FeelTuning.CROSSHAIR_MAX_PX)


## 瞄准距离指示器的三档配色（F-12）：近 = 绿 / 中 = 白 / 远 = 红。
## 抽成静态函数是因为回归测试要直接比色，不用先搭一个 HUD 实例。
static func ads_range_color(dist: float) -> Color:
	if dist <= FeelTuning.ADS_RANGE_NEAR:
		return Color(0.42, 0.95, 0.45)
	if dist <= FeelTuning.ADS_RANGE_FAR:
		return Color(1.0, 1.0, 1.0)
	return Color(1.0, 0.38, 0.32)


func _process(delta: float) -> void:
	_hit_time = maxf(_hit_time - delta, 0.0)
	_kill_time = maxf(_kill_time - delta, 0.0)
	_flash_time = maxf(_flash_time - delta, 0.0)
	_hit_expand = move_toward(_hit_expand, 1.0, maxf(FeelTuning.CROSSHAIR_HIT_DECAY, 0.0) * delta)
	_sync_context()
	_tick_weather(delta)
	queue_redraw()


## S-61：天气状态轮询。服务不在（纯工具场景）就整块跳过，HUD 照旧。
func _tick_weather(delta: float) -> void:
	var ws := WeatherService.of(get_tree())
	if ws == null:
		_wx_weather = ""
		return
	_wx_weather = ws.current_weather()
	# BUG.49：线上固定白天，HUD 不再出现黄昏 / 夜间。
	_wx_phase = "day"
	if ws.storm_stage() == 0:
		_storm_warned = false
	elif ws.storm_stage() == 1 and not _storm_warned:
		# 只在 0 → I 的那个沿上弹：II 阶 / GM 反复跳阶段都不会再弹
		_storm_warned = true
		_storm_banner_left = STORM_BANNER_TIME
	_storm_banner_left = maxf(_storm_banner_left - delta, 0.0)


## 天气随小地图切换锚点。
func _draw_weather_readout() -> void:
	if _wx_weather.is_empty():
		return
	var riding := _player != null and _player.is_riding()
	var r := Layout.map_rect(size, riding)
	var s := Layout.scale_for(size)
	var h := maxf(25.0 * s, 19.0)
	var box := Rect2(r.position.x, r.end.y + 3.0, r.size.x, h)
	var weather := "%s · %s" % [str(WX_LABELS.get(_wx_weather, _wx_weather)),
		str(WX_PHASES.get(_wx_phase, _wx_phase))]
	var fs := Paint.font_px(s, 16.0)
	var side := maxf(19.0 * s, 13.0)
	var w := Paint.font().get_string_size(weather, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var x := box.position.x if riding else maxf(box.end.x - w - side - 7.0, box.position.x)
	var icon := Rect2(x, box.position.y + (h - side) * 0.5, side, side)
	match _wx_weather:
		"sunny": Paint.sprite(self, &"weather_sun", icon)
		"rainy": Paint.sprite(self, &"weather_rain", icon)
		"storm_i", "storm_ii": Paint.sprite(self, &"weather_rust", icon)
		_: Paint.icon(self, _wx_icon(str(WX_ICONS.get(_wx_weather, ""))), icon)
	Paint.label(self, Rect2(icon.end.x + 5.0, box.position.y, box.end.x - icon.end.x - 5.0, h),
		weather, fs, HORIZONTAL_ALIGNMENT_LEFT if riding else HORIZONTAL_ALIGNMENT_RIGHT)
	HintBroker.note(&"hud.weather", box)


func _wx_icon(file: String) -> Texture2D:
	if file == "":
		return null
	if not _wx_icon_cache.has(file):
		_wx_icon_cache[file] = load(WX_ICON_DIR + file) as Texture2D
	return _wx_icon_cache[file] as Texture2D


## S-61：Storm_I 触发时的全屏预警。0.35 顶格的暗幕 + 居中大字，2.5 s 线性淡出。
func _draw_storm_banner() -> void:
	if _storm_banner_left <= 0.0:
		return
	var a := clampf(_storm_banner_left / STORM_BANNER_TIME, 0.0, 1.0)
	var col := Color(0.10, 0.12, 0.18, 0.35 * a)
	draw_rect(Rect2(Vector2.ZERO, size), col)
	var font: Font = DuckovSkin.THEME.default_font
	var text := "风暴来临 · 注意隐蔽"
	var fs := 34
	var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var at := Vector2((size.x - w) * 0.5, size.y * 0.30)
	draw_string(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs,
		Color(1.0, 0.85, 0.55, 0.95 * a))


## 当前上下文 + S5 归属（分区契约 §5 的互斥规则）。
## 全屏面板开着时 HUD 整层让位，S1 / S2 / S4 / S6 全不画 —— 之前 S4 那条
## 硬编码键位长串会透过 0.82 的面板底色浮出来，和面板自己的提示叠成一团。
## 驾驶时右下角归载具面板，武器信息收起来：驾驶位禁火，挂条弹药数是误导。
func _sync_context() -> void:
	if _player != null and (_player.is_downed() or _player.is_dead()):
		HintBroker.set_context(&"downed")
	elif UiGuard.mouse_taken():
		HintBroker.set_context(&"panel")
	elif _player != null and _player.is_riding():
		# V-63：直升机用自己那组键位提示（升降 / 悬停），和地面车的 driving 分开，
		# 否则玩家在机上看到的还是「W/S 油门刹车 空格 手刹」，找不到下降键。
		var v: Vehicle = _player.get_vehicle()
		HintBroker.set_context(&"flying" if v != null and v.is_aircraft() else &"driving")
	else:
		HintBroker.set_context(&"onfoot")


## 准星的位置 / 大小平滑（F-13）。指数平滑，和帧率无关：
## `k = 1 - e^(-rate*dt)`，60 fps 和 144 fps 追得一样快。
func _tick_crosshair(delta: float, mouse: Vector2) -> void:
	var k := 1.0 - exp(-maxf(FeelTuning.CROSSHAIR_SMOOTH, 0.001) * delta)
	if not _xhair_ready:
		_xhair_pos = mouse
		_xhair_r = clampf(_spread_radius_px(), FeelTuning.CROSSHAIR_MIN_PX,
			FeelTuning.CROSSHAIR_MAX_PX)
		_xhair_ready = true
		return
	_xhair_pos += (mouse - _xhair_pos) * k
	var target := clampf(_spread_radius_px(), FeelTuning.CROSSHAIR_MIN_PX,
		FeelTuning.CROSSHAIR_MAX_PX) * _hit_expand
	_xhair_r = lerpf(_xhair_r, target, k)


func _draw() -> void:
	for key in [&"hud.band", &"hud.prompt", &"hud.fog", &"hud.zone", &"hud.info",
			&"hud.weather", &"hud.core", &"hud.beacon"]:
		HintBroker.clear_note(key)
	# 终态由救援 HUD 展示，仲裁文本继续同步。
	if _player != null and (_player.is_downed() or _player.is_dead()):
		_xhair_ready = false
		set_prompt(DOWNED_PROMPT if _player.is_downed() else DEAD_PROMPT)
		_draw_flash_overlay()
		return
	if UiGuard.mouse_taken():
		_xhair_ready = false
		_draw_flash_overlay()
		return
	_draw_fog_readout()
	_draw_zone_hint()
	_draw_weather_readout()
	_draw_core_carry()
	_draw_core_beacon()
	_draw_storm_banner()
	if HintBroker.context() == &"onfoot" and is_instance_valid(_weapon) and _weapon.get_build() != null:
		WeaponView.paint(self, _weapon)
		HintBroker.note(&"hud.info", Layout.weapon_area(size))
	_draw_hint_band()
	_draw_prompt()
	if is_instance_valid(_player) and is_instance_valid(_weapon) and is_instance_valid(_camera):
		_draw_reticle()
	_draw_flash_overlay()


func _draw_reticle() -> void:
	if not _xhair_locked:
		_tick_crosshair(get_process_delta_time(), get_local_mouse_position())
	var s := Layout.scale_for(size)
	var v := _player.get_vehicle() if _player.is_riding() else null
	var ads := _weapon.is_ads()
	var blocked := UiGuard.mouse_over_ui(get_viewport())
	var disabled := _weapon.is_holstered() or _weapon.state_name() == "jammed" or blocked
	var mounted := false
	if v != null:
		mounted = v.has_hardpoint() and (_player.get_role() == ScopeDefs.ROLE_GUNNER \
			or (_player.get_seat_index() >= 0 and v.seat_can(_player.get_seat_index(), ScopeDefs.CAP_HARDPOINT)))
		if mounted:
			ads = v.is_gripped()
			disabled = blocked or not ads or not v.can_operate_hardpoint(_player)
		else:
			disabled = disabled or not v.can_fire(_player)
	var r := _xhair_r
	if mounted:
		r = (8.0 if ads else 13.0) * s
	elif v == null and not _player.is_on_floor():
		r *= 1.12
	var tint := Paint.TEXT
	if ads and not disabled and not mounted:
		tint = ads_range_color(_player.global_position.distance_to(_player.get_aim_point()))
	var progress := _weapon.reload_progress() if _weapon.is_reloading() and not mounted else -1.0
	var hit := &""
	var alpha := 0.0
	if _kill_time > 0.0:
		hit = &"hit_kill"
		alpha = _kill_time / KILL_MARK_TIME
	elif _hit_time > 0.0:
		hit = &"hit_crit" if _hit_crit else &"hit_normal"
		alpha = _hit_time / 0.18
	ReticleView.paint(self, _xhair_pos, r, s, v != null, ads, disabled, tint, progress, hit, alpha)
	if ads and not disabled and not mounted:
		_draw_ads_range(_xhair_pos, r)


func _draw_flash_overlay() -> void:
	if _flash_time <= 0.0:
		return
	var ratio := _flash_time / maxf(_flash_total, 0.001)
	draw_rect(Rect2(Vector2.ZERO, size), Color(1.0, 1.0, 0.92,
		clampf(ratio * ratio * 0.90, 0.0, 0.90)))


## 持核与受击提示放在部位读数下方。
func _draw_core_carry() -> void:
	if _player == null:
		return
	var carrying := RustCore.carried_by(_player)
	var dmg: Dictionary = _player.last_damage_info
	var age := Time.get_ticks_msec() * 0.001 - float(dmg.get("at", -100.0))
	var show_dmg := age <= 2.5 and float(dmg.get("amount", 0.0)) > 0.0
	if not carrying and not show_dmg:
		return
	var lines: Array[String] = []
	if carrying:
		lines.append("能源核心 · T 丢下 · 移速 %d%%" % int(round(RustCore.carrier_speed_mult(_player) * 100.0)))
		lines.append("安全区不掉血 · 危险区照常")
	if show_dmg:
		lines.append("受击：%s -%d" % [str(dmg.get("source", "")), int(round(float(dmg.get("amount", 0.0))))])
	var hp := _player.get_attributes().health_ratio()
	if hp <= 0.3:
		lines.append("低血 %d%%" % roundi(hp * 100.0))
	var s := Layout.scale_for(size)
	var body := Layout.body_readout_rect(size)
	var row_h := maxf(22.0 * s, 18.0)
	var box := Rect2(body.position.x, body.end.y + maxf(12.0 * s, 8.0),
		minf(428.0 * s, size.x * 0.42), row_h * float(lines.size()) + 6.0)
	draw_rect(box, Paint.PANEL)
	for i in lines.size():
		var row := Rect2(box.position + Vector2(6.0, 3.0 + i * row_h), Vector2(box.size.x - 12.0, row_h))
		Paint.label(self, row, lines[i], Paint.font_px(s, 16.0),
			HORIZONTAL_ALIGNMENT_LEFT, Paint.AMBER if i == 0 and carrying else Paint.TEXT)
	HintBroker.note(&"hud.core", box)


## 开镜时在准星下面写一行距离，颜色就是三档的那三个色（F-12）。
func _draw_ads_range(center: Vector2, r: float) -> void:
	var dist := _player.global_position.distance_to(_player.get_aim_point())
	var col := ads_range_color(dist)
	var font: Font = DuckovSkin.THEME.default_font
	var text := "%.0f m" % dist
	var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 15).x
	draw_string(font, Vector2(center.x - w * 0.5, center.y + r + 22.0), text,
		HORIZONTAL_ALIGNMENT_LEFT, -1, 15, col)


## 雾里给一行提示 + 腐蚀读数（S2 §3.4）。这是 hot cue 的命：
## 玩家抬眼那一刻就得知道"我在被腐蚀、我现在是瞎的"，不用去翻菜单。
## 挂顶部正中：左下角被生命 / 耐力的状态条占着，放那儿会和读数打架。
## 锈蚀和锈雾保留原有读数，区域提示紧接在下方。
func _draw_fog_readout() -> void:
	if _player == null:
		return
	var pos := _player.global_position
	var d := RustFog.density_at(pos)
	var rust := _rust_ratio()
	if d <= 0.001 and rust <= 0.001:
		return
	var s := Layout.scale_for(size)
	var fs := Paint.font_px(s, 16.0)
	var width := minf(506.0 * s, size.x * 0.44)
	var row_h := maxf(21.0 * s, 17.0)
	var lines: Array[String] = []
	if rust > 0.001:
		lines.append("枪机锈蚀中（卡壳率 %d%%）" % roundi(RustRepair.jam_chance(rust, d) * 100.0))
	if d > 0.001:
		lines.append("锈雾 %d%% · 护甲腐蚀中%s" % [roundi(d * 100.0),
			" · 通讯中断" if RustFog.comm_blocked(pos) else ""])
	var height := row_h * float(lines.size()) + 15.0
	var box := Rect2((size.x - width) * 0.5, Layout.margin(size) - 2.0, width, height)
	for i in lines.size():
		var row := Rect2(box.position.x, box.position.y + i * row_h, width, row_h)
		Paint.label(self, row, lines[i], fs, HORIZONTAL_ALIGNMENT_CENTER)
	var number_w := maxf(88.0 * s, 73.0)
	var track := Rect2(box.position.x, box.end.y - 9.0, width - number_w, maxf(6.0 * s, 4.0))
	Paint.bar(self, track, rust, &"bar_red" if rust >= 0.7 else &"bar_amber")
	Paint.label(self, Rect2(track.end.x + 5.0, box.end.y - 15.0, number_w - 5.0, 18.0),
		"锈蚀 %d%%" % roundi(rust * 100.0), fs, HORIZONTAL_ALIGNMENT_RIGHT)
	HintBroker.note(&"hud.fog", box)


func _draw_zone_hint() -> void:
	if _zone_hint.is_empty():
		return
	var s := Layout.scale_for(size)
	var fog: Rect2 = HintBroker.notes().get(&"hud.fog", Rect2())
	var y := fog.end.y + 5.0 if fog.has_area() else Layout.margin(size)
	var w := minf(640.0 * s, size.x * 0.52)
	var box := Rect2((size.x - w) * 0.5, y, w, maxf(25.0 * s, 19.0))
	Paint.label(self, box, _zone_hint, Paint.font_px(s, 16.0), HORIZONTAL_ALIGNMENT_CENTER)
	HintBroker.note(&"hud.zone", box)


## 核心不在镜头里时给一条边缘提示。主城塔柱和俯视机位会挡住 / 推出圆心
## 地面上的核心，玩家会误以为核心没生成；这里把它和距离标出来。
func _draw_core_beacon() -> void:
	if _player == null or _camera == null:
		return
	var core := RustCore.first()
	if core == null or core.carrier == _player:
		return
	var at := core.global_position + Vector3(0.0, 2.0, 0.0)
	var dist := _player.global_position.distance_to(at)
	if dist < 25.0:
		return
	var sp := _camera.unproject_position(at)
	var area := Rect2(Vector2(60.0, 190.0), size - Vector2(120.0, 270.0))
	var on_screen := not _camera.is_position_behind(at) and area.has_point(sp)
	var p := Vector2(clampf(sp.x, area.position.x, area.end.x),
		clampf(sp.y, area.position.y, area.end.y))
	var what := "主城核心"
	if core.carrier != null:
		what = "核心被携带"
	elif core.destroyed:
		what = "核心已掉落"
	var font: Font = DuckovSkin.THEME.default_font
	var s := "%s ｜ %.0f m" % [what, dist]
	var fs := 15
	var w := font.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var tx := clampf(p.x + 12.0, area.position.x, maxf(area.position.x, area.end.x - w))
	var box := Rect2(tx - 6.0, p.y - 18.0, w + 12.0, 24.0)
	var notes := HintBroker.notes()
	var riding := _player.is_riding()
	var map := Layout.map_rect(size, riding)
	for occupied in [
			notes.get(&"vitals.body", Rect2()),
			Layout.body_readout_rect(size) if not riding else Rect2(),
			map,
			notes.get(&"hud.weather", Rect2()),
			notes.get(&"vehicle.panel", Rect2()) if riding else Rect2(),
			notes.get(&"hud.core", Rect2())]:
		if box.intersects(occupied):
			box.position.x = occupied.end.x + 8.0 if occupied.get_center().x < size.x * 0.5 \
				else occupied.position.x - box.size.x - 8.0
			tx = box.position.x + 6.0
			p.x = box.position.x - 6.0
	draw_rect(box, Color(0.03, 0.04, 0.06, 0.72))
	HintBroker.note(&"hud.beacon", box)
	draw_string(font, Vector2(tx, p.y), s, HORIZONTAL_ALIGNMENT_LEFT, -1, fs,
		Color(1.0, 0.84, 0.38))
	if not on_screen:
		var d := (at - _player.global_position)
		d.y = 0.0
		var dir := d.normalized()
		var tip := p + Vector2(dir.x, dir.z) * 10.0
		var side := Vector2(-dir.z, dir.x) * 6.0
		draw_colored_polygon(PackedVector2Array([tip, p - side, p + side]),
			Color(1.0, 0.84, 0.38))


## 徒步提示在武器卡上方；驾驶仍用独立上下文。
func _draw_hint_band() -> void:
	if not HintBroker.band_visible(size):
		return
	if HintBroker.context() != &"onfoot":
		_draw_vehicle_hints()
		return
	var tokens := HintBroker.tokens_for(&"onfoot", false)
	if tokens.is_empty():
		return
	var s := Layout.scale_for(size)
	var card := Layout.weapon_area(size)
	var bottom := card.position.y - 22.0 * s
	var taken: Rect2 = HintBroker.notes().get(&"vehicle.panel", Rect2())
	if taken.has_area():
		bottom = minf(bottom, taken.position.y - 8.0)
	var row_h := maxf(34.0 * s, 25.0)
	var top := Layout.map_rect(size).end.y + maxf(55.0 * s, 42.0)
	var roster: Rect2 = HintBroker.notes().get(&"net.roster", Rect2())
	if roster.has_area():
		top = maxf(top, roster.end.y + 8.0)
	var count := mini(tokens.size(), int((bottom - top) / row_h))
	if count <= 0:
		return
	var width := maxf(245.0 * s, 164.0)
	var box := Rect2(card.end.x - width, bottom - count * row_h, width, count * row_h)
	var pad := not Input.get_connected_joypads().is_empty()
	for i in count:
		var token := HintBroker.MORE if i == count - 1 and count < tokens.size() else tokens[i]
		var row := Rect2(box.position + Vector2(0.0, i * row_h), Vector2(box.size.x, row_h))
		_draw_hint_row(row, token, s, pad)
	HintBroker.note(&"hud.band", box)


func _draw_hint_row(row: Rect2, token: String, s: float, pad: bool) -> void:
	var space := token.find(" ")
	var key := token.left(space) if space > 0 else ""
	var value := token.substr(space + 1) if space > 0 else token
	var fs := Paint.font_px(s, 15.0)
	var unit := roundf(maxf(26.0 * s, 19.0))
	var x := row.end.x
	var keys: Array[String] = []
	if not pad and value == "切换武器":
		for k in 3:
			keys.append(Paint.key_text(StringName("weapon_%d" % (k + 1)), str(k + 1)))
		if _player != null and _player.get_inventory().equipment.get_stack(GearSlotsX.EquipSlot.PISTOL) != null:
			keys.append(Paint.key_text(&"weapon_sidearm", "8"))
	elif not key.is_empty():
		if not pad and HINT_ACTIONS.has(value):
			key = Paint.key_text(HINT_ACTIONS[value], key)
		keys.append(key)
	for i in range(keys.size() - 1, -1, -1):
		var key_box := Paint.hint_keycap(self, Vector2(x, row.get_center().y), keys[i], unit, fs - 1)
		x = key_box.position.x - maxf(7.0 * s, 5.0)
	Paint.label(self, Rect2(row.position.x, row.position.y, x - row.position.x - maxf(9.0 * s, 6.0), row.size.y),
		value, fs, HORIZONTAL_ALIGNMENT_RIGHT)


func _draw_vehicle_hints() -> void:
	var s := Layout.scale_for(size)
	var notes := HintBroker.notes()
	var cluster: Rect2 = notes.get(&"vehicle.cluster", Rect2())
	var details: Rect2 = notes.get(&"vehicle.panel", Rect2())
	var height := maxf(31.0 * s, 23.0)
	var y := cluster.position.y - height - maxf(16.0 * s, 11.0) if cluster.has_area() \
		else size.y - height - maxf(160.0 * s, 90.0)
	var edge := Layout.margin(size)
	var right := size.x - edge
	if details.has_area() and y < details.end.y and y + height > details.position.y:
		right = minf(right, details.position.x - 12.0)
	var width := minf(maxf(700.0 * s, 380.0), right - edge)
	if width < 120.0:
		return
	var x := clampf((size.x - width) * 0.5, edge, right - width)
	var row := Rect2(x, y, width, height)
	var text := HintBroker.text(HintBroker.context(), row.size.x - 14.0)
	if text.is_empty():
		return
	draw_rect(row, Paint.PANEL)
	Paint.label(self, row.grow(-3.0), text, HintBroker.FONT_SIZE, HORIZONTAL_ALIGNMENT_CENTER)
	HintBroker.note(&"hud.band", row)


func _draw_prompt() -> void:
	if _player == null or _player.is_rescuing():
		return
	var text := HintBroker.interact()
	var inventory := _player.get_inventory()
	# A projected case label belongs to the overview. In close-up keep the same
	# interaction available in the HUD lane below the hands.
	var prompt_camera := _camera if _camera == get_viewport().get_camera_3d() else null
	if inventory != null and inventory.is_using() and text == _prompt:
		PromptView.paint(self, prompt_camera, text, [], 0, inventory.use_progress())
	else:
		PromptView.paint(self, prompt_camera, text, _e_options, _e_selected, -1.0,
			_player if keep_projected_prompt_clear_of_player else null)


func _spread_radius_px() -> float:
	var origin := _player.global_position + Vector3(0.0, 0.9, 0.0)
	var aim := _player.get_aim_point()
	var flat := Vector3(aim.x - origin.x, 0.0, aim.z - origin.z)
	var dist := clampf(flat.length(), 3.0, 45.0)
	if flat.length_squared() < 0.0001:
		flat = Vector3(0.0, 0.0, 1.0)
	var dir := flat.normalized()
	var right := Vector3(dir.z, 0.0, -dir.x)
	var ahead := origin + dir * dist
	var edge := ahead + right * (tan(deg_to_rad(_weapon.get_spread_degrees())) * dist)
	var a := _camera.unproject_position(ahead)
	var b := _camera.unproject_position(edge)
	return clampf(a.distance_to(b), FeelTuning.CROSSHAIR_MIN_PX, FeelTuning.CROSSHAIR_MAX_PX)
