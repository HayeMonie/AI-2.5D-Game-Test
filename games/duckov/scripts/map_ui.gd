extends Control
class_name MapHud
const MedicalInputLock := preload("res://games/duckov/scripts/medical/player_medical_lock.gd")
const LogiVersionState := preload("res://games/duckov/scripts/logistics/logi_version_state.gd")
## BUG-224：补给点领取状态的只读查询，与补给领取界面 / 权威回执同源。
const SupplyUIX := preload("res://games/duckov/scripts/ui/supply_ui.gd")
## BUG-239：真实补给点实体的 kind 常量，与交互侧 / 地标同源（C1：只 preload，
## 不声明全局类名）。地图侧筛补给点只认这个 kind，不再把动态信号源 / 后勤站点
## / 残骸冒充蓝叉。
const SignalSourceX := preload("res://games/duckov/scripts/raid/signal_source.gd")
const RaidHudLayout := preload("res://games/duckov/scripts/ui/raid_hud_layout.gd")
const RaidHudPaint := preload("res://games/duckov/scripts/ui/raid_hud_paint.gd")
const RaidHintBroker := preload("res://games/duckov/scripts/ui/hint_broker.gd")
const RaidZoneX := preload("res://games/duckov/scripts/raid/raid_zone.gd")
## 小地图（徒步右上、乘车左上）+ 大地图（M 键全屏展开）。
##
## 底图是 tools/bake_map.gd 用正交相机从正上方渲出来的正射贴图，世界矩形
## 与贴图 uv 的换算都在 LevelMap 里，这里只负责"取哪一块、画到哪、画什么标记"。
## 小地图北朝上、玩家居中；大地图打开时自动以玩家为中心放到 2 倍，滚轮缩放、
## 拖拽平移、右键复位，M / Esc 关闭。

## 面板开着的时候不让开火，免得在地图上拖拽时顺手把子弹打了。
##
## 图层：MapHud 的 CanvasLayer 是 110（见 scenes/map_ui.tscn），要高过 GM 面板的 100。
## GM 面板右锚了 430 宽的一列（STOP），图层比地图高的话会压在大图上，
## 右键点到那一带就被它吃掉，GM「地图传送」的菜单弹不出来。
## 关图时 Panel 是 MOUSE_FILTER_IGNORE，层高压不到任何东西。
## 二级界面（背包 / 仓库 / 后勤 v2 …）是 130，压在地图上面；它们开着时
## `_draw()` 直接不画小地图（见 `minimap_suppressed()`）。
static var is_open := false
## UI.5：小地图图例开关。静态，多个 MapHud 实例与验证探针读同一份状态；
## 折叠态仍留一个 HUD 内可点的小胶囊，不是只能靠按键恢复。
static var mini_legend_visible := false
## GM 敌人显示消费端。权限由服务端 GM 通道判完再打开；
## 普通客户端默认 false，关掉时连权威位姿副本也一并清掉。
static var _gm_enemy_display := false
static var _gm_enemy_rows: Array[Dictionary] = []
## 离线小队指挥层。与 POINT_DEFS / categorized_markers() 的五类点位完全分开：
## 单位行引用活节点，每帧绘制 / 取快照时重新读 global_position；目标行存世界
## (x,z)。这是纯客户端表现数据，不推断服务器权威身份，也不向联机侧发布。
static var _command_marker_rows: Array[Dictionary] = []
const COMMAND_STYLES := ["unit", "target", "selected_unit", "selected_target"]

## MapHud 的 CanvasLayer 层号（scenes/map_ui.tscn 里是同一个值）。
## 二级界面统一 130（scripts/ui/ui_layers.gd），必须高过这个数。
const LAYER := 110

const MAP_RES := "res://games/duckov/data/level_map.tres"
const MARKER_GROUP := "map_marker"
## 能摸的目标（S6）：`SearchState` 自己进的组。箱子 / 残骸 / 尸体都在这里面。
## BUG-246：容器统一按 POINT_DEFS["container"] 的 shape/col/fill 绘制（图例与
## 地图共用 _draw_station_icon），不再用第二套硬编码青色实心圆。
const SEARCH_GROUP := "search_states"

# ---- 小地图 ----
## 小地图覆盖的世界范围不随 HUD 尺寸改变。
const MINI_METERS := 58.0

# ---- UI.6 小地图滚轮缩放（S-96 / S-97）----
## 用离散档位倍率而不是连续浮点：每次滚轮跳一档，边界天然收敛，
## 不会滚几十次后倍率漂移。视野米数 = MINI_METERS / 倍率。
## 0.5 → 116 m 视野（最远）；1.0 → 58 m（默认）；2.0 → 29 m（最近）。
const MINI_ZOOM_STEPS: Array[float] = [0.5, 0.7, 1.0, 1.4, 2.0]
const MINI_ZOOM_DEFAULT := 2
const MINI_ZOOM_HINT_FONT := 11
const MINI_ZOOM_HINT := "滚轮缩放 · 0 复位"

# ---- 大地图 ----
const BIG_SIDE := 48.0
const BIG_TOP := 92.0
const BIG_BOTTOM := 74.0
const ZOOM_MIN := 1.0
const ZOOM_MAX := 8.0
const OPEN_ZOOM := 2.0
const SCALE_STEPS: Array[float] = [10.0, 20.0, 50.0, 100.0, 200.0, 500.0]
const HINT := "M / Esc 关闭   ·   滚轮缩放   ·   拖拽平移   ·   右键复位"
## GM 地图传送开着时，右键不再是复位而是传送，提示要跟着换
const HINT_TELEPORT := "M / Esc 关闭   ·   滚轮缩放   ·   拖拽平移   ·   右键传送到这里（GM）"
## 右键菜单里"传送到这里"这一项的 id
const TELEPORT_ID := 1

# ---- 锈雾（S2）----
## 半透明橙圆，浓度越高越实。上游 §4.1：它是可视的，所以"绕远路"和"穿雾抄近路"
## 是一个看得见、算得出、可以赌的抉择 —— 显示不是装饰，是 hot cue 本身。
const FOG_COLOR := Color(0.98, 0.52, 0.16)
## 同心圆的层数：多边形是近似的，画几层就够看出"越靠雾心越实"
const FOG_RINGS := 4
## 两层之间的透明度：雾要一眼看得出来，但也得看见底下的路网 ——
## 它是"要绕开的地方"，不是一个把地图糊掉的色块。
const FOG_ALPHA_MIN := 0.10
const FOG_ALPHA_MAX := 0.26

# ---- 分区（S1）----
## 三层推进链各一个颜色，越往里越"热"：资源区是冷绿，主城是红。
## 地图上看得出"往哪边走是更深处"，分区才不只是代码里的一个圆。
const ZONE_COLORS := {
	1: Color(0.60, 0.86, 0.58),
	2: Color(0.98, 0.82, 0.38),
	3: Color(0.98, 0.50, 0.42),
}
## 填充看得见但不压住底图，边界线才是一眼能读出来的那条
const ZONE_FILL_ALPHA := 0.14
const ZONE_LINE_ALPHA := 0.75
## 圈上挂名字的最小半径（px）。比这还小就只画十字，免得字比圈还大
const ZONE_LABEL_MIN_PX := 18.0
const ZONE_FONT_SIZE := 13
## 图例：一行多高、图标多大、四边内边距多少。
## 图例放在右侧空白侧栏，高度永远按实际行数算；色块与文字共用一行中心线。
const ZONE_LEGEND_ROW := 22.0
const ZONE_LEGEND_SWATCH := 16.0
const ZONE_LEGEND_PAD := 10.0
const ZONE_LEGEND_GAP := 8.0
const ZONE_LEGEND_SIDE_WIDTH := 244.0
const ZONE_LEGEND_RESERVE := 272.0
## UI.5：小地图图例。与大地图共用下面那张 POINT_DEFS，行数 / 文案 /
## 颜色 / 形状全部自动跟随，不在这里另写一份清单。贴在小地图右侧独立侧栏。
const MINI_LEGEND_GAP := 8.0
const MINI_LEGEND_ROW := 19.0
const MINI_LEGEND_SWATCH := 13.0
const MINI_LEGEND_TEXT_GAP := 6.0
const MINI_LEGEND_PAD := 8.0
const MINI_LEGEND_HEADER := 16.0
const MINI_LEGEND_FONT := 11
const MINI_LEGEND_BTN_W := 52.0
const MINI_LEGEND_BTN_H := 20.0
## 避让判据：准星中心 120×120 与左下 420×340 的生命 / 耐力状态条区
## （hud.gd:537 注释「左下角被生命 / 耐力的状态条占着」）。
const MINI_LEGEND_CROSSHAIR := Vector2(120.0, 120.0)
const MINI_LEGEND_HUD_LEFT := Vector2(420.0, 340.0)
## BUG-239 / BUG-246 唯一真源：图例与地图共同只读下面这两张表。
## - POINT_DEFS：只含 5 类「具体点位」supply/trader/container/turret/core，
##   每项 {key, text, col, shape, fill}。fill 是同一绘制函数 _draw_station_icon()
##   的实心 / 空心入参 —— 图例与地图都从这里取 shape/col/fill，保证一一对应、
##   完全一致，杜绝「容器图例空心方 / 地图实心圆」这类错位。
## - ZONE_DEFS：区域色块 / 文字说明，只有 {key, text, col}，不含 shape。区域 /
##   分区在地图上由 _draw_zones_big() / _draw_zones_mini() / _draw_zone() 的椭圆
##   色块 + 文字呈现，不再作为带 shape 的散点图标出现；图例里也只留一段色块说明。
## 验收口径：地图上出现的每个点位标记都能在 POINT_DEFS 找到；图例只列 POINT_DEFS；
## 区域不再进 categorized_markers()，也不再当作散点图标画到地图上。
const POINT_DEFS: Array[Dictionary] = [
	{"key": "supply", "text": "补给点", "col": Color(0.62, 0.78, 0.95), "shape": "cross", "fill": false},
	{"key": "trader", "text": "商人", "col": Color(0.85, 0.72, 0.95), "shape": "shop", "fill": false},
	{"key": "container", "text": "可搜刮容器", "col": Color(0.35, 0.86, 0.92), "shape": "square", "fill": false},
	{"key": "turret", "text": "炮塔", "col": Color(0.96, 0.42, 0.34), "shape": "tri", "fill": false},
	{"key": "core", "text": "能量核心", "col": Color(0.98, 0.90, 0.42), "shape": "diamond", "fill": false},
]
## 区域说明段（图例底部单独一行：分段色块 + 文字），不是点位图例项、不带 shape。
const ZONE_DEFS: Array[Dictionary] = [
	{"key": "resource", "text": "资源区", "col": Color(0.60, 0.86, 0.58)},
	{"key": "energy", "text": "能源区", "col": Color(0.98, 0.82, 0.38)},
	{"key": "city", "text": "主城", "col": Color(0.98, 0.50, 0.42)},
	{"key": "safe_ally", "text": "蓝队安全区", "col": Color(0.42, 0.72, 1.00)},
	{"key": "safe_enemy", "text": "橙队安全区", "col": Color(1.00, 0.58, 0.30)},
]
## 图例里点位项之外的「区域说明段」：占一行，画 ZONE_DEFS 分段色块 + 文字。
const ZONE_NOTE_TEXT := "分区 / 安全区（地图色块）"
const ZONE_NOTE_ROWS := 1
## BUG-117：与 NetDefs.AI_SCENES 的 0..4 顺序一致（第五类是锈潮 wreck）。
## 炮塔 / 护盾 / 干扰器没有权威位姿行，本表也不收它们。
## BUG-246：这是 GM 敌情调试层，默认关闭（_gm_enemy_display = false），
## 只由 _draw_gm_enemies() 绘制，绝不进 POINT_DEFS / 点位图例造成新的错位。
const GM_ENEMY_LEGEND: Array[Dictionary] = [
	{"key": "swarm", "text": "蜂群", "col": Color(0.95, 0.67, 0.28), "shape": "swarm"},
	{"key": "gnawer", "text": "啃食者", "col": Color(0.72, 0.62, 0.48), "shape": "gnawer"},
	{"key": "butcher", "text": "屠夫", "col": Color(0.94, 0.38, 0.26), "shape": "butcher"},
	{"key": "husk", "text": "锈行者", "col": Color(0.90, 0.52, 0.86), "shape": "husk"},
	{"key": "wreck", "text": "锈潮残骸", "col": Color(0.58, 0.62, 0.68), "shape": "wreck"},
]
## 同名 / 同类的棚子、交付口、摊位只保留一个符号：优先按站点 id 去重，
## 再按 1.5 m 网格去重，最后按 key + 4 m 就近合并。
const SITE_DEDUP_GRID := 1.5
const SITE_DEDUP_RADIUS := 4.0
## 阵营安全区（S-35）：落在分区之外单独画两颗圆。蓝队冷蓝、橙队暖橙，
## 跟三层推进链那套冷→热的配色不撞车（安全区不属于推进链，S1 文档 §3）
const SAFE_COLORS := {
	"ally": Color(0.42, 0.72, 1.00),
	"enemy": Color(1.00, 0.58, 0.30),
}
const SAFE_FILL_ALPHA := 0.18
const SAFE_LINE_ALPHA := 0.95

# ---- 点位图标统一口径（BUG-246）----
## 旧的第二套 LM_SHAPES / LM_COLORS / LM_ICON 与 landmark 散点循环已并入
## POINT_DEFS：地标装饰不再作为带 shape 的分类点位画到地图上，图例与地图
## 共用 _draw_station_icon() 与 POINT_DEFS 的 shape/col/fill，杜绝两套表错位。

## BUG-246：LM_GROUP 是既有公共常量，tools/bug87_120_shots.gd 等外部工具
## 仍按 MapHud.LM_GROUP 读地标组。形状/颜色第二套表已删，但组名必须保留，
## 否则工具脚本 Parse Error 会让 compile 门禁红。
const LM_GROUP := "landmark"

@onready var _title: Label = $Title
@onready var _hint: Label = $Hint
@onready var _readout: Label = $Readout

var _player: Player = null
var _map: LevelMap = null
var _tex: Texture2D = null
## 相机的水平偏转（弧度）：小地图是北朝上的固定视角，
## 朝向箭头要跟着机位偏转，才和玩家在屏幕上看到的"前"是同一个方向。
var _view_yaw := 0.0

var _big := false
var _zoom := 1.0
var _pan := Vector2.ZERO
var _drag := false
var _drag_from := Vector2.ZERO
var _drag_pan := Vector2.ZERO
## 右键传送菜单，开大图后第一次右键时才建
var _menu: PopupMenu = null
## 菜单项对应的世界落点（x, z），按下"传送到这里"时用它
var _teleport_at := Vector2.ZERO
## UI.6：小地图缩放档位索引。与大地图的 _zoom / _pan 完全独立；
## 开大地图、右键复位大地图都不动它，只有小地图滚轮与复位键改。
var _mini_zoom_index := MINI_ZOOM_DEFAULT
## 每帧在 _process() 里刷新，不受 _draw() 的面板抑制 / 提前返回影响。
## 面板关闭后的首帧与本地替身重绑后的首帧都能从这里读到当帧跟随状态。
var _follow_state: Dictionary = {}


func setup(player: Player) -> void:
	set_tracked_player(player)
	_map = load(MAP_RES) as LevelMap
	if _map != null:
		_tex = _map.get_texture()
	mouse_filter = MOUSE_FILTER_IGNORE
	_close()
	if _map == null:
		push_warning("[map] 加载失败: " + MAP_RES)
		return
	_title.text = "地图 · %s" % _map.display_name
	_hint.text = HINT
	print("[map] rect=%s tex=%s px/m=%.2f" % [
		str(_map.world_rect), str(_map.texture_size), _map.pixels_per_meter()])



## 纯客户端跟随对象重入绑定：本地替身晚到 / 重连换人时只换引用，
## 不重新加载地图资源，也不碰大图开关、倍率或平移。
func set_tracked_player(p: Player) -> void:
	if p != null and not is_instance_valid(p):
		p = null
	if _player == p:
		return
	_player = p
	_refresh_follow_state()
	queue_redraw()


## 静态 group 版：Main 换人时通知当前场景里所有 MapHud 实例；HUD 尚未
## 创建时没有实例可通知，随后 setup() / setup_forkland() 会取当前 _player。
static func set_tracked_player_all(p: Player) -> void:
	var loop := Engine.get_main_loop() as SceneTree
	if loop == null:
		return
	for n in loop.get_nodes_in_group(MedicalInputLock.PANEL_GROUP):
		var hud := n as MapHud
		if hud != null and is_instance_valid(hud):
			hud.set_tracked_player(p)


## 离线指挥点位：每项 {key, pos|node, style, visible, col}。node 必须是有效
## Node3D；绘制与快照时实时解析。未知 style / 坏行 / 失效节点都会跳过。
static func set_command_markers(rows: Array) -> void:
	var out: Array[Dictionary] = []
	for raw in rows:
		var row := raw as Dictionary
		if row == null:
			continue
		var style := str(row.get("style", "unit"))
		if not COMMAND_STYLES.has(style):
			continue
		if not bool(row.get("visible", true)):
			continue
		var node := row.get("node") as Node3D
		var pos: Variant = row.get("pos", null)
		if node != null:
			if not is_instance_valid(node):
				continue
		elif pos is Vector2 or pos is Vector3:
			pass
		else:
			continue
		out.append({
			"key": str(row.get("key", "")),
			"node": node,
			"pos": Vector2(pos.x, pos.z) if pos is Vector3 else (pos as Vector2 if pos is Vector2 else Vector2.ZERO),
			"style": style,
			"col": row.get("col", Color("#96e9f0")) as Color,
		})
	_command_marker_rows = out
	_redraw_all_map_huds()


static func clear_command_markers() -> void:
	if _command_marker_rows.is_empty():
		return
	_command_marker_rows.clear()
	_redraw_all_map_huds()


## 当帧实际能画 / 能读到的指挥点位：活节点位置、锈雾通讯与干扰过滤、
## global_marker / core 例外都在这里归一。返回值是深拷贝，调用方改不动缓存。
static func command_marker_rows(at := Vector3.INF) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var loop := Engine.get_main_loop() as SceneTree
	var local_at := at if at != Vector3.INF else Vector3.ZERO
	if loop != null and at == Vector3.INF:
		for p in loop.get_nodes_in_group(NetDefs.GROUP_LOCAL):
			var p3 := p as Node3D
			if p3 != null and is_instance_valid(p3):
				local_at = p3.global_position
				break
	var blind := RustFog.comm_blocked(local_at)
	for row in _command_marker_rows:
		var marker_ref: Variant = row["node"]
		if typeof(marker_ref) == TYPE_OBJECT and not is_instance_valid(marker_ref):
			continue
		var node := marker_ref as Node3D
		var pos: Vector2 = row["pos"]
		var world := Vector3.ZERO
		if node != null:
			if not is_instance_valid(node):
				continue
			world = node.global_position
			pos = Vector2(world.x, world.z)
		else:
			world = Vector3(pos.x, 0.0, pos.y)
		var always := node != null and (node.is_in_group("global_marker") \
			or node.is_in_group("core"))
		if not always and (blind or RustDefense.jamming_at(world)):
			continue
		var copy := row.duplicate(true)
		copy["pos"] = pos
		out.append(copy)
	return out


## 面板开着时 _draw() 不画小地图，但跟随对象、缩放读数和指挥点位仍按帧更新。
func _refresh_follow_state() -> void:
	var tracking := _player != null and is_instance_valid(_player)
	var id := int(_player.get_instance_id()) if tracking else 0
	var p3 := _player.global_position if tracking else Vector3.ZERO
	var pos := Vector2(p3.x, p3.z) if tracking else Vector2.ZERO
	var zoom := mini_zoom_state()
	_follow_state = {
		"player_id": id, "player_pos": pos,
		"zoom_world": zoom.get("world", Vector2.ZERO),
		"zoom_screen": zoom.get("screen", Vector2.ZERO),
		"suppressed": minimap_suppressed(), "big": _big,
		"command_markers": command_marker_rows(p3 if tracking else Vector3.ZERO),
	}


## 探针 / 回归读当帧快照；快照只由 _process() 生成，不依赖 _draw() 是否执行。
func mini_follow_state() -> Dictionary:
	return _follow_state.duplicate(true)
## 用关卡的真实出生点覆盖烘焙时记下的那个（重新烘焙 / 换关卡都不会错位）。

func set_spawn(p: Vector3) -> void:
	if _map != null:
		_map.spawn = Vector2(p.x, p.z)


func set_view_yaw(rad: float) -> void:
	_view_yaw = rad


# ---------- BUG-117 ｜ 服务端权威 AI 位姿消费接口 ----------

## 只由服务端 GM 通道在权限校验通过后调用。关闭时清空缓存，
## 普通客户端不会保留敌方位置。
static func set_gm_enemy_display(on: bool) -> void:
	_gm_enemy_display = on
	if not on:
		_gm_enemy_rows.clear()
	_redraw_all_map_huds()


## NetService 权限校验读这个开关；默认 false。
static func gm_enemy_display_enabled() -> bool:
	return _gm_enemy_display


## rows 每项：[name:String, kind:int, x:float, z:float, yaw:float]。
## kind 0..4 对应 GM_ENEMY_LEGEND；越界、结构不对或开关关闭的行一律不存。
static func apply_gm_enemy_markers(rows: Array) -> void:
	if not _gm_enemy_display:
		_gm_enemy_rows.clear()
		_redraw_all_map_huds()
		return
	var out: Array[Dictionary] = []
	for row in rows:
		var e := row as Array
		if e == null or e.size() < 5:
			continue
		var k := int(e[1])
		if k < 0 or k >= GM_ENEMY_LEGEND.size():
			continue
		var d := GM_ENEMY_LEGEND[k] as Dictionary
		out.append({
			"name": str(e[0]),
			"kind": k,
			"key": str(d["key"]),
			"pos": Vector2(float(e[2]), float(e[3])),
			"yaw": float(e[4]),
			"col": d["col"] as Color,
			"shape": str(d["shape"]),
		})
	_gm_enemy_rows = out
	_redraw_all_map_huds()


## GM 开启时返回当前权威快照的副本；关闭时返回空数组。供测试 / 截图读取。
static func gm_enemy_rows() -> Array[Dictionary]:
	return [] if not _gm_enemy_display else _gm_enemy_rows.duplicate(true)


static func _redraw_all_map_huds() -> void:
	var loop := Engine.get_main_loop() as SceneTree
	if loop == null:
		return
	for n in loop.get_nodes_in_group(MedicalInputLock.PANEL_GROUP):
		if n is MapHud:
			(n as MapHud).queue_redraw()


## UI.5：HUD 内开关。按键 L 与点击胶囊 / 标题行都走这里。
static func toggle_mini_legend() -> bool:
	mini_legend_visible = not mini_legend_visible
	_redraw_all_map_huds()
	return mini_legend_visible


func _ready() -> void:
	DuckovSkin.apply(self)
	mouse_filter = MOUSE_FILTER_IGNORE
	add_to_group(MedicalInputLock.PANEL_GROUP)
	_close()


# ---------- 输入 ----------

## 面板 STOP 时鼠标事件会先被 GUI 吃掉，转发到和 _unhandled_input 同一套逻辑；
## 小地图状态是 IGNORE，GUI 不喊，还是走 _unhandled_input 那条路。
func _gui_input(event: InputEvent) -> void:
	if _map != null:
		_route_input(event)


func _unhandled_input(event: InputEvent) -> void:
	if _map == null:
		return
	_route_input(event)


func _route_input(event: InputEvent) -> void:
	if MedicalInputLock.is_locked():
		return
	if event is InputEventKey:
		var k := event as InputEventKey
		if k.pressed and not k.echo and k.keycode == KEY_M:
			# 二级界面开着时不响应 M：地图在面板图层下面，开了也只会是一张
			# 看不见却仍吃鼠标的图。
			if UiGuard.fullscreen_panel_open():
				return
			_toggle()
			get_viewport().set_input_as_handled()
			return
		if k.pressed and not k.echo and k.keycode == KEY_ESCAPE and _big:
			_close()
			get_viewport().set_input_as_handled()
			return
		# UI.5：L 键切小地图图例；大地图已有自己的完整图例，这里不抢键。
		if k.pressed and not k.echo and k.keycode == KEY_L and not _big:
			if not UiGuard.fullscreen_panel_open():
				toggle_mini_legend()
				get_viewport().set_input_as_handled()
				return
		# UI.6：小地图复位（0 / Home）。只在小地图可见时接，
		# 避免抢走大图 Esc / 二级界面按键；大地图自己的右键复位不受影响。
		if k.pressed and not k.echo and not _big \
				and (k.keycode == KEY_0 or k.keycode == KEY_HOME) \
				and not UiGuard.fullscreen_panel_open():
			reset_mini_zoom()
			get_viewport().set_input_as_handled()
			return
		return
	if not _big:
		# UI.6：二级界面（背包 / 改枪台 / 后勤 …）开着时不接任何鼠标事件，
		# 滚轮留给面板自己的滚动 / 缩放，也别在看不见的小地图上偷偷改倍率。
		if UiGuard.fullscreen_panel_open():
			return
		# 点小地图 = 打开大地图；点图例胶囊 / 标题行 = 折叠或展开。
		if event is InputEventMouseButton:
			var mb := event as InputEventMouseButton
			# UI.6：只接落在小地图框内的滚轮，档位在边界内收敛；
			# 框外的滚轮原样放行，不吞世界 / 改枪台的滚轮。
			if mb.button_index == MOUSE_BUTTON_WHEEL_UP \
					or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
				if _mini_rect().has_point(mb.position):
					if mb.pressed:
						_step_mini_zoom(1 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else -1)
					get_viewport().set_input_as_handled()
				return
			if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
				if mini_legend_toggle_rect().has_point(mb.position):
					toggle_mini_legend()
					get_viewport().set_input_as_handled()
					return
				if _mini_rect().has_point(mb.position):
					_open()
					get_viewport().set_input_as_handled()
		return
	if event is InputEventMouseButton:
		var b := event as InputEventMouseButton
		# 右键菜单开着的时候，图上的拖拽/缩放一律不响应，免得菜单和地图抢鼠标
		if _menu_up():
			get_viewport().set_input_as_handled()
			return
		if b.button_index == MOUSE_BUTTON_WHEEL_UP or b.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			if b.pressed:
				var step := 1.25 if b.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / 1.25
				_set_zoom(_zoom * step, b.position)
			get_viewport().set_input_as_handled()
			return
		if b.button_index == MOUSE_BUTTON_LEFT:
			if b.pressed:
				_drag = true
				_drag_from = b.position
				_drag_pan = _pan
			else:
				_drag = false
			get_viewport().set_input_as_handled()
			return
		if b.button_index == MOUSE_BUTTON_RIGHT and b.pressed:
			if GmPanel.map_teleport and _dest_rect().has_point(b.position):
				_open_teleport_menu(b.position)
			else:
				_zoom = ZOOM_MIN
				_pan = Vector2.ZERO
			get_viewport().set_input_as_handled()
			return
		return
	if event is InputEventMouseMotion and _drag:
		var mm := event as InputEventMouseMotion
		_pan = _drag_pan + (mm.position - _drag_from)
		_clamp_pan()
		get_viewport().set_input_as_handled()


func _toggle() -> void:
	if _big:
		_close()
	else:
		_open()


func _open() -> void:
	_big = true
	is_open = true
	mouse_filter = MOUSE_FILTER_STOP
	_zoom = OPEN_ZOOM
	# 打开即以玩家为中心：dest.position + uv * d = area_center
	# => pan = (0.5 - uv) * d
	if _player != null and _map != null:
		var uv := _map.world_to_uv(_player.global_position)
		_pan = (Vector2(0.5, 0.5) - uv) * _dest_size()
	else:
		_pan = Vector2.ZERO
	_clamp_pan()
	_title.visible = true
	# GM 地图传送开着时右键是传送不是复位，提示得跟着换
	_hint.text = HINT_TELEPORT if GmPanel.map_teleport else HINT
	_hint.visible = true
	_readout.visible = true
	queue_redraw()


func _close() -> void:
	_big = false
	is_open = false
	mouse_filter = MOUSE_FILTER_IGNORE
	_drag = false
	# 右键菜单是独立窗口，不跟着大图一起收就会孤零零挂在屏幕上
	if _menu != null:
		_menu.hide()
	_title.visible = false
	_hint.visible = false
	_readout.visible = false
	queue_redraw()


func close_for_medical() -> void:
	_close()


# ---------- GM 地图传送 ----------


## 图上右键：把鼠标位置翻成世界坐标，弹一个"传送到这里"。
## `at` 是 Control 这一套 canvas 坐标，落点也用同一套算（`_screen_to_world`）。
## 菜单位置同样是这套坐标：PopupMenu 是嵌在视口里画的独立子窗口，position 会跟着
## 视口一起被拉伸，直接塞 `at` 就落在光标上。别再乘 `get_screen_transform()`：
## 那是 canvas → 窗口像素，乘完菜单会按拉伸比例（1920 窗口下 1.67）往右下偏出去，
## 窗口越大偏得越远，还会被视口边界挤回来。
## 也别用 DisplayServer 的鼠标位置顶替 `at`：那是整块屏幕的坐标，多屏或窗口有
## 偏移时会把菜单弹到屏幕外。
func _open_teleport_menu(at: Vector2) -> void:
	if _menu == null:
		_menu = PopupMenu.new()
		_menu.add_item("传送到这里", TELEPORT_ID)
		_menu.id_pressed.connect(_on_teleport_menu)
		add_child(_menu)
	var w := _screen_to_world(at)
	var r := _map.world_rect
	_teleport_at = Vector2(clampf(w.x, r.position.x, r.end.x),
		clampf(w.y, r.position.y, r.end.y))
	_menu.set_item_text(0, "传送到这里   X %.0f  Z %.0f" % [_teleport_at.x, _teleport_at.y])
	_menu.position = Vector2i(at)
	_menu.popup()


func _on_teleport_menu(id: int) -> void:
	if id != TELEPORT_ID or _player == null:
		return
	GmPanel.teleport_to(_player, _teleport_at)
	# 传完顺手把地图收了：大图挡着，看不见自己落在哪
	_close()


func _menu_up() -> bool:
	return _menu != null and _menu.visible


## 以鼠标为锚点缩放：锚点下的世界点在缩放前后停在同一屏幕位置
func _set_zoom(z: float, anchor: Vector2) -> void:
	if _map == null:
		return
	var before := _screen_to_world(anchor)
	_zoom = clampf(z, ZOOM_MIN, ZOOM_MAX)
	var area := _big_area()
	var d := _dest_size()
	if d.x <= 0.0 or d.y <= 0.0:
		return
	var base_dest := Rect2(area.get_center() - d * 0.5, d)
	var world_px := _map.world_to_rect_px(
		Vector3(before.x, 0.0, before.y), base_dest)
	_pan = anchor - world_px
	_clamp_pan()


## 限制平移，保证地图不会整个滑出可视区
func _clamp_pan() -> void:
	var area := _big_area()
	var d := _dest_size()
	var lim := (d - area.size) * 0.5
	_pan.x = clampf(_pan.x, -maxf(lim.x, 0.0), maxf(lim.x, 0.0))
	_pan.y = clampf(_pan.y, -maxf(lim.y, 0.0), maxf(lim.y, 0.0))


# ---------- 每帧 ----------

func _process(_delta: float) -> void:
	_refresh_follow_state()
	# 二级界面把地图压在下面：大图还开着就先收掉，别留一张看不见却仍然
	# 吃输入的地图。小地图的重画也走这里，面板一关就自动回来。
	if _big and UiGuard.fullscreen_panel_open():
		_close()
	if _big:
		_update_readout()
	queue_redraw()


func _update_readout() -> void:
	if _map == null or _player == null:
		return
	var mouse := get_viewport().get_mouse_position()
	if not _dest_rect().has_point(mouse):
		_readout.text = ""
		return
	var w := _screen_to_world(mouse)
	var p := _player.global_position
	var dist := Vector2(w.x - p.x, w.y - p.z).length()
	var at := ZoneMap.layer_name(ZoneMap.layer_at(Vector3(w.x, 0.0, w.y)))
	var owner := RaidZone.safe_owner_at(Vector3(w.x, 0.0, w.y))
	if owner != "":
		at = "安全区（%s）" % FactionDefs.display_name(owner)
	_readout.text = "光标 X %.0f  Z %.0f   距你 %.0f m   在[%s]" % [w.x, w.y, dist, at]


## 屏幕坐标 → 世界 (x, z)；地图外的点会外推，调用方自己判断是否有效
func _screen_to_world(p: Vector2) -> Vector2:
	var dest := _dest_rect()
	if _map == null or dest.size.x <= 0.0 or dest.size.y <= 0.0:
		return Vector2.ZERO
	return _map.rect_px_to_world(p, dest)


# ---------- 几何 ----------

func _mini_rect() -> Rect2:
	return RaidHudLayout.map_rect(size, _vehicle_map())


func _vehicle_map() -> bool:
	return is_instance_valid(_player) and _player.is_riding()


func _mini_content_rect() -> Rect2:
	return _mini_rect().grow(-2.0 * RaidHudLayout.scale_for(size))


# ---------- UI.6 小地图滚轮缩放 ----------

## 纯表现层：倍率只影响「取多大一块世界」，不改任何世界状态（C4）。
## 图标 / 标记 / 玩家朝向与世界坐标换算全部由 LevelMap.mini_view() 的
## src/dest/scale 一份算完，所以缩放后世界坐标读数与其它客户端一致。
func mini_zoom_index() -> int:
	return clampi(_mini_zoom_index, 0, MINI_ZOOM_STEPS.size() - 1)


func mini_zoom() -> float:
	return MINI_ZOOM_STEPS[mini_zoom_index()]


func mini_meters() -> float:
	return MINI_METERS / mini_zoom()


func _set_mini_zoom_index(i: int) -> void:
	var next := clampi(i, 0, MINI_ZOOM_STEPS.size() - 1)
	if next == _mini_zoom_index:
		return
	_mini_zoom_index = next
	queue_redraw()


func _step_mini_zoom(delta: int) -> void:
	_set_mini_zoom_index(_mini_zoom_index + delta)


## 0 / Home 复位；大地图右键复位只动 _zoom/_pan，不碰这份档位。
func reset_mini_zoom() -> void:
	_set_mini_zoom_index(MINI_ZOOM_DEFAULT)


## 验收 / 截图探针读同一份读数，不在探针里另算一套坐标。
## roundtrip_error = mini_unpoint(mini_point(玩家世界坐标)) 与权威坐标的距离。
func mini_zoom_state() -> Dictionary:
	var out := {
		"index": mini_zoom_index(), "steps": MINI_ZOOM_STEPS.size(),
		"zoom": mini_zoom(), "meters": mini_meters(),
		"world": Vector2.ZERO, "screen": Vector2.ZERO,
		"roundtrip_error": -1.0,
	}
	if _map == null or _player == null or not is_instance_valid(_player):
		return out
	var p: Vector3 = _player.global_position
	var xz := Vector2(p.x, p.z)
	out["world"] = xz
	var view := _map.mini_view(xz, _mini_content_rect(), mini_meters())
	if view.is_empty():
		return out
	var at: Vector2 = _map.mini_point(xz, view)
	out["screen"] = at
	out["roundtrip_error"] = _map.mini_unpoint(at, view).distance_to(xz)
	return out


## 倍率与操作提示画在地图框内，窄窗优先保留倍率。
func _draw_mini_zoom_hint(r: Rect2) -> void:
	var strip := Rect2(r.position.x + 1.0, r.end.y - 17.0,
		r.size.x - 2.0, 16.0)
	draw_rect(strip, Color(0.04, 0.05, 0.07, 0.76))
	var font: Font = DuckovSkin.THEME.default_font
	var text := "×%.1f" % mini_zoom()
	if r.size.x >= 143.0 or r.has_point(get_local_mouse_position()):
		text += " · " + MINI_ZOOM_HINT
	draw_string(font, Vector2(strip.position.x + 5.0, strip.end.y - 4.0),
		text, HORIZONTAL_ALIGNMENT_LEFT, strip.size.x - 10.0,
		MINI_ZOOM_HINT_FONT, Color(0.88, 0.91, 0.96, 0.94))


func _big_area() -> Rect2:
	# 右侧给图例留一条独立侧栏；底图与所有图标只画在左边这块，
	# 720p 与 1600×900 都不会被图例压住。
	return Rect2(BIG_SIDE, BIG_TOP,
		maxf(size.x - BIG_SIDE * 2.0 - ZONE_LEGEND_RESERVE, 16.0),
		maxf(size.y - BIG_TOP - BIG_BOTTOM, 16.0))


## 图例面板：自动按内容测文字宽与行数，整体落在右侧空白侧栏。
static func legend_layout(screen_size: Vector2, row_count: int) -> Dictionary:
	var rows := maxi(row_count, 1)
	var height := float(rows) * ZONE_LEGEND_ROW + ZONE_LEGEND_PAD * 2.0
	var font: Font = DuckovSkin.THEME.default_font
	var font_size := mini(ZONE_FONT_SIZE,
		int(maxf(floorf(ZONE_LEGEND_ROW * 0.65), 8.0)))
	var text_wide := 0.0
	for row in station_legend_rows():
		text_wide = maxf(text_wide, font.get_string_size(str(row["text"]),
			HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x)
	# 区域说明段文字也占一行，宽度一并计入面板测宽（BUG-246）。
	text_wide = maxf(text_wide, font.get_string_size(ZONE_NOTE_TEXT,
		HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x)
	var wanted_width := text_wide + ZONE_LEGEND_SWATCH + ZONE_LEGEND_GAP \
		+ ZONE_LEGEND_PAD * 2.0
	var width := clampf(wanted_width, 96.0, ZONE_LEGEND_SIDE_WIDTH)
	var x := maxf(screen_size.x - width - BIG_SIDE * 0.5,
		BIG_SIDE * 2.0 + 16.0)
	x = minf(x, screen_size.x - width - 4.0)
	var y := BIG_TOP + 4.0
	var avail_h := screen_size.y - BIG_TOP - BIG_BOTTOM - 8.0
	# 极端窄窗口按比例缩字号/行高；图例仍留在自己的侧栏里。
	var row_h := ZONE_LEGEND_ROW
	if height > avail_h:
		row_h = maxf(floorf((avail_h - ZONE_LEGEND_PAD * 2.0) / float(rows)), 11.0)
		height = float(rows) * row_h + ZONE_LEGEND_PAD * 2.0
	y = clampf(y, BIG_TOP, maxf(BIG_TOP, screen_size.y - BIG_BOTTOM - height))
	var box := Rect2(x, y, width, height)
	var safe := Rect2(0.0, 0.0, screen_size.x, screen_size.y).grow(-4.0)
	box.position.x = minf(box.position.x, safe.end.x - box.size.x)
	box.position.y = minf(box.position.y, safe.end.y - box.size.y)
	var map_area := Rect2(BIG_SIDE, BIG_TOP,
		maxf(screen_size.x - BIG_SIDE * 2.0 - ZONE_LEGEND_RESERVE, 16.0),
		maxf(screen_size.y - BIG_TOP - BIG_BOTTOM, 16.0))
	return {"box": box, "row_h": row_h, "font_size": font_size, "text_wide": text_wide,
		"inside": safe.encloses(box) and box.position.x >= map_area.end.x,
		"map_area": map_area}


## UI.5：小地图图例布局。行数按 station_legend_rows() 自动算，宽高按文字实测，
## 窄窗口自动缩字号 / 行高；两档分辨率都要避开准星中心与左下状态条区。
## 静态入口让验证探针无需实例化地图就能取同一份布局读数。
static func mini_legend_layout(screen_size: Vector2, row_count: int = -1, riding := false) -> Dictionary:
	var rows := station_legend_rows()
	var n := rows.size() if row_count < 0 else maxi(row_count, 1)
	var font: Font = DuckovSkin.THEME.default_font
	var font_size := MINI_LEGEND_FONT
	var text_wide := 0.0
	for row in rows:
		text_wide = maxf(text_wide, font.get_string_size(str(row["text"]),
			HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x)
	# 区域说明段文字也占一行，宽度一并计入面板测宽（BUG-246）。
	text_wide = maxf(text_wide, font.get_string_size(ZONE_NOTE_TEXT,
		HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x)
	var width := text_wide + MINI_LEGEND_SWATCH + MINI_LEGEND_TEXT_GAP \
		+ MINI_LEGEND_PAD * 2.0
	var mini := RaidHudLayout.map_rect(screen_size, riding)
	var y := mini.position.y
	var side_room := screen_size.x - mini.end.x if riding else mini.position.x
	var avail_w := maxf(side_room - MINI_LEGEND_GAP - 4.0, 16.0)
	if width > avail_w:
		font_size = maxi(8, int(float(font_size) * avail_w / width))
		text_wide = 0.0
		for row in rows:
			text_wide = maxf(text_wide, font.get_string_size(str(row["text"]),
				HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x)
		text_wide = maxf(text_wide, font.get_string_size(ZONE_NOTE_TEXT,
			HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x)
		width = minf(text_wide + MINI_LEGEND_SWATCH + MINI_LEGEND_TEXT_GAP \
			+ MINI_LEGEND_PAD * 2.0, avail_w)
	var row_h := MINI_LEGEND_ROW
	var height := float(n) * row_h + MINI_LEGEND_PAD * 2.0 + MINI_LEGEND_HEADER
	var avail_h := maxf(screen_size.y - y - 4.0, 16.0)
	if height > avail_h:
		row_h = maxf(floorf((avail_h - MINI_LEGEND_PAD * 2.0 \
			- MINI_LEGEND_HEADER) / float(n)), 9.0)
		height = float(n) * row_h + MINI_LEGEND_PAD * 2.0 + MINI_LEGEND_HEADER
	var x := mini.end.x + MINI_LEGEND_GAP if riding else mini.position.x - MINI_LEGEND_GAP - width
	var box := Rect2(x, y, width, height)
	var safe := Rect2(0.0, 0.0, screen_size.x, screen_size.y).grow(-4.0)
	var cross := Rect2(screen_size * 0.5 - MINI_LEGEND_CROSSHAIR * 0.5,
		MINI_LEGEND_CROSSHAIR)
	var hud_left := Rect2(0.0, screen_size.y - MINI_LEGEND_HUD_LEFT.y,
		MINI_LEGEND_HUD_LEFT.x, MINI_LEGEND_HUD_LEFT.y)
	return {
		"box": box, "row_h": row_h, "font_size": font_size, "text_wide": text_wide,
		"rows": n, "inside": safe.encloses(box),
		"avoids_crosshair": not box.intersects(cross),
		"avoids_hud_left": not box.intersects(hud_left),
		"left_of_minimap": box.end.x <= mini.position.x,
	}


func _dest_size() -> Vector2:
	if _map == null or _tex == null:
		return Vector2.ZERO
	var tex := Vector2(_map.texture_size)
	if tex.x <= 0.0 or tex.y <= 0.0:
		return Vector2.ZERO
	var area := _big_area()
	var fit := minf(area.size.x / tex.x, area.size.y / tex.y)
	return tex * fit * _zoom


func _dest_rect() -> Rect2:
	var d := _dest_size()
	if d.x <= 0.0 or d.y <= 0.0:
		return Rect2()
	return Rect2(_big_area().get_center() - d * 0.5 + _pan, d)


# ---------- 绘制 ----------

func _draw() -> void:
	RaidHintBroker.clear_note(&"map.block")
	RaidHintBroker.clear_note(&"map.title")
	RaidHintBroker.clear_note(&"map.legend")
	if _map == null:
		return
	if _big:
		_draw_big()
		return
	if minimap_suppressed():
		return
	_draw_mini()
	# UI.5：二级界面开着时上面已经 return，图例跟着小地图一起收起。
	_draw_mini_legend()


## 二级界面（背包 / 仓库 / 后勤 v2 / 商人 …）开着时，小地图不画。
##
## 它们的 CanvasLayer 是 130，小地图是 110：图层上小地图已经在下面了，
## 但这些面板的整屏背板是半透明的，继续画会在左上角透出一块地图。
## 探针 / 自检读这个口径，别各自再抄一份面板列表。
func minimap_suppressed() -> bool:
	return UiGuard.fullscreen_panel_open() or MedicalInputLock.is_locked()


func _draw_mini() -> void:
	var r := _mini_rect()
	var s := RaidHudLayout.scale_for(size)
	RaidHudPaint.sprite(self, &"minimap", r)
	if _tex == null or _player == null:
		return
	var p: Vector3 = _player.global_position
	var title := RaidZoneX.layer_name_at(p)
	if title.is_empty():
		title = RaidZoneX.macro_name(RaidZoneX.macro_at(p))
	if not _map.display_name.is_empty():
		title = _map.display_name if title.is_empty() else _map.display_name + " ｜ " + title
	var title_width := maxf(255.0 * s, r.size.x)
	var riding := _vehicle_map()
	var title_box := Rect2(r.position.x if riding else r.end.x - title_width,
		r.position.y - 26.0 * s, title_width, 22.0 * s)
	RaidHudPaint.label(self, title_box, title, RaidHudPaint.font_px(s, 16.0),
		HORIZONTAL_ALIGNMENT_LEFT if riding else HORIZONTAL_ALIGNMENT_RIGHT)
	RaidHintBroker.note(&"map.title", title_box)
	RaidHintBroker.note(&"map.block", r)
	var pxz := Vector2(p.x, p.z)
	# BUG.55/56：窗口、贴图源矩形、面板矩形都由 LevelMap.mini_view() 一次算好。
	# 这里不再自己乘 MINI_SIZE / MINI_METERS，避免第二套换算。
	# UI.6：倍率只改「窗口覆盖多少米」，底图 src/dest 与全部图标 / 标记 /
	# 玩家朝向仍走同一份 mini_view()，缩放后不存在第二套世界 → 像素换算。
	var view := _map.mini_view(pxz, _mini_content_rect(), mini_meters())
	if view.is_empty():
		return
	var src: Rect2 = view["src"]
	var dest: Rect2 = view["dest"]
	if src.size.x > 0.001 and src.size.y > 0.001:
		draw_texture_rect_region(_tex, dest, src)

	# 出生点
	var sp_screen := _map.mini_point(_map.spawn, view)
	if r.grow(-3.0).has_point(sp_screen):
		_draw_spawn(sp_screen)
	_draw_zones_mini(r, view)
	_draw_safe_mini(r, view)
	_draw_stations(r, view, true)
	_draw_helipads_mini(r, view)
	# 锈雾：画在 marker 与自己之外的一层
	_draw_fog_mini(r, view)
	_draw_gm_enemies(r, view, true)
	_draw_command_markers(r, view, true)
	# 还没摸过的箱子 / 残骸 / 尸体：与图例 container 同 shape/col/fill（BUG-246）。
	for row in _loot_markers():
		var lp: Vector2 = row["pos"]
		var ls := _map.mini_point(lp, view)
		if r.grow(-3.0).has_point(ls):
			_draw_station_icon(ls, str(row["shape"]), row["col"] as Color,
				4.0, 0.0, bool(row["fill"]))
	# 自己：贴着面板内边缘，跑出图外也看得见
	var self_screen := _map.mini_point(pxz, view)
	self_screen.x = clampf(self_screen.x, r.position.x + 8.0, r.end.x - 8.0)
	self_screen.y = clampf(self_screen.y, r.position.y + 8.0, r.end.y - 8.0)
	var arrow := Vector2(20.0, 23.0) * s
	draw_set_transform(self_screen, _facing_screen_dir().angle() + PI * 0.5)
	RaidHudPaint.sprite(self, &"map_arrow", Rect2(-arrow * 0.5, arrow))
	draw_set_transform(Vector2.ZERO)

	_draw_mini_zoom_hint(r)
	# 通讯失效：雾里小地图上一个 marker 都没有，边框泛黄提醒"不是没敌人，是看不见"
	if _comm_blocked():
		draw_rect(r, Color(0.98, 0.85, 0.25, 0.75), false, 3.0)
	var north := r.position + Vector2(r.size.x * 0.5, 8.0)
	draw_colored_polygon(PackedVector2Array([
		north + Vector2(0.0, 6.0), north + Vector2(-4.0, -3.0), north + Vector2(4.0, -3.0)]),
		DuckovSkin.color(&"text"))


## 从皮肤里取九宫格铺一块；取不到就退回原来的半透明黑底。
func _skin_box(name: StringName, rect: Rect2) -> void:
	var sb := DuckovSkin.style(name)
	if sb != null:
		sb.draw(get_canvas_item(), rect)
	else:
		draw_rect(rect, Color(0.05, 0.06, 0.08, 0.74))


## BUG.57：小地图同样画分区椭圆，只缩掉图例与文字。
## 图标/雾/站点/机坪都走 `LevelMap.mini_point()`，与大地图共用一套换算。
func _draw_zones_mini(clip: Rect2, view: Dictionary) -> void:
	var scale := float(view.get("scale", 0.0))
	if scale <= 0.0:
		return
	for z in ZoneMap.all():
		var c: Vector2 = z.get("center", Vector2.ZERO)
		var at := _map.mini_point(c, view)
		var ax: Vector2 = z.get("axes", Vector2.ZERO) as Vector2
		if ax.x <= 0.0 or ax.y <= 0.0:
			var rr := float(z.get("radius", 0.0))
			ax = Vector2(rr, rr)
		var rx := ax.x * scale
		var rz := ax.y * scale
		if minf(rx, rz) < 1.0:
			continue
		var col: Color = ZONE_COLORS.get(int(z.get("layer", -1)),
			Color(0.80, 0.85, 0.95))
		var ring := _ellipse_poly(at, rx, rz)
		var poly := _clip_poly(ring, clip)
		if poly.size() >= 3:
			draw_colored_polygon(poly, Color(col.r, col.g, col.b, 0.08))
		if _inside_ell(clip, at, rx, rz):
			draw_polyline(ring, Color(col.r, col.g, col.b, 0.55), 1.0, true)


func _draw_safe_mini(clip: Rect2, view: Dictionary) -> void:
	var scale := float(view.get("scale", 0.0))
	if scale <= 0.0:
		return
	for f in FactionDefs.factions():
		var c := FactionDefs.safe_circle(f)
		if c.is_empty():
			continue
		var at := _map.mini_point(Vector2(
			float(c.get("x", 0.0)), float(c.get("z", 0.0))), view)
		var rp := float(c.get("r", 0.0)) * scale
		if rp < 1.0:
			continue
		var col: Color = SAFE_COLORS.get(f, Color(0.85, 0.85, 0.85))
		var poly := _clip_poly(_circle_poly(at, rp), clip)
		if poly.size() >= 3:
			draw_colored_polygon(poly, Color(col.r, col.g, col.b, 0.10))
		if _inside(clip, at, rp):
			draw_arc(at, rp, 0.0, TAU, 40,
				Color(col.r, col.g, col.b, 0.85), 1.2, true)


# ---------- 点位图例 / 分类的唯一真源查询 ----------

## BUG-246：图例只列 POINT_DEFS 的 5 类点位。深拷贝避免调用方误改静态定义。
static func station_legend_rows() -> Array[Dictionary]:
	return POINT_DEFS.duplicate(true)


## 只接受 POINT_DEFS 的 key；区域 / 未知 key 一律返回空字典（_append_station 跳过）。
static func station_def(key: String) -> Dictionary:
	for row in POINT_DEFS:
		if str(row["key"]) == key:
			return row.duplicate(true)
	return {}


## 兼容入口（BUG-246）：按段取点位项(point → POINT_DEFS) 或区域说明项
## (zone → ZONE_DEFS) 的深拷贝。区域项不再带 shape，也不进点位图例 /
## categorized_markers()。station_legend_rows() 仍只返回 5 类点位。
static func station_legend_rows_of(group: String) -> Array[Dictionary]:
	var src: Array[Dictionary] = POINT_DEFS if group == "point" else ZONE_DEFS
	return src.duplicate(true)


# ---------- BUG-224 / BUG-239 地图侧同源 ----------

## 补给点「是否已领取」的只读判定：与补给领取界面 / 权威回执同源。
## BUG-239：不再只作用于 lit_sources() 一支；_append_station() 会对所有
## supply 行统一调用本钩子过滤，覆盖任意来源，领取后所有蓝叉一起熄灭。
## 注：categorized_markers() 是 static，故本钩子也必须是 static。
static func _supply_claimed(src: Node) -> bool:
	return SupplyUIX.is_claimed(src)


## BUG-239 / BUG-246：只产 POINT_DEFS 的 5 类点位行 {pos,key,col,shape,fill,source_id}。
## 区域(ZoneMap.all / 安全区) 不再 append 散点：它们由 _draw_zones_*() 的椭圆
## 色块 + 文字呈现；landmark 装饰 / 动态信号源(lit_sources) 也不再冒充点位。
## supply 唯一来源 = signal_source 组里 sig_kind == KIND_SUPPLY 的真实 Depot 建筑，
## 与交互侧 player.gd 的 signal_source 组同源，一个蓝叉对应一处实体。
## `_markers()` 的兼容 API 保持独立；静态入口让测试 / 截图无需实例化地图即可取值。
static func categorized_markers() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var tree := Engine.get_main_loop() as SceneTree
	var local_at := Vector3.ZERO
	var blind := false
	if tree != null:
		for p in tree.get_nodes_in_group(NetDefs.GROUP_LOCAL):
			var p3 := p as Node3D
			if p3 != null and is_instance_valid(p3):
				local_at = p3.global_position
				break
		blind = RustFog.comm_blocked(local_at)
		# 支 1：map_marker 组 → trader / core / turret 等具体点位。
		for n in tree.get_nodes_in_group(MARKER_GROUP):
			var n3 := n as Node3D
			if n3 == null or not is_instance_valid(n3):
				continue
			if (n3.is_in_group("logi_site") or n3.is_in_group("logi_v2_site")) \
					and not n3.visible:
				continue
			# 站点是常驻地图信息；只有普通 marker 沿用通讯 / 干扰过滤。
			var persistent := n3.is_in_group("landmark") \
				or n3.is_in_group("shop_site") or n3.is_in_group("vehicle_shop_site") \
				or n3.is_in_group("logi_site") or n3.is_in_group("logi_v2_site") \
				or n3.is_in_group("logi_shared_site") or n3.is_in_group("core") \
				or n3.is_in_group("global_marker")
			if not persistent and (blind or RustDefense.jamming_at(n3.global_position)):
				continue
			var p := Vector2(n3.global_position.x, n3.global_position.z)
			var key := station_key_of(n3)
			var sid := str(n3.get("site_id")) if "site_id" in n3 else ""
			if sid == "<null>":
				sid = ""
			if sid == "" and n3.has_meta("site_id"):
				sid = str(n3.get_meta("site_id", ""))
			_append_station(out, p, key, sid if sid != "" else str(n3.name), n3)
		# 支 2：商人实体既有扫描保持不变。
		for n in tree.get_nodes_in_group("shop_site") \
				+ tree.get_nodes_in_group("vehicle_shop_site"):
			var shop := n as Node3D
			if shop == null or not is_instance_valid(shop):
				continue
			_append_station(out, Vector2(shop.global_position.x, shop.global_position.z),
				"trader", str(shop.name), shop)
		# 支 3（BUG-239 唯一补给点来源）：signal_source 组里 sig_kind == KIND_SUPPLY
		# 的真实 Depot 建筑。动态信号源(sig_valuable/secret)、logi 站点、残骸、
		# 分区散点一律不再冒充 supply。补给点在 global_marker 组，不受雾 / 干扰
		# 压制；领取状态由 _append_station() 的 _supply_claimed() 统一过滤。
		for n in tree.get_nodes_in_group("signal_source"):
			var s := n as Node3D
			if s == null or not is_instance_valid(s):
				continue
			if str(s.get("sig_kind")) != SignalSourceX.KIND_SUPPLY:
				continue
			_append_station(out, Vector2(s.global_position.x, s.global_position.z),
				"supply", str(s.name), s)
	return _dedupe_stations(out)


## BUG-239 / BUG-246：只返回 POINT_DEFS 的 5 类 key，且不再把非补给点实体
## 判成 supply。三类商人归 trader，能量核心 core，静态炮塔地标 turret；
## 可搜刮容器 container 由 _loot_markers() 单独产出（不走 map_marker 组）。
## 真实补给点(supply) 不在本函数判定：categorized_markers() 的 signal_source
## 组 KIND_SUPPLY 专支负责，避免 landmark / map_marker 旁路再冒出假蓝叉。
static func station_key_of(n: Node) -> String:
	if n == null or not is_instance_valid(n):
		return ""
	var sid := str(n.get("site_id")) if "site_id" in n else ""
	if sid == "<null>":
		sid = ""
	if sid == "" and n.has_meta("site_id"):
		sid = str(n.get_meta("site_id", ""))
	# 三类商人实体 + LogiTrader + 共享后勤站点 + 商人前缀站点 id。
	if n is ShopMerchant or n is LogiTrader \
			or n.is_in_group("shop_site") or n.is_in_group("vehicle_shop_site") \
			or n.is_in_group("logi_shared_site") \
			or sid.begins_with("trader") or sid.begins_with("recycler") \
			or sid.contains("shop") or sid.contains("merchant"):
		return "trader"
	# LogiSiteV2 的 trader 棚子归 trader，其余角色不再当作点位。
	if n.is_in_group("logi_v2_site") and n.has_method("role"):
		if str(n.call("role")) == LogiSitesV2.ROLE_TRADER:
			return "trader"
	# 能量核心。
	if n.is_in_group("core"):
		return "core"
	# 静态装饰性炮塔地标（zone_landmarks.gd 造，lm_kind = "turret"，
	# 在 map_marker + landmark 组）。不引入敌对单位逻辑。
	if str(n.get_meta("lm_kind", "")) == "turret":
		return "turret"
	# 兼容既有敌对炮塔分类：DEFENSE_SPAWN_ENABLED 关闭时正式对局不产实体。
	if n.is_in_group("defense"):
		return "turret" if str(n.get("kind")) == "turret" else ""
	# 其余（动态信号源 / 补给点 Depot / logi 站点 / 残骸 / 分区地标装饰 /
	# 纯几何 marker）一律不画点位图标：supply 由专门支产出，container 走
	# _loot_markers()，区域走椭圆色块。返回 "" 由 _append_station() 跳过。
	return ""


## BUG-239：所有 supply 行在产出前统一过一遍 _supply_claimed()，覆盖任意来源支
## （map_marker / shop / signal_source 专支），领取后蓝叉一起熄灭。
## BUG-246：行的 col/shape/fill 全部只从 POINT_DEFS(station_def) 取，图例与
## 地图因此调用同一 _draw_station_icon() 的同一 shape/col/fill，一一对应。
static func _append_station(out: Array[Dictionary], p: Vector2, key: String,
		source_id := "", src: Node = null) -> void:
	if key == "":
		return
	var d := station_def(key)
	if d.is_empty():
		return
	if key == "supply" and src != null and _supply_claimed(src):
		return
	out.append({
		"pos": p,
		"key": key,
		"col": d["col"],
		"shape": d["shape"],
		"fill": d.get("fill", false),
		"source_id": source_id,
	})


static func _dedupe_stations(rows: Array[Dictionary]) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var ids := {}
	var cells := {}
	for row in rows:
		var id := str(row.get("source_id", ""))
		var p: Vector2 = row["pos"]
		var key := str(row["key"])
		if id != "":
			var id_key := id + "|" + key
			if ids.has(id_key):
				continue
			ids[id_key] = true
		var g := Vector2i(int(floor(p.x / SITE_DEDUP_GRID)),
			int(floor(p.y / SITE_DEDUP_GRID)))
		var near := false
		for dx in [-1, 0, 1]:
			for dz in [-1, 0, 1]:
				var ck := Vector2i(g.x + dx, g.y + dz)
				if not cells.has(ck):
					continue
				for old in (cells[ck] as Array):
					if str(old["key"]) == key \
							and (old["pos"] as Vector2).distance_to(p) <= SITE_DEDUP_RADIUS:
						near = true
						break
				if near:
					break
			if near:
				break
		if near:
			continue
		if not cells.has(g):
			cells[g] = []
		(cells[g] as Array).append(row)
		out.append(row.duplicate(true))
	return out


func _draw_stations(clip: Rect2, view_or_dest: Variant, mini: bool) -> void:
	for row in MapHud.categorized_markers():
		var p: Vector2 = row["pos"]
		var at := _map.mini_point(p, view_or_dest as Dictionary) if mini \
			else _map.world_to_rect_px(Vector3(p.x, 0.0, p.y), view_or_dest as Rect2)
		if not clip.grow(-2.0).has_point(at):
			continue
		_draw_station_icon(at, str(row["shape"]), row["col"] as Color,
			4.0 if mini else 9.0, 0.0, bool(row.get("fill", false)))


## 独立指挥层：小图与大图共用一套投影；活节点每帧重读，不进五类点位图例。
func _draw_command_markers(clip: Rect2, view_or_dest: Variant, mini: bool) -> void:
	if _map == null or _command_marker_rows.is_empty():
		return
	for row in command_marker_rows(_probe(Vector3.INF)):
		var p: Vector2 = row["pos"]
		var at := _map.mini_point(p, view_or_dest as Dictionary) if mini \
			else _map.world_to_rect_px(Vector3(p.x, 0.0, p.y), view_or_dest as Rect2)
		if not clip.grow(-2.0).has_point(at):
			continue
		var col: Color = row["col"]
		var style := str(row["style"])
		var px := 5.0 if mini else 10.0
		if style == "target" or style == "selected_target":
			draw_arc(at, px * 1.3, 0.0, TAU, 20, col, 2.0 if mini else 3.0)
			draw_line(at + Vector2(-px, 0.0), at + Vector2(px, 0.0), col, 1.4)
			draw_line(at + Vector2(0.0, -px), at + Vector2(0.0, px), col, 1.4)
		else:
			draw_circle(at, px, Color(0.04, 0.05, 0.07, 0.70))
			draw_arc(at, px, 0.0, TAU, 18, col, 2.0 if mini else 3.0)
			if style == "selected_unit":
				draw_arc(at, px * 1.5, 0.0, TAU, 18, col, 1.2)
		var font: Font = DuckovSkin.THEME.default_font
		draw_string(font, at + Vector2(px + 2.0, 4.0), str(row["key"]),
			HORIZONTAL_ALIGNMENT_LEFT, 32.0, 10 if mini else 14, col)


func _draw_gm_enemies(clip: Rect2, view_or_dest: Variant, mini: bool) -> void:
	if not gm_enemy_display_enabled():
		return
	for row in gm_enemy_rows():
		var p: Vector2 = row["pos"]
		var at := _map.mini_point(p, view_or_dest as Dictionary) if mini \
			else _map.world_to_rect_px(Vector3(p.x, 0.0, p.y), view_or_dest as Rect2)
		if not clip.grow(-2.0).has_point(at):
			continue
		_draw_station_icon(at, str(row["shape"]), row["col"] as Color,
			6.0 if mini else 11.0, float(row["yaw"]))


## BUG-246：图例与地图共用的唯一点位图标绘制函数。shape/col/fill 全部来自
## POINT_DEFS；fill=true 时基础多边形(square/tri/diamond)画实心、false 画描边，
## 保证「图例里每个图标的形状与颜色，和地图上实际标记一一对应、完全一致」。
## GM 敌人调试形状沿用既有画法，不受 fill 影响；default 不再 fallback 到旧的
## _draw_lm_icon()（第二套表已删除），未知 shape 只画一个描边小方块兜底。
func _draw_station_icon(at: Vector2, shape: String, col: Color, px: float,
		yaw := 0.0, fill := false) -> void:
	var h := px * 0.5
	var ring_col := Color(col.r, col.g, col.b, 0.92)
	var line_w := clampf(px * 0.18, 1.0, 2.0)
	match shape:
		"square":
			if fill:
				draw_colored_polygon(PackedVector2Array([
					at + Vector2(-h, -h), at + Vector2(h, -h),
					at + Vector2(h, h), at + Vector2(-h, h)]), col)
			else:
				draw_rect(Rect2(at - Vector2(h, h), Vector2(px, px)), col, false, 1.5)
		"tri":
			var tri := PackedVector2Array([
				at + Vector2(0.0, -h), at + Vector2(h, h), at + Vector2(-h, h)])
			if fill:
				draw_colored_polygon(tri, col)
			else:
				draw_polyline(PackedVector2Array([tri[0], tri[1], tri[2], tri[0]]), col, 1.5)
		"diamond":
			var dia := PackedVector2Array([
				at + Vector2(0.0, -h), at + Vector2(h, 0.0),
				at + Vector2(0.0, h), at + Vector2(-h, 0.0)])
			if fill:
				draw_colored_polygon(dia, col)
			else:
				draw_polyline(PackedVector2Array([dia[0], dia[1], dia[2], dia[3], dia[0]]), col, 1.5)
		"cross":
			draw_line(at - Vector2(h, h), at + Vector2(h, h), col, 1.5)
			draw_line(at - Vector2(h, -h), at + Vector2(h, -h), col, 1.5)
		"ring":
			draw_arc(at, h, 0.0, TAU, 16, ring_col, line_w, true)
			draw_circle(at, h * 0.28, ring_col)
		"shop":
			draw_colored_polygon(PackedVector2Array([
				at + Vector2(-h, -h * 0.35), at + Vector2(0.0, -h),
				at + Vector2(h, -h * 0.35)]), ring_col)
			draw_rect(Rect2(at + Vector2(-h * 0.78, -h * 0.3),
				Vector2(px * 0.78, px * 0.82)), ring_col, false, line_w)
		"swarm":
			var swarm: PackedVector2Array = []
			for i in 3:
				var o := Vector2((float(i) - 1.0) * h * 0.62, \
					(1.0 if i == 1 else -0.35) * h * 0.5).rotated(yaw)
				draw_circle(at + o, h * 0.26, ring_col)
				swarm.append(at + o)
			if swarm.size() == 3:
				draw_polyline(PackedVector2Array([swarm[0], swarm[1], swarm[2]]),
					ring_col, maxf(1.0, line_w * 0.6))
		"gnawer":
			draw_polyline(PackedVector2Array([
				_rot_pt(at, Vector2(-h, h * 0.62), yaw),
				_rot_pt(at, Vector2(0.0, -h), yaw),
				_rot_pt(at, Vector2(h, h * 0.62), yaw)]), ring_col, line_w)
			draw_line(_rot_pt(at, Vector2(-h * 0.55, -h * 0.2), yaw),
				_rot_pt(at, Vector2(h * 0.55, -h * 0.2), yaw), ring_col, line_w)
		"butcher":
			var blade := Vector2(h * 0.85, 0.0).rotated(yaw)
			draw_arc(at, h * 0.76, yaw, yaw + PI * 1.45, 12, ring_col, line_w, true)
			draw_line(at, at + blade, ring_col, line_w)
			draw_line(at + blade * 0.7 + blade.orthogonal() * 0.32,
				at + blade + blade.orthogonal() * 0.15, ring_col, line_w)
		"husk":
			draw_polyline(PackedVector2Array([
				_rot_pt(at, Vector2(0.0, -h), yaw),
				_rot_pt(at, Vector2(-h * 0.65, 0.0), yaw),
				_rot_pt(at, Vector2(0.0, h), yaw),
				_rot_pt(at, Vector2(h * 0.65, 0.0), yaw),
				_rot_pt(at, Vector2(0.0, -h), yaw)]), ring_col, line_w)
			draw_circle(_rot_pt(at, Vector2(0.0, -h * 0.28), yaw),
				h * 0.18, ring_col)
		"wreck":
			var a := _rot_pt(at, Vector2(-h, -h * 0.55), yaw)
			var b := _rot_pt(at, Vector2(h * 0.35, -h), yaw)
			var c := _rot_pt(at, Vector2(h, h * 0.55), yaw)
			var d := _rot_pt(at, Vector2(-h * 0.35, h), yaw)
			draw_polyline(PackedVector2Array([a, b, c, d, a]), ring_col, line_w)
			draw_line(a, c, ring_col, maxf(1.0, line_w * 0.65))
		_:
			# 不再 fallback 到已删除的 _draw_lm_icon()；未知 shape 画小方块兜底。
			draw_rect(Rect2(at - Vector2(h, h), Vector2(px, px)), col, false, 1.5)


static func _rot_pt(at: Vector2, offset: Vector2, yaw: float) -> Vector2:
	return at + offset.rotated(yaw)


## BUG.21 ｜ 大小地图与测试共用的唯一机坪 XZ 真相源。
static func helipad_icon_points() -> Array[Vector2]:
	return HeliPad.world_points()


func _draw_helipads_mini(clip: Rect2, view: Dictionary) -> void:
	for p in helipad_icon_points():
		var at := _map.mini_point(p, view)
		if not clip.grow(-2.0).has_point(at):
			continue
		_draw_helipad_icon(at, 5.0)


## L-45：小地图上的六类后勤站点图标。缺货基地会呼吸闪烁。
func _draw_logi_sites_mini(rect: Rect2, view: Dictionary) -> void:
	if not LogiVersionState.is_v2():
		return
	var svc := LogiServiceV2.of(get_tree())
	if svc == null:
		return
	# 队伍分账：地图只认本队站点 + 共享资源田，敌队设施不在地图上露
	var mine := FactionDefs.faction_of(_player)
	for n in get_tree().get_nodes_in_group("logi_v2_site"):
		var site := n as Node3D
		if site == null or not is_instance_valid(site):
			continue
		var p := site.global_position
		var at := _map.mini_point(Vector2(p.x, p.z), view)
		if not rect.grow(-2.0).has_point(at):
			continue
		var id := str(site.get("site_id"))
		if not svc.is_shared(id) and svc.faction_of(id) != mine:
			continue
		_draw_logi_site_icon(at, svc.role_of(id), 3.0,
			svc.base_shortage(id))


## L-45：大地图的六类站点图标 + 需求板热点。图标都用手绘形状，
## 不额外引入素材，避免和现有分区/地标配色挤在一起。
func _draw_logi_sites_big(area: Rect2, dest: Rect2) -> void:
	if not LogiVersionState.is_v2():
		return
	var svc := LogiServiceV2.of(get_tree())
	if svc == null or _map == null:
		return
	var mine := FactionDefs.faction_of(_player)
	for n in get_tree().get_nodes_in_group("logi_v2_site"):
		var site := n as Node3D
		if site == null or not is_instance_valid(site):
			continue
		var at := _map.world_to_rect_px(site.global_position, dest)
		if not area.grow(-6.0).has_point(at):
			continue
		var id := str(site.get("site_id"))
		if not svc.is_shared(id) and svc.faction_of(id) != mine:
			continue
		_draw_logi_site_icon(at, svc.role_of(id), 6.5,
			svc.base_shortage(id))


func _draw_big() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.05, 0.04, 0.03, 0.90))
	if _tex == null:
		return
	var area := _big_area()
	var dest := _dest_rect()
	# 放大后地图会比可视区大，只画落在可视区里的那一块，别糊到标题上
	var vis := dest.intersection(area)
	if vis.size.x > 1.0 and vis.size.y > 1.0:
		var tex := Vector2(_map.texture_size)
		var src := Rect2((vis.position - dest.position) / dest.size * tex,
			vis.size / dest.size * tex)
		draw_rect(vis, Color(0.0, 0.0, 0.0, 0.85))
		draw_texture_rect_region(_tex, vis, src)
		var e := DuckovSkin.color(&"accent")
		draw_rect(vis, Color(e.r, e.g, e.b, 0.55), false, 1.5)

	var sp_at := _map.world_to_rect_px(
		Vector3(_map.spawn.x, 0.0, _map.spawn.y), dest)
	if area.has_point(sp_at):
		_draw_spawn(sp_at)
	_draw_fog_big(area, dest)
	_draw_zones_big(area, dest)
	_draw_stations(area, dest, false)
	_draw_helipads_big(area, dest)
	_draw_gm_enemies(area, dest, false)
	_draw_command_markers(area, dest, false)
	# 还没摸过的箱子 / 残骸 / 尸体（大地图全图规划必画）：与图例 container
	# 同 shape/col/fill，走同一 _draw_station_icon()（BUG-246）。
	for row in _loot_markers():
		var lp: Vector2 = row["pos"]
		var lat := _map.world_to_rect_px(Vector3(lp.x, 0.0, lp.y), dest)
		if not area.has_point(lat):
			continue
		_draw_station_icon(lat, str(row["shape"]), row["col"] as Color,
			9.0, 0.0, bool(row["fill"]))
	if _player != null:
		var pp := _map.world_to_rect_px(_player.global_position, dest)
		_draw_arrow(pp, _facing_screen_dir(), 11.0, Color(1.0, 0.86, 0.30))
	_draw_scale_bar(dest)
	_draw_zone_legend(size)


## 大地图图例：只列 POINT_DEFS 的 5 类点位图标 + 1 行区域色块说明段，
## 落在地图可视区右侧的保留侧栏里。区域 / 分区本身由地图椭圆色块 + 文字呈现，
## 不再作为散点图标出现（BUG-246）。与小地图 / 迷你图例共用 _draw_legend_panel()。
func _draw_zone_legend(screen_size: Vector2) -> void:
	var rows := station_legend_rows()
	var lay := legend_layout(screen_size, rows.size() + ZONE_NOTE_ROWS)
	if not bool(lay["inside"]):
		return
	_draw_legend_panel(lay["box"] as Rect2, float(lay["row_h"]),
		int(lay["font_size"]), float(lay["text_wide"]),
		ZONE_LEGEND_SWATCH, ZONE_LEGEND_GAP, ZONE_LEGEND_PAD, 0.0, "")


## 大小地图图例共用的绘制实现（BUG-246）：同一份 POINT_DEFS、同一条行中心线。
## 只列 5 类点位图标（每行：深色小底 + _draw_station_icon(shape/col/fill) + 文字），
## 点位行之后画一条分隔线，再单独画一行「区域色块说明段」（ZONE_DEFS 分段色块 +
## 文字，不带 shape、不是点位图例项）。区域 / 分区本身由地图椭圆色块 + 文字呈现。
## 大地图 / 小地图 / 迷你图例都走这里，图例与地图共用 _draw_station_icon() 与
## POINT_DEFS 的 shape/col/fill，口径完全一致；增删点位类型只改 POINT_DEFS。
func _draw_legend_panel(box: Rect2, row_h: float, font_size: int,
		text_wide: float, swatch: float, gap: float, pad: float,
		header_h: float, header_text: String) -> void:
	var points := station_legend_rows()
	var font: Font = DuckovSkin.THEME.default_font
	draw_rect(box, Color(0.05, 0.04, 0.03, 0.82))
	var accent := DuckovSkin.color(&"accent")
	draw_rect(box, Color(accent.r, accent.g, accent.b, 0.35), false, 1.0)
	if header_h > 0.0 and header_text != "":
		draw_string(font, Vector2(box.position.x + pad,
			box.position.y + pad + float(font_size)),
			header_text, HORIZONTAL_ALIGNMENT_LEFT,
			maxf(box.size.x - pad * 2.0, 16.0), font_size,
			Color(0.72, 0.76, 0.82, 0.92))
	var y0 := box.position.y + pad + header_h
	var text_room := maxf(box.size.x - swatch - gap - pad * 2.0, text_wide + 2.0)
	# 点位项：图例里只有这一类有 shape 图标，入参与地图 _draw_stations 完全一致。
	for i in points.size():
		var row := points[i] as Dictionary
		var col: Color = row["col"]
		var center := Vector2(box.position.x + pad + swatch * 0.5,
			y0 + (float(i) + 0.5) * row_h)
		var sw := Rect2(center.x - swatch * 0.5, center.y - swatch * 0.5,
			swatch, swatch)
		draw_rect(sw, Color(0.03, 0.03, 0.04, 0.55))
		_draw_station_icon(center, str(row["shape"]),
			Color(col.r, col.g, col.b, 0.95), swatch * 0.74, 0.0, bool(row["fill"]))
		var baseline := center.y + font.get_ascent(font_size) * 0.5 \
			- font.get_descent(font_size) * 0.5
		draw_string(font, Vector2(box.position.x + pad + swatch + gap, baseline),
			str(row["text"]), HORIZONTAL_ALIGNMENT_LEFT, text_room, font_size,
			Color(0.94, 0.95, 0.98, 0.96))
	# 分隔线：点位段 / 区域说明段之间。
	var sep_y := y0 + float(points.size()) * row_h
	draw_line(Vector2(box.position.x + pad, sep_y),
		Vector2(box.end.x - pad, sep_y),
		Color(accent.r, accent.g, accent.b, 0.45), 1.0)
	# 区域说明段：一行，把 ZONE_DEFS 的色块横向分段排开 + 文字；不画 shape 图标。
	var note_center := Vector2(box.position.x + pad + swatch * 0.5,
		y0 + (float(points.size()) + 0.5) * row_h)
	var nsw := Rect2(note_center.x - swatch * 0.5, note_center.y - swatch * 0.5,
		swatch, swatch)
	var seg := swatch / float(maxi(ZONE_DEFS.size(), 1))
	for k in ZONE_DEFS.size():
		var zc: Color = ZONE_DEFS[k]["col"]
		draw_rect(Rect2(nsw.position.x + seg * float(k), nsw.position.y,
			seg, swatch), Color(zc.r, zc.g, zc.b, 0.92))
	var note_baseline := note_center.y + font.get_ascent(font_size) * 0.5 \
		- font.get_descent(font_size) * 0.5
	draw_string(font, Vector2(box.position.x + pad + swatch + gap, note_baseline),
		ZONE_NOTE_TEXT, HORIZONTAL_ALIGNMENT_LEFT, text_room, font_size,
		Color(0.80, 0.84, 0.90, 0.94))


## UI.5：HUD 小地图图例。展开态逐行同基线对齐；折叠态只留一个可点胶囊，
## 关掉后仍能一眼找到恢复入口，不遮挡准星与左下生命 / 耐力状态条。
## BUG-246：与大地图共用 _draw_legend_panel()，只列 5 类点位图标 + 1 行区域
## 色块说明段，口径完全一致（迷你图例即此处的小地图展开态）。
func _draw_mini_legend() -> void:
	var btn := mini_legend_toggle_rect()
	if not mini_legend_visible:
		RaidHintBroker.note(&"map.legend", btn)
		draw_rect(btn, Color(0.05, 0.04, 0.03, 0.82))
		var accent2 := DuckovSkin.color(&"accent")
		draw_rect(btn, Color(accent2.r, accent2.g, accent2.b, 0.35), false, 1.0)
		var f: Font = DuckovSkin.THEME.default_font
		draw_string(f, Vector2(btn.position.x + 5.0, btn.position.y + 14.0),
			"图例 L", HORIZONTAL_ALIGNMENT_LEFT, btn.size.x - 6.0,
			MINI_LEGEND_FONT, Color(0.85, 0.88, 0.94, 0.95))
		return
	var rows := station_legend_rows()
	var lay := mini_legend_layout(size, rows.size() + ZONE_NOTE_ROWS, _vehicle_map())
	if not bool(lay["inside"]):
		return
	RaidHintBroker.note(&"map.legend", lay["box"] as Rect2)
	_draw_legend_panel(lay["box"] as Rect2, float(lay["row_h"]),
		int(lay["font_size"]), float(lay["text_wide"]),
		MINI_LEGEND_SWATCH, MINI_LEGEND_TEXT_GAP, MINI_LEGEND_PAD,
		MINI_LEGEND_HEADER, "图例 · L 收起")


## 折叠胶囊 / 展开态标题行在小地图内侧，不与地图抢点击。
func mini_legend_toggle_rect() -> Rect2:
	if not mini_legend_visible:
		var r := _mini_rect()
		var x := r.end.x + MINI_LEGEND_GAP if _vehicle_map() \
			else r.position.x - MINI_LEGEND_GAP - MINI_LEGEND_BTN_W
		return Rect2(x, r.position.y, MINI_LEGEND_BTN_W, MINI_LEGEND_BTN_H)
	var lay := mini_legend_layout(size, station_legend_rows().size() + ZONE_NOTE_ROWS, _vehicle_map())
	var box := lay["box"] as Rect2
	return Rect2(box.position.x, box.position.y, box.size.x,
		MINI_LEGEND_HEADER + MINI_LEGEND_PAD)


## BUG-246：旧的 _draw_landmarks_big() 死函数已删除。地标装饰不再是带 shape
## 的分类点位；具体点位统一由 categorized_markers() + _draw_stations() 绘制。


## 机坪是运行时几何，底图里不一定烘得进去；地图必须按真实节点位置画 H，
## 否则玩家在基地看到的圆盘与地图完全对不上（BUG.55）。
func _draw_helipads_big(clip: Rect2, dest: Rect2) -> void:
	for p in helipad_icon_points():
		var at := _map.world_to_rect_px(Vector3(p.x, 0.0, p.y), dest)
		if not clip.grow(-2.0).has_point(at):
			continue
		_draw_helipad_icon(at, 12.0)


func _draw_helipad_icon(at: Vector2, size_px: float) -> void:
	var col := Color(1.0, 0.86, 0.30)
	var h := size_px * 0.5
	draw_circle(at, h * 1.25, Color(0.04, 0.05, 0.07, 0.65))
	draw_circle(at, h * 1.25, Color(col.r, col.g, col.b, 0.85), false, 1.0)
	draw_line(at + Vector2(-h * 0.45, -h * 0.55), at + Vector2(-h * 0.45, h * 0.55),
		col, 1.4)
	draw_line(at + Vector2(h * 0.45, -h * 0.55), at + Vector2(h * 0.45, h * 0.55),
		col, 1.4)
	draw_line(at + Vector2(-h * 0.45, 0.0), at + Vector2(h * 0.45, 0.0), col, 1.4)


## BUG-246：旧的 _draw_lm_icon() 第二套形状表已并入 POINT_DEFS /
## _draw_station_icon()，此处不再保留。


func _draw_logi_site_icon(at: Vector2, role: String, px: float,
		starved := false) -> void:
	var col := Color(0.72, 0.82, 0.95)
	match role:
		LogiSitesV2.ROLE_REFINERY:
			col = Color(0.75, 0.55, 0.25)
		LogiSitesV2.ROLE_FACTORY:
			col = Color(0.62, 0.78, 0.45)
		LogiSitesV2.ROLE_DEPOT:
			col = Color(0.55, 0.72, 0.95)
		LogiSitesV2.ROLE_BASE:
			col = Color(0.95, 0.72, 0.35)
		LogiSitesV2.ROLE_FIELD:
			col = Color(0.60, 0.62, 0.68)
		LogiSitesV2.ROLE_TRADER:
			col = Color(0.85, 0.72, 0.95)
	var h := px * 0.5
	match role:
		LogiSitesV2.ROLE_REFINERY:
			draw_colored_polygon(PackedVector2Array([
				at + Vector2(0.0, -h), at + Vector2(h, h), at + Vector2(-h, h)]),
				Color(col.r, col.g, col.b, 0.85))
		LogiSitesV2.ROLE_FACTORY:
			draw_rect(Rect2(at - Vector2(h, h), Vector2(px, px)),
				Color(col.r, col.g, col.b, 0.85), false, 1.2)
		LogiSitesV2.ROLE_DEPOT:
			draw_colored_polygon(PackedVector2Array([
				at + Vector2(0.0, -h), at + Vector2(h, 0.0),
				at + Vector2(0.0, h), at + Vector2(-h, 0.0)]),
				Color(col.r, col.g, col.b, 0.85))
		LogiSitesV2.ROLE_BASE:
			draw_line(at - Vector2(h, h), at + Vector2(h, h), col, 1.4)
			draw_line(at - Vector2(h, -h), at + Vector2(h, -h), col, 1.4)
		LogiSitesV2.ROLE_TRADER:
			draw_line(at - Vector2(h, 0.0), at + Vector2(h, 0.0), col, 1.4)
		_:
			draw_circle(at, h, Color(col.r, col.g, col.b, 0.85))
	if starved:
		var pulse := 0.35 + 0.45 * absf(sin(Time.get_ticks_msec() / 260.0))
		draw_arc(at, px * 1.4, 0.0, TAU, 24,
			Color(1.0, 0.32, 0.28, pulse), 1.5, true)


func _draw_arrow(at: Vector2, dir: Vector2, size_px: float, col: Color) -> void:
	var d := dir.normalized() if dir.length_squared() > 0.0001 else Vector2(0.0, 1.0)
	draw_colored_polygon(_arrow_points(at, d, size_px * 1.4), Color(0.0, 0.0, 0.0, 0.45))
	draw_colored_polygon(_arrow_points(at, d, size_px), col)


func _arrow_points(at: Vector2, d: Vector2, size_px: float) -> PackedVector2Array:
	var perp := Vector2(-d.y, d.x)
	return PackedVector2Array([
		at + d * size_px,
		at - d * size_px * 0.55 + perp * size_px * 0.50,
		at - d * size_px * 0.55 - perp * size_px * 0.50])


func _draw_spawn(at: Vector2) -> void:
	var big := PackedVector2Array([
		at + Vector2(0.0, -6.5), at + Vector2(6.5, 0.0),
		at + Vector2(0.0, 6.5), at + Vector2(-6.5, 0.0)])
	var pts := PackedVector2Array([
		at + Vector2(0.0, -5.0), at + Vector2(5.0, 0.0),
		at + Vector2(0.0, 5.0), at + Vector2(-5.0, 0.0)])
	draw_colored_polygon(big, Color(0.0, 0.0, 0.0, 0.45))
	draw_colored_polygon(pts, Color(0.35, 0.72, 1.0))


## 比例尺：挑一个画出来不超过 180 px 的整数米数。
## 挂在可视区左下角，这样放大后也不会跟着地图滑出屏幕。
func _draw_scale_bar(dest: Rect2) -> void:
	if _map == null:
		return
	var px_per_m: float = dest.size.x / _map.world_rect.size.x
	var want := 0.0
	for cand in SCALE_STEPS:
		if cand * px_per_m <= 180.0:
			want = cand
	if want <= 0.0:
		want = SCALE_STEPS[0]
	var px: float = want * px_per_m
	var area := _big_area()
	var at := Vector2(area.position.x + 14.0, area.end.y - 16.0)
	var c := Color(1.0, 1.0, 1.0, 0.85)
	draw_line(at, at + Vector2(px, 0.0), c, 2.0)
	draw_line(at, at + Vector2(0.0, -5.0), c, 2.0)
	draw_line(at + Vector2(px, 0.0), at + Vector2(px, -5.0), c, 2.0)


# ---------- 小工具 ----------

## 模型正面朝 +Z，yaw = atan2(dir.x, dir.z)（见 player.gd）；屏幕右 = +X、
## 屏幕下 = +Z，所以朝向在屏幕上就是 (sin yaw, cos yaw)。
func _facing_screen_dir() -> Vector2:
	if _player == null:
		return Vector2(0.0, 1.0)
	var yaw: float = _player.get_facing_yaw()
	return Vector2(sin(yaw), cos(yaw)).rotated(_view_yaw)


## 其它要画在地图上的东西（靶子 / 敌人），走 map_marker 分组动态取
## `at` 是通讯判定的位置：默认跟玩家（小地图的"你"），自检里可以直接给一个坐标。
func _markers(at := Vector3.INF) -> Array[Vector2]:
	var out: Array[Vector2] = []
	# 通讯失效（S2 §3.2）：雾里一个 marker 都不画，**含敌方** ——
	# 玩家不知道外面有什么，这就是雾的代价。**核心例外**（S-39）：它进
	# `global_marker` 组，锈雾 / 干扰都不许压掉它的全图广播，否则信号源这条
	# 翻盘通道会被雾一键废掉。
	var blind := RustFog.comm_blocked(_probe(at))
	var tree := get_tree()
	if tree == null:
		return out
	var nodes: Array[Node] = tree.get_nodes_in_group(MARKER_GROUP)
	for n in nodes:
		var n3 := n as Node3D
		if n3 == null or not is_instance_valid(n3):
			continue
		if (n3.is_in_group("logi_site") or n3.is_in_group("logi_v2_site")) \
				and not n3.visible:
			continue
		var always := n3.is_in_group("global_marker") or n3.is_in_group("core")
		if always:
			out.append(Vector2(n3.global_position.x, n3.global_position.z))
			continue
		if blind:
			continue
		# 电磁干扰（锈潮 S7 / 策划案 §6）：被罩住的位置不画 marker（局部失联）。
		# 干扰只压通讯与设备，压不到 `global_marker`。
		if RustDefense.jamming_at(n3.global_position):
			continue
		out.append(Vector2(n3.global_position.x, n3.global_position.z))
	# 信号源（U-07）：不进 MARKER_GROUP（它由 SignalService 管理），
	# 但同样受雾 / 干扰压制 —— 玩家必须真收到信号才画出来
	var sig := SignalService.of(tree)
	if sig != null:
		for s in sig.sources():
			var s3 := s as Node3D
			if s3 == null or not is_instance_valid(s3):
				continue
			if blind or RustDefense.jamming_at(s3.global_position):
				continue
			out.append(Vector2(s3.global_position.x, s3.global_position.z))
	return out


## 还没摸过的目标（箱子 / 残骸 / 尸体）的 container 点位行。摸完 / 掏空的不再画。
## BUG-246：不再返回裸 Vector2 让绘制处画青色实心圆，而是带 POINT_DEFS["container"]
## 的 shape/col/fill 的行，与图例走完全相同的 _draw_station_icon()，消除
## 「图例蓝色空心方 / 地图蓝色实心圆」错位。
func _loot_markers() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var tree := get_tree()
	if tree == null:
		return out
	var d := MapHud.station_def("container")
	if d.is_empty():
		return out
	for n in tree.get_nodes_in_group(SEARCH_GROUP):
		var s := n as SearchState
		if s == null or s.host == null or not is_instance_valid(s.host):
			continue
		if s.is_done():
			continue
		if not s.can_open():
			continue
		out.append({
			"pos": Vector2(s.global_position.x, s.global_position.z),
			"key": "container",
			"col": d["col"],
			"shape": d["shape"],
			"fill": d.get("fill", false),
		})
	return out


## 通讯判定用的坐标：没给就用玩家位置（没玩家时按"不在雾里"处理）。
func _probe(at: Vector3) -> Vector3:
	if at != Vector3.INF:
		return at
	return _player.global_position if _player != null else Vector3.ZERO


func _comm_blocked() -> bool:
	return _player != null and RustFog.comm_blocked(_player.global_position)


# ---------- 锈雾 ----------

## 小地图：世界 → 面板像素走 `LevelMap.mini_point()`，和底图同一套换算。
func _draw_fog_mini(clip: Rect2, view: Dictionary) -> void:
	var s := float(view.get("scale", 0.0))
	for b in RustFog.blobs():
		var d := b as Dictionary
		var c: Vector2 = d.get("center", Vector2.ZERO)
		_draw_fog_blob(_map.mini_point(c, view),
			float(d.get("radius", 0.0)) * s, clip)


## 大地图：世界 → uv → 面板像素（和 marker 同一套）。
func _draw_fog_big(clip: Rect2, dest: Rect2) -> void:
	if _map == null or dest.size.x <= 0.0:
		return
	var px_per_m: float = dest.size.x / _map.world_rect.size.x
	for b in RustFog.blobs():
		var d := b as Dictionary
		var c: Vector2 = d.get("center", Vector2.ZERO)
		_draw_fog_blob(_map.world_to_rect_px(Vector3(c.x, 0.0, c.y), dest),
			float(d.get("radius", 0.0)) * px_per_m, clip)


## 一团雾：几层同心多边形叠出"越靠雾心越实"，再描一圈边。
## 半径 90 m 在小地图上是 270 px，比面板大得多，所以**必须裁到面板里** ——
## 不然一团雾会把整块 game view 都染成橙色。
func _draw_fog_blob(at: Vector2, radius_px: float, clip: Rect2) -> void:
	if radius_px < 2.0:
		return
	var box := Rect2(at - Vector2(radius_px, radius_px), Vector2(radius_px, radius_px) * 2.0)
	if not clip.intersects(box):
		return
	for i in FOG_RINGS:
		var f := 1.0 - float(i) / float(FOG_RINGS)
		var a := FOG_ALPHA_MIN + (FOG_ALPHA_MAX - FOG_ALPHA_MIN) * (1.0 - f)
		var poly := _clip_poly(_circle_poly(at, radius_px * f), clip)
		if poly.size() >= 3:
			draw_colored_polygon(poly, Color(FOG_COLOR.r, FOG_COLOR.g, FOG_COLOR.b, a))
	# 整团都在框里才描边：裁过的多边形会把裁剪框的边一起描出来
	if _inside(clip, at, radius_px):
		draw_arc(at, radius_px, 0.0, TAU, 48,
			Color(FOG_COLOR.r, FOG_COLOR.g, FOG_COLOR.b, 0.55), 1.5, true)


static func _inside(clip: Rect2, at: Vector2, r: float) -> bool:
	return at.x - r >= clip.position.x and at.x + r <= clip.end.x \
		and at.y - r >= clip.position.y and at.y + r <= clip.end.y


static func _circle_poly(center: Vector2, radius: float, steps := 28) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in steps:
		var a := float(i) / float(steps) * TAU
		out.append(center + Vector2(cos(a), sin(a)) * radius)
	return out


## 轴对齐椭圆的多边形逼近（v2 分区用它）。`rx` 沿 x、`rz` 沿 y（世界 z）；
## `rx == rz` 时退化成正圆，和 `_circle_poly` 一个意思。
static func _ellipse_poly(center: Vector2, rx: float, rz: float,
		steps := 48) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in steps:
		var a := float(i) / float(steps) * TAU
		out.append(center + Vector2(cos(a) * rx, sin(a) * rz))
	return out


## 椭圆的外接矩形整个落在裁剪框里吗（能整圈描边的前提，同 `_inside`）
static func _inside_ell(clip: Rect2, at: Vector2, rx: float, rz: float) -> bool:
	return at.x - rx >= clip.position.x and at.x + rx <= clip.end.x \
		and at.y - rz >= clip.position.y and at.y + rz <= clip.end.y


## 多边形裁到矩形里（Sutherland–Hodgman，四条边依次裁）。
## 圆是凸的、裁剪框也是凸的，所以逐边切一刀就够，不需要处理凹多边形。
static func _clip_poly(poly: PackedVector2Array, box: Rect2) -> PackedVector2Array:
	var p := poly
	p = _clip_edge(p, true, box.position.x, false)
	p = _clip_edge(p, false, box.end.x, false)
	p = _clip_edge(p, true, box.position.y, true)
	p = _clip_edge(p, false, box.end.y, true)
	return p


## 保留 `>=`（keep_greater）或 `<=` 的那半边，跨越边界的两点之间补一个交点。
static func _clip_edge(poly: PackedVector2Array, keep_greater: bool, limit: float,
		on_y: bool) -> PackedVector2Array:
	var out := PackedVector2Array()
	var n := poly.size()
	if n == 0:
		return out
	for i in n:
		var a := poly[i]
		var b := poly[(i + 1) % n]
		var av := a.y if on_y else a.x
		var bv := b.y if on_y else b.x
		var ain := av >= limit if keep_greater else av <= limit
		var bin := bv >= limit if keep_greater else bv <= limit
		if ain:
			out.append(a)
		if ain != bin:
			out.append(a.lerp(b, (limit - av) / (bv - av)))
	return out


# ---------- 分区（S1）----------

## 大地图：世界 → uv → 面板像素，和 marker / 锈雾同一套换算。
## 按 layer 从外到里画，里层压在外层上 —— 和 `ZoneMap.zone_at()` 取最深层的口径一致。
func _draw_zones_big(clip: Rect2, dest: Rect2) -> void:
	if _map == null or dest.size.x <= 0.0:
		return
	var px_per_m: float = dest.size.x / _map.world_rect.size.x
	for z in ZoneMap.all():
		var c: Vector2 = z.get("center", Vector2.ZERO)
		# 椭圆：axes = (半长轴 A 沿 x, 半短轴 B 沿 z)；老布局没配就是正圆
		var ax: Vector2 = z.get("axes", Vector2.ZERO) as Vector2
		if ax.x <= 0.0 or ax.y <= 0.0:
			var rr := float(z.get("radius", 0.0))
			ax = Vector2(rr, rr)
		_draw_zone(_map.world_to_rect_px(Vector3(c.x, 0.0, c.y), dest),
			ax.x * px_per_m, ax.y * px_per_m, clip,
			int(z.get("layer", -1)), str(z.get("id", "")))
	_draw_safe_big(clip, dest, px_per_m)


## 两颗阵营安全区（蓝队 / 橙队）。**不画进 `_draw_zone`**：它不属于推进链，
## 没有 layer，硬套层色会让人以为"安全区是第 5 层"。
func _draw_safe_big(clip: Rect2, dest: Rect2, px_per_m: float) -> void:
	for f in FactionDefs.factions():
		var c := FactionDefs.safe_circle(f)
		if c.is_empty():
			continue
		var at := _map.world_to_rect_px(Vector3(
			float(c.get("x", 0.0)), 0.0, float(c.get("z", 0.0))), dest)
		var rp := float(c.get("r", 0.0)) * px_per_m
		if rp < 2.0:
			continue
		var col: Color = SAFE_COLORS.get(f, Color(0.85, 0.85, 0.85))
		var poly := _clip_poly(_circle_poly(at, rp), clip)
		if poly.size() >= 3:
			draw_colored_polygon(poly, Color(col.r, col.g, col.b, SAFE_FILL_ALPHA))
		if _inside(clip, at, rp):
			draw_arc(at, rp, 0.0, TAU, 40, Color(col.r, col.g, col.b, SAFE_LINE_ALPHA), 2.0, true)
		if not clip.has_point(at) or rp < 10.0:
			continue
		var name := "%s安全区" % FactionDefs.display_name(f)
		var font: Font = DuckovSkin.THEME.default_font
		var wide := font.get_string_size(name, HORIZONTAL_ALIGNMENT_LEFT, -1, ZONE_FONT_SIZE)
		var pos := at + Vector2(-wide.x * 0.5, -rp - 6.0)
		if not clip.intersects(Rect2(pos, wide)):
			continue
		draw_string(font, pos, name, HORIZONTAL_ALIGNMENT_LEFT, -1, ZONE_FONT_SIZE,
			Color(col.r, col.g, col.b, 0.95))


## 一个分区：淡填充 + 边界 + 圆心十字 + 层名。**轴对齐椭圆**（v4 三层同心椭圆）。
## 填充和描边都得裁到面板里（资源区 1404×810 m，比整块屏幕还大），
## 用的是锈雾那套 `_clip_poly`，同一个坑不必踩第二次。
## CanvasItem 没有 draw_ellipse：边界走 48 段折线，填充走裁过的多边形。
func _draw_zone(at: Vector2, rx: float, rz: float, clip: Rect2, layer: int,
		id: String) -> void:
	if minf(rx, rz) < 2.0:
		return
	var box := Rect2(at - Vector2(rx, rz), Vector2(rx, rz) * 2.0)
	if not clip.intersects(box):
		return
	var col: Color = ZONE_COLORS.get(layer, Color(0.80, 0.85, 0.95))
	var ring := _ellipse_poly(at, rx, rz)
	var poly := _clip_poly(ring, clip)
	if poly.size() >= 3:
		draw_colored_polygon(poly, Color(col.r, col.g, col.b, ZONE_FILL_ALPHA))
	# 整圈都在框里才描边：裁过的多边形会把裁剪框的边一起描出来
	if _inside_ell(clip, at, rx, rz):
		draw_polyline(ring, Color(col.r, col.g, col.b, ZONE_LINE_ALPHA), 2.0, true)
	if not clip.has_point(at):
		return
	draw_line(at - Vector2(4.0, 0.0), at + Vector2(4.0, 0.0), col, 1.5)
	draw_line(at - Vector2(0.0, 4.0), at + Vector2(0.0, 4.0), col, 1.5)
	if rz < ZONE_LABEL_MIN_PX:
		return
	var name := ZoneMap.layer_name(id)
	var font: Font = DuckovSkin.THEME.default_font
	var wide := font.get_string_size(name, HORIZONTAL_ALIGNMENT_LEFT, -1, ZONE_FONT_SIZE)
	# 字压在圈的上沿外侧，横向自己居中 —— draw_string 的 width=-1 时对齐参数不生效，
	# 只能自己量宽自己挪。
	# 别放回圆心十字下面：同心嵌套时四层圆心是同一个点，四块字会叠成一坨；
	# 挂在各自圈的上沿，半径不同天然错开一行，也一眼看出"哪块字说的是哪个圈"。
	var pos := at + Vector2(-wide.x * 0.5, -rz - 6.0)
	# 整块字盒和面板有交集才画：只测一个角会把靠上边缘的标签误跳过
	if not clip.intersects(Rect2(pos, wide)):
		return
	draw_string(font, pos, name, HORIZONTAL_ALIGNMENT_LEFT, -1, ZONE_FONT_SIZE,
		Color(col.r, col.g, col.b, 0.95))
