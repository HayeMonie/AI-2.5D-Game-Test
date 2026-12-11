extends Node3D
## 敌人（锈潮）测试外壳：把主场景原样跑起来（地形 / 关卡碰撞 / 角色 / 相机 /
## 载具 / HUD / GM 面板），再在上面叠一个状态面板 + 一组热键。
##
## 布场不在这里：main.tscn 自己挂了一个 `RustField` 节点
## （`scripts/ai/rust/rust_field.gd`），一进主场景就把蜂群 / 啃食者 / 屠夫 /
## 锈行者 / 残骸 / 产出设备 / 能源设施 / 防御设备全铺好。本场景只做三件事：
##   1. 把下面这几个 @export 推给那个节点（检查器调参的入口照旧）
##   2. 让它按新参数重摆一次（热键 \）
##   3. 读它的读数，画左下角这块面板
## 核心谁都不摆：main.gd 的 `_spawn_core()` 摆那唯一一台 RustCore。
##
## 用法：
##   godot --path D:\GodotProject\warducks --rendering-driver d3d12 \
##         --resolution 1280x720 res://games/duckov/scenes/enemy_test.tscn
##
## 按键（都在主场景的按键之外，不冲突）：
##   [   在角色脚下开一枪（步枪 POI，150 m）—— 看蜂群 / 屠夫是不是朝这个坐标扑
##       （锈行者不吃这一套：枪声热源 4 在上限内，但它只认"持续"的信号，
##         想试它就在原地多走几步 / 停下换弹）
##   ]   在角色脚下点一颗手雷（爆炸 POI，250 m）
##   \   按当前参数清场重摆一次种群
##   `   主场景自带的 GM 面板（改属性 / 传送 / 时间缩放）
##
## 注意：别用 F5~F8。它们是 Godot 编辑器的全局键（F5 运行项目 / F6 运行当前场景 /
## F8 停止运行），在编辑器里按下会被编辑器吃掉 —— F8 尤其表现为"游戏窗口直接被杀"。
##
## 分区（S1）：`layout` 依次给每只单位派一个分区 id（resource / energy / city），
## 三层之外是野外 WILD，不派给单位。
## 中心与半径查 `ZoneMap`（布局在 `data/rust_zones_world.tres`）。绑了分区的单位
## **只认自己分区里的声音、越界就放弃**（§5.4-1），所以开一枪只有同层的动 ——
## 面板每行最前面那列就是它的层，这条肉眼可见，比任何日志都快。

const MAIN_SCENE := preload("res://games/duckov/scenes/main.tscn")
## 分区布局表（S1）。三层是同心椭圆环，圆心 / 半轴 / 环带都在 .tres 里
const ZONE_LAYOUT := "res://games/duckov/data/rust_zones_world.tres"

const PANEL_REFRESH := 0.25
## 等主场景那个 RustField 开局布场的最多帧数。它自己要等 8 个物理帧让碰撞烘焙落定，
## 这里给宽一点，等不到就自己重摆一次。
const FIELD_WAIT_FRAMES := 20

## 种群规模。默认就是"资源区"的量级（约束 D 的判定点）：
## 单人、无车、不交火应当能穿过去而不死。这些值会推给 RustField。
@export var swarm_clusters := 2
@export var gnawers := 2
@export var butchers := 1
## 锈行者：全场唯一会朝活人走过来的那类（约束 B 的例外）。默认摆 2 只，
## 多了就不是"缠"是"围"，盖过它自己的设计意图。
@export var husks := 2
@export var wrecks := 3
## 分区半径（§5.4-1）：把车开出这个圈，屠夫就放弃
@export var zone_radius := 90.0
## 外圈撒点的半径区间。都放在 38 m 之外：步行噪音只有 20 m 半径，
## 站着不动几乎不产生震动，所以你不动它就不知道你在；一开枪全圈都听得到。
@export var ring_min := 40.0
@export var ring_max := 64.0
## 残骸摆在出生点附近：看得见啃食者过来吃，才试得出"抢回装备"那条线。
## 出生点在安全区时，实际落点会被 RustField 推到圆环外 3 m。
@export var wreck_min := 18.0
@export var wreck_max := 32.0
## 按分区摆单位：依次给 [蜂群簇…, 啃食者…, 屠夫…, 锈行者…] 派一个分区 id，
## 比单位数量少就循环用。留空 / 写错 = 这只单位不绑分区（退回旧行为：脚下外圈 + 自带圆）
@export var layout: Array[String] = ["resource", "energy", "city"]
@export var zone_layout := ZONE_LAYOUT
@export var show_panel := true

var _main: Node3D = null
var _player: Node3D = null
## 主场景里那个摆场节点。布场 / 读数 / 修理全走它，本文件不碰单位实例。
var _field: RustField = null
var _label: Label = null
## 左下角那一排"去 xx 区"按钮（S1 分区验收用，别和左上角的文字面板挤在一起）
var _zone_bar: HBoxContainer = null
var _clock := 0.0


func _ready() -> void:
	_main = MAIN_SCENE.instantiate() as Node3D
	# 正式对局（main.tscn）把 RustField.enabled 关成 false，主场景零敌人。
	# 敌人测试场景必须在主场景进树之前把它打开：RustField._ready() 一旦看到
	# false 就会 set_process(false) 直接返回，之后补簇时钟也起不来。
	var field := _main.get_node_or_null("RustField")
	if field != null:
		field.set("enabled", true)
	add_child(_main)
	_build_panel()
	_field = _main.get_node_or_null("RustField") as RustField
	if _field == null:
		push_error("[enemy_test] 主场景里没有 RustField 节点，面板读不到摆场结果")
		return
	# 趁它还没开局布场把参数推过去：那它自己那一次就按这些参数摆，不用摆两遍
	var was_built := _field.built
	_push_params()
	if was_built:
		_field.rebuild()
	else:
		for _i in FIELD_WAIT_FRAMES:
			if _field.built:
				break
			await get_tree().physics_frame
		if not _field.built:
			push_warning("[enemy_test] RustField 一直没布场完成，自己重摆一次")
			_field.rebuild()
	_player = _main.get_node_or_null("Player") as Node3D
	ZoneMap.load_from(zone_layout)
	_fill_zone_bar()


func _process(delta: float) -> void:
	_clock += delta
	if _clock < PANEL_REFRESH:
		return
	_clock = 0.0
	_refresh_panel()


func _input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k == null or not k.pressed or k.echo:
		return
	match k.keycode:
		# 不用 F5/F6/F7：它们是编辑器“运行项目 / 运行当前场景 / …”，在编辑器里会被抢走。
		KEY_BRACKETLEFT:
			_noise("rifle", "步枪")
		KEY_BRACKETRIGHT:
			_noise("explosion", "爆炸")
		KEY_BACKSLASH:
			_rebuild()
		# §8 手工验收的一来一回：拆光之后修回一台，蜂群就该重新开始回来
		KEY_P:
			if _field != null:
				_field.repair_producer_one()
		# S7：O 修一台能源设施 → 防御设备重新上电；I 修一座防御设备；L 把核心收回装置
		KEY_O:
			if _field != null:
				_field.repair_energy_one()
		KEY_I:
			if _field != null:
				_field.repair_defense_one()
		KEY_L:
			if _field != null:
				_field.repair_core()


# ---------------------------------------------------------------- 推参 / 重摆

## 把检查器里这 12 个参数推给主场景的 RustField。它据此重摆；`show_panel`
## 是本外壳自己的事，不推。
func _push_params() -> void:
	if _field == null:
		return
	_field.enabled = true
	_field.swarm_clusters = swarm_clusters
	_field.gnawers = gnawers
	_field.butchers = butchers
	_field.husks = husks
	_field.wrecks = wrecks
	_field.zone_radius = zone_radius
	_field.ring_min = ring_min
	_field.ring_max = ring_max
	_field.wreck_min = wreck_min
	_field.wreck_max = wreck_max
	_field.layout = layout
	_field.zone_layout = zone_layout


## 热键 \：推参数 + 重摆。等于新的一局。
func _rebuild() -> void:
	if _field == null:
		return
	_push_params()
	_field.rebuild()
	_fill_zone_bar()
	if _field.built:
		print("[enemy_test] 分区布局 %s：%s" % [zone_layout, _field.zone_dump()])


# ---------------------------------------------------------------- 面板读数

## 断供读数（§8）。存量 = 场上还剩多少只锈潮单位——它们不会自己消失（§7.2），
## 所以断供之后这个数只会被玩家打少，不会被系统清掉。
func _supply_line() -> String:
	var stock := 0
	for u in _field.units():
		if is_instance_valid(u) and (u as RustUnit).alive:
			stock += 1
	for b in _field.individuals():
		if is_instance_valid(b) and (b as SwarmUnit).alive:
			stock += 1
	return "  资源区 断供=%s 存量=%d  设备 %d/%d" % [
		"是" if ZoneMap.supply_cut("resource") else "否", stock,
		RustProducer.alive_in("resource"), _field.producers().size()]


## 面板：能源区那一行。断电 = 一整类敌人同时消失的读数。
func _energy_line() -> String:
	return "  能源区 断电=%s 设施 %d/%d  防御供电=%s" % [
		"是" if ZoneMap.energy_cut("energy") else "否",
		RustProducer.alive_in("energy"), _field.energy().size(),
		"通" if RustDefense.powered() else "断"]


## 面板：主城那一行。核心状态 / 携带者 / 三类防御设备各剩几座。
## 核心归 main.gd 摆，这里只从 RustField 读它。
func _core_line() -> String:
	var st := "未摆"
	var who := "—"
	var c := _field.core()
	if c != null and is_instance_valid(c):
		st = "已掉落" if c.destroyed else "完好 %d/%d" % [c.hp, c.max_hp]
		who = (c.carrier as Node).name if c.carrier != null else "在地上"
	return "  主城 核心=%s 携带者=%s  炮塔 %d 护盾 %d 干扰 %d" % [
		st, who, RustDefense.alive_in("city", "turret"),
		RustDefense.alive_in("city", "shield"), RustDefense.alive_in("city", "jammer")]


# ---------------------------------------------------------------- 分区 / 传送

## 左下角那排"去 xx"按钮。分区表换了、重摆了都会重填，按钮名字跟着分区名走。
## 同心环：四个按钮不再写"离出生点多远"（四层共圆心，四个数字会一模一样），
## 改写成这一层的环带区间。
func _fill_zone_bar() -> void:
	if _zone_bar == null:
		return
	for c in _zone_bar.get_children():
		c.queue_free()
	for z in ZoneMap.all():
		var zid := str(z.get("id", ""))
		var b := Button.new()
		var s := ZoneMap.sample_of(zid)
		b.text = "去%s（环 %.0f~%.0f m）" % [ZoneMap.layer_name(zid), s.x, s.y]
		b.pressed.connect(func() -> void:
			_tp_zone(zid))
		_zone_bar.add_child(b)


## 落到这一层的环带里（贴地）。**不落圆心** —— 同心环下圆心就是主城，
## 四个按钮会全把人传到同一个点。环带里随机取一个，落地高度还是走 RustField 那套。
func _tp_zone(id: String) -> void:
	if _player == null or _field == null:
		return
	var c := ZoneMap.sample_point(id)
	if c == Vector3.ZERO:
		push_warning("[enemy_test] 分区表里没有 %s" % id)
		return
	c.y = _field.ground_height(c) + 0.1
	_player.global_position = c
	print("[enemy_test] 传送到 %s 环带 (%.1f, %.1f, %.1f)，现在在[%s]" % [
		ZoneMap.layer_name(id), c.x, c.y, c.z,
		ZoneMap.layer_name(ZoneMap.layer_at(c))])


## 你现在在哪一层、各层环带多宽、圆心在哪个方向。同心环下四个圆心是同一个点，
## 所以只报一次"离圆心多远"，剩下报环带。
func _zone_guide() -> String:
	if _player == null:
		return ""
	var p := _player.global_position
	var cur := ZoneMap.zone_at(p)
	var cur_name := ZoneMap.layer_name(str(cur.get("id", "")))
	var city := ZoneMap.center_of("city")
	var d := Vector2(city.x - p.x, city.z - p.z)
	var head := "当前[%s]  离圆心 %.0f m %s" % [
		cur_name if cur_name != "-" else "野外", d.length(), _compass(d)]
	var parts := PackedStringArray()
	for z in ZoneMap.all():
		var zid := str(z.get("id", ""))
		parts.append("%s %.0f~%.0f" % [ZoneMap.layer_name(zid),
			ZoneMap.inner_of(zid), ZoneMap.radius_of(zid)])
	return head + "  ｜环带 " + " / ".join(parts)


## d 是"从你指向分区"的水平向量。按 -Z 当北，切成八向。
func _compass(d: Vector2) -> String:
	if d.length() < 1.0:
		return "就在这"
	var names := ["北", "东北", "东", "东南", "南", "西南", "西", "西北"]
	var i := int(roundf(atan2(d.x, -d.y) / TAU * 8.0)) % 8
	return names[(i + 8) % 8]


# ---------------------------------------------------------------- 面板 / 调试

func _build_panel() -> void:
	if not show_panel:
		return
	var layer := CanvasLayer.new()
	add_child(layer)
	_label = Label.new()
	_label.position = Vector2(16.0, 16.0)
	_label.add_theme_font_size_override("font_size", 15)
	_label.add_theme_color_override("font_color", Color(0.85, 0.9, 1.0))
	_label.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.9))
	_label.add_theme_constant_override("shadow_offset_y", 1)
	_label.text = "锈潮测试：[ 开枪 · ] 爆炸 · \\ 重摆 · P 修资源设备 · O 修能源 · I 修防御 · L 修核心 · ` GM"
	layer.add_child(_label)
	# 分区跳转条：四个分区离出生点 400 m 开外，靠跑的跑到猴年马月。
	# 贴屏幕左下角，避开左上角那块会变长的文字面板。
	_zone_bar = HBoxContainer.new()
	_zone_bar.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_zone_bar.position = Vector2(16.0, -46.0)
	_zone_bar.add_theme_constant_override("separation", 6)
	_zone_bar.mouse_filter = Control.MOUSE_FILTER_PASS
	layer.add_child(_zone_bar)


func _refresh_panel() -> void:
	if _label == null or _field == null or _player == null:
		return
	var lines := PackedStringArray()
	lines.append("锈潮测试  [ 开枪 · ] 爆炸 · \\ 重摆 · P 修资源设备 · O 修能源 · I 修防御 · L 修核心 · ` GM")
	lines.append("  你在[%s]  %s（只有同层的单位会动）" % [
		ZoneMap.layer_name(ZoneMap.layer_at(_player.global_position)),
		ZoneMap.source().get_file()])
	lines.append("  " + _zone_guide())
	lines.append(_supply_line())
	lines.append(_energy_line())
	lines.append(_core_line())
	for u in _field.units():
		if not is_instance_valid(u):
			continue
		var n := u as Node3D
		if not (u as RustUnit).alive:
			lines.append("  %s  已死" % n.name)
			continue
		lines.append("  %-9s [%s] %s   离你 %5.1f m" % [
			n.name, (u as RustUnit).zone_label(), (u as RustUnit).debug_line(),
			n.global_position.distance_to(_player.global_position)])
	for b in _field.individuals():
		if not is_instance_valid(b) or not (b as SwarmUnit).alive:
			continue
		var bn := b as Node3D
		lines.append("  %-14s %s   离你 %5.1f m" % [
			bn.name, (b as SwarmUnit).debug_line(),
			bn.global_position.distance_to(_player.global_position)])
	lines.append("  POI=%d  累计发声=%d  上次=%s" % [
		NoiseBus.size(), NoiseBus.total_emitted(), NoiseBus.last_behavior()])
	_label.text = "\n".join(lines)


## 在角色脚下放一个噪音事件。锈潮追的是"坐标"不是人（约束 C），
## 所以放完就走开，就能看到它们扑到空位置上转搜索。
func _noise(behavior: String, label: String) -> void:
	if _player == null:
		return
	NoiseBus.emit(behavior, _player.global_position, "enemy_test")
	print("[enemy_test] %s POI @ %s" % [label, str(_player.global_position)])
	await get_tree().create_timer(4.0).timeout
	_dump("%s 4 秒后" % label)


## 打一份快照到 stdout，方便和文档里的实测记录对。
func _dump(title: String) -> void:
	if _player == null or _field == null:
		return
	print("[enemy_test] --- %s ---" % title)
	for u in _field.units():
		if not is_instance_valid(u):
			continue
		print("  %s  %s   离出生点 %.1f m" % [
			(u as Node).name, (u as RustUnit).debug_line(),
			(u as Node3D).global_position.distance_to(_player.global_position)])
