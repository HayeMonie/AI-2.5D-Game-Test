extends Control
class_name GmPanel
const LogiVersionState := preload("res://games/duckov/scripts/logistics/logi_version_state.gd")
## GM 调试面板（反引号 ` 开关，不用 F8 —— F8 是编辑器“停止运行”）。调试期随手改状态用：无敌 / 无限耐力 / 无限弹药 /
## 生成任意物品 / 给钱 / 传送 / 时间缩放 / 刷掉落与载具 / 靶子与 buff 管理等。
## 天气（SYS.9）从面板上走 `WeatherService` 的 GM 钩子：强制天气 / 推风暴，
## 强制态挂在服务上，关掉面板依然生效。线上固定白天，不再提供相位切换。
##
## 面板本身不持有任何游戏状态，所有开关都是"改一下目标组件上的字段 / 调一下公开
## 接口"，关掉面板后开关依然生效（GM 的常态）。只有 infinite_ammo 需要 Weapon
## 上有一个字段，其余都用现成 API 拼出来。
## 例外是两个静态开关：地图传送（`map_teleport`）与锈蚀总开关（状态挂在 `RustRepair` 上）。
## 天气只多留一个本地镜像 `_clock_on`——时钟开关要在服务还没起来时也不闪灰。
##
## 鼠标：面板开着时禁开火（见 UiGuard.fire_blocked），但**不**冻结瞄准点——
## 这样"传送到准星"读到的就是当前鼠标指着的位置。
## 开关按钮（无敌 / 无限耐力 / 无视负重 / 关闭饥渴 / 无限弹药）开启时整颗变绿，
## 关掉面板也不会丢色；时间缩放、绘制模式的下拉框一旦不是默认值同样标绿。
## 天气那两个下拉框同理：只要服务上还挂着强制态，就一直标绿。
static var is_open := false
## 地图传送：开着的时候，按 M 打开大地图后右键点图上的任意位置，
## 会弹出“传送到这里”。做成 static 是因为 map_ui 那边拿不到 GM 面板的引用，
## 只读这一个开关就够了（见 map_ui._open_teleport_menu）。
static var map_teleport := false
## BUG.34 ｜ 敌人图标开关由 NetService/ServerGm 做权限与数据下发，面板只镜像状态。
static var enemy_display := false
## BUG.53 ｜ 静态传送入口（大地图右键 / 准星 / 分区）也要接权威回执。
## `teleport_to()` 是 static，拿不到面板实例，所以用 seq 做一次性登记：
## 面板实例的 `_on_gm_result()` 认领后把成功 / 拒绝原因写回 `_notice`。
static var _teleport_seqs: Dictionary = {}

const TARGET_SCENE := preload("res://games/duckov/scenes/target.tscn")
## AID 导航 / 感知（AID.1 / AID.2）
const AiSpawner := preload("res://games/duckov/scripts/ai/ai_spawner.gd")
const AiWorldScript := preload("res://games/duckov/scripts/ai/ai_world.gd")
const NavServiceScript := preload("res://games/duckov/scripts/nav/nav_service.gd")
const AID_NAV_SIZES := [["鸭子网", ["duck"]], ["大型网", ["large"]], ["Boss 网", ["boss"]], ["三种叠显", ["duck", "large", "boss"]], ["不画网", []]]
## 刷战利品时从这个池子里随机取（和 main.gd 的出生点战利品同一套思路）
const LOOT_POOL := ["ammo_ar_1", "ammo_smg_1", "ammo_sht_1", "med_bandage",
	"med_medkit", "food_apple", "drink_water", "mat_scrap", "mat_electric",
	"mat_cloth", "cash"]
const TIME_STEPS := [10, 25, 50, 100, 200, 400]
## 配装 .tres 都放这个目录，面板扫目录列出来，加配装不用改代码
const LOADOUT_DIR := "res://games/duckov/data/gm_loadouts"
## 补簇管线能刷的四种单位（rust_spawner.SCENES 的 key，顺序一致）
const RUST_KINDS: Array[String] = ["swarm", "gnawer", "butcher", "husk"]
const RUST_KIND_NAME := {"swarm": "蜂群", "gnawer": "啃食者", "butcher": "屠夫",
	"husk": "锈行者"}
## V-67 ｜ GM 面板部件名：地面 + 飞行器全集，下拉框按 VehicleParts.all_part_names() 铺。
## 以前只有 RustDefs.part_names() 那三个迁移键，飞机在面板里只能选"轮胎"。
const VehiclePartsX := preload("res://games/duckov/scripts/vehicle/vehicle_parts.gd")
const VehicleDamageX := preload("res://games/duckov/scripts/vehicle/vehicle_damage.gd")
const PART_NAME := {
	"tire": "轮胎", "engine": "引擎", "armor": "装甲",
	"hull": "车体 / 机身", "fuel_tank": "油箱", "weapon_mount": "武器挂点",
	"wheel_fl": "左前轮", "wheel_fr": "右前轮",
	"wheel_rl": "左后轮", "wheel_rr": "右后轮",
	"rotor": "主旋翼", "tail_rotor": "尾桨",
	"wing": "机翼", "tail": "尾翼",
}
## 噪音行为表（顺序同 RustDefs.NOISE）
const NOISE_BEHAVIORS: Array[String] = ["crouch", "walk", "run", "vehicle_idle",
	"vehicle_move", "pistol", "rifle", "rifle_silenced", "explosion", "dismantle",
	"turret_fire"]
const NOISE_NAME := {"crouch": "蹲行", "walk": "走路", "run": "奔跑",
	"vehicle_idle": "车辆怠速", "vehicle_move": "车辆行驶", "pistol": "手枪",
	"rifle": "步枪", "rifle_silenced": "微声步枪", "explosion": "爆炸",
	"dismantle": "拆设备", "turret_fire": "炮塔开火"}
## 强制天气时顺手打出来的下游系数（S-54 ~ S-58 最关心的四个）
const WEATHER_COEFF_KEYS: Array[String] = ["rust_mult", "vision_mult",
	"vehicle_grip", "weapon_jam"]
const WEATHER_COEFF_NAME := {"rust_mult": "锈蚀", "vision_mult": "视觉",
	"vehicle_grip": "抓地", "weapon_jam": "卡壳"}
## 联机客户端里由网页面板接管的分区（本地改这些只会骗自己）。
const WORLD_SECTION_TITLES: Array[String] = [
	"天气（固定白天）", "锈蚀 / 维修", "后勤 / 供链", "后勤 v2 · Foxhole 供应链",
	"物品 / 经济", "一键配装", "载具", "局内循环", "锈蚀敌人", "锈蚀设施",
	"噪音", "AID 导航 / 感知", "教学", "GM 自定义物品发放",
]

var _player: Player = null
var _vehicles: VehicleManager = null
## 联机 GM：CLIENT 角色下把自身向操作发给权威侧
var _net: NetService = null
var _online_client := false
var _gm_pending: Dictionary = {}
var _gm_status: Label = null

var _status: Label = null
var _notice: Label = null
var _cat_opt: OptionButton = null
var _item_opt: OptionButton = null
var _count: SpinBox = null
var _vehicle_opt: OptionButton = null
var _time_opt: OptionButton = null
var _draw_opt: OptionButton = null
var _items: Array[ItemData] = []
var _loadout_opt: OptionButton = null
var _loadouts: Array[GmLoadout] = []
var _vehicle_part_opt: OptionButton = null
var _raid_opt: OptionButton = null
var _zone_opt: OptionButton = null
var _zone_tp_opt: OptionButton = null
var _rust_kind_opt: OptionButton = null
var _noise_opt: OptionButton = null
var _weather_opt: OptionButton = null
## 教学步骤下拉（TUT.7：GM 强制步骤入口）
var _tut_opt: OptionButton = null
## G-17 / G-18 ｜ GM 自定义物品发放：只有权威侧确认白名单后才显示整块入口。
## 普通玩家的面板里连这一节都不会出现，也不会有本地加物品的路径。
var _give_wrap: VBoxContainer = null
var _give_search: LineEdit = null
var _give_item_opt: OptionButton = null
var _give_count: SpinBox = null
var _give_target_opt: OptionButton = null
var _give_result: Label = null
var _give_items: Array[ItemData] = []
var _give_roster: Array = []
var _give_authorized := false
var _give_probe_pending := false
## 分区下拉框第 i 项对应的分区 id。分区表是懒加载的，拿到手缓存一份
var _zone_ids: Array[String] = []

var _god := false
var _inf_stamina := false
var _no_weight := false
var _no_survival := false
var _inf_ammo := false
## 刷完车直接把玩家塞进驾驶座
var _auto_enter := false
var _status_clock := 0.0
## 后勤总开关的本地镜像：服务还没起来（没进主场景）时用它，起来了就读服务
var _logi_on := true
## 后勤 v2 自动底盘产能的本地镜像（同样是为了服务没起来时按钮不丢状态）
var _v2_auto_on := true
## 天气时钟开关的本地镜像（同样是为了没服务时开关不闪灰）
var _clock_on := true

## 开关按钮开启时的配色：底色 + 边框 + 文字一起变绿
const TOGGLE_ON_FONT := Color(0.45, 1.0, 0.55)
const TOGGLE_ON_BG := Color(0.09, 0.30, 0.16)
const TOGGLE_ON_BORDER := Color(0.32, 0.85, 0.42)
## 这几种状态的样式全换成同一个绿框，避免 hover / 按下时又变回灰的
const TOGGLE_STYLE_KEYS := ["normal", "hover", "pressed", "focus"]
const TOGGLE_FONT_KEYS := ["font_color", "font_hover_color", "font_pressed_color",
	"font_focus_color"]
const TOGGLE_ON_META := &"gm_on"

var _toggle_btns: Array[Dictionary] = []


func setup(player: Player, vehicles: VehicleManager = null) -> void:
	_player = player
	_vehicles = vehicles
	_net = NetService.of(get_tree())
	_online_client = _net != null and _net.role == NetDefs.Role.CLIENT
	if _net != null and not _net.gm_result.is_connected(_on_gm_result):
		_net.gm_result.connect(_on_gm_result)
	build_ui()
	visible = false
	_probe_give_access.call_deferred()


# ---------------------------------------------------------------- 开关


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var k := event as InputEventKey
		# 不用 F8：F8 是 Godot 编辑器全局的“停止运行”，在编辑器里跑会把游戏窗口杀掉。
		if k.pressed and not k.echo and k.keycode == KEY_QUOTELEFT:
			_toggle()
			get_viewport().set_input_as_handled()


func _toggle() -> void:
	is_open = not visible
	visible = is_open
	if visible:
		_notice.text = "GM 面板已打开"
		_paint_toggles()
		_paint_options()
		if not _give_authorized:
			_probe_give_access.call_deferred()


## 联机 GM：本地先应用（HUD / 预测立刻有反馈），再请服务器对替身执行；
## 服务器拒绝时回滚本地状态并把原因写进面板。
func _gm_self(op: String, on: bool, revert: Callable) -> void:
	if not _online_client or _net == null:
		return
	var seq := _net.request_gm(op, {"on": on})
	_gm_pending[seq] = func(ok: bool, reason: String, res: Dictionary) -> void:
		var ip := str(res.get("ip", ""))
		if ok:
			_gm_set_status(true, ip)
			return
		revert.call()
		_paint_toggles()
		_gm_set_status(false, ip)
		_say("服务器拒绝 %s：%s" % [op, _reason_cn(reason, ip,
			str(res.get("message", "")))])


func _on_gm_result(seq: int, ok: bool, reason: String, result: Dictionary) -> void:
	# BUG.53：地图传送等静态入口不进 _gm_pending，但回执必须回写面板，
	# 否则用户只看到「点了没反应」，拿不到服务器的拒绝原因。
	if _teleport_seqs.has(seq):
		_teleport_seqs.erase(seq)
		_handle_teleport_ack(ok, reason, result)
		return
	if not _gm_pending.has(seq):
		return
	var cb: Callable = _gm_pending[seq]
	_gm_pending.erase(seq)
	cb.call(ok, reason, result)


func _handle_teleport_ack(ok: bool, reason: String, result: Dictionary) -> void:
	var ip := str(result.get("ip", ""))
	_gm_set_status(ok, ip)
	if ok:
		_say("地图传送生效：X %.0f Z %.0f%s" % [
			float(result.get("x", 0.0)), float(result.get("z", 0.0)),
			"（已避让占用点）" if bool(result.get("adjusted", false)) else ""])
		return
	_say("服务器拒绝传送：%s" % _reason_cn(reason, ip,
		str(result.get("message", ""))))


func _gm_set_status(allowed: bool, ip: String) -> void:
	if _gm_status == null:
		return
	var who := ip if ip != "" else "未知 IP"
	_gm_status.text = ("GM 权限：已授权（%s）" % who) if allowed \
		else ("GM 权限：被拒绝（%s）" % who)
	_gm_status.modulate = Color(0.45, 1.0, 0.55) if allowed else Color(1.0, 0.55, 0.45)


## BUG.53 ｜ 服务器下发的可读原因优先；本地字典兜底（并覆盖全部新拒绝码）。
func _reason_cn(reason: String, ip: String, message := "") -> String:
	if message != "":
		return message
	var who := ip if ip != "" else "?"
	match reason:
		"disabled":
			return "服务器没有启用 GM（缺 gm_config.json，或 key / 白名单无效）"
		"ip_not_allowed":
			return "本机 IP %s 不在服务器 GM 白名单" % who
		"gm_disabled":
			return "服务器没有挂 GM 路由"
		"op_not_allowed_for_client":
			return "该 GM 命令不允许从客户端发起"
		"no_net", "not_connected":
			return "联机服务尚未就绪"
		"downed":
			return "角色已倒地，无法执行 GM 操作"
		"no_avatar":
			return "服务器上还没有你的替身，稍等再试"
		"rate_limited":
			return "操作太快，等一秒再试"
		"bad_position":
			return "传送坐标越界或非法"
		"no_clear_landing":
			return "传送落点附近没有净空位置"
		"no_ground":
			return "传送落点下方没有地面"
		"bad_delta":
			return "血量变化值非法"
		"no_item":
			return "物品表里没有这个 ID"
		"inventory_full":
			return "目标背包已满"
		"layout_rejected":
			return "背包布局校验未通过，已保留你当前的整理，本次发放未改动背包"
		"no_inventory":
			return "目标没有背包"
		"no_such_player":
			return "目标玩家不在线"
		"bad_amount":
			return "数量不合法"
		"rejected":
			return "权威侧拒绝了该操作"
		_:
			return reason


# ---------------------------------------------------------------- 搭界面


func build_ui() -> void:
	# 根节点铺满但只"看不吃"：面板那一列才是 STOP，其他地方照旧能点到世界
	mouse_filter = MOUSE_FILTER_IGNORE
	DuckovSkin.apply(self)
	var root := PanelContainer.new()
	root.set_anchors_preset(Control.PRESET_RIGHT_WIDE)
	root.offset_left = -430.0
	root.mouse_filter = MOUSE_FILTER_STOP
	add_child(root)

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root.add_child(scroll)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 8)
	scroll.add_child(box)

	var title := _label("GM 调试面板", 22)
	title.modulate = Color(1.0, 0.84, 0.30)
	box.add_child(title)
	box.add_child(_label("` 开关（反引号） · 关掉面板后依然生效", 14))
	if _online_client:
		var hint := _label("联机 GM：传送与自身开关由服务器执行；天气 / 锈雾 / 玩家 / 经济请用网页 GM 面板。", 14)
		hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		hint.modulate = Color(0.55, 0.85, 1.0)
		box.add_child(hint)
		_gm_status = _label("GM 权限：等待服务器确认", 14)
		_gm_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		box.add_child(_gm_status)

	_status = _label("—", 15)
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_status)
	_notice = _label("", 15)
	_notice.modulate = Color(0.55, 0.95, 0.60)
	_notice.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_notice)

	# ---- 角色 / 生存
	var ch := _section(box, "角色 / 生存")
	ch.add_child(_row([
		_toggle_button("无敌",
			func() -> bool: return _god,
			func(on: bool) -> void:
				_god = on
				_attr().health.invincible = on
				_say("无敌 开" if on else "无敌 关")
				_gm_self("self.god", on, func() -> void:
					_god = not on
					_attr().health.invincible = _god)),
		_toggle_button("无限耐力",
			func() -> bool: return _inf_stamina,
			func(on: bool) -> void:
				_inf_stamina = on
				_say("无限耐力 开" if on else "无限耐力 关")
				_gm_self("self.inf_stamina", on, func() -> void:
					_inf_stamina = not on)),
		_toggle_button("无视负重",
			func() -> bool: return _no_weight,
			func(on: bool) -> void:
				_no_weight = on
				_attr().weight_effects_enabled = not on
				_attr().set_load(_inv().total_weight())
				_say("无视负重 开" if on else "无视负重 关")
				_gm_self("self.no_weight", on, func() -> void:
					_no_weight = not on
					_attr().weight_effects_enabled = not _no_weight)),
	]))
	ch.add_child(_row([
		_toggle_button("关闭饥渴",
			func() -> bool: return _no_survival,
			func(on: bool) -> void:
				_no_survival = on
				_attr().survival_enabled = not on
				_say("饥渴 关" if on else "饥渴 开")
				_gm_self("self.no_survival", on, func() -> void:
					_no_survival = not on
					_attr().survival_enabled = not _no_survival)),
		_button("回满（血/耐力/饥渴）", func() -> void:
			_full_heal()),
		_button("复活", func() -> void:
			_attr().revive()
			_say("已复活")),
	]))
	# BUG.48：这两个按钮以前直接写客户端本地属性，联机下扣血被权威闸拦掉、
	# 加血被 30 Hz 权威快照覆盖回去。现在统一走 `_gm_hp`（权威结算入口）。
	ch.add_child(_row([_button("扣血 20", func() -> void:
		_gm_hp(-20.0)),
		_button("加血 20", func() -> void:
		_gm_hp(20.0)),
		_button("清所有 buff", func() -> void:
		_attr().buffs.clear()
		_say("buff 已清空"))]))
	# S5：死一次 → 地上多一具会被啃食者拆的尸体；45 s 内跑回去能把它搜回来
	ch.add_child(_row([_button("自杀（落尸体）", func() -> void:
		_player.debug_suicide()
		_say("已倒下：尸体在原地，45 秒内还能抢回来")),
		_button("搜回最近尸体", func() -> void:
		_loot_nearby_corpse())]))
	# S6：站着就能试搜索，不用先死一次
	ch.add_child(_row([_button("脚下摆个箱子", func() -> void:
		_spawn_container())]))
	ch.add_child(_row([_button("流血", func() -> void:
		_add_buff(BuffData.bleeding())),
		_button("伤口", func() -> void:
		_add_buff(BuffData.wound())),
		_button("骨裂", func() -> void:
		_add_buff(BuffData.bone_crack()))]))
	ch.add_child(_row([_button("饥饿", func() -> void:
		_add_buff(BuffData.starve())),
		_button("口渴", func() -> void:
		_add_buff(BuffData.thirsty())),
		_button("超重", func() -> void:
		_add_buff(BuffData.weight_super_heavy()))]))

	# ---- 战斗 / 武器
	var cb := _section(box, "战斗 / 武器")
	cb.add_child(_row([
		_toggle_button("无限弹药",
			func() -> bool: return _inf_ammo,
			func(on: bool) -> void:
				_inf_ammo = on
				_weapon().infinite_ammo = on
				_say("无限弹药 开" if on else "无限弹药 关")
				_gm_self("self.inf_ammo", on, func() -> void:
					_inf_ammo = not on
					_weapon().infinite_ammo = _inf_ammo)),
		_button("立即换弹", func() -> void:
			_weapon().start_reload()
			_say("换弹中")),
		_button("补满当前弹种", func() -> void:
			_fill_current_ammo()),
	]))
	cb.add_child(_row([_button("装满所有弹种", func() -> void:
		_fill_all_ammo()),
		_button("修好所有装备", func() -> void:
		_repair_all()),
		_button("换主武器", func() -> void:
		_weapon().select(0))]))
	cb.add_child(_row([_button("换副武器", func() -> void:
		_weapon().select(1)),
		_button("换近战", func() -> void:
		_weapon().select(2)),
		_button("切下一弹种", func() -> void:
		_weapon().cycle_ammo(1))]))

	# ---- 天气（SYS.9 · S-51 ~ S-53；线上固定白天）
	var wxb := _section(box, "天气（固定白天）")
	_weather_opt = OptionButton.new()
	for wi in WeatherDefs.WEATHER_KEYS.size():
		var wk := WeatherDefs.WEATHER_KEYS[wi] as String
		_weather_opt.add_item(WeatherTuning.weather_label(wk), wi)
	wxb.add_child(_weather_opt)
	wxb.add_child(_row([_button("强制这个天气", func() -> void:
		_weather_force(true)),
		_button("解除强制", func() -> void:
		_weather_force(false)),
		_button("打印天气", func() -> void:
		_weather_dump())]))
	wxb.add_child(_label("昼夜：固定白天（时钟只驱动天气与风暴）", 13))
	wxb.add_child(_row([
		_toggle_button("暂停时钟",
			func() -> bool: return not _clock_state(),
			func(on: bool) -> void:
				_clock_on = not on
				var s := _weather()
				if s != null:
					s.set_enabled(not on)
				_say("时钟 暂停：天气与风暴停在当前状态" if on else "时钟 恢复推进")),
		_button("快进 1 小时", func() -> void:
			_weather_skip(1.0)),
		_button("风暴 +1 阶", func() -> void:
			_storm_step()),
	]))
	wxb.add_child(_row([_button("风暴归零", func() -> void:
		_storm_reset()),
		_button("模拟核心掉落", func() -> void:
		_storm_core())]))

	# ---- 锈蚀 / 维修（S3）
	var rb := _section(box, "锈蚀 / 维修")
	# 总开关：绿灯 = 锈蚀生效（默认）。关掉之后锈蚀不再累积 + 玩家身上的立刻清零，
	# 于是卡壳率 0、噪音不放大、维修不加价；锈雾本身的画面与通讯中断不受影响。
	rb.add_child(_row([
		_toggle_button("锈蚀",
			func() -> bool: return RustRepair.rust_enabled,
			func(on: bool) -> void:
				RustRepair.set_rust_enabled(on)
				# 关 = 立刻清零：HUD 锈蚀条 / 卡壳率 / 维修费全都读比例，留着旧值会看着像 bug
				if not on:
					_attr().clear_rust(AttributesComponent.RUST_MAX)
				_say("锈蚀 开" if on else "锈蚀 关（不累积 · 不卡壳 · 噪音不放大 · 维修不加价）")),
	]))
	rb.add_child(_row([
		_button("锈蚀 +10", func() -> void:
			if not RustRepair.rust_enabled:
				_say("锈蚀已关闭（GM），先把上面那个开关打开")
				return
			_say("锈蚀 %.0f / 100（卡壳率 %.0f%%，噪音 ×%.2f）" % [
				_attr().add_rust(10.0),
				RustRepair.jam_chance(_attr().rust_ratio(),
					RustRepair.fog_density_at(_player.global_position)) * 100.0,
				RustRepair.noise_scale(_attr().rust_ratio())])),
		_button("除锈", func() -> void:
			_say("除锈后 %.0f / 100" % _attr().clear_rust(RustRepair.clean_amount()))),
		_button("锈蚀清零", func() -> void:
			_say("锈蚀 %.0f / 100" % _attr().clear_rust(AttributesComponent.RUST_MAX))),
	]))
	rb.add_child(_row([_button("打印维修费", func() -> void:
		_print_repair_cost())]))

	# ---- 后勤（S8）
	var lb := _section(box, "后勤 / 供链")
	lb.add_child(_row([
		_toggle_button("后勤总开关",
			func() -> bool: return _logi_state(),
			func(on: bool) -> void:
				_logi_on = on
				var s := _logi()
				if s != null:
					s.set_enabled(on)
				_say("后勤 开" if on else "后勤 关（采集 / 精炼 / 据点消耗全停）")),
		_button("打印后勤摘要", func() -> void:
			var s := _logi()
			_say("没有后勤服务在跑" if s == null else s.dump())),
	]))

	# ---- 后勤 v2（三层物资 / 多出口 / 20 人局标定）
	var v2 := _section(box, "后勤 v2 · Foxhole 供应链")
	v2.add_child(_row([
		_toggle_button("v1 / v2",
			func() -> bool: return LogiVersionState.is_v2(),
						func(on: bool) -> void:
								LogiVersionState.set_v2(on)
								LogiVersionState.apply_visibility(get_tree())
								if on and LogiPanel.is_open and LogiPanel.current != null:
										LogiPanel.current.close()
								if not on and LogiV2Panel.is_open:
										LogiV2Panel.close_current()
								_say("后勤 v2 开" if on else "后勤 v1（v2 UI 已关闭）")),
		_button("清空库存", func() -> void:
			var s := _v2()
			_say("没有后勤 v2 服务在跑" if s == null else "已清空 %d 个站点库存" % s.gm_clear_stock())),
	]))
	v2.add_child(_row([
		_toggle_button("自动底盘产能",
			func() -> bool: return _v2_state(),
			func(on: bool) -> void:
				var s := _v2()
				if s == null:
					_v2_auto_on = on
					_say("自动底盘产能 开" if on else "自动底盘产能 关（服务还没起来，先记着）")
					return
				s.set_auto(on)
				_say("自动底盘产能 %s（当前倍率 %.2f，只产材料不产成品）" % [
					"开" if on else "关", s.auto_rate()])),
		_button("倍率 +0.1", func() -> void: _v2_rate(0.1)),
		_button("倍率 -0.1", func() -> void: _v2_rate(-0.1)),
	]))
	v2.add_child(_row([
		_button("发放大锤", func() -> void: _v2_give_sledge()),
		_button("一键铺料", func() -> void: _v2_fill()),
		_button("快进 10 分钟（不耗基地）", func() -> void: _v2_mins(10)),
	]))
	v2.add_child(_row([
		_button("需求板摘要", func() -> void: _v2_board()),
		_button("一键补兵员票（卡车）", func() -> void: _v2_haul()),
		_button("打印订单", func() -> void: _v2_orders()),
		_button("打印 v2 摘要", func() -> void:
			var s := _v2()
			_say("没有后勤 v2 服务在跑" if s == null else s.dump())),
		_button("导出存取日志", func() -> void: _v2_export_log()),
	]))
	v2.add_child(_row([
		_button("传送·精炼厂", func() -> void: _v2_go(_v2_site_of_role("refinery"))),
		_button("传送·兵工厂", func() -> void: _v2_go(_v2_site_of_role("factory"))),
		_button("传送·大库", func() -> void:
			_v2_go(_v2_site_of_role("depot", "safe"))),
		_button("传送·前线基地", func() -> void:
			_v2_go(LogiDemandV2.base_ids(_v2(), _v2_faction()).front() if _v2() != null
				and not LogiDemandV2.base_ids(_v2(), _v2_faction()).is_empty() else "")),
	]))
	v2.add_child(_row([
		_button("跑链·快进 1 分钟（不耗基地）", func() -> void: _v2_mins(1)),
		_button("跑链·重置账本", func() -> void: _v2_reset()),
	]))

	# ---- 物品 / 经济
	var ib := _section(box, "物品 / 经济")
	_cat_opt = OptionButton.new()
	_cat_opt.item_selected.connect(func(_i: int) -> void:
		_fill_items())
	ib.add_child(_cat_opt)
	_item_opt = OptionButton.new()
	ib.add_child(_item_opt)
	var count_row := HBoxContainer.new()
	count_row.add_child(_label("数量", 15))
	_count = SpinBox.new()
	_count.min_value = 1.0
	_count.max_value = 9999.0
	_count.step = 1.0
	_count.value = 1.0
	_count.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	count_row.add_child(_count)
	ib.add_child(count_row)
	ib.add_child(_row([_button("塞进背包", func() -> void:
		_give_selected(false)),
		_button("掉在脚下", func() -> void:
		_give_selected(true))]))
	ib.add_child(_row([_button("+1000 金币", func() -> void:
		_add_money(1000)),
		_button("+10000", func() -> void:
		_add_money(10000)),
		_button("清零金币", func() -> void:
		_add_money(-_inv().money))]))
	ib.add_child(_row([_button("整理背包", func() -> void:
		_inv().sort(ItemDefs.SortMode.CATEGORY)
		_say("已整理")),
		_button("清空背包", func() -> void:
		_clear_backpack())]))

	# ---- GM 自定义物品发放（G-17 / G-18）
	# 默认整块隐藏；只有本机是权威，或服务器确认 GM 白名单后才显示。
	# 联机客户端只发请求，背包由服务器 pack 快照回填，这里不本地预加。
	var gb := _section(box, "GM 自定义物品发放")
	_give_wrap = gb.get_parent() as VBoxContainer
	_give_wrap.visible = false
	_give_search = LineEdit.new()
	_give_search.placeholder_text = "检索物品：名称 / ID"
	_give_search.clear_button_enabled = true
	_give_search.text_changed.connect(func(_t: String) -> void: _fill_give_items())
	gb.add_child(_give_search)
	_give_item_opt = OptionButton.new()
	_give_item_opt.tooltip_text = "显示 名称 · ID；数量按 max_stack 分批入包"
	# 物品表上千条，按最长条目算最小宽度会把 430 px 的面板撑开；
	# 这里固定裁切，完整名称放 tooltip，布局红线由 gm_ui_probe 把守。
	_give_item_opt.fit_to_longest_item = false
	_give_item_opt.clip_text = true
	_give_item_opt.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_give_item_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	gb.add_child(_give_item_opt)
	var give_count_row := HBoxContainer.new()
	give_count_row.add_child(_label("数量", 15))
	_give_count = SpinBox.new()
	_give_count.min_value = 1.0
	_give_count.max_value = 9999.0
	_give_count.step = 1.0
	_give_count.value = 1.0
	_give_count.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	give_count_row.add_child(_give_count)
	gb.add_child(give_count_row)
	var give_target_row := HBoxContainer.new()
	give_target_row.add_child(_label("目标", 15))
	_give_target_opt = OptionButton.new()
	_give_target_opt.fit_to_longest_item = false
	_give_target_opt.clip_text = true
	_give_target_opt.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_give_target_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	give_target_row.add_child(_give_target_opt)
	gb.add_child(give_target_row)
	gb.add_child(_row([
		_button("发放给目标", func() -> void: _grant_custom_item()),
		_button("刷新玩家 / 物品", func() -> void: _refresh_give_sources()),
	]))
	_give_result = _label("服务器确认 GM 权限后可用", 13)
	_give_result.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	gb.add_child(_give_result)
	_fill_give_items()
	_fill_give_targets()

	# ---- 一键配装
	var ldb := _section(box, "一键配装")
	_loadout_opt = OptionButton.new()
	ldb.add_child(_loadout_opt)
	ldb.add_child(_row([_button("应用配装", func() -> void:
		_apply_loadout()),
		_button("重新扫描", func() -> void:
		_reload_loadouts())]))

	# ---- 生成物品（BUG-236：载具生成入口归入「生成物品」分区）
	var sb := _section(box, "生成物品")
	_vehicle_opt = OptionButton.new()
	for id in VehicleDefs.ORDER_ALL:
		_vehicle_opt.add_item(VehicleDefs.def_name(id as String), _vehicle_opt.item_count)
	sb.add_child(_vehicle_opt)
	sb.add_child(_row([_button("刷在准星", func() -> void:
		_spawn_vehicle(false)),
		_button("刷在脚下", func() -> void:
		_spawn_vehicle(true)),
		_button("清掉全部载具", func() -> void:
		_clear_vehicles())]))
	sb.add_child(_row([_toggle_button("刷完自动上车",
		func() -> bool: return _auto_enter,
		func(on: bool) -> void:
			_auto_enter = on
			_say("刷完自动上车 开" if on else "刷完自动上车 关"))]))

	# ---- 载具（油 / 部件损伤）
	var vb := _section(box, "载具")
	# 油 / 部件损伤：车上那套 refuel / damage_part 本来就是给 GM 留的口子，这里只是接上
	_vehicle_part_opt = OptionButton.new()
	var vparts := VehiclePartsX.all_part_names()
	for vi in vparts.size():
		var pn := vparts[vi] as String
		_vehicle_part_opt.add_item(PART_NAME.get(pn, pn) as String, vi)
	vb.add_child(_vehicle_part_opt)
	vb.add_child(_row([_button("加满油", func() -> void:
		_vehicle_fuel(true)),
		_button("抽干油", func() -> void:
		_vehicle_fuel(false)),
		_button("打坏选中部件", func() -> void:
		_vehicle_break(false))]))
	vb.add_child(_row([_button("随机打坏一部件", func() -> void:
		_vehicle_break(true)),
		_button("修好全部部件", func() -> void:
		_vehicle_fix_parts())]))

	# ---- 局内循环（SYS.1）
	var rdb := _section(box, "局内循环")
	_raid_opt = OptionButton.new()
	for ri in RaidDefs.PHASES.size():
		_raid_opt.add_item(RaidDefs.phase_name(RaidDefs.PHASES[ri] as String), ri)
	rdb.add_child(_raid_opt)
	rdb.add_child(_row([_button("推进到选中", func() -> void:
		_raid_advance()),
		_button("打印状态", func() -> void:
		_raid_dump()),
		_button("重置本局", func() -> void:
		_raid_reset()),
		_button("开新一局", func() -> void:
		_raid_new_round())]))
	rdb.add_child(_row([_button("我方送达（判胜）", func() -> void:
		_raid_deliver(true)),
		_button("敌方送达（判负）", func() -> void:
		_raid_deliver(false))]))

	# ---- 锈蚀敌人
	var reb := _section(box, "锈蚀敌人")
	_zone_opt = OptionButton.new()
	reb.add_child(_zone_opt)
	_rust_kind_opt = OptionButton.new()
	for ki in RUST_KINDS.size():
		var kn := RUST_KINDS[ki] as String
		_rust_kind_opt.add_item(RUST_KIND_NAME.get(kn, kn) as String, ki)
	reb.add_child(_rust_kind_opt)
	reb.add_child(_row([_button("在选中分区刷一只", func() -> void:
		_rust_spawn()),
		_button("清空补簇单位", func() -> void:
		_rust_clear())]))
	reb.add_child(_row([_button("打印分区", func() -> void:
		_rust_dump())]))

	# ---- 锈蚀设施
	var rfb := _section(box, "锈蚀设施")
	rfb.add_child(_row([_button("修一台产出", func() -> void:
		_facility_fix(0)),
		_button("修一台能源", func() -> void:
		_facility_fix(1)),
		_button("修一台防御", func() -> void:
		_facility_fix(2))]))
	rfb.add_child(_row([_button("核心收回装置", func() -> void:
		_core_repair()),
		_button("核心丢在脚下", func() -> void:
		_core_drop())]))

	# ---- 噪音
	var nbb := _section(box, "噪音")
	_noise_opt = OptionButton.new()
	for ni in NOISE_BEHAVIORS.size():
		var bn := NOISE_BEHAVIORS[ni] as String
		_noise_opt.add_item("%s（%.0f m）" % [
			NOISE_NAME.get(bn, bn) as String,
			float((RustDefs.NOISE.get(bn, {}) as Dictionary).get("radius", 0.0))], ni)
	nbb.add_child(_noise_opt)
	nbb.add_child(_row([_button("在脚下发声", func() -> void:
		_noise_emit()),
		_button("清空 POI", func() -> void:
		_noise_clear())]))

	# ---- AID 导航 / 感知（F9 开关调试画面）
	var aidb := _section(box, "AID 导航 / 感知")
	aidb.add_child(_row([_button("调试画面 开/关（F9）", func() -> void:
		_aid_debug_toggle()),
		_button("打印统计", func() -> void:
		_aid_stats())]))
	var aid_nav_opt := OptionButton.new()
	for i in AID_NAV_SIZES.size():
		aid_nav_opt.add_item(str((AID_NAV_SIZES[i] as Array)[0]), i)
	aid_nav_opt.item_selected.connect(func(i: int) -> void:
		_aid_nav_sizes(i))
	aidb.add_child(aid_nav_opt)
	aidb.add_child(_row([_button("准星处刷一队（3）", func() -> void:
		_aid_spawn_squad()),
		_button("准星处刷哨兵", func() -> void:
		_aid_spawn_guard()),
		_button("清空敌人", func() -> void:
		_aid_clear())]))
	aidb.add_child(_row([_button("感知低光 0.15", func() -> void:
		_aid_light(0.15)),
		_button("感知跟随天气", func() -> void:
		_aid_light(-1.0)),
		_button("难度 易/中/难", func() -> void:
		_aid_cycle_difficulty())]))
	aidb.add_child(_row([_button("准星处放路障", func() -> void:
		_aid_blocker(true)),
		_button("撤掉路障", func() -> void:
		_aid_blocker(false)),
		_button("最近敌人扔雷", func() -> void:
		_aid_throw())]))
	aidb.add_child(_row([_button("导出状态录像", func() -> void:
		_aid_export()),
		_button("回放最近 60 s", func() -> void:
		_aid_replay())]))

	# ---- 世界 / 调试
	var wb := _section(box, "世界 / 调试")
	_time_opt = OptionButton.new()
	for s in TIME_STEPS:
		_time_opt.add_item("时间 %.2fx" % (float(s) / 100.0), s)
	_time_opt.select(TIME_STEPS.find(100))
	_time_opt.item_selected.connect(func(_i: int) -> void:
		_apply_time_scale()
	)
	wb.add_child(_time_opt)
	wb.add_child(_row([_button("传送到准星", func() -> void:
		_teleport_aim()),
		_toggle_button("地图传送",
			func() -> bool: return map_teleport,
			func(on: bool) -> void:
				map_teleport = on
				_say("地图传送 开：M 打开地图，右键点图上任意位置选传送" if on
					else "地图传送 关")),
		_button("回出生点", func() -> void:
		_player.global_position = _player.get_spawn()
		_say("已回出生点"))]))
	wb.add_child(_row([_toggle_button("显示敌人",
			func() -> bool: return enemy_display,
			func(on: bool) -> void:
				# BUG-248R：服务器拒绝时回滚按钮，不把本地切换冒充生效。
				enemy_display = on
				if _online_client:
					_gm_self("gm.enemy_display", on, func() -> void: enemy_display = not on)
				else:
					var net := NetService.of(get_tree())
					if net != null:
						net.call("request_gm_enemy_display", on)
				_say("显示敌人：已请求服务器开启地图敌情" if on
					else "显示敌人：关闭地图敌情（场景敌人仍显示）"))]))
	_zone_tp_opt = OptionButton.new()
	wb.add_child(_zone_tp_opt)
	wb.add_child(_row([_button("传送到分区中心", func() -> void:
		_teleport_zone())]))
	wb.add_child(_row([_button("刷一坨战利品", func() -> void:
		_spawn_loot()),
		_button("清掉地上掉落", func() -> void:
		_clear_drops()),
		_button("刷一个靶子", func() -> void:
		_spawn_target())]))
	wb.add_child(_row([_button("靶子全部复活", func() -> void:
		_reset_targets()),
		_button("靶子全部秒杀", func() -> void:
		_kill_targets())]))

	_draw_opt = OptionButton.new()
	_draw_opt.add_item("绘制：正常", 0)
	_draw_opt.add_item("绘制：线框", 1)
	_draw_opt.add_item("绘制：无光照", 2)
	_draw_opt.item_selected.connect(func(_i: int) -> void:
		var vp := get_tree().root as Viewport
		if vp == null:
			return
		match _draw_opt.get_selected_id():
			1:
				vp.debug_draw = Viewport.DEBUG_DRAW_WIREFRAME
			2:
				vp.debug_draw = Viewport.DEBUG_DRAW_UNSHADED
			_:
				vp.debug_draw = Viewport.DEBUG_DRAW_DISABLED
		_paint_options()
	)
	wb.add_child(_draw_opt)

	var tb := _section(box, "教学")
	_tut_opt = OptionButton.new()
	tb.add_child(_tut_opt)
	# manager 在 _setup_local 里比 GM 面板晚一拍挂上，让一帧再填
	_fill_tutorial.call_deferred()
	tb.add_child(_row([_button("跳到这一步", func() -> void:
		_tutorial_jump()),
		_button("跳过当前", func() -> void:
		_tutorial_skip())]))
	tb.add_child(_row([_button("命中×3", func() -> void:
		for _i in 3:
			TutorialBus.fire("bullet_hit", {})),
		_button("击杀", func() -> void:
		TutorialBus.fire("unit_died", {})),
		_button("搜刮", func() -> void:
		TutorialBus.fire("search", {})),
		_button("购买", func() -> void:
		TutorialBus.fire("shop_buy", {}))]))
	tb.add_child(_row([_button("核心送达", func() -> void:
		TutorialBus.fire("core_deliver", {})),
		_button("重置教学", func() -> void:
		_tutorial_reset())]))

	_paint_toggles()
	_paint_options()
	_fill_categories()
	_fill_items()
	_load_loadouts()
	_ensure_zones()


# ---------------------------------------------------------------- 功能


## 时间缩放：下拉框的 id 就是百分比（100 = 1.00x）。
func _apply_time_scale() -> void:
	Engine.time_scale = float(_time_opt.get_selected_id()) / 100.0
	_say("时间缩放 %.2fx" % Engine.time_scale)
	_paint_options()


func _full_heal() -> void:
	var a := _attr()
	# BUG.48：血量部分同源，联机下也不能本地直写；耐力 / 饥渴仍走本地组件。
	_gm_hp(a.health.max_health() - a.health.current_health, true)
	a.stamina.refill()
	a.feed(9999.0)
	a.drink(9999.0)
	_say("已回满")


## BUG.48 ｜ GM 扣血 / 加血：面板只发命令，结算一律交给权威侧。
## 旧实现直接在客户端调 `attrs.hit/heal`：扣血被 `HealthComponent.hurt()` 的
## 权威闸（health_component.gd:109）挡掉，加血被 30 Hz 的
## `NetService._cli_states → net_apply_health` 覆盖回去 —— 两头都"没作用"。
## 现在联机走 `self.hp` GM op，单机 / 内嵌服务器直接调同一条结算入口。
func _gm_hp(delta: float, quiet := false) -> void:
	var verb := "扣血" if delta < 0.0 else "加血"
	if _online_client and _net != null:
		var seq := _net.request_gm("self.hp", {"delta": delta})
		_gm_pending[seq] = func(ok: bool, reason: String, res: Dictionary) -> void:
			if ok:
				_gm_set_status(true, str(res.get("ip", "")))
				if not quiet:
					_gm_hp_report(verb, delta, res)
			else:
				_gm_set_status(false, str(res.get("ip", "")))
				_say("服务器拒绝 %s：%s" % [verb, _reason_cn(reason,
					str(res.get("ip", "")), str(res.get("message", "")))])
		return
	# OFFLINE / LISTEN / SERVER：本进程即权威，走同一条结算入口（不经网络）。
	var res := apply_gm_hp_delta(_player, delta, "local_gm", 0,
		Engine.get_process_frames())
	if not quiet:
		if bool(res.get("ok", false)):
			_gm_hp_report(verb, delta, res)
		else:
			_say("%s 未生效：%s" % [verb, str(res.get("reason", ""))])


func _gm_hp_report(verb: String, delta: float, res: Dictionary) -> void:
	_say("%s %.0f 生效：%.0f → %.0f / %.0f（来源 %s · 施加者 %d · 权威帧 %d）" % [
		verb, absf(delta), float(res.get("before", 0.0)),
		float(res.get("after", 0.0)), float(res.get("max_health", 0.0)),
		str(res.get("source", "")), int(res.get("actor_id", 0)),
		int(res.get("server_frame", 0))])


## BUG.48 ｜ 扣血 / 加血共用的唯一权威结算入口。
## 带来源、类型、数值、施加者、服务器帧，返回"命令 → 权威结算 → HUD"三段读数
## 需要的全部字段。非权威侧（CLIENT）调用一律拒绝：客户端不再本地直写血，
## 结果只由 `_broadcast_states()` 的权威血量下发，晚到的旧快照不会把 GM 结果
## 覆盖回去（客户端本来就没有一份会被回退的本地血量）。
static func apply_gm_hp_delta(p: Player, delta: float, source: String,
		actor_id: int, server_frame: int) -> Dictionary:
	var out := {"ok": false, "reason": "no_target", "source": source,
		"actor_id": actor_id, "server_frame": server_frame}
	if p == null or not is_instance_valid(p):
		return out
	var tree := p.get_tree()
	if tree == null:
		out["reason"] = "no_tree"
		return out
	# C4：凡是改世界状态的，只在 NetDefs.simulates(role) 为真的一侧跑。
	var net := NetService.of(tree)
	if net != null and not NetDefs.simulates(net.role):
		out["reason"] = "not_authoritative"
		return out
	var attrs := p.get_attributes()
	if attrs == null or attrs.health == null:
		out["reason"] = "no_health"
		return out
	if is_nan(delta):
		out["reason"] = "bad_delta"
		return out
	delta = clampf(delta, -9999.0, 9999.0)
	if is_zero_approx(delta):
		out["reason"] = "zero_delta"
		return out
	var h := attrs.health
	if h.is_dead:
		out["reason"] = "dead"
		return out
	if h.downed and delta < 0.0:
		out["reason"] = "downed"
		return out
	var before := float(h.current_health)
	var max_hp := float(h.max_health())
	var after := clampf(before + delta, 0.0, max_hp)
	# 倒地时加血先把窗口关掉，否则 current_health 会被倒地态一直压在 0。
	if h.downed:
		h.set_downed(false)
	# GM 调试指令不走 hurt()：护甲 / 元素 / 暴击 / 安全区 / 无敌 / 阵营都是
	# 玩法规则，不该决定"面板说扣 20 就扣 20"。set_health 走 _set_current →
	# health_changed → vitals_hud 同帧刷新（vitals_hud.gd:28 已订阅）。
	h.set_health(after)
	if after <= 0.0 and not h.is_dead:
		h.kill()
	out = {
		"ok": true, "reason": "",
		"kind": "damage" if delta < 0.0 else "heal",
		"delta": delta, "applied": float(h.current_health) - before,
		"before": before, "after": float(h.current_health),
		"max_health": max_hp, "hp_ratio": h.health_ratio(),
		"source": source, "actor_id": actor_id,
		"server_frame": server_frame, "net_id": int(p.net_id),
	}
	return out


func _add_buff(data: BuffData) -> void:
	if data == null:
		return
	_attr().buffs.add(data)
	_say("上了 buff：%s" % data.display_name)


func _fill_current_ammo() -> void:
	var build := _weapon().get_build()
	if build == null or build.ammo == null:
		_say("当前武器不用弹药")
		return
	var item := _inv().ammo_item_for(build.ammo)
	if item == null:
		_say("找不到对应弹药物品")
		return
	var left := _inv().pickup(item, 300)
	_say("补弹 %s x%d%s" % [item.display_name, 300 - left,
		"" if left <= 0 else "（背包满了，剩 %d）" % left])


func _fill_all_ammo() -> void:
	var got := 0
	for a in WeaponRegistry.all_ammo():
		var item := ItemRegistry.item_for_ammo(a as AmmoData)
		if item == null:
			continue
		var left := _inv().pickup(item, 120)
		got += 120 - left
	_say("补弹共 %d 发" % got)


func _repair_all() -> void:
	var fixed := 0
	for s in ItemDefs.SLOT_NAMES:
		if _repair(_inv().equipment.get_stack(int(s))):
			fixed += 1
	for i in _inv().backpack.cells.size():
		if _repair(_inv().backpack.get_stack(i)):
			fixed += 1
	_say("修好了 %d 件" % fixed)


func _repair(stack: ItemStack) -> bool:
	if stack == null or stack.data == null or stack.data.max_durability <= 0.0:
		return false
	if stack.durability >= stack.data.max_durability:
		return false
	stack.durability = stack.data.max_durability
	return true


func _add_money(amount: int) -> void:
	_inv().money = maxi(_inv().money + amount, 0)
	_inv().changed.emit()
	_say("金币 %d" % _inv().money)


## 维修费（S3 §3.3）：**只出数不收钱**。扣钱与商店 UI 属于阶段 1 的安全区商人（S8），
## 本步只保证公式进表可调、这里能打印出来。
func _print_repair_cost() -> void:
	var rr := 0.0 if _attr() == null else _attr().rust_ratio()
	var total := 0
	var parts: Array[String] = []
	for s in ItemDefs.SLOT_NAMES:
		var st := _inv().equipment.get_stack(int(s))
		if st == null or st.data == null or st.data.max_durability <= 0.0:
			continue
		var c := RustRepair.cost_of_stack(st, rr)
		if c <= 0:
			continue
		total += c
		parts.append("%s %d" % [st.title(), c])
	if parts.is_empty():
		_say("没有要修的东西（锈蚀 %d%%）" % int(rr * 100.0))
		return
	_say("维修费合计 %d（锈蚀 %d%%）：%s" % [total, int(rr * 100.0), "，".join(parts)])


func _clear_backpack() -> void:
	var inv := _inv().backpack
	var n := 0
	for i in inv.cells.size():
		if inv.remove_at(i) != null:
			n += 1
	_inv().changed.emit()
	_say("清掉了 %d 格" % n)


## 走近把尸体上还没被拆走的东西搜回来（S5 §3.3 的抢回窗口）。
## 拾取范围与"搜一次多久"都读 corpse 数值组；被打断则失败留给医疗域。
func _loot_nearby_corpse() -> void:
	var best: Corpse = null
	var bd := RustDefs.num("corpse", "loot_range", 2.5)
	for n in _player.get_tree().get_nodes_in_group("wreck"):
		var c := n as Corpse
		if c == null or not c.is_lootable():
			continue
		var d := c.global_position.distance_to(_player.global_position)
		if d <= bd:
			best = c
			bd = d
	if best == null:
		_say("附近（%.1f m）没有能搜的尸体" % RustDefs.num("corpse", "loot_range", 2.5))
		return
	var got := Corpse.stacks_of(best.loot())
	var n := 0
	for s in got:
		if _inv().pickup_stack(s):
			n += 1
	_say("搜回 %d 堆东西" % n)


## 在脚边摆一个能翻的箱子（S6）：站着按 E 就能试搜索，不必先死一次。
## 箱子的格数直接用容器类 ItemData 的容量，小箱子自然装得少。
func _spawn_container() -> void:
	var ids := ["container_s", "container_m", "container_l", "container_paper_box"]
	var box := ItemRegistry.item_by_id(ids[randi() % ids.size()] as String)
	if box == null or not box.is_container():
		_say("物品表里没有容器类")
		return
	var lc := LootContainer.spawn(_player.global_position + Vector3(1.5, 0.0, 0.0),
		box, LootContainer.roll_contents(box))
	if lc == null:
		_say("摆箱子失败")
		return
	_say("摆了个 %s（%d 格），走过去按 E 搜" % [box.display_name, box.container_capacity])


func _give_selected(to_ground: bool) -> void:
	var data := _selected_item()
	if data == null:
		_say("先选一个物品")
		return
	var count := int(_count.value)
	if to_ground:
		var at := _player.global_position + Vector3(randf_range(-1.5, 1.5), 0.4,
			randf_range(-1.5, 1.5))
		WorldItem.spawn(ItemStack.new(data, count), at)
		_say("%s x%d 已掉在脚下" % [data.display_name, count])
		return
	var left := _inv().pickup(data, count)
	if left > 0:
		_say("%s 只装下 %d 个（背包满）" % [data.display_name, count - left])
	else:
		_say("%s x%d 已入包" % [data.display_name, count])


## 往背包里塞 amount 个，返回没装下的数量。
## Inventory.add() 一次只"并堆 + 占一个空格"，所以 300 发子弹单次 pickup 只进得去
## 一摞；这里按 max_stack 分批反复塞，塞不动了（背包真满）就停。
## 服务器权威发放（ServerGm）也调用这一份静态实现，单机与联机的分批口径一致。
static func give_amount_to(inv: InventoryComponent, data: ItemData, amount: int) -> int:
	if inv == null or data == null or amount <= 0:
		return maxi(amount, 0)
	var left := amount
	var guard := 0
	while left > 0 and guard < 512:
		var batch := mini(left, maxi(data.max_stack, 1))
		var after := inv.pickup(data, batch)
		if after >= batch:
			break
		left -= batch - after
		guard += 1
	return left


func _give_amount(data: ItemData, amount: int) -> int:
	return give_amount_to(_inv(), data, amount)


# ---------------------------------------------------------------- 自定义物品发放（G-17 / G-18）


## 先问权威侧要玩家名册：能拿到就说明本机 IP 在 GM 白名单里，整块入口才出现。
## 单机 / OFFLINE 面板本身就是调试入口，直接显示；专用服务器没有本机面板。
func _probe_give_access() -> void:
	if _give_probe_pending:
		return
	if _net == null or _net.role == NetDefs.Role.OFFLINE:
		_apply_give_access(true)
		_give_roster.clear()
		_fill_give_targets()
		if _give_result != null:
			_give_result.text = "单机权威：选择物品、数量与目标后发放"
		return
	if _net.role == NetDefs.Role.SERVER:
		_apply_give_access(false)
		return
	_give_probe_pending = true
	if _net.role == NetDefs.Role.LISTEN:
		var gm := _net.get_node_or_null("ServerGm")
		if gm == null:
			_give_probe_pending = false
			_apply_give_access(false)
			return
		var res := gm.call("execute_client", 1, "127.0.0.1",
			"gm.roster", {}) as Dictionary
		_give_probe_pending = false
		_accept_give_probe(bool(res.get("ok", false)), str(res.get("reason", "")),
			res.get("result", {}) as Dictionary)
		return
	if _net.multiplayer.multiplayer_peer == null:
		_give_probe_pending = false
		_apply_give_access(false)
		return
	var seq := _net.request_gm("gm.roster", {})
	_gm_pending[seq] = func(ok: bool, reason: String, result: Dictionary) -> void:
		_give_probe_pending = false
		_accept_give_probe(ok, reason, result)
	# 已连接但迟迟没有回执时解除挂起，下次打开面板可以重试；
	# 正常回执会先删掉 _gm_pending[seq]，这个兜底就不会再改状态。
	var probe_seq := seq
	get_tree().create_timer(5.0).timeout.connect(func() -> void:
		if _give_probe_pending and _gm_pending.has(probe_seq):
			_gm_pending.erase(probe_seq)
			_give_probe_pending = false
			_apply_give_access(false))


func _accept_give_probe(ok: bool, reason: String, result: Dictionary) -> void:
	_apply_give_access(ok)
	if not ok:
		if _give_result != null:
			_give_result.text = "自定义发放不可用：%s" % _reason_cn(reason,
				str(result.get("ip", "")), str(result.get("message", "")))
		return
	_give_roster = result.get("players", []) as Array
	_fill_give_targets()
	if _give_result != null:
		_give_result.text = "已确认 GM 权限：选择物品、数量与目标后发放"


func _apply_give_access(allowed: bool) -> void:
	_give_authorized = allowed
	if _give_wrap != null:
		_give_wrap.visible = allowed


func _refresh_give_sources() -> void:
	ItemRegistry.reload()
	_fill_give_items()
	_give_probe_pending = false
	_probe_give_access()
	_say("已刷新物品 %d 件" % _give_items.size())


func _fill_give_items() -> void:
	if _give_item_opt == null:
		return
	var keep := ""
	var cur := _selected_give_item()
	if cur != null:
		keep = cur.id
	_give_item_opt.clear()
	_give_items.clear()
	var q := ""
	if _give_search != null:
		q = _give_search.text.strip_edges().to_lower()
	for raw in ItemRegistry.items():
		var it := raw as ItemData
		if it == null:
			continue
		if q != "" and not it.id.to_lower().contains(q) \
				and not it.display_name.to_lower().contains(q):
			continue
		_give_items.append(it)
	_give_items.sort_custom(func(a: ItemData, b: ItemData) -> bool:
		if q != "":
			var ae := a.id.to_lower() == q
			var be := b.id.to_lower() == q
			if ae != be:
				return ae
		return a.display_name.naturalnocasecmp_to(b.display_name) < 0)
	var restore := -1
	for i in _give_items.size():
		var it := _give_items[i]
		_give_item_opt.add_item("%s · %s" % [it.display_name, it.id], i)
		if it.id == keep:
			restore = i
	if _give_items.is_empty():
		_give_item_opt.add_item("（没有匹配物品）", -1)
	elif restore >= 0:
		_give_item_opt.select(restore)
	else:
		_give_item_opt.select(0)


func _selected_give_item() -> ItemData:
	var idx := _give_item_opt.get_selected_id() if _give_item_opt != null else -1
	if idx < 0 or idx >= _give_items.size():
		return null
	return _give_items[idx]


func _fill_give_targets() -> void:
	if _give_target_opt == null:
		return
	var keep := 0
	if _give_target_opt.item_count > 0:
		keep = _give_target_opt.get_selected_id()
	_give_target_opt.clear()
	_give_target_opt.add_item("自己", 0)
	for raw in _give_roster:
		if not (raw is Dictionary):
			continue
		var row := raw as Dictionary
		var id := int(row.get("id", 0))
		if id <= 0:
			continue
		var nm := str(row.get("name", "")).strip_edges()
		if nm == "":
			nm = "玩家 %d" % id
		_give_target_opt.add_item("%s · %d" % [nm, id], id)
	for i in _give_target_opt.item_count:
		if _give_target_opt.get_item_id(i) == keep:
			_give_target_opt.select(i)
			break


func _selected_give_target() -> int:
	if _give_target_opt == null or _give_target_opt.item_count == 0:
		return 0
	return _give_target_opt.get_selected_id()


func _give_target_label(target_id: int) -> String:
	if target_id <= 0:
		return "自己"
	for raw in _give_roster:
		if raw is Dictionary:
			var row := raw as Dictionary
			if int(row.get("id", 0)) == target_id:
				return str(row.get("name", "玩家 %d" % target_id))
	return "玩家 %d" % target_id


## 发放入口。返回字典便于 gm_give_test 断言；
## CLIENT 分支只发请求，绝不在本地背包加物品，等服务端 pack 快照回填。
func _grant_custom_item() -> Dictionary:
	if not _give_authorized:
		_say("需要服务器 GM 权限")
		return {"ok": false, "reason": "not_authorized"}
	var data := _selected_give_item()
	if data == null:
		_say("先选一个物品")
		return {"ok": false, "reason": "no_item"}
	var amount := clampi(int(_give_count.value), 1, 9999)
	var target_id := _selected_give_target()
	if _net == null or _net.role == NetDefs.Role.OFFLINE:
		var left := give_amount_to(_inv(), data, amount)
		return _report_grant(data, amount, amount - left, left, target_id, "单机权威")
	if _net.role == NetDefs.Role.SERVER:
		_say("专用服务器没有本机玩家面板")
		return {"ok": false, "reason": "no_local_player"}
	if _net.multiplayer.multiplayer_peer == null:
		_say("还没有连接服务器")
		return {"ok": false, "reason": "not_connected"}
	var args := {"item_id": data.id, "amount": amount, "target_id": target_id}
	# BUG-241：布局上报必须在所有分支之前。原实现只在 CLIENT 分支追加，
	# LISTEN / HTTP / 发给他人 / 测试直调全部漏报 → 服务器替身用旧布局误判已满。
	args["pack_layout"] = _pack_layout_rows()
	if _net.role == NetDefs.Role.LISTEN:
		var gm := _net.get_node_or_null("ServerGm")
		if gm == null:
			_say("监听服没有 ServerGm")
			return {"ok": false, "reason": "gm_disabled"}
		var res := gm.call("execute_client", 1, "127.0.0.1",
			"gm.give_item", args) as Dictionary
		return _report_server_grant(bool(res.get("ok", false)),
			str(res.get("reason", "")), res.get("result", {}) as Dictionary)
	# BUG.63/BUG-241：布局已随 args 上报，权威侧按物品守恒校验后应用再结算。
	var seq := _net.request_gm("gm.give_item", args)
	_gm_pending[seq] = func(ok: bool, reason: String, result: Dictionary) -> void:
		_report_server_grant(ok, reason, result)
	_give_result.text = "已请求服务器发放 %s x%d（等待权威背包快照）" % [
		data.display_name, amount]
	_say("已请求服务器发放 %s x%d" % [data.display_name, amount])
	return {"ok": true, "pending": true, "amount": amount, "target_id": target_id}


## BUG.63：把当前背包按格序列化成与 NetService._inv_rows 完全一致的布局行
## [id, count, dur, gen, rotated, locked]，空格为 null。纯客户端只上报这份
## 「整理 / 拖放后的本地账本镜像」作为意图，由权威侧校验后回放（C4）。
func _pack_layout_rows() -> Array:
	var inv := _inv()
	if inv == null or inv.backpack == null:
		return []
	var rows: Array = []
	for i in inv.backpack.cells.size():
		var s := inv.backpack.get_stack(i)
		if s == null or s.is_empty() or s.data == null:
			rows.append(null)
			continue
		# BUG-241/242/243：与 NetService._inv_rows 完全一致的 10 项行，
		# 保证布局应用时不会把武器实例身份 / 配件构建抹掉。
		rows.append([s.data.id, s.count, s.durability, s.generation,
			inv.backpack.is_rotated(i), inv.backpack.is_locked(i),
			s.weapon_build_id, s.weapon_part_ids, s.weapon_parts_weight,
			s.durability_loss])
	return rows


func _report_grant(data: ItemData, amount: int, given: int, left: int,
		target_id: int, via: String) -> Dictionary:
	var msg := "发放 %s x%d → %s：入包 %d，剩余 %d（%s）" % [
		data.display_name, amount, _give_target_label(target_id), given, left, via]
	if _give_result != null:
		_give_result.text = msg
	_say(msg)
	return {"ok": given > 0, "amount": amount, "given": given, "left": left,
		"target_id": target_id, "item_id": data.id}


func _report_server_grant(ok: bool, reason: String, result: Dictionary) -> Dictionary:
	if not ok:
		if reason == "ip_not_allowed":
			_apply_give_access(false)
			_say("服务器拒绝：本机不在 GM 白名单")
		elif reason == "inventory_full":
			_say("目标背包已满，没有装入任何物品")
		else:
			_say("发放失败：%s" % _reason_cn(reason, str(result.get("ip", ""))))
		if _give_result != null:
			_give_result.text = "发放失败：%s" % _reason_cn(reason,
				str(result.get("ip", "")))
		return {"ok": false, "reason": reason, "result": result}
	var item_name := str(result.get("display_name", result.get("item_id", "物品")))
	var amount := int(result.get("amount", 0))
	var given := int(result.get("given", 0))
	var left := int(result.get("left", 0))
	var target_name := str(result.get("target_name", "目标"))
	var msg := "服务器结算：%s x%d → %s，入包 %d，剩余 %d" % [
		item_name, amount, target_name, given, left]
	if _give_result != null:
		_give_result.text = msg
	_say(msg)
	return {"ok": true, "amount": amount, "given": given, "left": left,
		"target_id": int(result.get("target_id", 0)),
		"item_id": str(result.get("item_id", ""))}


# ---------------------------------------------------------------- 一键配装


## 扫 `data/gm_loadouts/*.tres`，按配装名排序填下拉。
func _load_loadouts() -> void:
	_loadouts.clear()
	var dir := DirAccess.open(LOADOUT_DIR)
	if dir != null:
		for file in dir.get_files():
			if not file.ends_with(".tres") and not file.ends_with(".res"):
				continue
			var res := load(LOADOUT_DIR + "/" + file)
			if _is_loadout(res):
				_loadouts.append(res as GmLoadout)
	else:
		push_warning("[gm] 配装目录不存在: %s" % LOADOUT_DIR)
	_loadouts.sort_custom(func(a: GmLoadout, b: GmLoadout) -> bool:
		return a.loadout_name.naturalnocasecmp_to(b.loadout_name) < 0)
	_fill_loadout_opt()


func _reload_loadouts() -> void:
	_load_loadouts()
	_say("配装 %d 套" % _loadouts.size())


## 目录里可能混进别的资源（和 ItemRegistry._scan_dir 同一套兜底判断）
func _is_loadout(res: Resource) -> bool:
	if res is GmLoadout:
		return true
	var sc := res.get_script() as Script
	return sc != null and sc.get_global_name() == &"GmLoadout"


func _fill_loadout_opt() -> void:
	if _loadout_opt == null:
		return
	_loadout_opt.clear()
	if _loadouts.is_empty():
		_loadout_opt.add_item("（没有配装）", 0)
		return
	for i in _loadouts.size():
		var lo := _loadouts[i] as GmLoadout
		var name := lo.loadout_name
		if name.is_empty():
			name = lo.resource_path.get_file().get_basename()
		_loadout_opt.add_item(name, i)


func _selected_loadout() -> GmLoadout:
	if _loadout_opt == null:
		return null
	var idx := _loadout_opt.get_selected()
	if idx < 0 or idx >= _loadouts.size():
		return null
	return _loadouts[idx]


## 一键配装：不清空、只追加。能穿的直接进装备槽（槽被占就进背包，不覆盖），
## 装不下的进背包；最后给"穿到槽上的枪"按首选弹种补 ammo_rounds 发。
func _apply_loadout() -> void:
	var lo := _selected_loadout()
	if lo == null:
		_say("先选一套配装")
		return
	var inv := _inv()
	if inv == null:
		return
	var worn := 0
	var packed := 0
	var rounds := 0
	var short: Array[String] = []
	var guns: Array[ItemData] = []
	for e in lo.entries:
		var entry := e as GmLoadoutEntry
		if entry == null or entry.item == null or entry.count <= 0:
			continue
		var d := entry.item
		var target := entry.slot if entry.slot >= 0 else inv._pick_equip_slot(d)
		var worn_ok := target >= 0 and inv.equipment.accepts(target, d) \
				and inv.equipment.is_empty(target)
		if worn_ok:
			var replaced := inv.equip_stack(ItemStack.new(d, 1), target)
			worn += 1
			if d.weapon != null:
				guns.append(d)
			# 理论上槽是空的不会有替换物，真有就塞回背包，别凭空吞掉
			if replaced != null and not replaced.is_empty():
				_give_amount(replaced.data, replaced.count)
			if entry.count > 1:
				var over := _give_amount(d, entry.count - 1)
				packed += 1 if over < entry.count - 1 else 0
				if over > 0:
					short.append("%s 差 %d 个" % [d.display_name, over])
			continue
		var left := _give_amount(d, entry.count)
		if left < entry.count:
			packed += 1
		if left > 0:
			short.append("%s 差 %d 个" % [d.display_name, left])
	# 补弹只认真正穿到槽上的枪（掉在背包里的那把不算"能立刻开火"）
	for g in guns:
		var ammos := WeaponRegistry.ammo_for_weapon(g.weapon)
		if ammos.is_empty():
			continue
		var item := inv.ammo_item_for(ammos[0] as AmmoData)
		if item == null:
			continue
		rounds += lo.ammo_rounds - _give_amount(item, lo.ammo_rounds)
	var msg := "配装 %s：穿上 %d 件，入包 %d 项，补弹 %d 发" % [
		lo.loadout_name, worn, packed, rounds]
	if not short.is_empty():
		msg += "（背包满：%s）" % "、".join(short)
	_say(msg)


# ---------------------------------------------------------------- 载具


## at_feet = true 刷在身前 3 m（正对着玩家会卡进碰撞体），false 刷在准星。
## 朝向统一跟玩家当前朝向，之前写死 0.0 会导致车头永远朝 +Z。
func _spawn_vehicle(at_feet := false) -> void:
	if _vehicles == null:
		_say("场景里没有 VehicleManager")
		return
	if _player == null:
		return
	var idx := _vehicle_opt.get_selected()
	if idx < 0 or idx >= VehicleDefs.ORDER_ALL.size():
		return
	var id := VehicleDefs.ORDER_ALL[idx] as String
	var yaw := _player.get_facing_yaw()
	var at := _player.global_position
	if at_feet:
		at += Vector3(sin(yaw), 0.0, cos(yaw)) * 3.0
	else:
		at = _player.get_aim_point()
	at.y = ground_y(_player, Vector2(at.x, at.z)) + 0.4
	# row 40「安全区机坪可生成」：在安全区里刷飞行器就落在机坪上 —— 机坪是
	# 它的生成点，也是 row 42 的卸载点，摆在哪儿都得站得住。
	var on_pad := ""
	if not (VehicleDefs.get_def(id).get("flight", {}) as Dictionary).is_empty() \
			and RaidZone.in_safe(_player.global_position):
		var pad := HeliPad.nearest(_player.global_position)
		if pad != null:
			at = pad.spawn_point()
			on_pad = "（落在机坪上）"
	var v := _vehicles.spawn(id, at, rad_to_deg(yaw))
	if v == null:
		_say("刷 %s 失败" % VehicleDefs.def_name(id))
		return
	if not _auto_enter:
		_say("刷了 %s%s" % [VehicleDefs.def_name(id), on_pad])
		return
	if _player.is_riding():
		var old := _player.get_vehicle()
		if old != null:
			old.exit(_player)
	var seat := v.enter(_player)
	_say("刷了 %s%s，上车%s" % [VehicleDefs.def_name(id), on_pad,
		"成功" if seat >= 0 else "失败"])


func _clear_vehicles() -> void:
	if _vehicles == null:
		_say("场景里没有 VehicleManager")
		return
	_say("清掉 %d 辆车" % _vehicles.despawn_all())


# ---------------------------------------------------------------- 载具油损


## 油 / 部件那两排作用在哪辆车上：骑着就用胯下那辆，否则退而用场上第一辆。
func _cur_vehicle() -> Vehicle:
	if _player != null and _player.is_riding():
		return _player.get_vehicle()
	if _vehicles != null:
		var all := _vehicles.vehicles()
		if not all.is_empty():
			return all[0] as Vehicle
	return null


func _vehicle_fuel(fill: bool) -> void:
	var v := _cur_vehicle()
	if v == null:
		_say("没有车：先在上面刷一辆，或者骑上去")
		return
	var mx := float(v.def.get("fuel_max", 1000.0))
	if fill:
		_say("加油 %.0f → %.0f / %.0f" % [v.refuel(mx), v.fuel, mx])
		return
	v.fuel = 0.0
	_say("抽干：0 / %.0f" % mx)


## random = 随机挑一个活着的部件打；否则打下拉框里选中的那个。
func _vehicle_break(random: bool) -> void:
	var v := _cur_vehicle()
	if v == null:
		_say("没有车：先在上面刷一辆，或者骑上去")
		return
	if v.destroyed:
		_say("这辆已经报废了，先重刷一辆")
		return
	if random:
		var hit := v.damage_random_part(1.0e9)
		if hit == "":
			_say("部件已经全废了")
			return
		_say("随机打废了 %s（还剩 %d 个部件活着）" % [
			PART_NAME.get(hit, hit) as String, _live_parts(v)])
		return
	var pi := _vehicle_part_opt.get_selected_id()
	var names := VehiclePartsX.all_part_names()
	if pi < 0 or pi >= names.size():
		return
	var part := names[pi] as String
	var label := PART_NAME.get(part, part) as String
	# V-67：全集下拉框里有这台车没有的部件（比如给飞机选"左前轮"），别静默失败
	if not v.parts.has(part):
		_say("这台车没有「%s」这个部件" % label)
		return
	if v.is_part_dead(part):
		_say("%s 已经废了" % label)
		return
	var amt := v.part_hp(part)
	v.damage_part(part, amt)
	# V-67：GM 打部件和子弹走同一套耐久权重
	var lost := VehicleDamageX.apply_hp_damage(v, amt, "gm", part)
	_say("打废了 %s（还剩 %d 个部件活着，耐久 -%.0f）" % [label, _live_parts(v), lost])


func _vehicle_fix_parts() -> void:
	var v := _cur_vehicle()
	if v == null:
		_say("没有车：先在上面刷一辆，或者骑上去")
		return
	# 按车自己的部件表修，而不是按锈潮的固定名单：真模型 / 四轮车的
	# wheel_* 与 weapon_mount 不在 RustDefs.part_names() 里，旧写法会漏修。
	for p in v.parts.keys():
		v.repair_part(str(p), 1.0e9)
	_say("部件全修好（%d / %d）" % [_live_parts(v), v.parts.size()])


func _live_parts(v: Vehicle) -> int:
	var n := 0
	for k in v.parts:
		if float(v.parts[k]) > 0.0:
			n += 1
	return n


func _teleport_aim() -> void:
	var p := _player.get_aim_point()
	teleport_to(_player, Vector2(p.x, p.z))


## 分区传送：落点走 teleport_to 那条路（贴地 + 连车一起搬），
## 不另写一份，免得大地图右键和这里落地高度不一样。
func _teleport_zone() -> void:
	var zid := _selected_zone(_zone_tp_opt)
	if zid == "":
		_say("分区表是空的")
		return
	var c := ZoneMap.center_of(zid)
	teleport_to(_player, Vector2(c.x, c.z))
	_say("传送到 %s[%s] 中心" % [zid, ZoneMap.layer_name(zid)])


## 把人挪到 (x, z) 的地面上。静态：大地图右键传送走的是同一条路，
## 落地高度和"连车一起搬"这两件事不能各写一份。
static func teleport_to(player: Player, xz: Vector2) -> void:
	if player == null:
		return
	# 联机客户端：位置是服务器权威，本地改完下一帧就被拉回。
	# 只发 XZ，落点高度由服务器按它那边的地形重新打射线。
	var svc := NetService.of(player.get_tree())
	if svc != null and svc.role == NetDefs.Role.CLIENT:
		# BUG.53：登记 seq，让面板实例把「生效 / 拒绝 + 原因」回写到 UI。
		# 旧实现发完 RPC 就 return，服务器拒绝时用户看不到任何提示。
		var seq := svc.request_gm("self.teleport", {"x": xz.x, "z": xz.y})
		if _teleport_seqs.size() > 32:
			_teleport_seqs.clear()
		_teleport_seqs[seq] = {
			"x": xz.x, "z": xz.y, "frame": Engine.get_process_frames(),
		}
		print("[gm] 请求服务器传送到 (%.1f, %.1f) seq=%d" % [xz.x, xz.y, seq])
		return
	var at := Vector3(xz.x, ground_y(player, xz) + 0.05, xz.y)
	# 开着车时只挪人没用：下一帧 apply_seat 就会把人拽回座位，所以连车一起搬
	var v := player.get_vehicle() if player.is_riding() else null
	if v != null:
		v.global_position = at
	player.global_position = at
	print("[gm] 传送到 (%.1f, %.1f, %.1f)" % [at.x, at.y, at.z])


## (x, z) 上方那层地面的高度：从角色头顶 60 m 往下打一条 200 m 的长射线。
## 打不到就当 0——地图外的点、或者烘焙漏掉的洞，落下去也比卡在半空强。
static func ground_y(player: Player, xz: Vector2) -> float:
	var top := player.global_position.y + 60.0
	var space := player.get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(
		Vector3(xz.x, top, xz.y), Vector3(xz.x, top - 200.0, xz.y))
	q.collide_with_bodies = true
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return 0.0
	return (hit["position"] as Vector3).y


func _spawn_loot() -> void:
	var id := LOOT_POOL[randi() % LOOT_POOL.size()] as String
	var data := ItemRegistry.item_by_id(id)
	if data == null:
		_say("战利品池里没有 %s" % id)
		return
	var at := _player.get_aim_point()
	at.y = ground_y(_player, Vector2(at.x, at.z)) + 0.25
	var stack := ItemStack.new(data, mini(randi_range(1, 3) * 10, data.max_stack))
	WorldItem.spawn(stack, at)
	_say("刷了 %s x%d" % [data.display_name, stack.count])


func _clear_drops() -> void:
	var n := 0
	for node in get_tree().get_nodes_in_group(WorldItem.GROUP):
		(node as Node).queue_free()
		n += 1
	_say("清掉了 %d 坨掉落" % n)


func _spawn_target() -> void:
	var world := _player.get_parent()
	if world == null:
		return
	var t := TARGET_SCENE.instantiate() as Shootable
	world.add_child(t)
	t.add_to_group("map_marker")
	t.global_position = _player.get_aim_point()
	_say("靶子已放下")


func _reset_targets() -> void:
	var n := 0
	for t in _targets():
		t.gm_reset()
		n += 1
	_say("复活了 %d 个靶子" % n)


func _kill_targets() -> void:
	var n := 0
	for t in _targets():
		var h := t.get_health_component()
		if h != null:
			h.kill()
			n += 1
	_say("秒了 %d 个靶子" % n)


# ---------------------------------------------------------------- 局内循环


func _raid_advance() -> void:
	var s := _raid()
	if s == null:
		_say("没有局内循环服务在跑")
		return
	var i := _raid_opt.get_selected_id()
	if i < 0 or i >= RaidDefs.PHASES.size():
		return
	if not s.advance_to(RaidDefs.PHASES[i] as String):
		_say("已经在 %s 了" % s.phase_label())
		return
	_say("阶段 → %s｜%s" % [s.phase_label(), s.phase_hint()])


func _raid_dump() -> void:
	var s := _raid()
	_say("没有局内循环服务在跑" if s == null else s.dump())


func _raid_reset() -> void:
	var s := _raid()
	if s == null:
		_say("没有局内循环服务在跑")
		return
	var res := s.reset_round("gm_panel")
	if not bool(res.get("ok", false)):
		_say("本局复位失败：%s" % str(res.get("reason", "")))
		return
	_say("本局已复位：%s（核心已放回主城）" % s.phase_label())


## BUG.56 ｜ 「重置本局」只把核心放回主城，不等于开新一局。
## 真开新局走服务器权威的整局重建：局号递增、seed 换新、世界重建、旧会话失效。
func _raid_new_round() -> void:
	var net := NetService.of(get_tree())
	if net == null or not net.has_method("begin_new_round"):
		_say("联机服务未就绪，开新一局要在服务器权威侧操作")
		return
	# BUG.56：纯客户端本地调 begin_new_round() 必被 not_authority 拒绝，
	# 旧实现让按钮「点了没反应」，用户重进仍是上一局。统一把请求发给
	# 服务器 ServerGm 裁决（request_gm → _srv_gm → execute_client）。
	if net.role == NetDefs.Role.CLIENT:
		if net.multiplayer.multiplayer_peer == null:
			_say("尚未连接服务器，无法开新一局")
			return
		var seq := net.request_gm("raid.new_round", {})
		_gm_pending[seq] = func(ok: bool, reason: String, res: Dictionary) -> void:
			if ok:
				_say("已开新局 #%d seed=%d（服务器重建中）" % [
					int(res.get("round", 0)), int(res.get("seed", 0))])
				return
			_say("开新一局被拒：%s" % _reason_cn(reason,
				str(res.get("ip", "")), str(res.get("message", ""))))
		_say("已提交开新一局请求，等待服务器回执…")
		return
	# 单机 / 监听端本身就是权威，直接裁决。
	var res: Dictionary = net.call("begin_new_round", "gm_panel")
	if not bool(res.get("ok", false)):
		_say("开新一局失败：%s" % str(res.get("reason", "")))
		return
	_say("已开新局 #%d seed=%d（世界重建中）" % [
		int(res.get("round", 0)), int(res.get("seed", 0))])


## 送达即判胜，一局只结算一次 —— 所以按过之后要先用"重置本局"才能再判。
func _raid_deliver(ally: bool) -> void:
	var s := _raid()
	if s == null:
		_say("没有局内循环服务在跑")
		return
	var ok := s.gm_ally_deliver() if ally else s.gm_enemy_deliver()
	if not ok:
		_say("本局已判过（%s 胜），先按重置本局" % FactionDefs.display_name(s.winner))
		return
	_say("%s把核心送回去了：%s 胜利" % [
		"我方 " if ally else "敌方 ", FactionDefs.display_name(s.winner)])


# ---------------------------------------------------------------- 锈蚀敌人


func _rust_spawn() -> void:
	var sp := _spawner()
	if sp == null:
		_say("场上没有补簇生成器（RustField 还没布场）")
		return
	var zid := _selected_zone(_zone_opt)
	if zid == "":
		_say("分区表是空的")
		return
	var ki := _rust_kind_opt.get_selected_id()
	if ki < 0 or ki >= RUST_KINDS.size():
		return
	var kind := RUST_KINDS[ki] as String
	var before := sp.alive_count(zid)
	if sp.spawn_in(zid, kind) == null:
		_say("%s 里刷不出 %s：分区不存在 / 威胁预算不够 / 全场到顶" % [zid, kind])
		return
	_say("%s 刷进 %s｜该区现存 %d" % [kind, zid, before + 1])


func _rust_clear() -> void:
	var sp := _spawner()
	if sp == null:
		_say("场上没有补簇生成器")
		return
	var before := 0
	_ensure_zones()
	for zid in _zone_ids:
		before += sp.alive_count(zid as String)
	sp.clear_field()
	_say("清掉 %d 只补簇单位（威胁账已退）" % before)


func _rust_dump() -> void:
	var f := _field()
	_say("场上没有 RustField" if f == null else f.zone_dump())


# ---------------------------------------------------------------- 锈蚀设施


## 0 = 产出设备，1 = 能源设施，2 = 防御设备。都只修一台：
## 断供判定是"一台不剩"，修回一台就够看到蜂群回来。
func _facility_fix(which: int) -> void:
	var f := _field()
	if f == null:
		_say("场上没有 RustField")
		return
	match which:
		1:
			f.repair_energy_one()
			_say("修好一台能源｜断电=%s" % str(ZoneMap.energy_cut("energy")))
		2:
			f.repair_defense_one()
			_say("修好一台防御设备")
		_:
			f.repair_producer_one()
			_say("修好一台产出设备｜断供=%s" % str(ZoneMap.supply_cut("resource")))


func _core_repair() -> void:
	var c := _core()
	if c == null:
		return
	c.gm_repair()
	_say("核心收回装置（destroyed=%s）" % str(c.destroyed))


func _core_drop() -> void:
	var c := _core()
	if c == null:
		return
	c.gm_drop(_player.global_position)
	_say("核心丢在你脚下（destroyed=%s）" % str(c.destroyed))


func _core() -> RustCore:
	var f := _field()
	if f == null:
		_say("场上没有 RustField")
		return null
	var c := f.core()
	if c == null:
		_say("场上没有核心")
		return null
	return c


# ---------------------------------------------------------------- 天气 / 昼夜


func _weather() -> WeatherService:
	return WeatherService.of(get_tree())


## 画面那一层（天气粒子 + 昼夜打光，S-59 / S-61）。没有就整段跳过，
## 免得在没有表现层的场景里（比如工具场景）开面板就报错。
func _weather_view() -> WeatherView:
	var m := _main_node()
	return (m.get_node_or_null("WeatherView") as WeatherView) if m != null else null


## 时钟开关读服务上的状态：没服务（没进主场景）就退回本地镜像，
## 免得开关一进面板就被刷成灰的（和后勤总开关一个套路）。
func _clock_state() -> bool:
	var s := _weather()
	return s.is_enabled() if s != null else _clock_on


func _weather_force(on: bool) -> void:
	var s := _weather()
	if s == null:
		_say("没有天气服务在跑")
		return
	if not on:
		s.clear_forced_weather()
		_say("天气交回时钟：现在 %s｜%s" % [
			WeatherTuning.weather_label(s.current_weather()), _weather_desc(s)])
		return
	var i := _weather_opt.get_selected_id()
	if i < 0 or i >= WeatherDefs.WEATHER_KEYS.size():
		return
	var key := WeatherDefs.WEATHER_KEYS[i] as String
	s.force_weather(key)
	_say("强制 %s｜%s" % [WeatherTuning.weather_label(key), _weather_desc(s)])


## 当前天气那四个下游系数（S-54 ~ S-58）：改完天气先看它们有没有跟着走。
func _weather_desc(s: WeatherService) -> String:
	var parts: Array[String] = []
	for k in WEATHER_COEFF_KEYS:
		var n := WEATHER_COEFF_NAME.get(k, k) as String
		var c := s.coeff(k, 1.0)
		if k == "weapon_jam":
			parts.append("%s +%.0f%%" % [n, c * 100.0])
		else:
			parts.append("%s ×%.2f" % [n, c])
	return "  ".join(parts)


func _weather_skip(hours: float) -> void:
	var s := _weather()
	if s == null:
		_say("没有天气服务在跑")
		return
	s.advance_hours(hours)
	_say("快进 %.0f 小时 → %.1f h｜%s · %s" % [hours, s.cycle_hours(),
		WeatherTuning.weather_label(s.current_weather()),
		WeatherTuning.label_of(s.current_phase())])


func _storm_step() -> void:
	var s := _weather()
	if s == null:
		_say("没有天气服务在跑")
		return
	var stage := s.advance_storm()
	_say("风暴 %d 阶｜天气 %s" % [stage, WeatherTuning.weather_label(s.current_weather())])


func _storm_reset() -> void:
	var s := _weather()
	if s == null:
		_say("没有天气服务在跑")
		return
	s.set_storm_stage(0)
	_say("风暴散了｜天气 %s" % WeatherTuning.weather_label(s.current_weather()))


## S-53：核心一掉立刻强制 Storm_I。这里手动发一次，不必为了看风暴先去拆核心。
func _storm_core() -> void:
	var s := _weather()
	if s == null:
		_say("没有天气服务在跑")
		return
	s.notify_core_dropped()
	_say("核心掉落 → 风暴 %d 阶｜天气 %s" % [s.storm_stage(),
		WeatherTuning.weather_label(s.current_weather())])


func _weather_dump() -> void:
	var s := _weather()
	if s == null:
		_say("没有天气服务在跑")
		return
	var v := _weather_view()
	_say("%s｜%s%s" % [s.dump(), _weather_desc(s),
		"" if v == null else "｜%s" % v.dump()])


# ---------------------------------------------------------------- 噪音


func _noise_emit() -> void:
	var ni := _noise_opt.get_selected_id()
	if ni < 0 or ni >= NOISE_BEHAVIORS.size():
		return
	var behavior := NOISE_BEHAVIORS[ni] as String
	NoiseBus.emit(behavior, _player.global_position, "gm")
	_say("%s：POI %d 个，累计发声 %d 次" % [
		NOISE_NAME.get(behavior, behavior) as String, NoiseBus.size(),
		NoiseBus.total_emitted()])


func _noise_clear() -> void:
	NoiseBus.clear()
	_say("噪音 POI 已清空（累计发声 %d 次）" % NoiseBus.total_emitted())


# ---------------------------------------------------------------- AID 导航 / 感知

func _aid_debug_node() -> Node:
	var sc := get_tree().current_scene
	return sc.get_node_or_null("AiDebug") if sc != null else null


func _aid_debug_toggle() -> void:
	var d := _aid_debug_node()
	if d == null:
		_say("场景里没有 AiDebug")
		return
	d.call("set_enabled", not bool(d.call("enabled")))
	_say("AID 调试画面：%s" % ("开" if bool(d.call("enabled")) else "关"))


func _aid_nav_sizes(i: int) -> void:
	var d := _aid_debug_node()
	if d == null:
		return
	var sizes: Array[String] = []
	for s in (AID_NAV_SIZES[i] as Array)[1] as Array:
		sizes.append(str(s))
	(d.get("nav_debug") as Node).call("set_sizes", sizes)
	if not bool(d.call("enabled")):
		d.call("set_enabled", true)
	_say("导航网显示：%s" % str((AID_NAV_SIZES[i] as Array)[0]))


func _aid_stats() -> void:
	var svc := NavServiceScript.of()
	var w := AiWorldScript.of()
	_say("导航 %s ｜ AI %s" % [str(svc.call("stats")) if svc != null else "没有 NavService",
		str(w.call("stats")) if w != null else "没有 AiWorld"])


func _aid_spawn_squad() -> void:
	var p := _player.get_aim_point()
	var yaw := rad_to_deg(atan2(_player.global_position.x - p.x, _player.global_position.z - p.z))
	var squad := AiSpawner.spawn_squad(get_tree().current_scene, Vector3(p.x, _player.global_position.y, p.z), 3, 4.0, yaw)
	_say("刷了一队 %d 人（朝向玩家），F9 看状态" % squad.size())


func _aid_spawn_guard() -> void:
	var p := _player.get_aim_point()
	var yaw := rad_to_deg(atan2(_player.global_position.x - p.x, _player.global_position.z - p.z)) + 90.0
	var g := AiSpawner.spawn_one(get_tree().current_scene, AiSpawner._snap(Vector3(p.x, _player.global_position.y, p.z)),
		"EnemyPreset_USEC_Farm", ["m4"], true, yaw, "USEC 哨兵")
	_say("刷了一个哨兵 %s（侧对玩家，驻守扫视）" % g.name)


func _aid_clear() -> void:
	var n := 0
	for s in get_tree().get_nodes_in_group("ai_soldier"):
		s.queue_free()
		n += 1
	_say("清掉 %d 个敌人" % n)


func _aid_light(v: float) -> void:
	var w := AiWorldScript.of()
	if w == null:
		_say("没有 AiWorld")
		return
	w.set("light_override", v)
	w.set("_light_left", 0.0)
	_say("敌人感知光照：%s" % ("强制 %.2f（只测 AI 视距，不改画面昼夜）" % v if v >= 0.0 else "跟随天气"))


func _aid_cycle_difficulty() -> void:
	var w := AiWorldScript.of()
	if w == null:
		return
	var order := ["easy", "normal", "hard"]
	var nxt: String = order[(order.find(str(w.get("difficulty"))) + 1) % order.size()]
	w.set("difficulty", nxt)
	for s in get_tree().get_nodes_in_group("ai_soldier"):
		var aim = s.get("aim")
		if aim != null:
			aim.set("difficulty", float(w.call("difficulty_mult")))
	_say("敌人难度：%s（散布 / 反应 × %.1f）" % [nxt, float(w.call("difficulty_mult"))])


func _aid_blocker(on: bool) -> void:
	var svc := NavServiceScript.of()
	if svc == null:
		_say("没有 NavService")
		return
	if not on:
		svc.call("clear_blocker", "gm_block")
		_say("路障已撤，导航网在线程里重烘")
		return
	var p := _player.get_aim_point()
	svc.call("set_blocker", "gm_block", AABB(Vector3(p.x - 4.0, _player.global_position.y - 1.0, p.z - 1.0), Vector3(8.0, 4.0, 2.0)))
	_say("在准星处放了 8×2 m 的路障，导航网在线程里重烘（不掉帧）")


func _aid_throw() -> void:
	var best: Node3D = null
	var bd := INF
	for s in get_tree().get_nodes_in_group("ai_soldier"):
		var d := (s as Node3D).global_position.distance_to(_player.global_position)
		if d < bd:
			bd = d
			best = s
	if best == null:
		_say("场上没有敌人")
		return
	best.call("request_throw", _player.global_position)
	_say("%s 朝你扔了一颗雷（%.0f m）" % [best.name, bd])


func _aid_export() -> void:
	var w := AiWorldScript.of()
	if w == null:
		return
	var path := str(w.call("export_record"))
	_say("录像已导出：%s" % ProjectSettings.globalize_path(path))


func _aid_replay() -> void:
	var w := AiWorldScript.of()
	var d := _aid_debug_node()
	if w == null or d == null:
		return
	d.call("play_record", w.call("record_snapshot"))
	_say("回放最近 60 s 的状态录像（灰色幽灵）")


# ---------------------------------------------------------------- 列表


func _fill_categories() -> void:
	if _cat_opt == null:
		return
	var cats := ItemDefs.CATEGORY_ORDER.keys()
	cats.sort_custom(func(a: Variant, b: Variant) -> bool:
		return int(ItemDefs.CATEGORY_ORDER[a]) < int(ItemDefs.CATEGORY_ORDER[b]))
	for c in cats:
		_cat_opt.add_item(ItemDefs.category_name(int(c)), int(c))


func _fill_items() -> void:
	if _item_opt == null:
		return
	_item_opt.clear()
	_items.clear()
	var want := _cat_opt.get_selected_id()
	var all := ItemRegistry.items()
	for it in all:
		if it == null or int(it.category) != want:
			continue
		_items.append(it as ItemData)
	_items.sort_custom(func(a: ItemData, b: ItemData) -> bool:
		return a.display_name < b.display_name)
	for i in _items.size():
		_item_opt.add_item(_items[i].display_name, i)


func _selected_item() -> ItemData:
	var idx := _item_opt.get_selected_id() if _item_opt != null else -1
	if idx < 0 or idx >= _items.size():
		return null
	return _items[idx]


# ---------------------------------------------------------------- 每帧


func _process(delta: float) -> void:
	if _player == null:
		return
	if _inf_stamina:
		_attr().stamina.refill()
	_status_clock += delta
	if not visible or _status_clock < 0.2:
		return
	_status_clock = 0.0
	_refresh_status()


func _refresh_status() -> void:
	var a := _attr()
	var w := _weapon()
	var inv := _inv()
	var alive := 0
	for t in _targets():
		if not t.is_dead():
			alive += 1
	var p := _player.global_position
	_status.text = "HP %.0f / %.0f    耐力 %.0f / %.0f    护甲 %.0f / 头盔 %.0f\n" \
		% [a.health.current_health, a.health.max_health(),
			ceilf(a.stamina.current), a.stamina.max_stamina(),
			a.body_armor(), a.head_armor()] \
		+ "负重 %.1f / %.0f kg（%s）    金币 %d\n" \
		% [inv.total_weight(), inv.max_weight(), inv.weight_tier_name(), inv.money] \
		+ "弹药 %d / 备弹 %d    %s · %s\n" \
		% [w.get_ammo(), w.get_reserve(), w.get_weapon_name(), w.get_ammo_name()] \
		+ "坐标 (%.1f, %.1f, %.1f)    FPS %d    时间 %.2fx\n" \
		% [p.x, p.y, p.z, Engine.get_frames_per_second(), Engine.time_scale] \
		+ "掉落 %d    靶子 %d 存活    buff %d" \
		% [get_tree().get_nodes_in_group(WorldItem.GROUP).size(), alive, a.buffs.all().size()]
	_status.text += _weather_status()
	_paint_toggles()
	_paint_options()


## 状态栏最后一行：天气与昼夜。没服务（不在主场景）就整行留空。
func _weather_status() -> String:
	var s := _weather()
	if s == null:
		return ""
	return "\n天气 %s · %s · %.1f h · 降水 %.2f · 风暴 %d 阶%s" % [
		WeatherTuning.weather_label(s.current_weather()),
		WeatherTuning.label_of(s.current_phase()), s.cycle_hours(),
		s.precipitation(), s.storm_stage(),
		"（时钟暂停）" if not s.is_enabled() else "",
	]


# ---------------------------------------------------------------- 取用


func _attr() -> AttributesComponent:
	return _player.get_attributes()


func _inv() -> InventoryComponent:
	return _player.get_inventory()


func _logi() -> LogiService:
	return LogiService.of(get_tree())


## 开关读的是服务上的状态：没有服务（没进主场景）就退回本地镜像，
## 免得开关一进面板就被刷成灰的。
func _logi_state() -> bool:
	var s := _logi()
	return s.is_enabled() if s != null else _logi_on


# ---------------------------------------------------------------- 后勤 v2

func _v2() -> LogiServiceV2:
	return LogiServiceV2.of(get_tree())


## GM 的"当前队伍"：跟着操作者走（单机恒为蓝队）。需求板 / 一键补给 / 传送
## 都只碰这一队的站点，别在调蓝队时把橙队的库存也一起动了。
func _v2_faction() -> String:
	var f := FactionDefs.faction_of(_player) if _player != null else ""
	return f if f != "" else FactionDefs.ALLY


func _v2_state() -> bool:
	var s := _v2()
	return s.auto_enabled() if s != null else _v2_auto_on


## 后方自动底盘产能的倍率旋钮（0.0~2.0）
func _v2_rate(delta: float) -> void:
	var s := _v2()
	if s == null:
		_say("没有后勤 v2 服务在跑")
		return
	s.set_auto_rate(clampf(s.auto_rate() + delta, 0.0, 2.0))
	_say("自动底盘产能倍率 %.2f（需求 30%% 是基准）" % s.auto_rate())


## 挖 ore / cell 要大锤：新物品走运行时现造，面板直接塞背包
func _v2_give_sledge() -> void:
	var pack := LogiItemsV2.pack_of(_player)
	if pack == null:
		_say("背包没捞到")
		return
	var left := VehicleItems.add_to(pack, LogiItemsV2.sledge(), 1)
	_say("大锤已发放（背包里有 %d 把）" % LogiItemsV2.count_item(pack, LogiItemsV2.ID_SLEDGE)
		if left <= 0 else "背包塞不下大锤")


## 一键铺料：给厂区灌满料，省得手动一趟趟搬（自检 / 试玩用）
func _v2_fill() -> void:
	var s := _v2()
	if s == null:
		_say("没有后勤 v2 服务在跑")
		return
	for k in LogiMats.RAW:
		s.gm_fill("refinery_safe", k, LogiMats.cap_of(k))
	for k in LogiMats.MAT:
		s.gm_fill("fac_safe", k, LogiMats.cap_of(k))
	for k in LogiMats.MAT + LogiMats.SUPPLY:
		s.gm_fill("depot_safe", k, LogiMats.cap_of(k))
	_say("厂区已铺满：原料进精炼厂、材料进兵工厂、补给进大库")


## 快进：逐秒推进，和真实 tick 同逻辑（一步跳会跳过队列与再生）
func _v2_mins(minutes: int) -> void:
	var s := _v2()
	if s == null:
		_say("没有后勤 v2 服务在跑")
		return
	for _i in minutes * 60:
		s.tick(1.0)
	_say("快进 %d 分钟：%s" % [minutes, " ".join(LogiDemandV2.board_lines(s, _v2_faction()))])


func _v2_board() -> void:
	var s := _v2()
	if s == null:
		_say("没有后勤 v2 服务在跑")
		return
	_say("兵员补给需求（%s）：%s" % [FactionDefs.display_name(_v2_faction()),
		" ".join(LogiDemandV2.board_lines(s, _v2_faction()))])


## 订单打印（L-14）：queued / running / done / expired 四态可见，归档计总数
func _v2_orders() -> void:
	var s := _v2()
	if s == null:
		_say("没有后勤 v2 服务在跑")
		return
	var lines := s.orders_lines(30)
	for l in lines:
		print("[logi-v2] 订单 %s" % l)
	_say("已打印 %d 行订单" % lines.size())


func _v2_export_log() -> void:
	var s := _v2()
	if s == null:
		_say("没有后勤 v2 服务在跑")
		return
	var path := "user://logi_v2_stock_log.csv"
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		_say("日志导出失败")
		return
	f.store_string(s.export_log_csv())
	f.close()
	_say("存取日志已导出：%s" % ProjectSettings.globalize_path(path))


## 一键补兵员票：按最缺的那个基地自动配一车（卡车 8 箱）并结算
func _v2_haul() -> void:
	var s := _v2()
	if s == null:
		_say("没有后勤 v2 服务在跑")
		return
	var worst := ""
	var low := 1e9
	var bases := LogiDemandV2.base_ids(s, _v2_faction())
	if bases.is_empty():
		bases = LogiDemandV2.base_ids(s)
	for b in bases:
		var shirts := s.stock_of(b, "shirt")
		if shirts < low:
			low = shirts
			worst = b
	if worst == "":
		_say("场上没有前线基地")
		return
	var man := LogiDemandV2.manifest_for(s, worst, 16)
	if man.is_empty():
		_say("%s 兵员补给充足，不用补" % worst)
		return
	var res := LogiDemandV2.apply_manifest(s, man, _player)
	if float(res.get("units", 0.0)) <= 0.0:
		_say("%s 缺货但后方也没货可补" % worst)
		return
	_v2_go(worst)
	_say("送到 %s：%d 箱 / %.0f 单位，结算 %.0f 金币（单号 %d）" % [
		worst, int(res.get("crates", 0)), float(res.get("units", 0.0)),
		float(res.get("coins", 0.0)), int(res.get("order_id", 0))])


# ---- 跑链（配合 logi_v2_play.tscn 专用试炼场，也可在真机里用）：
# 按玩家背包搬运，站点按角色找（不写死 id，换布局表也能用）

## 找第一个符合角色（可选分区）的 v2 站点
func _v2_site_of_role(role: String, zone := "") -> String:
	var s := _v2()
	if s == null:
		return ""
	var mine := _v2_faction()
	var fallback := ""
	for id in s.site_ids():
		if s.role_of(id) != role:
			continue
		if zone != "" and s.zone_of(id) != zone:
			continue
		if fallback == "":
			fallback = id
		if s.faction_of(id) == mine:
			return id
	return fallback


## 站点的世界坐标（找不到返回 null）—— 跑链每步要把人送到目标设施跟前
func _v2_site_pos(site_id: String) -> Variant:
	for n in get_tree().get_nodes_in_group("logi_v2_site"):
		var s := n as Node3D
		if s != null and str(s.get("site_id")) == site_id:
			return s.global_position
	return null


func _v2_go(site_id: String) -> void:
	var p = _v2_site_pos(site_id)
	if p != null and _player != null:
		var at := p as Vector3
		# 落在设施朝玩家那一侧的 4.5 m 处：厂房 / 货架 / 掩体都建在站点中心，
		# 直接传中心点会把人塞进模型里（落点2实拍抓到的）
		var off := Vector2(at.x - _player.global_position.x,
			at.z - _player.global_position.z)
		if off.length() < 0.5:
			off = Vector2(0.0, 5.0)
		off = off.normalized() * 4.5
		teleport_to(_player, Vector2(at.x + off.x, at.z + off.y))


func _v2_reset() -> void:
	var s := _v2()
	if s == null:
		_say("没有后勤 v2 服务在跑")
		return
	s.reset_all()
	if _player != null:
		LogiItemsV2.consume(LogiItemsV2.pack_of(_player), "scrap", 99)
	_say("v2 账本已清零（站点存量 / 队列 / 基地库存重铺），重新从采集开始")


## 面板挂在 Main → GM → Panel 下，所以再往上一层就是主场景根。
## 主场景根是那批"场景里只有一个"的东西的公共入口（RustField / RustCore）。
func _main_node() -> Node:
	var p := get_parent()
	return p.get_parent() if p != null else null


func _field() -> RustField:
	var m := _main_node()
	return (m.get_node_or_null("RustField") as RustField) if m != null else null


func _spawner() -> RustSpawner:
	var f := _field()
	return f.spawner() if f != null else null


func _raid() -> RaidService:
	return RaidService.of(get_tree())


## 分区表是懒加载的（第一次问才读 .tres），所以下拉框用到时才填；
## 换过布局（world / level34 两张表）就重填一次。
func _ensure_zones() -> void:
	var ids := ZoneMap.ids()
	if not _zone_ids.is_empty() and _zone_ids == ids:
		return
	_zone_ids = ids
	_fill_zone_opt(_zone_opt)
	_fill_zone_opt(_zone_tp_opt)


func _fill_zone_opt(opt: OptionButton) -> void:
	if opt == null:
		return
	opt.clear()
	for zid in _zone_ids:
		opt.add_item("%s[%s]" % [zid, ZoneMap.layer_name(zid)], opt.item_count)


func _selected_zone(opt: OptionButton) -> String:
	_ensure_zones()
	if opt == null or _zone_ids.is_empty():
		return ""
	var i := opt.get_selected_id()
	return (_zone_ids[i] as String) if i >= 0 and i < _zone_ids.size() else ""


func _weapon() -> Weapon:
	return _player.get_weapon()


func _targets() -> Array[Shootable]:
	var out: Array[Shootable] = []
	var world := _player.get_parent()
	if world == null:
		return out
	for c in world.get_children():
		var t := c as Shootable
		if t != null:
			out.append(t)
	return out


func _say(text: String) -> void:
	if _notice != null:
		_notice.text = text
	print("[gm] %s" % text)


# ---------------------------------------------------------------- 控件


func _section(parent: Node, title: String) -> VBoxContainer:
	# 外面再包一层：联机客户端要把"标题 + 内容"整块隐藏，只藏内容会留下空标题。
	var wrap := VBoxContainer.new()
	wrap.add_theme_constant_override("separation", 4)
	parent.add_child(wrap)
	wrap.add_child(_label("—— %s ——" % title, 17))
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	wrap.add_child(box)
	if _online_client and WORLD_SECTION_TITLES.has(title):
		wrap.visible = false
	return box


## 一行按钮。用 HFlowContainer 而不是 HBoxContainer：430 px 的列里放 4～5 个
## 长按钮时，HBox 会按最小宽度撑出面板、把右侧文字裁掉；Flow 在边界处自动
## 折到下一行，行内按钮仍按 EXPAND_FILL 均分宽度。
func _row(buttons: Array) -> HFlowContainer:
	var row := HFlowContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("h_separation", 5)
	row.add_theme_constant_override("v_separation", 5)
	for b in buttons:
		var btn := b as Button
		if btn == null:
			continue
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(btn)
	return row


func _button(text: String, cb: Variant = null) -> Button:
	var b := Button.new()
	b.text = text
	b.add_theme_font_size_override("font_size", 14)
	if cb is Callable and (cb as Callable).is_valid():
		b.pressed.connect(cb as Callable)
	return b


## 开关按钮：点一下切换，开启时整颗按钮变绿（底色 + 边框 + 文字）。
## is_on 负责读当前状态，apply 负责把新状态写回目标组件，两边分开，
## 所以别处改了状态（比如重生重置了无敌）时颜色也能跟着变回去。
func _toggle_button(text: String, is_on: Callable, apply: Callable) -> Button:
	var b := _button(text, func() -> void:
		apply.call(not is_on.call())
		_paint_toggles()
	)
	b.toggle_mode = true
	_toggle_btns.append({"btn": b, "on": is_on})
	return b


## 把所有开关按钮刷成当前状态对应的颜色；状态没变的跳过，省得每帧重建样式。
func _paint_toggles() -> void:
	for d in _toggle_btns:
		var b := d["btn"] as Button
		var on := bool((d["on"] as Callable).call())
		if b.has_meta(TOGGLE_ON_META) and bool(b.get_meta(TOGGLE_ON_META)) == on:
			continue
		b.set_meta(TOGGLE_ON_META, on)
		b.set_pressed_no_signal(on)
		_paint_toggle(b, on)


func _paint_toggle(b: Button, on: bool) -> void:
	if not on:
		for key in TOGGLE_STYLE_KEYS:
			b.remove_theme_stylebox_override(key)
		for key in TOGGLE_FONT_KEYS:
			b.remove_theme_color_override(key)
		return
	var sb := StyleBoxFlat.new()
	sb.bg_color = TOGGLE_ON_BG
	sb.border_color = TOGGLE_ON_BORDER
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(3)
	for key in TOGGLE_STYLE_KEYS:
		b.add_theme_stylebox_override(key, sb)
	for key in TOGGLE_FONT_KEYS:
		b.add_theme_color_override(key, TOGGLE_ON_FONT)


## 下拉框里也算"开着的功能"：时间不是 1.00x、绘制不是正常，都标绿。
func _paint_options() -> void:
	_paint_option(_time_opt, not is_equal_approx(Engine.time_scale, 1.0))
	_paint_option(_draw_opt, _draw_opt.get_selected_id() != 0)
	# 强制天气同样标绿：面板关掉之后强制态还挂在服务上，得能一眼看出来
	var wx := _weather()
	if wx != null:
		_paint_option(_weather_opt, wx.forced_weather() != "")


func _paint_option(opt: OptionButton, on: bool) -> void:
	if opt == null:
		return
	for key in TOGGLE_FONT_KEYS:
		if on:
			opt.add_theme_color_override(key, TOGGLE_ON_FONT)
		else:
			opt.remove_theme_color_override(key)


func _label(text: String, size: int) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	return l


# ---------------------------------------------------------------- 教学（TUT）

func _tutorial_mgr() -> TutorialManager:
	var list := get_tree().get_nodes_in_group("tutorial")
	return list[0] as TutorialManager if list.size() > 0 else null


func _fill_tutorial() -> void:
	if _tut_opt == null:
		return
	_tut_opt.clear()
	var mgr := _tutorial_mgr()
	if mgr == null or mgr.table == null:
		_tut_opt.add_item("（教学未加载）")
		return
	for i in mgr.table.count():
		var s := mgr.table.at(i)
		_tut_opt.add_item("%s · %s" % [str(s.get("id", "")), str(s.get("phase", ""))], i)


func _tutorial_jump() -> void:
	var mgr := _tutorial_mgr()
	if mgr == null or mgr.table == null:
		_say("教学未加载（主场景外）")
		return
	var i := _tut_opt.get_selected_id()
	var id := str(mgr.table.at(i).get("id", ""))
	mgr.force_step(id)
	_say("教学跳到 %s" % id)


func _tutorial_skip() -> void:
	var mgr := _tutorial_mgr()
	if mgr == null:
		_say("教学未加载（主场景外）")
		return
	mgr.skip_current()
	_say("已跳过当前教学步骤")


func _tutorial_reset() -> void:
	var mgr := _tutorial_mgr()
	if mgr == null:
		_say("教学未加载（主场景外）")
		return
	mgr.reset_all()
	_say("教学进度已清空，从头重放")
