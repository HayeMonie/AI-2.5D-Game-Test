extends CharacterBody3D
class_name Player
const LogiVersionState := preload("res://games/duckov/scripts/logistics/logi_version_state.gd")
# Twin-stick duck: WASD moves relative to the (fixed) camera, mouse sets facing,
# four-direction walk clips are blended in a BlendSpace2D, Space triggers a dodge roll.
# Left mouse fires the held weapon (Weapon node), R reloads, right mouse aims (ADS),
# 1/2/3 swap weapons; the weapon reads aim / move state from here every frame.
# Model forward is local +Z (gun at +Z, tail at -Z), so yaw = atan2(dir.x, dir.z).

## FEEL（F-01 ~ F-10）的手感数值全部搬到 `data/tuning/feel.tres`，由
## `FeelTuning` 读表 —— 改表即改手感，这里不再留硬编码数字。
## 下面这几个 const 只是为了标注"这条常量走哪张表"，调用点一律读 `FeelTuning`。
const GRAVITY := 24.0
const LIB := "duck"
const ANIM_LIB := "res://games/duckov/anim/duck_anim_lib.tres"
## 本体瞄准点距离阈值：`UpdateAiming`（IL 10620）里 0.6 m 以内不转向准星。
const AIM_FACE_MIN_DIST := 0.6
# This build's texture importer cannot read the .stex it produces, so the duck
# tint map is loaded straight from the PNG and turned into an ImageTexture.
const TINT_PNG := "res://games/duckov/art/character/Player_Duck_Tex_AlbedoTint.png"
## V-28 炮塔：preload 而不是全局类名（同 vehicle_autogun.gd 的理由）
const TurretVisualScript := preload("res://games/duckov/scripts/vehicle/vehicle_turret_visual.gd")
## SYS.12：没有联机服务的纯工具场景，落地后用同一套基础装备发放器。
const RESPAWN_KIT := preload("res://games/duckov/scripts/respawn_kit.gd")
## BUG-224：补给领取界面的唯一入口（跨脚本引用一律 preload，不用 class_name，C1）。
## 契约：static func open_for(player: Node, source: Node) -> void，由 supply-dev 落地。
const SupplyUIX := preload("res://games/duckov/scripts/ui/supply_ui.gd")
## BUG-224：source 为补给点本体 SignalSource，统一在 "signal_source" 组
## （契约见 supply_ui.gd:42 / signal_source.gd:64）。命中判定复用节点自身的
## can_interact() 与 SupplyUIX.is_claimed()，player 侧不臆造距离 / 状态口径。
const SUPPLY_GROUP := &"signal_source"
const StoreFixture := preload("res://games/duckov/scripts/level/shop_search_fixture.gd")
const StoreLayout := preload("res://games/duckov/scripts/level/shop_fixture_layout.gd")
var _store_focus := StoreLayout.new()
var store_explicit_edge := false
const BuildingDoor := preload("res://games/duckov/scripts/level/building_swing_door.gd")
## Optional local HUD geography for isolated scenes that do not contain raid regions.
var zone_hint_provider: Callable
## BUG-226：E 候选的既有优先级序号（越小越靠前）。数组按它升序，未滚动
## （_e_index=0）时与改动前 _e_candidate() 的单值仲裁逐字节等价。
const E_PRIORITY := {
	"closed": 0, "riding": 1, "rescue": 2, "unload": 3,
	"supply": 4, "search": 5, "logi": 6, "pickup": 7, "vehicle": 8,
}
## Duck 模型的脚底原点与骨架前向决定了倒地方向；正角度会把身体压进地形。
const DOWNED_PITCH_DEG := -78.0
const DOWNED_PIVOT_Y := 0.92
## BUG.58：倒地期间唯一放行的真实输入（T 长按）。
const GIVE_UP_ACTION := &"give_up_death"
## GM 自身向开关（联机时由服务器替身执行业务，客户端本地同步一份负责表现）
const GM_GOD := 1
const GM_INF_STAMINA := 1 << 1
const GM_INF_AMMO := 1 << 2
const GM_NO_WEIGHT := 1 << 3
const GM_NO_SURVIVAL := 1 << 4

const TravelerCollision := preload("res://games/duckov/scripts/traveler_collision.gd")

@export var fall_reset_y := -300.0

## 死亡时不落尸体、不剥装备（战斗测试场用）：死后原地满血复活，
## 身上的东西保持原样，方便反复测试同一套配装。主场景保持 false 不变。
var keep_equipment_on_death := false
## 是否开局往背包塞一套载具补给（油桶 / 维修包 / 弹药箱，约 19 kg）。
## 战斗测试场没有载具，关掉省负重 —— 否则开局就背着死重挤占负重档位。
@export var stock_vehicle_supplies := true
## 是否启用倒地窗口。战斗测试场可关掉，保留原来的“立即复活”行为。
@export var downed_enabled := true

@onready var _anim_player: AnimationPlayer = $AnimationPlayer
@onready var _anim_tree: AnimationTree = $AnimationTree
@onready var _weapon: Weapon = $ModelPivot/Weapon
@onready var _duck: Node3D = $ModelPivot/Duck
@onready var _model_pivot: Node3D = $ModelPivot
@onready var _attributes: AttributesComponent = $Attributes
@onready var _inventory: InventoryComponent = $InventoryComponent
@onready var _medical: PlayerMedicalState = $MedicalState
## F-33：五块部位命中盒的挂点（场景里的 `HitBoxRoot`）。
var _hit_box_root: Node3D = null
var _traveler_collision: TravelerCollision

var _aim_point := Vector3.ZERO
var _facing_yaw := 0.0
var _spawn := Vector3.ZERO
## BUG.8：最近一笔伤害来源（HUD 低血 / 持核提示用，不参与结算）
var last_damage_info: Dictionary = {}
## 伤害序号：30 Hz 状态包会连续带同一笔伤害，客户端靠它去重，只弹一次提示。
var _last_damage_seq := 0
var _dodge_time := 0.0
var _gm_flags := 0
var _dodge_cooldown := 0.0
var _dodge_dir := Vector3(0.0, 0.0, 1.0)
var _last_speed := 0.0
var _sprinting := false
## BUG-244：力竭后必须松开 sprint 键且耐力回到 20% 才允许再次起跑，
## 杜绝按住不放时在 20% 阈值附近「跑→空→恢复→跑」抖动。
var _sprint_locked := false
var _noise_timer := 0.0
## 翻滚已经过去的时间（秒）：速度曲线和无敌帧都按它算。
var _dodge_elapsed := 0.0
## 落地硬直（F-05）：> 0 时这一帧不读移动输入。
var _stun_time := 0.0
## 起跳/离地时的最高点，落地时拿它算落差（F-05）。
var _fall_apex := 0.0
var _was_on_floor := true
## 当前脚下地面材质（F-09）：water / mud / snow / default。
var _ground_kind := "default"
## 上一帧统计到的跌落伤害（回归测试读它）。
var _last_fall_damage := 0.0
var _last_fall_stun := 0.0
## 仅手动离车启用；不改变普通徒步F-05规则。
var _vehicle_exit_pending := false
var _vehicle_exit_frames := 0
var _vehicle_exit_fall_speed := 0.0
var _vehicle_exit_carry := Vector3.ZERO
var _vehicle_exit_carry_time := 0.0
var _last_vehicle_impact := 0.0
var _last_vehicle_fall_damage := 0.0
## 相机的水平偏转（弧度），由 main.gd 在开局塞进来。
## WASD 是"相对固定相机"的：机位偏了 30°，W 也得跟着偏 30°，
## 否则屏幕上的"上"和 W 键走的"上"差 30°，走起来一直是拧着的。
var _view_yaw := 0.0
# FBX 自带的那把 MachineGun03（挂在手骨上）。翻滚时它会甩到地面以下，
# 所以和手持武器一样在翻滚期间收起来。
var _model_gun: Node3D = null
## 骑乘态：_vehicle != null 时角色不再自己走路，位置由载具的座位锚点驱动
var _vehicle: Vehicle = null
var _seat_index := -1
var _saved_layer := 0
var _saved_mask := 0
## 搜索（S6）：`_search != null` = 正在摸一个容器 / 尸体；
## `_search_lock` 期间角色定身（只留重力），面板关掉才解锁。
var _search: SearchState = null
## 面板刚收起来之后的开火缓冲（秒）：点格子那一下的左键不许变成一发子弹。
var _ui_fire_grace := 0.0
var _flash_blind_left := 0.0
## 上一帧结束时的"UI 占着鼠标"状态：面板可能在任何地方被关掉
## （Tab / Esc 的按键处理、背包自己收手），不一定落在这一帧的 `_search_tick` 里。
## 跨帧比对才抓得住"面板刚关、左键还按着"这种空档。
var _ui_open_last := false
## 后勤面板（S8）开着时的重画节流：队列进度 / 库存数会自己变，0.5 s 刷一次够了
var _logi_poll := 0.0
var _search_lock := false
## P 键手册打开时的本地输入锁：只锁本机角色，不暂停联机世界。
var _manual_lock := false
var _hp_last := 1.0
## 使用读条（S-09）：吃绷带这类要站定几秒，靠这两个变量跟搜刮那套打断规则对齐。
var _use_was_active := false
var _use_hp_last := 1.0
## 拖行中的尸体（S-12）：按住 drag_body 把它带在身后，松手放下。
var _drag_body: Corpse = null
## 交互提示写在这个 HUD 上（main.gd 塞进来）。
var _hud: ShootingHud = null
## BUG-226：E 候选列表的本地选择游标（滚轮切换）。本机 UI 侧维护，候选数量
## 变化时由 _e_candidates() 钳制范围。联机下由 net_service.gd 把该值附在既有
## _srv_input 输入位的空闲高位上同步给权威替身（不改协议方法表 / 签名，C3）；
## 它始终只是「意图 / 选择」，世界状态只在 NetDefs.simulates(role) 为真侧改（C4）。
var _e_index := 0
## 当前正在执行的队友救助（目标身上的事务负责推进进度）。
var _rescue_target: Player = null
var _rescue_mode: PlayerMedicalState.RescueMode = PlayerMedicalState.RescueMode.HANDS
var _rescue_hp_last := 1.0

# ---------------------------------------------------------------- 联机
## 这个替身在网络里的编号（服务器发的 peer id；单机恒为 1）。0 = 没入网。
var net_id := 0
## 见 `NetDefs.Avatar`：LOCAL 本机操作 / PROXY 服务器上的远端替身 / PUPPET 客户端上的木偶。
## 单机与所有工具场景恒为 LOCAL，行为零变化。
var net_role: int = NetDefs.Avatar.LOCAL
## 输入的**唯一**来源。null = 没有联机服务（工具场景 / 单测），
## 那时下面几个 `_pressed` / `_just` / `_move` 直接读真实 Input，和改动前一模一样。
var _net_input: PlayerNetInput = null
## BUG.58：DOWNED 期间「主动死亡」的长按累计（秒）。权威侧与纯客户端
## 各自累计同一份输入位，但只有权威侧有权把它兑现成 DEAD。
var _give_up_hold := 0.0
## 一次死亡只允许落一次完整事务；复活成 ACTIVE 后才解锁。
var _give_up_fired := false
## 长按不放不能连发第二次死亡：裁决后必须松键再按。
var _give_up_need_release := false
## 木偶标记：别人的替身不写 HUD、不发脚步声 —— 这些是"本机那个人"才有的表现。
var _cosmetic := false
## puppet 的插值目标（`net_apply_state` 塞进来）。
var _net_goal := Vector3.ZERO
var _net_goal_yaw := 0.0
var _net_goal_speed := 0.0
var _net_motion_dir := Vector3.ZERO
var _net_animation_velocity := Vector3.ZERO
var _net_have_goal := false
## NET-06：puppet 插值缓冲 —— 状态包先压 100 ms 再消费，吸掉到达抖动。
## 队列元素 {t, pos, yaw, aim, speed, hp, buttons}，t 是本机收到时刻（毫秒）。
var _net_buf: Array = []
## 诊断：DUCKOV_MOVE_TEST=1 时打印 WASD 的原始输入与旋转后的期望位移
var _move_dbg := OS.has_environment("DUCKOV_MOVE_TEST")


func set_net_input(inp: PlayerNetInput) -> void:
	_net_input = inp


func get_net_input() -> PlayerNetInput:
	return _net_input


## 标记为"别人的替身"：清掉 HUD 引用，免得木偶往本地 HUD 上写提示。
func set_cosmetic(on: bool) -> void:
	_cosmetic = on
	if on:
		_hud = null


## 本进程跑不跑权威模拟。单机 / 内嵌服务器 / 专用服务器为真，纯客户端为假。
## 没有联机服务时恒为真 —— 所有单机工具场景照旧。
func simulates() -> bool:
	return NetService.simulates(get_tree())


## 这个替身管不管**本机 UI**（交互提示 / 设施面板 / 任务日志）。
##
## 单机、主机上的本机位、纯客户端自己的替身都是 LOCAL；服务器上的远端替身
## （PROXY）和别人的木偶（PUPPET）不是。之前面板和提示都挂在 `simulates()`
## 上，纯客户端两样都没有：站在精炼厂 / 商人前不显示"按 E"，按 E 也只把
## 输入位发给服务器，本地一个面板都不开。
func owns_local_ui() -> bool:
	return net_role == NetDefs.Avatar.LOCAL


## 读输入的三个入口。有联机服务就问 `_net_input`（本机键盘 or 网络包），
## 没有就退回真实 `Input`。改动前后单机行为一致全靠这条兜底。
func _pressed(action: StringName) -> bool:
	if _medical_locked():
		return false
	if _net_input != null:
		return _net_input.pressed(action)
	return Input.is_action_pressed(action)


func _just(action: StringName) -> bool:
	if _medical_locked():
		return false
	if _net_input != null:
		return _net_input.just(action)
	return Input.is_action_just_pressed(action)


func _move_vec() -> Vector2:
	if _medical_locked():
		return Vector2.ZERO
	if _net_input != null:
		return _net_input.move
	return NetDefs.poll_move()


func _medical_locked() -> bool:
	# BUG.45：DEAD 与 DOWNED 同为禁动状态；只锁 DOWNED 会让补杀后的客户端
	# 在倒地姿态下恢复开火 / 移动。
	return _medical != null and (_medical.is_downed() or _medical.is_dead())


## 倒地时连 V 的世界 ping 也挡掉。NetHud 在 `_input()` 里处理 V，
## 常规 CanvasLayer 更靠近树底；本节点把 `_input()` 提前到最高优先级，
## 同时过滤这个玩家已注册的全部动作，杜绝"乱按"漏到面板或联机标记。
func _input(event: InputEvent) -> void:
	# 只吞「本机操作的本人」倒地时的真实键盘事件。PUPPET 没有真实输入；
	# 客户端还要把 E / X 上报给服务器，不能让旁观倒地队友的本地进程替它吞掉。
	if net_role != NetDefs.Avatar.LOCAL:
		return
	if PlayerMedicalLock.consume_input(event):
		return
	# BUG.58：主动死亡的长按不是「乱按」，不能在这里被动作位闸门吞掉。
	if event is InputEventKey and event.is_action(GIVE_UP_ACTION):
		return
	if not _medical_locked():
		return
	if event is InputEventKey:
		var key := event as InputEventKey
		if key.pressed and key.keycode == KEY_V:
			get_viewport().set_input_as_handled()
			return
	for action in NetDefs.ACTION_BITS:
		if event.is_action(action as String):
			get_viewport().set_input_as_handled()
			return


## 外部系统（载具管理器）问"这一帧刚按下某个键了吗"。
## 联机下读输入缓冲 —— PROXY 的按键来自网络包，服务器照着重放一遍就是权威结果。
func just_pressed(action: StringName) -> bool:
	return _just(action)


## BUG-226：鼠标滚轮在本机 E 候选列表里循环切换选中项。纯本地输入 ——
## 不进协议、不新增 @rpc、不改方法表（C3），只动本地选择游标 _e_index
## （不改世界状态，C4）。候选不足两项时把滚轮留给改枪台 / 地图缩放。
func _unhandled_input(event: InputEvent) -> void:
	if not owns_local_ui() or _medical_locked():
		return
	if event.is_action_pressed("weapon_sidearm") and not _manual_lock and not UiGuard.fire_blocked():
		_select_weapon_slot(ItemDefs.EquipSlot.PISTOL)
		get_viewport().set_input_as_handled()
		return
	if not (event is InputEventMouseButton):
		return
	var mb := event as InputEventMouseButton
	if not mb.pressed:
		return
	var dir := 0
	if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
		dir = -1
	elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
		dir = 1
	else:
		return
	var n := _e_candidates().size()
	if n <= 1:
		return
	_e_index = wrapi(_e_index + dir, 0, n)
	get_viewport().set_input_as_handled()


## 只读查询「这一帧是否按住某动作」，**不消费 just 上升沿**。
## 外部系统（VehicleManager）做「物理 E 是否同时置位 interact」这类仲裁判断
## 时必须走这里：11/18 线上回归的根因就是它改用 just_pressed("interact")
## 抢先消费了 E 的唯一一次上升沿，导致 player._weapon_tick() 里的
## `_just("interact")` 恒为 false，权威侧与纯客户端两侧都不进交互链。
## 读 held 位不碰 _edge / _pending_just，联机与单机行为一致。
func is_pressed(action: StringName) -> bool:
	return _pressed(action)


# ---------- 网络：状态落地 ----------

## 别人的替身收到一份权威状态：位姿交给插值，血量与按键照收。
## 按键走 `apply_replay`（剥掉会改世界的那几位），所以木偶只播动作，不开搜刮。
func net_apply_state(pos: Vector3, yaw: float, aim: Vector3, speed: float,
		hp: float, buttons: int) -> void:
	if not _net_buf.is_empty():
		var previous: Vector3 = (_net_buf.back() as Dictionary)["pos"]
		var step := pos - previous
		step.y = 0.0
		if step.length_squared() > 25.0 or speed <= 0.01:
			_net_motion_dir = Vector3.ZERO
		elif step.length_squared() > 0.0001:
			_net_motion_dir = step.normalized()
	_net_buf.append({
		"t": Time.get_ticks_msec(),
		"pos": pos, "yaw": yaw, "aim": aim,
		"speed": speed, "hp": hp, "buttons": buttons,
	})
	if _net_buf.size() > 30:
		_net_buf.pop_front()
	_net_goal = pos
	_net_goal_yaw = yaw
	_net_goal_speed = speed
	_net_have_goal = true
	_last_speed = speed
	_aim_point = aim
	if _net_input != null:
		_net_input.apply_replay(Vector2.ZERO, aim, buttons,
			is_downed() or PlayerMedicalLock.is_player_locked(self))
	net_apply_health(hp)


## 血量以服务器为准（`set_health` 不走 `hurt`，所以在客户端也不会被伤害闸门拦掉）。
func net_apply_health(ratio: float) -> void:
	if _attributes == null or _attributes.health == null:
		return
	_attributes.health.set_health(ratio * _attributes.health.max_health())


func body_health_snapshot() -> PackedFloat32Array:
	if _attributes == null or _attributes.health == null or _attributes.health.body_health == null:
		return PackedFloat32Array()
	return _attributes.health.body_health.snapshot()


func net_apply_body_health(values: PackedFloat32Array) -> void:
	if _attributes != null and _attributes.health != null and _attributes.health.body_health != null:
		_attributes.health.body_health.apply_snapshot(values)


## BUG-119：唯一被医疗快照允许调用的完整复活镜像。只有带新 finish_rescue()
## 序号的权威包能到这里；血量 / 倒地标记 / 姿态与状态机一起落地。
func complete_medical_revival(snap: Array) -> bool:
	if _medical == null or not _medical.is_downed() or _attributes == null \
			or _attributes.health == null or snap.size() <= PlayerMedicalState.RESCUE_TOKEN_INDEX:
		return false
	var token := int(snap[PlayerMedicalState.RESCUE_TOKEN_INDEX])
	if not _medical.advance_authoritative_rescue_token(token):
		return false
	_attributes.health.set_downed(false)
	var ratio := RescueTuning.AED_RATIO if snap.size() > 4 \
		and int(snap[4]) == PlayerMedicalState.RescueMode.AED \
		else RescueTuning.REVIVE_RATIO
	_attributes.health.revive(ratio)
	on_revived_pose()
	_medical.begin_player_respawn()
	_medical.reset_after_respawn()
	on_revived_pose()
	return true


## BUG.45：客户端错过 _cli_respawn（丢包 / 晚加入 / 重连）时，新的权威 ACTIVE
## 快照就是唯一复活凭据；走与 net_respawn 同一套血量 / 姿态 / 状态机收口。
func mirror_authoritative_respawn(_snap: Array) -> bool:
	if _medical == null or not _medical.is_dead() or _attributes == null \
			or _attributes.health == null:
		return false
	_attributes.health.set_downed(false)
	_attributes.health.revive(1.0)
	_medical.begin_player_respawn()
	_medical.reset_after_respawn()
	on_revived_pose()
	return true


## 预测校正：软偏差往回拉，硬偏差直接吸附。
func net_correct(pos: Vector3, yaw: float, hard: bool) -> void:
	if hard:
		global_position = pos
	else:
		global_position = global_position.lerp(pos, 0.3)
	_facing_yaw = yaw


func net_respawn(pos: Vector3) -> void:
	global_position = pos
	velocity = Vector3.ZERO
	_net_motion_dir = Vector3.ZERO
	_net_animation_velocity = Vector3.ZERO
	_last_speed = 0.0
	# 完整 respawn 先把状态机收回来，再恢复站立表现；面板关闭 / 重连快照
	# 单独调 on_revived_pose() 不会拿到这个事务闸门。
	if _medical != null:
		_medical.begin_player_respawn()
		_medical.reset_after_respawn()
	# BUG.1：服务器复活裁决落地时，客户端 / 主机替身也要一起把倒地状态收回，
	# 否则位置回来了、血条还停在 0，下一次同步又把人按死。
	if _attributes != null and _attributes.health != null:
		_attributes.health.set_downed(false)
		_attributes.revive()
	on_revived_pose()


## 服务器说"这个人正在搜那样东西"：客户端按落点找回自己世界里对应的节点，
## 打开面板（面板只是看，进度与落账都在服务器那一侧）。
func net_open_search(kind: int, pos: Vector3, view: Array = [], opens := true) -> void:
	if _search != null:
		if (view.size() >= 6 and _search.mirrors_authority and _search.view_session == int(view[0])
				and is_instance_valid(_search.host) and _search.host.global_position.distance_to(pos) < 0.8):
			_search.apply_view_snapshot(view)
		return
	if not opens:
		return
	var host := _find_search_host(kind, pos)
	if host == null:
		# BUG.59：两端撒点清单偶有漂移，回执不能静默丢掉 —— 本机提示用的
		# 就是 SearchState.nearest()，退回同一个目标最稳。
		var near := SearchState.nearest(global_position)
		if near != null:
			host = near.host
	if host == null:
		return
	var s := _search_state_of(host)
	if s == null:
		return
	# 客户端显示权威容器的尺寸、占格和揭示结果，不再从本地点位随机重建。
	if view.size() >= 6:
		s.apply_view_snapshot(view)
	elif not s.begin():
		return
	_search = s
	# 面板关掉要解锁，否则 _search 一直非空，玩家再也按不开第二个容器。
	if not s.closed.is_connected(_end_search):
		s.closed.connect(_end_search, CONNECT_ONE_SHOT)
	_search_lock = true
	if InventoryPanel.current != null:
		InventoryPanel.current.open_search(s)


func net_close_search() -> void:
	# Legacy position-based replies cannot close a newer, ID-bound furniture session.
	if _search == null or _search.host is StoreFixture:
		return
	var s := _search
	_search = null
	_search_lock = false
	s.cancel()
	if s.closed.is_connected(_end_search):
		s.closed.disconnect(_end_search)
	if InventoryPanel.current != null:
		InventoryPanel.current.close_search()


## 目标位置用于找到本地宿主；搜刮面板的格网和内容以权威端发来的视图为准。
func _notify_search_open(s: SearchState, opens := true) -> void:
	# BUG.59：只有权威侧能发这条回执。客户端误调会在 note_search_open 里
	# 被 simulates() 挡掉，但在这里就拦住，链路方向更清楚。
	if not simulates():
		return
	var ns := NetService.of(get_tree())
	if ns == null or net_id == 0 or s == null or s.host == null:
		return
	ns.note_search_open(net_id, 0 if s.host is LootContainer else 1, s.host.global_position, s.view_snapshot(), opens)


func _sync_legacy_search() -> void:
	_notify_search_open(_search, false)

func _release_legacy_search_on_exit() -> void:
	if is_instance_valid(_search) and not _search.host is StoreFixture:
		_search.cancel()


func _notify_search_close() -> void:
	if not simulates():
		return
	var ns := NetService.of(get_tree())
	if ns == null or net_id == 0:
		return
	ns.note_search_close(net_id)


## 按种类 + 落点找搜索目标（0 箱子 / 1 尸体）。不用节点路径：地上的东西是
## 动态生成的，两端的自动名字不一定对得上，位置才是两端一致的那个标识。
func _find_search_host(kind: int, pos: Vector3) -> Node3D:
	var group := LootContainer.GROUP if kind == 0 else "wreck"
	var best: Node3D = null
	var bd := 2.5
	for n in get_tree().get_nodes_in_group(group):
		var h := n as Node3D
		if h == null or not is_instance_valid(h):
			continue
		var d := h.global_position.distance_to(pos)
		if d < bd:
			bd = d
			best = h
	return best


func _search_state_of(host: Node3D) -> SearchState:
	if host == null:
		return null
	if host is LootContainer:
		return (host as LootContainer).search
	if host is Corpse:
		return (host as Corpse).search
	# 其余 SearchState 宿主（锈潮残骸等）：自己带 `search` 字段就直接用
	var own = host.get("search")
	if own is SearchState:
		return own
	# V-38 载具残骸：车身在 "wreck" 组里，回收点是它的子节点 `Salvage`（位置与车身重合）
	var sal := host.get_node_or_null("Salvage")
	if sal != null:
		var ss = sal.get("search")
		if ss is SearchState:
			return ss
	return null


## 木偶不跑移动：位置按权威包的时间轴重放，自己解算物理只会和服务器打架。
##
## 旧写法是"每帧朝最新包 lerp(12/s)"：先压 100 ms 缓冲，再叠一层约 83 ms
## 时间常数的平滑，25 ms 的链路被拉成 250 ms 以上的手感。现在改成标准的
## 快照插值 —— 在 `收到时刻 - INTERP_DELAY` 这个回放点上，取相邻两包线性插值，
## 缓冲只贡献 INTERP_DELAY 一段固定延迟，不再有第二层拖尾。
## 丢包把缓冲吃空时按最后一包的速度外推一小段（MAX_EXTRAPOLATE），追上来的
## 权威包再把它拉回去，比原地停住自然。
func _puppet_tick(delta: float) -> void:
	_net_animation_velocity = Vector3.ZERO
	if _vehicle != null:
		_riding_tick(delta)
		return
	if not _net_have_goal:
		return
	var render_ms := Time.get_ticks_msec() - int(NetDefs.INTERP_DELAY * 1000.0)
	while _net_buf.size() >= 2 and int((_net_buf[1] as Dictionary).get("t", 0)) <= render_ms:
		_net_buf.pop_front()
	var pos := _net_goal
	var yaw := _net_goal_yaw
	var speed := _net_goal_speed
	var motion_dir := _net_motion_dir
	var motion_valid := false
	if _net_buf.size() >= 2:
		var a := _net_buf[0] as Dictionary
		var b := _net_buf[1] as Dictionary
		var ta := int(a.get("t", render_ms))
		var tb := int(b.get("t", render_ms))
		var k := clampf(float(render_ms - ta) / maxf(float(tb - ta), 1.0), 0.0, 1.0)
		var pa := a.get("pos", pos) as Vector3
		var pb := b.get("pos", pos) as Vector3
		# 复活 / 传送：两包跨度远超一个身位就是瞬移，别在地图上拉出一条线
		motion_valid = pa.distance_squared_to(pb) <= 25.0
		pos = pa.lerp(pb, k) if motion_valid else pb
		var step := Vector3(pb.x - pa.x, 0.0, pb.z - pa.z)
		if step.length_squared() > 0.0001:
			motion_dir = step.normalized()
		yaw = _puppet_lerp_yaw(float(a.get("yaw", yaw)), float(b.get("yaw", yaw)), k)
		speed = lerpf(float(a.get("speed", speed)), float(b.get("speed", speed)), k)
		_apply_puppet_latest(b)
	elif _net_buf.size() == 1:
		var s := _net_buf[0] as Dictionary
		var age := clampf(float(render_ms - int(s.get("t", render_ms))) / 1000.0,
			0.0, NetDefs.MAX_EXTRAPOLATE)
		motion_valid = age < NetDefs.MAX_EXTRAPOLATE
		var spd := float(s.get("speed", 0.0))
		var y := float(s.get("yaw", yaw))
		# 模型前向是本地 +Z（见文件头），外推跟着这个方向走
		pos = (s.get("pos", pos) as Vector3) + Vector3(sin(y), 0.0, cos(y)) * spd * age
		yaw = y
		speed = spd
		_apply_puppet_latest(s)
	_net_goal = pos
	_net_goal_yaw = yaw
	_net_goal_speed = speed
	global_position = pos
	_facing_yaw = yaw
	_model_pivot.rotation.y = _facing_yaw
	velocity = Vector3.ZERO
	if motion_valid and speed > 0.01:
		if motion_dir.is_zero_approx():
			motion_dir = Vector3(sin(yaw), 0.0, cos(yaw))
		_net_animation_velocity = motion_dir * speed
	_last_speed = speed
	_update_anim()


## 木偶最新一帧只负责动作与血量：位置已经在时间轴上插值过了。
func _apply_puppet_latest(s: Dictionary) -> void:
	if _net_input != null:
		_net_input.apply_replay(Vector2.ZERO, s.get("aim", Vector3.ZERO),
			int(s.get("buttons", 0)),
			is_downed() or PlayerMedicalLock.is_player_locked(self))
	net_apply_health(float(s.get("hp", 1.0)))


## 朝向按最短弧插值，避免 ±180° 处抽一帧。
static func _puppet_lerp_yaw(a: float, b: float, k: float) -> float:
	return a + wrapf(b - a, -PI, PI) * k


## 载具系统的"背包"入口：优先 InventoryComponent 的背包。
## 油桶 / 维修包 / 弹药箱开局塞进真背包里，后备箱存取和补给都走它。
func get_pack() -> Inventory:
	return VehicleItems.pack_of(self)


## 当前血量比例（HUD 与搜索面板的状态条读它）。
func health_ratio() -> float:
	if _attributes == null or _attributes.health == null:
		return 1.0
	return _attributes.health.health_ratio()


## 死了没有。AI 索敌、联机状态包、复活排期都要问一句，
## 所以对外只留这一个入口，内部一律读 HealthComponent。
func is_dead() -> bool:
	# BUG.45：倒地时 set_downed(true) 把 HealthComponent.is_dead 清成 false，
	# 而补杀伤害只走 hurt_taken 不再发 died；只问血量会漏判 DEAD，主机
	# _tick_respawn() 的 p.is_dead() 因此永远为 false，复活裁决不落地。
	if _medical != null and _medical.is_dead():
		return true
	if _attributes == null or _attributes.health == null:
		return false
	return _attributes.health.is_dead


## main.gd 把 HUD 塞进来，交互提示（"按 E 搜索 …"）写在那上面。
func set_hud(hud: ShootingHud) -> void:
	_hud = hud


## 弹丸只在目标真的吃到伤害后回报射手；靶子与野外敌人共用这一条反馈。
func on_attack_hit(info: DamageInfo, killed := false) -> void:
	if _cosmetic or info == null:
		return
	if _hud != null and is_instance_valid(_hud):
		_hud.on_hit_landed(info.final_damage, info.crit > 0, info.hit_head)
		if killed:
			_hud.on_kill_landed()
	Sfx.play_hit_confirm(info.hit_head, killed, info.blunt_damage > 0.0)


func apply_flash(duration: float) -> void:
	_flash_blind_left = maxf(_flash_blind_left, duration)
	if not _cosmetic and _hud != null and is_instance_valid(_hud):
		_hud.on_flash(duration)


func get_medical_state() -> PlayerMedicalState:
	return _medical


func is_downed() -> bool:
	return _medical != null and _medical.is_downed()


## P 键手册的本地输入锁。联机只锁自己，不暂停服务器；单机由 TutorialManager
## 负责暂停 SceneTree。
func set_manual_lock(on: bool) -> void:
	_manual_lock = on
	if not on:
		return
	_sprinting = false
	if _weapon != null:
		_weapon.set_ads(false)
		_weapon.cancel_burst()
	if _vehicle != null and _vehicle.has_method("set_gripped"):
		_vehicle.set_gripped(false)
	if _attributes != null:
		_attributes.running = false
		_attributes.dodging = false


func is_manual_locked() -> bool:
	return _manual_lock


func is_rescuing() -> bool:
	return _rescue_target != null and is_instance_valid(_rescue_target) \
		and _rescue_target.is_downed()


func get_rescue_target() -> Player:
	return _rescue_target if is_rescuing() else null


func get_rescue_mode() -> PlayerMedicalState.RescueMode:
	return _rescue_mode


func get_medical_snapshot() -> Array:
	return [] if _medical == null else _medical.snapshot()


## `authority` 由 NetService 的 `_cli_states(..., true)` 指定；普通调用 /
## 伪造包不能让 DOWNED 直接变成 ACTIVE。
func net_apply_medical(snap: Array, authority := false) -> void:
	if _medical == null:
		return
	var was_final_dead := _medical.is_dead()
	_medical.apply_snapshot(snap, authority)
	if _attributes != null and _attributes.health != null:
		if _medical.is_downed():
			_attributes.health.set_downed(true)
		elif _medical.is_dead():
			# BUG.45：客户端没有 hurt / died 结算，必须显式收口死亡真值；
			# 否则 downed=false + is_dead=false，输入锁与物理全部放行。
			_mark_health_final_dead()
		else:
			_attributes.health.set_downed(false)
	if _medical.is_dead() and not was_final_dead:
		_mirror_final_death()


## BUG.45：把「倒地窗口」正式收敛成死亡真值，不 emit died（避免重复落尸）。
## 权威侧在 _finalize_death() 调一次，客户端镜像 DEAD 快照时调一次。
func _mark_health_final_dead() -> void:
	if _attributes == null or _attributes.health == null:
		return
	var h := _attributes.health
	h.downed = false
	h.set_health(0.0)
	h.is_dead = true


## BUG.45：客户端只镜像权威 DEAD 的表现，不落尸、不排复活（那是主机的事）。
func _mirror_final_death() -> void:
	_cancel_rescue("self_dead")
	if _weapon != null:
		_weapon.cancel_burst()
		_weapon.set_ads(false)
		_weapon.visible = false
	_set_downed_pose(true)
	if _hud != null:
		_hud.set_prompt(ShootingHud.DEAD_PROMPT)


## 倒地开始：停掉所有会改世界 / 需要站定的动作，退出载具并切俯卧姿态。
func on_downed_started() -> void:
	_cancel_rescue("self_downed")
	if _vehicle != null:
		_vehicle.exit(self)
	_stop_drag()
	_logi_stop_harvest()
	if _search != null:
		_cancel_search()
	if _inventory != null:
		_inventory.cancel_use()
	# 远端队友倒地只切他的表现，不能替本地玩家把正在看的背包 / 地图收掉。
	if owns_local_ui():
		PlayerMedicalLock.close_standing_panels()
	_end_dodge(_dodge_time > 0.0)
	if _weapon != null:
		_weapon.cancel_burst()
		_weapon.set_ads(false)
		_weapon.visible = false
	_set_downed_pose(true)
	if _hud != null:
		_hud.set_prompt(ShootingHud.DOWNED_PROMPT)


func on_revived_pose() -> void:
	# 单独调姿态不能把 DOWNED / DEAD 写成可行动；只有整体状态一致时才收起。
	# BUG.45：补杀后 DEAD 窗口里姿态必须保持，避免「站起来的尸体」。
	if _medical != null and (_medical.is_downed() or _medical.is_dead()):
		_set_downed_pose(true)
		return
	if _weapon != null:
		_weapon.visible = true
	_set_downed_pose(false)


func _set_downed_pose(on: bool) -> void:
	if _model_pivot == null:
		return
	# Duck 的导入原点与骨架朝向跟 `ModelPivot` 不同：x 正向旋转会把整个身体
	# 甩到地面以下。倒地方向取 -78°，并把模型抬回地面高度，保留仰卧姿态。
	# 实测该偏移后头、躯干、双翼与脚都可见，且不嵌入地形。
	_model_pivot.rotation.x = deg_to_rad(DOWNED_PITCH_DEG) if on else 0.0
	_model_pivot.position.y = DOWNED_PIVOT_Y if on else 0.0
	if _traveler_collision != null:
		_traveler_collision.sync_pose()
	if _model_gun != null:
		_model_gun.visible = not on


func has_aed() -> bool:
	var data := ItemRegistry.item_by_id("med_aed")
	if data == null or _inventory == null or _inventory.backpack == null:
		return false
	return _inventory.backpack.first_index_of(data) >= 0


## 只在救助成功的那一刻扣 1 台。读条中断时一台都不动。
func consume_aed() -> bool:
	if not has_aed():
		return false
	var data := ItemRegistry.item_by_id("med_aed")
	var index := _inventory.backpack.first_index_of(data)
	var stack := _inventory.backpack.get_stack(index)
	if stack == null or stack.is_empty():
		return false
	_inventory.backpack.take_from(index, maxi(data.use_cost, 1))
	_inventory.changed.emit()
	_inventory.notice.emit("使用除颤仪")
	return true


## 按 E / X 发起救助。目标身上只保留一个救助事务。
func try_rescue(target: Player, mode: PlayerMedicalState.RescueMode) -> bool:
	if not simulates() or is_downed() or target == null or not is_instance_valid(target):
		return false
	if target == self or not target.is_downed():
		return false
	if is_rescuing():
		if _inventory != null:
			_inventory.notice.emit("正在救助 %s" % _target_name(_rescue_target))
		return true
	if target.global_position.distance_to(global_position) > RescueTuning.REVIVE_RANGE + 0.001:
		return false
	var result := target.get_medical_state().begin_rescue(self, mode)
	if not bool(result.get("ok", false)):
		if _inventory != null:
			_inventory.notice.emit(str(result.get("why", "无法救助")))
		return true
	_rescue_target = target
	_rescue_mode = mode
	_rescue_hp_last = health_ratio()
	if _inventory != null:
		_inventory.notice.emit(("正在使用除颤仪救助 %s" if mode == PlayerMedicalState.RescueMode.AED
			else "正在扶起 %s") % _target_name(target))
	return true


func _cancel_rescue(reason := "") -> void:
	if _rescue_target == null:
		return
	var target := _rescue_target
	if is_instance_valid(target):
		var med := target.get_medical_state()
		if med != null:
			med.cancel_rescue(self, reason)
	# 正常取消会经由目标的 `on_rescue_cancelled` 同步清空；目标已经离开倒地态
	# 或事务已结束时回调不会来，这里兜底清空并说明原因。
	if _rescue_target == target:
		_rescue_target = null
		_notice_rescue_interrupted(reason)


func _rescue_tick(delta: float) -> void:
	if _rescue_target == null:
		return
	if not is_instance_valid(_rescue_target):
		_rescue_target = null
		return
	if not _rescue_target.is_downed() or is_downed():
		_cancel_rescue("rescuer_down" if is_downed() else "target_recovered")
		return
	if _rescue_interrupted():
		_cancel_rescue("interrupted")
		return
	_rescue_target.get_medical_state().tick_rescue(self, delta)


func _rescue_interrupted() -> bool:
	if _rescue_target == null:
		return true
	if _rescue_target.global_position.distance_to(global_position) \
			> RescueTuning.REVIVE_BREAK_RANGE:
		return true
	if _move_vec().length() > 0.2:
		return true
	if _just("fire") or _just("dodge"):
		return true
	var hp := health_ratio()
	var hurt := hp < _rescue_hp_last - 0.001
	_rescue_hp_last = hp
	return hurt


func on_rescue_cancelled(target: Player, reason: String) -> void:
	if _rescue_target != target:
		return
	_rescue_target = null
	_notice_rescue_interrupted(reason)


func _notice_rescue_interrupted(reason: String) -> void:
	if _inventory != null:
		var why: String = str({
			"target_hit": "目标受伤，救助中断",
			"out_of_range": "离目标太远，救助中断",
			"rescuer_down": "施救者倒地，救助中断",
			"aed_missing": "除颤仪不见了",
			"self_downed": "施救者倒地，救助中断",
			"target_recovered": "目标已结束倒地，救助停止",
			"interrupted": "移动或受伤，救助中断",
		}.get(reason, "救助中断"))
		_inventory.notice.emit(str(why))


func on_rescue_completed(target: Player, mode: PlayerMedicalState.RescueMode) -> void:
	if _rescue_target == target:
		_rescue_target = null
	var score_id := net_id if net_id > 0 else -1
	EconomyService.score("revive", 1.0, score_id)
	var ns := NetService.of(get_tree())
	if ns != null:
		ns.note_event(NetDefs.WorldEvent.REVIVE,
			[maxi(net_id, 0), maxi(target.net_id, 0), int(mode)])
	if _inventory != null:
		_inventory.notice.emit("已%s %s" % [
			"用电击救起" if mode == PlayerMedicalState.RescueMode.AED else "扶起",
			_target_name(target)])


func revive_from_downed(ratio: float, mode: PlayerMedicalState.RescueMode,
		rescuer: Player) -> void:
	if _attributes == null or _attributes.health == null:
		return
	_attributes.health.set_downed(false)
	_attributes.health.revive(ratio)
	if mode == PlayerMedicalState.RescueMode.AED and _attributes.buffs != null:
		var aed := ItemRegistry.item_by_id("med_aed")
		if aed != null:
			for buff_id in aed.remove_buff_ids:
				_attributes.buffs.remove_by_id(int(buff_id))
	if _medical != null:
		_medical.reset_after_respawn()
	on_revived_pose()
	if rescuer != null and is_instance_valid(rescuer):
		rescuer.on_rescue_completed(self, mode)


func _target_name(target: Player) -> String:
	if target == null or not is_instance_valid(target):
		return "队友"
	if target.net_id > 0:
		return NetSession.player_name(target.net_id)
	return "队友"


## BUG.62 r2（附 A）：权威卸货结果回执的惰性绑定标记。NetService 可能晚于
## player 进组，_process 每帧试绑一次，绑上即停。
var _unload_ev_bound := false


## 复用既有 note_event / _cli_events 事件通道（不新增 @rpc，C3）：纯客户端
## 收权威卸货结果，按 net_id 过滤后给 HUD 可读文案。
func _bind_unload_events() -> void:
	if _unload_ev_bound:
		return
	var ns := NetService.of(get_tree())
	if ns == null:
		return
	if not ns.event_received.is_connected(_on_unload_event):
		ns.event_received.connect(_on_unload_event)
	_unload_ev_bound = true


## 主机本机位 / 单机（simulates() 为真）由 _try_logi() 即时 notice 覆盖，
## 这里跳过，避免双重提示、也不给本机加一跳 RPC 延迟（附 A 要求）。
func _on_unload_event(kind: int, args: Array) -> void:
	if kind != NetDefs.WorldEvent.UNLOAD_DONE or args.size() < 4:
		return
	if simulates() or int(args[0]) != net_id:
		return
	if _inventory == null:
		return
	if int(args[1]) > 0:
		_inventory.notice.emit("卸货成功 %d 份货物 · 金币 +%d" % [int(args[2]), int(args[3])])
	else:
		_inventory.notice.emit("卸货失败 · 身上没有货物可卸")


func _ready() -> void:
	RescueTuning.boot()
	# 倒地闸门要早于 NetHud / HUD / 面板的 `_input()`；输入事件默认从树底
	# 往根传，把优先级调到很小让本地 Player 先看到事件并将其消费。
	set_process_priority(-1000)
	set_physics_process_priority(-1000)
	_spawn = global_position
	floor_max_angle = deg_to_rad(50.0)
	floor_snap_length = 0.05
	_build_hit_boxes()
	_bind_attributes()
	if _attributes != null and _attributes.health != null:
		_attributes.health.enable_body_health()
	if not _anim_player.has_animation_library(LIB):
		_anim_player.add_animation_library(LIB, load(ANIM_LIB) as AnimationLibrary)
	_build_anim_tree()
	_anim_tree.anim_player = _anim_tree.get_path_to(_anim_player)
	_anim_tree.active = true
	_hide_fake_ao(_duck)
	_apply_tint_map(_duck)
	_model_gun = _find_model_gun(_duck)
	# BUG.38：FBX 里自带一把 MachineGun03。真正的手持武器由 `Weapon` 节点
	# 按装备槽渲染；这把模型枪若继续显示，任何配装都会多出一把枪。
	# 保留节点只做隐藏，后续翻滚 / 骑乘 / 复活的状态切换不再把它放出来。
	if _model_gun != null:
		_model_gun.visible = false
		_model_gun = null
	if _inventory != null and _weapon != null:
		_weapon.set_inventory(_inventory)
	_stock_vehicle_supplies()


## ---------------------------------------------------------------- F-33 部位命中盒

## 移动胶囊与模型共轴；动画、持枪修正完成后才更新用于命中的几何体。
func _build_hit_boxes() -> void:
	_hit_box_root = get_node("HitBoxRoot") as Node3D
	_traveler_collision = TravelerCollision.new()
	_traveler_collision.setup(self, _hit_box_root, _duck, _model_pivot, _weapon)
	$PalworldPoCVisual.pose_evaluated.connect(_traveler_collision.sync_pose)


## 射手自己的部位盒 RID。Bullet / Weapon._swing / NetService 的射线都用它
## 排除自伤：枪口就贴在自己胸口那块盒子里，不排除会一开枪先打中自己。
func hit_box_rids() -> Array[RID]:
	var out: Array[RID] = []
	if _hit_box_root == null or not is_instance_valid(_hit_box_root):
		return out
	for c in _hit_box_root.get_children():
		if c is CollisionObject3D:
			out.append((c as CollisionObject3D).get_rid())
	return out


## 开局往背包里塞一套载具补给品（油桶 / 维修包 / 弹药箱），
## 这样后备箱和 G 补给在局内立刻就能试。
func _stock_vehicle_supplies() -> void:
	if not stock_vehicle_supplies:
		return
	var pack := get_pack()
	if pack == null:
		return
	VehicleItems.add_to(pack, VehicleItems.jerrycan(), 2)
	VehicleItems.add_to(pack, VehicleItems.repair_kit(), 1)
	VehicleItems.add_to(pack, VehicleItems.ammo_box(), 1)


## 属性 / 背包组件接起来：背包一变就把负重和护甲推给属性表，
## 玩家这边只管读"现在能跑多快"。
func _bind_attributes() -> void:
	if _inventory != null:
		_inventory.attributes = _attributes
		_inventory.bind_damage_signals()
		_inventory.changed.connect(func() -> void:
			if _attributes == null:
				return
			# 只推"现在背了多少"，上限不要回填：背包加成已经作为修饰器进了属性表，
			# 回填会把 45 + 背包加成 又写成新的基准值，每变一次就涨一次。
			_attributes.set_load(_inventory.total_weight()))
		_inventory.equipment.changed.connect(func() -> void:
			if _attributes != null:
				_attributes.sync_equipment(_inventory.equipment))
	if _attributes != null:
		_attributes.died.connect(_on_died)
		_attributes.hurt.connect(_on_hurt)
		if _inventory != null:
			_attributes.sync_equipment(_inventory.equipment)
			_attributes.set_load(_inventory.total_weight())
	if _medical != null:
		_medical.final_death_requested.connect(_finalize_death)


func _on_died(_info: DamageInfo) -> void:
	# 只有权威侧结算死亡：客户端的血条是服务器广播下来的，本地再落一次尸体
	# 就等于"两个人各死一次、掉两份装备"。
	if not simulates():
		return
	if downed_enabled and _medical != null and _attributes != null \
			and _attributes.health != null:
		if _medical.is_downed():
			_finalize_death(_info)
			return
		_attributes.health.set_downed(true)
		_medical.enter_downed()
		return
	_finalize_death(_info)


## 倒计时结束 / 倒地状态被再次判死：这里才是原来的尸体与回出生点流程。
func _finalize_death(_info: DamageInfo = null) -> void:
	if not simulates():
		return
	# BUG.45：倒地期间 HealthComponent.is_dead 已被 set_downed(true) 清成 false，
	# 补杀 / 倒计时归零只 emit hurt_taken，不再发 died。不在这里补写死亡真值，
	# 主机 _tick_respawn() 的 p.is_dead() 恒为 false，复活裁决永远不落地。
	if _medical != null:
		_medical.converge_to_dead()
	_mark_health_final_dead()
	var vehicle_exit_death := _vehicle_exit_pending
	_vehicle_exit_pending = false
	_vehicle_exit_carry_time = 0.0
	# 死亡 = 地上多一具会被啃食者拆的尸体（S5 · 上游 §5-①）。
	# 背包与装备槽的东西留在尸体上（可搜回），然后满血回出生点。
	_stop_drag()
	# 测试场口径：装备留在身上直接复活，不落尸体（S5 的尸体流程照常可由
	# GM 面板的"死亡掉落"开关打开来单独测）。
	if not keep_equipment_on_death:
		_drop_corpse()
	var death_ns := NetService.of(get_tree())
	# 单机也会走 NetService 的 1 号替身（net_id=1），但没有 multiplayer peer，
	# `note_died()` 不会排复活。只有真的联机权威侧才把裁决交给主机。
	if death_ns != null and net_id != 0 and death_ns.role != NetDefs.Role.OFFLINE \
			and death_ns.multiplayer.multiplayer_peer is ENetMultiplayerPeer:
		death_ns.note_died(net_id)
		death_ns.note_search_close(net_id)
		# BUG.1：联机复活由主机 `_tick_respawn()` 裁决并广播。这里再本地
		# 挑一次最近基地，会在延迟窗口里先落到敌方 / 任意阵营基地，
		# 等主机包到了又被拉走，表现就是“橙队死在蓝队复活点”。
		return
	var pos := _offline_respawn_position()
	_finish_respawn_at(pos, vehicle_exit_death)
	# SYS.12：单机主场景在落尸 / 剥装备、复活落地后走权威发放；纯工具场景
	# 没有服务时走同一个发放器。联机由 `_tick_respawn()` 落地时写账。
	if death_ns != null and death_ns.has_method("grant_respawn_kit_on_death"):
		death_ns.call("grant_respawn_kit_on_death", self)
	elif _inventory != null:
		RESPAWN_KIT.issue(_inventory, 1)


## 单机 / 工具场景的复活点选择，保持原有安全区与前线基地优先级。
func _offline_respawn_position() -> Vector3:
	var respawn_pos := _spawn
	var svc := LogiServiceV2.of(get_tree())
	if svc != null:
		var team := FactionDefs.faction_of(self)
		if team == "":
			team = FactionDefs.ALLY
		var candidates := svc.respawn_candidates(global_position, team)
		print("[respawn] 玩家=%s 阵营=%s 死亡点=(%.1f,%.1f,%.1f) 候选=%s" % [
			name, FactionDefs.display_name(team), global_position.x,
			global_position.y, global_position.z, str(candidates)])
		var rid := svc.nearest_respawn_site(global_position, team)
		if rid != "":
			var r := svc.respawn_at(rid, team)
			var p := svc.respawn_position(rid)
			if bool(r.get("ok", false)) and p != Vector3.INF:
				respawn_pos = p
				print("[respawn] 玩家=%s 选点=%s 阵营=%s 结果=%s 坐标=%s" % [
					name, rid, FactionDefs.display_name(team), str(r), str(p)])
			elif _inventory != null:
				_inventory.notice.emit(str(r.get("why", "重生失败；回安全区")))
		else:
			print("[respawn] 玩家=%s 无己方可用基地，回本阵营出生点" % name)
	if svc != null and respawn_pos == _spawn:
		var home := FactionDefs.safe_circle(FactionDefs.faction_of(self))
		if not home.is_empty():
			respawn_pos = Vector3(float(home.get("x", _spawn.x)), _spawn.y,
				float(home.get("z", _spawn.z)))
	return respawn_pos


func _finish_respawn_at(respawn_pos: Vector3, vehicle_exit_death := false) -> void:
	global_position = respawn_pos
	if vehicle_exit_death:
		_fall_apex = respawn_pos.y
		_was_on_floor = true
	velocity = Vector3.ZERO
	_last_speed = 0.0
	_end_dodge(_dodge_time > 0.0)
	if _attributes != null:
		_attributes.health.set_downed(false)
		_attributes.revive()
	if _medical != null:
		_medical.begin_player_respawn()
		_medical.reset_after_respawn()
	on_revived_pose()


func _on_hurt(info: DamageInfo) -> void:
	# BUG.8：记一笔伤害来源，HUD 在持核 / 低血时显示。
	# 只记录已结算的 final_damage，避免把 0 伤害的阵营豁免也刷成红屏。
	var src := "环境 / 未知"
	if info != null and info.from_character != null \
			and is_instance_valid(info.from_character):
		var raw_name := str(info.from_character.name)
		var f := FactionDefs.faction_of(info.from_character)
		src = ("%s（%s）" % [_friendly_source_name(raw_name),
			FactionDefs.display_name(f)]) if f != "" else _friendly_source_name(raw_name)
	_last_damage_seq += 1
	last_damage_info = {
		"source": src,
		"amount": float(info.final_damage) if info != null else 0.0,
		"type": int(info.damage_type) if info != null else 0,
		"at": Time.get_ticks_msec() * 0.001,
		"seq": _last_damage_seq,
	}
	if _medical != null and _medical.is_downed():
		_medical.note_damage(info)


## 伤害来源「纯展示层」改名：内部实体节点名形如 swarm_resource11
## （rust_spawner.gd:120 的 "%s_%s%d" = kind_zone_id序号），玩家看不懂。
## 按前缀翻成中文实体名；未登记的前缀原样返回。只影响 _on_hurt 里的 src 文案，
## 不写回 last_damage_info 的结算数据，也不碰任何 damage_trace / 审计日志。
static func _friendly_source_name(raw: String) -> String:
	var n := raw.to_lower()
	if n.begins_with("swarm"):
		return "地面蜂群"
	if n.begins_with("gnawer"):
		return "啃食者"
	if n.begins_with("butcher"):
		return "屠夫"
	if n.begins_with("husk"):
		return "蚀壳者"
	if n.begins_with("turret") or n.begins_with("机炮"):
		return "自动机炮"
	return raw


## 权威侧：状态包第 11 项。只带 2.5 s 内的那一笔，过期就不再重复下发。
## 旧客户端忽略多余项；旧服务器不带这一项时新客户端也不读，双向兼容。
func damage_notice() -> Dictionary:
	if last_damage_info.is_empty():
		return {}
	if Time.get_ticks_msec() * 0.001 - float(last_damage_info.get("at", 0.0)) > 2.5:
		return {}
	return last_damage_info.duplicate()


## 客户端：受害者也拿到「谁打了我、打了几滴」。
## 联机下 hurt() 被权威闸拦掉，_on_hurt 不会跑，所以以前这里永远是空的：
## 血条掉了却没有任何来源 / 飘字 / 特效 —— 这正是「莫名其妙掉血」的观感来源。
func net_apply_damage_notice(pkt: Dictionary) -> void:
	if pkt.is_empty():
		return
	var seq := int(pkt.get("seq", 0))
	if seq == 0 or seq == _last_damage_seq:
		return
	_last_damage_seq = seq
	var d := pkt.duplicate()
	# 两个进程的 ticks_msec 基准不同，HUD 的 2.5 s 窗口必须按本机时间算。
	d["at"] = Time.get_ticks_msec() * 0.001
	last_damage_info = d
	CombatFX.damage_number(global_position + Vector3.UP * 1.2,
		float(d.get("amount", 0.0)), false, false)


## 死在原地：快照身上的东西 → 落一具 `Corpse`（进 wreck 组，啃食者会来）→ 清空。
## 空手死也留尸体 —— 啃食者吃的不只是装备，尸体本身就是食物（§4.3）。
func _drop_corpse() -> void:
	if _inventory == null:
		return
	var snap := Corpse.snapshot(_inventory)
	# 带上 net_id：尸体被啃食者拆完时，装备要按人进赎回池（§8）。
	Corpse.spawn(global_position + Vector3(0.0, 0.1, 0.0), Corpse.Source.PLAYER, snap, net_id)
	_strip_carried()


## 把转手出去的那部分从身上摘掉。绑定物品（`bound` / `sticky`）留在身上：
## 它们是"丢了就回不来"的那类，不参与转手（§4.4 只给可流通的装备定了转手）。
func _strip_carried() -> void:
	var pack := _inventory.backpack
	if pack != null:
		for i in pack.cells.size():
			var s := pack.get_stack(i)
			if s == null or s.is_empty() or s.data == null:
				continue
			if s.data.bound or s.data.sticky:
				continue
			pack.remove_at(i)
	var eq := _inventory.equipment
	if eq != null:
		for key in eq.slots:
			var st := eq.get_stack(int(key))
			if st == null or st.is_empty() or st.data == null:
				continue
			if st.data.bound or st.data.sticky:
				continue
			eq.unequip(int(key))
	_inventory.changed.emit()


## GM / 自检用：立刻死一次（走正常伤害结算，会发 died → 落尸体）。
func debug_suicide() -> void:
	if _attributes == null or _attributes.health == null or _attributes.health.is_dead:
		return
	_attributes.hit(9999.0)


## GM：自身向开关。服务器替身与客户端本地各设一份：
## 服务器这份负责权威结果（不死 / 不耗 / 不饿），客户端这份负责 HUD 与预测手感。
func set_gm_flag(bit: int, on: bool) -> void:
	if on:
		_gm_flags |= bit
	else:
		_gm_flags &= ~bit
	match bit:
		GM_GOD:
			if _attributes != null and _attributes.health != null:
				_attributes.health.invincible = on
		GM_NO_WEIGHT:
			if _attributes != null:
				_attributes.weight_effects_enabled = not on
				_attributes.set_load(_inventory.total_weight() if _inventory != null else 0.0)
		GM_NO_SURVIVAL:
			if _attributes != null:
				_attributes.survival_enabled = not on
		GM_INF_AMMO:
			if _weapon != null:
				_weapon.infinite_ammo = on


func gm_flags() -> int:
	return _gm_flags


func has_gm_flag(bit: int) -> bool:
	return (_gm_flags & bit) != 0


func _apply_gm_flags() -> void:
	if _gm_flags & GM_INF_STAMINA and _attributes != null:
		_attributes.stamina.refill()
	if _gm_flags & GM_INF_AMMO and _weapon != null:
		_weapon.infinite_ammo = true


func get_attributes() -> AttributesComponent:
	return _attributes


func get_inventory() -> InventoryComponent:
	return _inventory


## 当前步行速度：属性表的 WalkSpeed × Moveability，再乘武器 / 瞄准修正。
func current_walk_speed() -> float:
	return _attributes.walk_speed() if _attributes != null else ItemDefs.BASE_WALK_SPEED


## 当前奔跑速度（没耐力时按步行算）。
func current_run_speed() -> float:
	return _attributes.run_speed() if _attributes != null else ItemDefs.BASE_RUN_SPEED


## 正在瞄准（F-04）。转向分档的条件是本体 `IsAiming()`（IL 7888），
## 也就是"举枪瞄着"，不是"按住开火键" —— 后者会把点射也判成高速档。
func is_aiming() -> bool:
	return _weapon != null and _weapon.is_ads()


## 木偶的物理速度保持为零，只有表现层读取插值快照里的移动方向和速度。
func get_animation_velocity() -> Vector3:
	return _net_animation_velocity if net_role == NetDefs.Avatar.PUPPET else velocity


func is_animation_sprinting() -> bool:
	if net_role != NetDefs.Avatar.PUPPET:
		return is_running()
	var multiplier := _weapon.get_move_multiplier() if _weapon != null else 1.0
	return _net_animation_velocity.length() > current_walk_speed() * multiplier * 1.1


func is_animation_incapacitated() -> bool:
	return _medical != null and (_medical.is_downed() or _medical.is_dead())


func is_running() -> bool:
	return _sprinting


## TUT.2：翻滚动作窗口（教学判定 / 回归用）。冷却不算 —— 那自动作结束起算。
func is_dodging() -> bool:
	return _dodge_time > 0.0


func _find_model_gun(n: Node) -> Node3D:
	if n is MeshInstance3D and n.name.begins_with("MachineGun"):
		return n as Node3D
	for c in n.get_children():
		var hit := _find_model_gun(c)
		if hit != null:
			return hit
	return null


# The FBX carries Unity "FakeAO" shadow decals that float around the hips in Godot.
func _hide_fake_ao(n: Node) -> void:
	if n is MeshInstance3D and n.name.begins_with("FakeAO"):
		n.visible = false
	for c in n.get_children():
		_hide_fake_ao(c)


func _apply_tint_map(n: Node) -> void:
	if not FileAccess.file_exists(TINT_PNG):
		return
	var img := Image.new()
	if img.load(TINT_PNG) != OK:
		return
	var tex := ImageTexture.create_from_image(img)
	var applied := 0
	for c in _all_nodes(n):
		var mi := c as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		if not mi.name.begins_with("Player_Duck"):
			continue
		for s in mi.mesh.get_surface_count():
			var src := mi.mesh.surface_get_material(s) as Material
			if src == null:
				continue
			var mat := src.duplicate() as ShaderMaterial
			if mat == null:
				continue
			mat.set_shader_parameter("albedo_tex", tex)
			mi.set_surface_override_material(s, mat)
			applied += 1
	print("[duckov] tint map applied to %d surfaces" % applied)


func _all_nodes(n: Node) -> Array:
	var out: Array = [n]
	for c in n.get_children():
		out.append_array(_all_nodes(c))
	return out


func set_spawn(p: Vector3) -> void:
	_spawn = p


## 当前朝向（弧度，yaw = atan2(dir.x, dir.z)），小地图画朝向箭头要用。
func get_facing_yaw() -> float:
	return _facing_yaw


## 机位偏转后同步修正 WASD 的世界方向，保证 W 在屏幕上永远朝上。
func set_view_yaw(rad: float) -> void:
	_view_yaw = rad


## 本机相机偏航。客户端上报输入时要一起带上：服务器上的替身没有相机，
## 不带这一项它就按 yaw=0 解算，和客户端的预测差出整整一个机位角度。
func get_view_yaw() -> float:
	return _view_yaw


func get_spawn() -> Vector3:
	return _spawn


func set_aim_point(p: Vector3) -> void:
	_aim_point = p


func get_aim_point() -> Vector3:
	return _aim_point


func get_weapon() -> Weapon:
	return _weapon


func get_speed() -> float:
	return _last_speed


# ---------- 骑乘 ----------

func is_riding() -> bool:
	return _vehicle != null


func get_vehicle() -> Vehicle:
	return _vehicle


func get_seat_index() -> int:
	return _seat_index


## 可选座位契约（V-04）：自己在车上的角色。角色由车的席位表定，
## 这里只是把它暴露出去，让 `Vehicle.role_of()` 不必每次都反查座号。
func get_role() -> String:
	if _vehicle == null or _seat_index < 0:
		return ""
	return _vehicle.seat_role(_seat_index)


## 可选座位契约（V-04）：车上能不能开火。
## 司机一律禁火（握方向盘的手不握枪）；摩托这类 `no_rider_fire` 档位全员禁火。
## 车载挂点开火走 `Vehicle.can_operate_hardpoint()`，跟这里是两件事。
func can_fire() -> bool:
	if _vehicle == null or _seat_index < 0:
		return false
	if bool(_vehicle.def.get("no_rider_fire", false)):
		return false
	return _vehicle.seat_role(_seat_index) != VehicleDefs.ROLE_DRIVER


## 上车：关掉自己的碰撞——位置由车驱动，留着碰撞会和车体互相推
func mount(vehicle: Vehicle, seat: int) -> void:
	_vehicle_exit_pending = false
	_vehicle_exit_carry_time = 0.0
	# S-42：背着核心上车 = 核心装车。车载不吃徒步那条 ×0.6，代价是目标更大、
	# 车毁核心掉车边（`rust_core._on_vehicle_destroyed`）。
	var core := RustCore.first()
	if core != null and RustCore.carried_by(self):
		core.stow_to_vehicle(vehicle)
	_vehicle = vehicle
	_seat_index = seat
	# 上车就是走人：采集读条得停（挖矿不该在车上继续）
	_logi_stop_harvest()
	_saved_layer = collision_layer
	_saved_mask = collision_mask
	collision_layer = 0
	collision_mask = 0
	velocity = Vector3.ZERO
	if _dodge_time > 0.0:
		_end_dodge()
	_anim_tree.set("parameters/Locomotion/blend_position", Vector2.ZERO)


## 下车：放到车门旁边，恢复碰撞
func dismount(out_pos: Vector3) -> void:
	if _vehicle == null:
		return
	_vehicle = null
	_seat_index = -1
	collision_layer = _saved_layer
	collision_mask = _saved_mask
	global_position = out_pos
	velocity = Vector3.ZERO
	_last_speed = 0.0
	_fall_apex = out_pos.y
	_was_on_floor = false
	_vehicle_exit_pending = false
	_vehicle_exit_carry_time = 0.0


## 手动离车：水平冲击当下结算，垂直冲击只在真实落地时结算一次。
func dismount_vehicle_motion(out_pos: Vector3, inherited: Vector3) -> void:
	dismount(out_pos)
	velocity = inherited
	_fall_apex = out_pos.y
	_was_on_floor = false
	_vehicle_exit_pending = true
	_vehicle_exit_frames = 0
	_vehicle_exit_fall_speed = maxf(-inherited.y, 0.0)
	_vehicle_exit_carry = inherited
	_vehicle_exit_carry_time = 0.35
	_last_vehicle_fall_damage = 0.0
	var speed := Vector2(inherited.x, inherited.z).length()
	receive_vehicle_impact(minf(0.8 * pow(maxf(speed - 5.0, 0.0), 2.0), 150.0))


## 挂载时碰撞mask为0；用保存的mask与真实角色胶囊查询出口，包含车体/顶棚。
func vehicle_exit_clear(pos: Vector3) -> bool:
	var shape := get_node_or_null("CollisionShape3D") as CollisionShape3D
	if shape == null or shape.shape == null or get_world_3d() == null:
		return true
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = shape.shape
	query.transform = Transform3D(global_transform.basis, pos) * shape.transform
	query.collision_mask = _saved_mask if _vehicle != null else collision_mask
	query.exclude = [get_rid()]
	query.margin = 0.01
	return get_world_3d().direct_space_state.intersect_shape(query, 1).is_empty()


func receive_vehicle_impact(amount: float) -> bool:
	_last_vehicle_impact = 0.0
	if not simulates() or amount <= 0.0 or _attributes == null or _attributes.health == null:
		return false
	var info := DamageInfo.new()
	info.damage_value = amount
	info.damage_type = DamageInfo.DamageType.REAL
	info.ignore_armor = true
	info.damage_point = global_position
	# BUG.43 复修 ② ｜ 载具冲击（销毁创伤 / 离机落地 / 高速撞击）不是阵营交火，
	# 不能被「区内不可攻击」挡掉；安全区保护的是别人打你，不是你自己的车炸了。
	info.ignore_raid_rules = true
	var applied := _attributes.health.hurt(info)
	if applied:
		_last_vehicle_impact = info.final_damage
	return applied


## 离机最初0.35秒保留空中水平惯性，此后交还原移动控制；其他移动不走此分支。
func _vehicle_exit_motion(vel: Vector3, delta: float) -> Vector3:
	if _vehicle_exit_pending and _vehicle_exit_carry_time > 0.0 and not is_on_floor():
		_vehicle_exit_carry_time = maxf(_vehicle_exit_carry_time - delta, 0.0)
		vel.x = _vehicle_exit_carry.x
		vel.z = _vehicle_exit_carry.z
	return vel


func _tick_vehicle_exit_fall() -> void:
	_vehicle_exit_frames += 1
	_fall_apex = maxf(_fall_apex, global_position.y)
	_vehicle_exit_fall_speed = maxf(_vehicle_exit_fall_speed, -velocity.y)
	# 下车后的第一次floor是骑乘前的旧缓存，至少推进一次角色物理才认落地。
	if _vehicle_exit_frames <= 1 or not is_on_floor():
		return
	_vehicle_exit_pending = false
	_vehicle_exit_carry_time = 0.0
	_was_on_floor = true
	var drop := maxf(_fall_apex - global_position.y, 0.0)
	var energy_height := _vehicle_exit_fall_speed * _vehicle_exit_fall_speed / (2.0 * GRAVITY)
	_last_vehicle_fall_damage = minf(maxf(maxf(drop, energy_height) - 3.0, 0.0) * 12.0, 200.0)
	if _last_vehicle_fall_damage > 0.0:
		_stun_time = maxf(_stun_time, FeelTuning.FALL_STUN_TIME)
		receive_vehicle_impact(_last_vehicle_fall_damage)
	_fall_apex = global_position.y


## 客户端按服务器座位表上车：`mount()` 的表现部分。
## 不碰核心装车、不碰采集读条 —— 那几件会改世界，只在权威侧发生。
func net_mount(vehicle: Vehicle, seat: int) -> void:
	if _vehicle == vehicle and _seat_index == seat:
		return
	_vehicle = vehicle
	_seat_index = seat
	_saved_layer = collision_layer
	_saved_mask = collision_mask
	collision_layer = 0
	collision_mask = 0
	velocity = Vector3.ZERO
	if _dodge_time > 0.0:
		_end_dodge()
	_anim_tree.set("parameters/Locomotion/blend_position", Vector2.ZERO)


## 每帧由载具调用：把角色按在座位锚点上。司机朝向锁车头，乘客照常看准星
func apply_seat(pos: Vector3, heading: float, is_driver: bool) -> void:
	global_position = pos
	velocity = Vector3.ZERO
	if is_driver:
		_facing_yaw = heading
		_model_pivot.rotation.y = _facing_yaw


## 驾驶输入：x = 转向（A -1 / D +1），y = 油门（W +1 / S -1）。
## 地面车两轴独立：打满方向不应同时把油门归一化成 0.707。
## 飞行器仍沿用方向向量；有网络输入时，采样模式由 NetService 统一决定。
func get_drive_input() -> Vector2:
	if _manual_lock or _medical_locked():
		return Vector2.ZERO
	if _net_input != null:
		return _net_input.drive()
	if _vehicle != null and not _vehicle.is_aircraft():
		return Vector2(Input.get_axis("move_left", "move_right"),
			Input.get_axis("move_back", "move_forward"))
	return Input.get_vector("move_left", "move_right", "move_back", "move_forward")


## V-63 ｜ 直升机升降输入：-1 下降 / 0 松杆 / +1 拉升（同按互相抵消）。
## 和 `get_drive_input()` 一样走 `_net_input`：联机下服务器上的驾驶员替身
## 靠这一帧的按键位复现客户端拉杆，飞行层不必再去读服务器本机的 `Input`。
## 没有联机服务（工具场景 / 单测）时 `_pressed` 会退回真实 `Input`，行为不变。
func get_lift_input() -> float:
	if _manual_lock or _medical_locked():
		return 0.0
	var up := 1.0 if _pressed("heli_lift_up") else 0.0
	var down := 1.0 if _pressed("heli_lift_down") else 0.0
	return up - down


func debug_blend() -> Vector2:
	var v: Vector2 = _anim_tree.get("parameters/Locomotion/blend_position") as Vector2
	return Vector2.ZERO if v == null else v


# ---------- BUG.58 DOWNED → 主动死亡 ----------

## HUD 只读：0~1 的确认进度。权威侧与纯客户端各算各的同一份输入位。
func give_up_progress() -> float:
	return clampf(_give_up_hold / maxf(RescueTuning.GIVE_UP_HOLD, 0.001), 0.0, 1.0)


## DOWNED 的唯一新增出口：长按 T 上报意图，服务器权威裁决后走完整
## `_finalize_death()`（落尸 → 医疗 DEAD → 主机排复活 → 复活点扣兵员）。
## 纯客户端只画确认进度，绝不本地置 DEAD；DEAD 窗口与长按不放都不重复死亡。
func _tick_give_up(delta: float) -> void:
	if _medical == null:
		return
	if _medical.is_active():
		_give_up_hold = 0.0
		_give_up_fired = false
		return
	if not _medical.is_downed():
		# DEAD 窗口：保留 need_release / fired 闩，等 ACTIVE 才解锁。
		_give_up_hold = 0.0
		return
	var intent := false
	if _net_input != null:
		intent = _net_input.pressed(GIVE_UP_ACTION)
	# 工具场景没有 NetService 的 _poll_local()，本机真实输入在这里兜底。
	if net_role == NetDefs.Avatar.LOCAL and Input.is_action_pressed(GIVE_UP_ACTION):
		intent = true
	if not intent:
		_give_up_hold = 0.0
		_give_up_need_release = false
		return
	if _give_up_need_release:
		return
	_give_up_hold += delta
	if _give_up_hold < RescueTuning.GIVE_UP_HOLD:
		return
	_give_up_hold = 0.0
	_give_up_need_release = true
	if not simulates() or _give_up_fired:
		return
	_give_up_fired = true
	print("[bug58] 主动死亡裁决 id=%d 长按=%.1fs 倒地剩余=%.1fs" % [
		net_id, RescueTuning.GIVE_UP_HOLD, _medical.remaining()])
	_finalize_death()


# ---------- weapon ----------

func _process(delta: float) -> void:
	_bind_unload_events()
	_apply_gm_flags()
	# BUG.58：所有状态都跑一遍，才能在复活成 ACTIVE 时清掉长按闩。
	_tick_give_up(delta)
	# 倒地时原地等待救援：武器、快捷栏、交互、移动与面板全部让位；
	# 真正的倒地计时由 PlayerMedicalState 自己推进。
	# PUPPET 是客户端对远端倒地队友的表现副本，不能让它截住本机帧循环：
	# 施救者还要在物理帧上报 E / X，并由服务器替身启动救助事务。
	if _medical != null and _medical.is_downed() \
			and net_role != NetDefs.Avatar.PUPPET:
		if _weapon != null:
			_weapon.cancel_burst()
			_weapon.set_ads(false)
			_weapon.visible = false
		if not _cosmetic:
			_update_prompt()
		return
	# 权威侧才跑"会改世界状态"的那几件事：锈雾腐蚀、搜刮读条、吃药读条、
	# 拖尸体。客户端照样播枪火与动画，但进度 / 落账一律等服务器下发。
	if simulates():
		# 锈雾：护甲腐蚀（S2）。雾里每秒灌一点锈蚀，浓度越高越猛。
		_tick_fog(delta)
		_search_tick(delta)
		_use_tick(delta)
		_drag_tick(delta)
		_rescue_tick(delta)
	elif owns_local_ui():
		# BUG.59：纯客户端的搜刮面板同样要逐格显形（纯表现，进度与落账
		# 仍以权威侧为准）。不做这一步，面板会停在 0% 且全是灰问号。
		_search_tick(delta)
		if _inventory != null and _inventory.is_using():
			# 纯客户端的读条只作进度显示；结算来自服务器 use_settled 回执。
			_inventory.tick_use(delta)
	# 面板维护（走开自动关 + 0.5 s 重画）和交互提示都是纯本机 UI：单机、
	# 主机本机位、纯客户端自己的替身都要跑。挂在 `simulates()` 上的话，
	# 纯客户端一辈子看不到"按 E"，面板也不会跟着人走开而收起。
	if owns_local_ui():
		_logi_tick(delta)
		_update_prompt()


## 战斗和输入边沿在物理步进消费；渲染帧率变化不再改变射速、换弹或投掷蓄力。
func _weapon_tick(delta: float) -> void:
	if _manual_lock:
		return
	# 面板可能在 `_search_tick` 里刚被关掉（点走最后一件 / 按 Tab 收手）。
	# 那一帧的鼠标左键属于 UI，不能因为面板刚好关了就顺势打一发出去。
	var ui_open_before := UiGuard.fire_blocked()
	if _weapon == null:
		return
	# 翻滚中、或者任何全屏面板 / GM 面板开着（鼠标归 UI 用）都不让开火
	var ui_open := UiGuard.fire_blocked() or ui_open_before
	# 面板收起来后留一小段缓冲：按住的左键不许借这个空档扫出去
	if (ui_open_before or _ui_open_last) and not ui_open:
		_ui_fire_grace = 0.25
	_ui_open_last = ui_open
	_ui_fire_grace = maxf(_ui_fire_grace - delta, 0.0)
	# 教程横幅这类悬停可点的小控件压着的时候，左键归 UI，不当成扣扳机
	var mouse_over_ui := UiGuard.mouse_over_ui(get_viewport())
	var can_fire := _dodge_time <= 0.0 and not ui_open and _ui_fire_grace <= 0.0 \
		and not LogiVehicleBridge.carrying_crate(self) and not mouse_over_ui \
		and _flash_blind_left <= 0.0
	if ui_open or mouse_over_ui or _flash_blind_left > 0.0:
		# 面板可能是在连发打到一半时弹出来的，余下没打完的点射要掐掉
		_weapon.cancel_burst()
	var fire_held := can_fire and _pressed("fire")
	# V-50：ADS 是「按住」状态，不是开关。角色射击、炮手瞄准、镜头缩放
	# 共用同一个输入位，保证三种表现永远同步。
	var ads_held := not ui_open and _flash_blind_left <= 0.0 and _pressed("ads")
	# 司机一律禁开火（握方向盘的手不握枪）；摩托没有乘客位，等价于"骑乘禁火"。
	# V-21：走可选契约 `can_fire()`，规则只在 `player.can_fire()` 里写一遍。
	var riding := _vehicle != null
	if riding and not _vehicle.can_fire(self):
		can_fire = false
		fire_held = false
	# V-50 炮手席：按住右键 = 进入瞄准模式（镜头缩放 + 可打车炮），松开即退出。
	# 判定只看「坐在挂点席」这个状态本身，不依赖握把 / 座位同步结果。
	var gunner_seat := riding and _vehicle.has_hardpoint() \
			and (get_role() == VehicleDefs.ROLE_GUNNER \
				or (_seat_index >= 0 and _vehicle.seat_can(_seat_index, VehicleDefs.CAP_HARDPOINT)))
	if gunner_seat:
		_vehicle.set_gripped(ads_held)
		# 坐在炮手席就一律收起个人武器：抢输入、座位同步抖动、松开右键
		# 都不该让手持枪在车舱里打出去 —— 那一发会先撞自己的车体。
		can_fire = false
		fire_held = false
		_weapon.cancel_burst()
		# 准星只驱动炮塔目标；炮塔按回转上限追，与是否瞄准无关。
		var hp_dir := _aim_point - global_position
		hp_dir.y = 0.0
		if hp_dir.length_squared() < 0.0001:
			hp_dir = Vector3(sin(_facing_yaw), 0.0, cos(_facing_yaw))
		TurretVisualScript.aim_turret(_vehicle, hp_dir)
		# V-28 全回转炮塔：只有瞄准模式下按左键才打车炮，方向沿炮管此刻朝向。
		if ads_held and _vehicle.can_operate_hardpoint(self) \
				and not ui_open and not mouse_over_ui and _pressed("fire"):
			_vehicle.try_fire_hardpoint(TurretVisualScript.fire_dir(_vehicle, hp_dir))
	if _just("reload"):
		_weapon.start_reload()
	if _just("weapon_1"):
		_select_weapon_slot(ItemDefs.EquipSlot.PRIMARY)
	if _just("weapon_2"):
		_select_weapon_slot(ItemDefs.EquipSlot.SECONDARY)
	if _just("weapon_3"):
		_select_weapon_slot(ItemDefs.EquipSlot.MELEE)
	# Q 切弹种 / F 切开火模式：都是鸭科夫里"按住就能换打法"的操作
	if _just("switch_ammo"):
		_weapon.cycle_ammo(1)
	if _just("fire_mode"):
		_weapon.cycle_fire_mode(1)
	# C 在直升机驾驶位复用为「下降」（V-63）：车上全员禁火，收枪没有意义，
	# 而且会顺手改掉下车后的持枪状态，所以骑乘时一律不响应 holster。
	if _vehicle == null and _just("holster"):
		_weapon.toggle_holster()
	# 交互 / 吃药只在权威侧执行：客户端把这些键上传，由服务器替身重放。
	# 客户端自己再跑一遍就等于"我本地先开一次箱"，和服务器的账对不上。
	if _inventory != null and simulates():
		if _just("rescue_aed"):
			_try_rescue_aed()
		# E 先看有没有能搜的目标（尸体 / 箱子），没有才捡地上的东西；4~7 用快捷栏
		if _just("interact"):
			_try_interact()
		# 面板开着时 4~7 是"把悬停那格放进快捷栏"（原作 ItemShortcut.Set，
		# IL 63980），由 InventoryPanel 处理；这里的"直接使用"要让位。
		if not InventoryPanel.is_open:
			for i in ItemDefs.QUICK_SLOTS:
				if _just("quick_%d" % (i + 1)):
					_inventory.use_quick(i)
	# 纯客户端：E 只在本机开 / 关设施面板。搜刮、采集、交付、上车这些改
	# 世界的动作仍由服务器替身重放（E 的输入位照常上报，这里不碰任何账本）。
	if _inventory != null and not simulates() and owns_local_ui():
		if _just("interact"):
			_try_interact_ui()
		# BUG.24R：快捷栏只上报「槽位 + 物品 ID」；权威侧找货、扣货、回血，
		# 同一个按键不再由 PROXY 的旧输入位重复结算。
		if not InventoryPanel.is_open:
			for i in ItemDefs.QUICK_SLOTS:
				if _just("quick_%d" % (i + 1)):
					_inventory.request_quick_use(i)
	# J 翻任务日志（SYS.5）：野外也能看进度，再按一次收起来。和 E 开的商人
	# 面板是同一块，区别只是默认落在日志页、且走开不收。
	# L 队伍物资（LOG 队伍分账）：随时能开，只读总览，再按一次收起。
	# 两个都只动本机 UI —— 挂在 `owns_local_ui()` 上，服务器上的远端替身
	# 就不会把主机玩家的面板抢开 / 抢关。
	if owns_local_ui():
		if _just("quest_log") and TraderPanel.current != null:
			if TraderPanel.is_open:
				TraderPanel.current.close()
			else:
				TraderPanel.current.open_journal()
		if _just("team_logi"):
			TeamLogiPanel.toggle(self)
	# 面板里右键是"使用 / 装备 / 开容器"，不能顺带把枪举起来
	_weapon.set_ads(ads_held)
	_weapon.set_move_ratio(clampf(_last_speed / maxf(current_walk_speed(), 0.001), 0.0, 1.0))
	var to_aim := _aim_point - global_position
	to_aim.y = 0.0
	if to_aim.length_squared() > 0.0001:
		_weapon.set_aim_direction(to_aim)
	# 弹道从枪口收敛到准星那一点；枪挂在右手边，不收敛就会稳定偏 0.4 m
	_weapon.set_aim_point(_aim_point)
	_weapon.update(delta, fire_held, can_fire and _just("fire"))


## BUG.38：1/2/3 只按装备槽裁决。权威侧直接切；纯客户端只把按键上报给
## 服务器上的 PROXY，等权威状态包回来再切本地表现，避免两端各存一份生效枪号。
func _select_weapon_slot(slot: int) -> void:
	if _weapon == null:
		return
	if not simulates():
		if owns_local_ui():
			var ns := NetService.of(get_tree())
			var sent := false if ns == null else ns.request_weapon_select(slot)
			print("[bug38] weapon_request net_id=%d slot=%d sent=%s local_index=%d" % [
				net_id, slot, str(sent), _weapon.current_index()])
		return
	if not _weapon.select_slot(slot):
		print("[bug38] weapon_reject net_id=%d slot=%d builds=%d" % [
			net_id, slot, _weapon.get_builds().size()])
		return
	print("[bug38] weapon_select net_id=%d slot=%d index=%d name=%s" % [
		net_id, slot, _weapon.current_index(), _weapon.get_weapon_name()])


## 联机状态包 / 权威装备行落地的生效枪号。只切已有构建，不追加实例。
func net_apply_weapon_slot(slot: int) -> void:
	if _weapon == null or slot < 0:
		return
	var before := _weapon.current_slot()
	if _weapon.select_slot(slot) and before != _weapon.current_slot():
		print("[bug38] weapon_apply net_id=%d role=%d slot=%d before=%d name=%s" % [
			net_id, net_role, slot, before, _weapon.get_weapon_name()])


## BUG-226：E 键的完整候选列表。把原 _e_candidate() 的 8 个早退分支展开成
## 数组 —— 多目标不再互相抢占，滚轮（_unhandled_input）在列表里循环切换，
## 按 E 只执行 _e_candidates()[_e_index]（见 _try_interact）。
##
## 元素结构（Dictionary，供 HUD 列表绘制与 supply 分支共用）：
##   kind     : String  分支标识，_try_interact() / VehicleManager 靠它仲裁
##   node     : Node     目标节点（可 null）；supply 分支作为 open_for 的 source
##   label    : String  HUD 候选行文案
##   priority : int     既有优先级序号（E_PRIORITY，越小越靠前）
## 数组按 priority 升序，等价于原 _e_candidate() 的优先级顺序；未滚动时
## （_e_index=0）行为与改动前逐字节一致 —— unload 仍优先于 search/logi/
## pickup/vehicle，不回退既有口径。纯只读：不改世界状态、不碰协议（C3/C4），
## 末尾只钳制本地选择游标 _e_index（候选数量每帧可能变）。
func _e_candidates() -> Array:
	var out: Array = []
	if _search != null:
		out.append({"kind": "closed", "node": null,
			"label": "收手 / 关闭搜刮", "priority": E_PRIORITY["closed"]})
	if is_riding():
		out.append({"kind": "riding", "node": _vehicle,
			"label": "下车", "priority": E_PRIORITY["riding"]})
	var ally := _nearest_downed_ally(RescueTuning.REVIVE_RANGE)
	if ally != null:
		out.append({"kind": "rescue", "node": ally,
			"label": "扶起 %s" % _target_name(ally), "priority": E_PRIORITY["rescue"]})
	# 卸货优先于搜刮 / 上车（既有口径保留）：不能被旁边的箱子或停着的车抢走 E。
	var site := _logi_near()
	if site is LogiTrader:
		out.append({"kind": "unload", "node": site,
			"label": _unload_hint(site), "priority": E_PRIORITY["unload"]})
	# BUG-224：补给点建筑（另一类交互对象），优先级低于 unload。
	var src := _supply_near()
	if src != null:
		out.append({"kind": "supply", "node": src,
			"label": "按 E 领取补给", "priority": E_PRIORITY["supply"]})
	var ss := SearchState.nearest(global_position)
	if ss != null:
		out.append({"kind": "search", "node": ss,
			"label": "按 E 搜索 %s" % ss.label, "priority": E_PRIORITY["search"]})
	if site != null and not (site is LogiTrader):
		out.append({"kind": "logi", "node": site,
			"label": _logi_hint(site), "priority": E_PRIORITY["logi"]})
	var wi := WorldItem.nearest(global_position)
	if wi != null:
		var l := "按 E 捡起"
		if wi.stack != null and wi.stack.data != null:
			l = "按 E 捡起 %s x%d" % [wi.stack.data.display_name, wi.stack.count]
		out.append({"kind": "pickup", "node": wi,
			"label": l, "priority": E_PRIORITY["pickup"]})
	# 上车降到最低优先级，保留商人摊前让位（V-63）。
	var vm := VehicleManager.of(get_tree())
	if vm != null:
		var v := vm.nearest_vehicle(self)
		if v != null and not ShopMerchant.within_reach(
				global_position, ShopMerchant.COUNTER_RADIUS):
			out.append({"kind": "vehicle", "node": v,
				"label": "上车", "priority": E_PRIORITY["vehicle"]})
	BuildingDoor.append_nearest(self, out)
	if _search == null and not is_manual_locked() and not is_riding() and not _medical_locked():
		if get_tree().has_group(StoreFixture.GROUP): _store_focus.options(self,out)
	elif owns_local_ui(): _store_focus.highlight(self,null,false,"")
	# 钳制本地选择游标：纯本地 UI 状态，不进协议（C3/C4）。
	if out.is_empty():
		_e_index = 0
	else:
		_e_index = clampi(_e_index, 0, out.size() - 1)
	return out


## BUG-224：找附近可领取的补给点本体（SignalSource，在 SUPPLY_GROUP 组）。
## 命中完全复用世界侧既有只读契约，不臆造距离 / 状态：
##   · can_interact(self) —— signal_source.gd:85 的 done/carrier/REACH 判定，
##                          与 map_ui 蓝叉「只画场上可去的源」同源；
##   · SupplyUIX.is_claimed() —— 已领空不再提示（验收：领取后状态同步）。
## 纯只读，不改世界状态（C4）。
func _supply_near() -> Node3D:
	var best: Node3D = null
	var bd := INF
	for n in get_tree().get_nodes_in_group(SUPPLY_GROUP):
		var h := n as Node3D
		if h == null or not is_instance_valid(h):
			continue
		if SupplyUIX.is_claimed(h):
			continue
		if not h.has_method("can_interact") or not bool(h.call("can_interact", self)):
			continue
		var d := h.global_position.distance_to(global_position)
		if d < bd:
			bd = d
			best = h
	return best


## 兼容 wrapper（VehicleManager:259 的 has_method("_e_candidate") 动态调用
## 契约，C1 保持动态调用不变）。返回当前选中候选的 kind，无候选返回 ""。
## 未滚动（index 0）时与改动前的单值仲裁完全一致；滚动后让位判断与
## _try_interact() 的选中项同源，杜绝同帧双分发抢单（BUG-226）。
func _e_candidate() -> String:
	var list := _e_candidates()
	if list.is_empty():
		return ""
	return str((list[_e_index] as Dictionary).get("kind", ""))


## 附近可达的卸货 / 交货设施交互点（LogiTrader，reach=5.0 与 unload_reach 对齐）。
func _unload_trader() -> Node3D:
	var site := _logi_near()
	return site if site is LogiTrader else null


## 「何时可卸货」HUD 提示，文案与 raid_zone.gd HINT_SAFE 的「卸货」口径一致。
func _unload_hint(trader: Node3D) -> String:
	var n := (trader as LogiTrader).carried_count(self) if trader is LogiTrader else 0
	if n > 0:
		return "按 E 卸货（身上 %d 份货物）· 设施交互点 5 m 内" % n
	return "按 E 卸货（身上没有货物）· 设施交互点 5 m 内"


## E 永远绑定交互键。BUG-226：只执行 _e_candidates()[_e_index] 当前选中项，
## 一次按 E 至多触发 1 个交互；候选列表与滚轮见 _e_candidates() /
## _unhandled_input()。数组按既有优先级排序，未滚动（index 0）时与改动前
## 的「按可达目标依次尝试」链同帧等价 —— unload 仍优先于 search/logi/pickup/
## vehicle，不回退既有口径；net_mp 79/0 红线（is_pressed 的 E 沿修复）在
## VehicleManager 侧，本函数不碰输入沿、不改方法表（C3）。
## 前置兜底（11/18「不让位、不静默」修复保留）：面板开着按 E = 关、
## 搜刮中按 E = 收手，两个模态状态先于候选分派，避免 E 被两端同时吞掉。
## riding / vehicle 由 VehicleManager 同帧接手（wrapper 让位语义），这里
## 不重复触发第二个交互。
func _try_interact() -> void:
	if _search != null and _search.host is StoreFixture:
		if owns_local_ui(): finish_store_search()
		return
	if owns_local_ui() and _close_open_panel():
		return
	if _search != null:
		_close_legacy_search()
		return
	var list := _e_candidates()
	if list.is_empty():
		if _inventory != null:
			_inventory.notice.emit("附近没有可交互目标")
		return
	var c: Dictionary = list[_e_index]
	match str(c.get("kind", "")):
		"store_fixture":
			# Proxies use an explicit ID; never act on a nearby substitute.
			if owns_local_ui(): (c.node as StoreFixture).acquire(self)
		"building_door":
			var door: BuildingDoor = c["node"]
			door.request_use(self)
		"unload", "logi":
			_try_logi()          # 沿用既有设施 / 卸货链（deliver + 回执不变）
		"rescue":
			_try_rescue_near(true)
		"supply":
			if owns_local_ui():
				SupplyUIX.open_for(self, c.get("node"))
		"search":
			var s := c.get("node") as SearchState
			if s == null:
				s = SearchState.nearest(global_position)
			if s != null:
				_begin_search(s)
		"pickup":
			_try_pickup()
		"riding", "vehicle", "closed":
			# BUG-240：不再静默吞 E。上下车 / 收手由 VehicleManager 或前置兜底
			# 同帧接手；若两者都未接手，至少给一条可读反馈，保证「同一次按 E
			# 有可见结果」，同时仍然不会触发第二个交互（保持让位语义）。
			if _inventory != null:
				_inventory.notice.emit("当前交互目标为载具，系统正在处理")
		_:
			if _inventory != null:
				_inventory.notice.emit("附近没有可交互目标")


func _try_rescue_aed() -> bool:
	return _try_rescue_near(false)


func _try_rescue_near(basic: bool) -> bool:
	var target := _nearest_downed_ally(RescueTuning.REVIVE_RANGE)
	if target == null:
		if not basic and _inventory != null:
			_inventory.notice.emit("附近没有可施救的倒地队友")
		return false
	var mode := PlayerMedicalState.RescueMode.HANDS if basic \
		else PlayerMedicalState.RescueMode.AED
	if mode == PlayerMedicalState.RescueMode.AED and not has_aed():
		if _inventory != null:
			_inventory.notice.emit("需要除颤仪才能电击倒地队友")
		return true
	return try_rescue(target, mode)


func _nearest_downed_ally(radius: float) -> Player:
	var best: Player = null
	var best_d := radius
	var players: Array = NetService.players(get_tree())
	for node in players:
		var p := node as Player
		if p == null or p == self or not is_instance_valid(p) or not p.is_downed():
			continue
		if not FactionDefs.is_hostile(FactionDefs.faction_of(self), FactionDefs.faction_of(p)):
			var d := global_position.distance_to(p.global_position)
			if d <= best_d:
				best_d = d
				best = p
	return best


func store_consumes_press() -> bool:
	if _search != null: return _search.host is StoreFixture
	if not get_tree().has_group(StoreFixture.GROUP): return false
	var list := _e_candidates()
	return _store_focus.blocked_by_busy_fixture if list.is_empty() else list[_e_index].kind == "store_fixture"

func finish_store_search(notify := true) -> void:
	if _search == null or not _search.host is StoreFixture: return
	var s := _search
	var f := s.host as StoreFixture
	_search = null
	_search_lock = false
	if s.closed.is_connected(_end_search): s.closed.disconnect(_end_search)
	if not is_inside_tree() or not f.is_inside_tree():
		s.cancel()
		return
	if simulates():
		f.release(self,notify)
	else:
		s.cancel()
		var ns := NetService.of(get_tree())
		if notify and ns != null: ns.request_shop("fixture_close",[f.fixture_id,f.session])
	if owns_local_ui() and InventoryPanel.current != null: InventoryPanel.current.close_search()

func _begin_search(s: SearchState) -> void:
	if s == null or s.host == null or not s.begin():
		return
	# 拖着尸体的时候不搜：一只手拖人，一只手翻包
	_stop_drag()
	_logi_stop_harvest()
	_search = s
	_hp_last = health_ratio()
	if not s.closed.is_connected(_end_search):
		s.closed.connect(_end_search, CONNECT_ONE_SHOT)
	_search_lock = true
	if InventoryPanel.current != null and owns_local_ui():
		InventoryPanel.current.open_search(s)
	if s.host is StoreFixture: return
	if not tree_exiting.is_connected(_release_legacy_search_on_exit):
		tree_exiting.connect(_release_legacy_search_on_exit, CONNECT_ONE_SHOT)
	if simulates() and net_id > 1 and not s.view_changed.is_connected(_sync_legacy_search):
		s.view_changed.connect(_sync_legacy_search)
	# BUG.59：权威侧开了搜刮，必须把「哪一种 + 落点」发给那个人。纯客户端
	# 只跑 _try_interact_ui()（C4 不允许本地开搜刮），等不到这条回执就是
	# 「提示在、按 E 没反应」。1 号主机本机位由 note_search_open 自己跳过。
	_notify_search_open(s)


## 搜索推进：先判打断，再走进度。搜完之后锁仍然留着（面板还开着），
## 关面板才解锁 —— 免得玩家一边翻包一边被啃食者拖走。
func _search_tick(delta: float) -> void:
	if _search == null:
		return
	if (_search.host is StoreFixture and (is_manual_locked() or is_dead() or not is_finite((_search.host as StoreFixture).score(self,false)))) or _search_interrupted():
		_cancel_search()
		return
	_search.tick(delta)


# ---------------------------------------------------------------- 拖行（S-12）

## 按住 drag_body 且身边有一具能拖的尸体 = 拖着走；松手 / 走远 / 起搜刮 = 放下。
## 原作没有拖行的 IL 证据，这是兜底实现：跟在身后 1.5 m，不挡枪不挡路。
func _drag_tick(_delta: float) -> void:
	var held := _pressed("drag_body")
	if held and _search == null and not UiGuard.mouse_taken() and _vehicle == null:
		if _drag_body != null and is_instance_valid(_drag_body) and _drag_body.is_draggable():
			return
		var c := _nearest_corpse()
		if c != null and c.is_draggable():
			_drag_body = c
			c.set_dragged(true, self)
		elif _drag_body != null:
			_stop_drag()
		return
	if _drag_body != null:
		_stop_drag()


func _stop_drag() -> void:
	if _drag_body == null:
		return
	if is_instance_valid(_drag_body):
		_drag_body.set_dragged(false)
	_drag_body = null


## 身边最近的一具尸体（只看 `wreck` 组里的 Corpse）。
func _nearest_corpse() -> Corpse:
	var best: Corpse = null
	var best_d := 2.2
	for n in get_tree().get_nodes_in_group("wreck"):
		var c := n as Corpse
		if c == null or not c.is_draggable():
			continue
		var d := global_position.distance_to(c.global_position)
		if d <= best_d:
			best_d = d
			best = c
	return best


# ---------------------------------------------------------------- 使用读条（S-09）

## 吃东西 / 包扎要站定读条（绷带 2.5s、食物 1.0s），由这里每帧推进。
## 打断条件照抄搜刮那一份：开火 / 翻滚 / 换弹 / 挨打 / 起搜刮 / 开面板，
## 移动不断（原作没有明确证据，取宽松的一边）。
## 出处：原作 `Core.cs:5055-5075`，ActionTimer 走完 Item.UseTime 才 OnFinish。
func _use_tick(delta: float) -> void:
	var using := _inventory != null and _inventory.is_using()
	if using and not _use_was_active:
		# 刚起手，别拿上一秒的旧血量当成"挨了一发"
		_use_hp_last = health_ratio()
	_use_was_active = using
	if not using:
		return
	if _use_interrupted():
		_inventory.cancel_use()
		return
	_inventory.tick_use(delta)


## 专用服务器工具场景的权威读条驱动；正常主场景仍走 _process -> _use_tick。
func net_tick_use(delta: float) -> void:
	if _inventory != null and _inventory.is_using():
		_inventory.tick_use(delta)


func _use_interrupted() -> bool:
	if _search != null or UiGuard.mouse_taken():
		return true
	if _just("fire"):
		return true
	if _just("dodge") or _just("reload"):
		return true
	var hp := health_ratio()
	var hurt := hp < _use_hp_last - 0.001
	_use_hp_last = hp
	return hurt


func _search_interrupted() -> bool:
	if _search == null or not is_instance_valid(_search):
		return true
	if _search.target_invalidated():
		return true
	# 想走 / 想打 / 想滚 / 挨了一下：都算收手
	# 鼠标左键（fire）在搜索面板里是"点格子取走"，不算想打 —— 只有面板
	# 已经收起来之后的左键才表示"不搜了，开打"。
	if not UiGuard.mouse_taken() and (_just("fire") or _just("dodge")):
		return true
	if _move_vec().length() > 0.2:
		return true
	var hp := health_ratio()
	var hurt := hp < _hp_last - 0.001
	_hp_last = hp
	return hurt


func _cancel_search() -> void:
	if _search != null and _search.host is StoreFixture:
		finish_store_search()
		return
	if _search == null:
		return
	var s := _search
	_search = null
	_search_lock = false
	if s.view_changed.is_connected(_sync_legacy_search):
		s.view_changed.disconnect(_sync_legacy_search)
	s.cancel()
	if s.closed.is_connected(_end_search):
		s.closed.disconnect(_end_search)
	if InventoryPanel.current != null and owns_local_ui():
		InventoryPanel.current.close_search()
	_notify_search_close()


## 面板自己关了（Tab / Esc / 东西被啃光）：解锁收工。
func _end_search() -> void:
	if _search != null and _search.host is StoreFixture:
		finish_store_search()
		return
	if _search != null and _search.view_changed.is_connected(_sync_legacy_search):
		_search.view_changed.disconnect(_sync_legacy_search)
	_search = null
	_search_lock = false
	# BUG.59：纯客户端关面板要通知服务器替身收手。不通知的话服务器那侧
	# _search 一直挂着，原地再按 E 会被 _try_interact() 直接挡掉。
	if not simulates():
		var ns := NetService.of(get_tree())
		if ns != null and net_id > 1:
			ns.request_search_close()
	_notify_search_close()


func _close_legacy_search() -> void:
	if owns_local_ui() and InventoryPanel.current != null:
		InventoryPanel.current.close_search()
	# close_search emits SearchState.closed. Resolve the state here only when
	# no local inventory owned this search or the session had already stopped.
	if _search != null:
		_end_search()


# ---------- 后勤（S8） ----------

## 按 E 打在后勤站点上：采集点开始 / 停手读条，精炼厂 / 仓库 / 据点开面板。
## 面板已经开着时 E = 关（Esc 也关，两条路都落到 `LogiPanel.close`）。
## 返回 true = 这一下 E 被后勤吃掉了，不必再去捡地上的东西。
func _try_logi() -> bool:
	# 面板只归本机位管：服务器上的远端替身按 E 不能把主机玩家的面板抢开 / 抢关
	var ui := owns_local_ui()
	if ui and _close_open_panel():
		return true
	var site := _logi_near()
	if site == null:
		return false
	# 商人优先于后勤交付口：站在摊子前按 E 是"买东西"，不是"交信号源"
	if site is ShopMerchant:
		_logi_stop_harvest()
		if ui and TraderPanel.current != null:
			TraderPanel.current.open_for(site)
			_logi_poll = 0.0
		return true
	if site is LogiNodeSite:
		var nd := site as LogiNodeSite
		# 正在挖的这个点再按一次 E = 收手（再按下才开始）。先判再 stop，
		# 否则"停手 + 重开"会变成"读条归零又从头来"。
		if nd.harvesting(self):
			nd.stop()
			return true
		_logi_stop_harvest()
		nd.start(self)
		return true
	# 后勤 v2（Foxhole 三层供应链）：资源田同 v1 的读条采集，
	# 其余角色暂无面板（L-43），按 E 只给一句说明，不误触捡拾。
	if site is LogiSiteV2:
		var v2 := site as LogiSiteV2
		_logi_stop_harvest()
		if not LogiVersionState.is_v2():
			# L-37：v1 默认档位下，v2 站点只显示 / 不接管 E 键，避免两个链路混用。
			return true
		if v2.role() == LogiSitesV2.ROLE_FIELD:
			if v2.harvesting(self):
				v2.stop()
			else:
				v2.start(self)
			return true
		# 队伍分账：厂区 / 中转仓 / 前线基地只有本队能用，资源田是全图共享
		var svc := LogiServiceV2.of(get_tree())
		if svc != null and not svc.can_use(FactionDefs.faction_of(self), v2.site_id):
			if ui and _inventory != null:
				_inventory.notice.emit("这是%s的设施，不能操作" % FactionDefs.display_name(
					svc.faction_of(v2.site_id)))
			return true
		# 精炼厂 / 兵工厂 / 大库 / 基地：开设施面板（提交 / 下单 / 转移全在里面）
		if ui:
			LogiV2Panel.open_for(site)
		return true
	# 商人 / 前线回收口（S-44 / S-46）：按 E 把身上的信号源换成战地分与经验。
	# 没有面板 —— 交付是一次性动作，开个面板只会多两次点击。
	if site is LogiTrader:
		var trader := site as LogiTrader
		var got := trader.deliver(self)
		var n := int(got.get("count", 0))
		var gold := int(got.get("coins", 0.0))
		if n > 0:
			var raid := RaidService.of(get_tree())
			if raid != null:
				raid.note_signal_delivered(n)
			# BUG.62：卸货成功反馈，文案统一到横幅「卸货」口径（成功 / 失败各一条）。
			# coins 由 SignalService.deliver_carried 即时进钱包（logi_trader.gd:55）。
			_inventory.notice.emit("卸货成功 %d 份货物 · 金币 +%d" % [n, gold])
		elif _inventory != null:
			_inventory.notice.emit("卸货失败 · 身上没有货物可卸")
		# BUG.62 r2 / 附 A：服务器替身的 _inventory.notice 不下发到纯客户端，
		# 把权威结算结果（成功/失败 / 件数 / 金币）走既有 note_event 事件通道
		# 回执给该玩家，客户端按 net_id 过滤后给 HUD 文案（见 _on_unload_event）。
		# 不新增 @rpc、不动方法表（C3）；落账仍只在此权威侧发生（C4）。
		if simulates():
			var ns := NetService.of(get_tree())
			if ns != null:
				ns.note_event(NetDefs.WorldEvent.UNLOAD_DONE,
					[net_id, 1 if n > 0 else 0, n, gold])
		return true
	if ui and LogiPanel.current != null:
		_logi_stop_harvest()
		LogiPanel.current.open_for(site)
		_logi_poll = 0.0
	return true


## 有面板开着就收起。E 的"再按一下关"约定，四个面板共用一套顺序。
func _close_open_panel() -> bool:
	# 商人面板（SYS.4 / SYS.5）也吃这一下 E：它和后勤面板互斥，开着就是关
	if TraderPanel.is_open:
		if TraderPanel.current != null:
			TraderPanel.current.close()
		return true
	if LogiPanel.is_open:
		if LogiPanel.current != null:
			LogiPanel.current.close()
		return true
	# 后勤 v2 设施面板：开着时按 E = 关（和 v1 面板同一个约定）
	if LogiV2Panel.is_open:
		LogiV2Panel.close_current()
		return true
	if TeamLogiPanel.is_open:
		TeamLogiPanel.close_current()
		return true
	# BUG-224：补给领取界面同样吃这一下 E（supply_ui.gd 只处理 ESC，这里补
	# 「再按一下关」约定，避免选中 supply 时 E 反复 open_for 刷新同一面板）。
	# BUG 11.19：static is_open 跨局残留而 current 已失效时，不能吞掉这一下 E，
	# 否则 open_for() 永远等不到调用、窗口开不起来。只在面板实例仍有效时吞键。
	if SupplyUIX.is_open and SupplyUIX.current != null \
			and is_instance_valid(SupplyUIX.current):
		SupplyUIX.close_current()
		return true
	return false


## 纯客户端的 E：按 _e_candidates()[_e_index] 选中项做纯 UI / 意图动作。
##
## 不能直接调 `_try_interact()`：搜刮、捡拾、交付这些会改世界状态，客户端
## 本地跑一遍就等于私开一次，和服务器账对不上。E 的输入位始终照常上报，
## 服务器替身据 net_service.gd 附带的选中索引重放 `_try_interact()` 裁决世界
## 状态；这里只负责本机面板 / 提示，以及 supply 领取界面这类只在 UI 侧存在
## 的动作（C4）。一次按 E 至多落地一个动作：模态兜底与 match 都是单选。
func _try_interact_ui() -> void:
	if _search != null and _search.host is StoreFixture:
		store_explicit_edge = true
		finish_store_search()
		return
	# 前置模态兜底：面板开着按 E = 关、搜刮中按 E = 收手、倒地 / 骑乘让位。
	# 与选中项无关，保留既有语义（关面板 / 搜刮收手 / 倒地 / 无目标提示不回归）。
	if _close_open_panel():
		return
	# E 永远绑定交互键：搜刮中不再静默吞键，本地收手并通知服务器替身，
	# 避免服务器 _search 一直挂着、之后每一次 E 都被挡掉。
	if _search != null:
		_close_legacy_search()
		return
	if is_riding() or (_medical != null and _medical.is_downed()):
		return
	# BUG-226 联机链路：按滚轮选中的候选 kind 分派，不再由固定优先级
	# （unload / logi）抢走 E。候选列表与 _try_interact() 同源，两端 _e_index
	# 由 net_service.gd 随输入位对齐，联机下选中的候选才会真正被执行。
	var list := _e_candidates()
	if list.is_empty():
		store_explicit_edge = _store_focus.blocked_by_busy_fixture
		if _inventory != null:
			_inventory.notice.emit(_store_focus.status if store_explicit_edge else "附近没有可交互目标")
		return
	var c: Dictionary = list[_e_index]
	match str(c.get("kind", "")):
		"store_fixture":
			store_explicit_edge = true
			var ns := NetService.of(get_tree())
			if ns != null: ns.request_shop("fixture_open",[(c.node as StoreFixture).fixture_id,get_aim_point()])
		"unload":
			# BUG.62 r2 / 附 A / C4：卸货意图随 interact 输入位上报，服务器替身
			# 重放 _try_interact() → _try_logi() → LogiTrader.deliver() 落账。
			# 本地只给中性「已提交」提示，不结算、不断言结果（本地 carried_count
			# 与服务器 deliver_carried 不同源）；最终文案只由权威回执给，避免双重提示。
			if _inventory != null:
				_inventory.notice.emit("卸货请求已提交，等待服务器结算")
		"supply":
			# BUG-224：补给领取界面是纯 UI 动作，不改世界状态（C4）。领取本身
			# 由 supply_ui.gd 走既有 request_supply_claim / 回执链路，不在本地落账。
			SupplyUIX.open_for(self, c.get("node"))
		"logi":
			# 设施 / 商人面板：纯 UI。买卖 / 采集走 request_shop / 服务器结算后
			# 回执对账，本地不碰账本。沿用既有站点类型分派（见 _open_logi_ui）。
			_open_logi_ui(c.get("node"))
		_:
			# search / pickup / rescue / riding / vehicle / closed：改世界状态或由
			# VehicleManager 同帧接手，纯客户端一律让位给服务器替身（E 输入位
			# 照常上报），本地不改世界状态、不抢 E 沿（C4 / net_mp 79/0）。
			pass


## 设施 / 商人面板的纯 UI 分派（site 由 _try_interact_ui 的 logi 选中项带入，
## 与 _e_candidates() 的 _logi_near() 同源）。只开面板，不碰账本（C4）。
func _open_logi_ui(site: Node3D) -> void:
	if site == null:
		return
	# 商人：面板里的买 / 卖 / 修走 `request_shop`，服务器结算后回执对账。
	if site is ShopMerchant:
		if TraderPanel.current != null:
			TraderPanel.current.open_for(site)
			_logi_poll = 0.0
		return
	if site is LogiSiteV2:
		var v2 := site as LogiSiteV2
		if not LogiVersionState.is_v2():
			return
		# 资源田的采集读条归服务器推进，本机只负责提示
		if v2.role() == LogiSitesV2.ROLE_FIELD:
			return
		var svc := LogiServiceV2.of(get_tree())
		if svc != null and not svc.can_use(FactionDefs.faction_of(self), v2.site_id):
			if _inventory != null:
				_inventory.notice.emit("这是%s的设施，不能操作" % FactionDefs.display_name(
					svc.faction_of(v2.site_id)))
			return
		LogiV2Panel.open_for(site)
		return
	# v1 的采集点同样是读条采集，面板只给精炼厂 / 仓库 / 据点
	if site is LogiNodeSite:
		return
	if LogiPanel.current != null:
		LogiPanel.current.open_for(site)
		_logi_poll = 0.0


## 附近能操作的后勤站点（四种站点各自报 `reach()`，近的优先）。
## 商人摊子（SYS.4）也在这条判定里：它进的是 `shop_site` 组，和后勤站点
## 分开只为了提示文案与落账路径不同，"多近算走到跟前"是同一套。
func _logi_near() -> Node3D:
	var best: Node3D = null
	var bd := INF
	for n in get_tree().get_nodes_in_group("shop_site") \
					+ get_tree().get_nodes_in_group("vehicle_shop_site") \
					+ get_tree().get_nodes_in_group("logi_site") \
					+ get_tree().get_nodes_in_group("logi_v2_site"):
		var s := n as Node3D
		if s == null or not is_instance_valid(s) or not s.has_method("reach"):
			continue
		if not s.visible:
			continue
		# v2 的 trader 只是给 v1 商人 / 回收口摆的棚子（不进 v2 账本）：
		# 它没有面板，算进最近站点会把旁边 LogiTrader 的"按 E 交付"顶掉，
		# 变成"按 E 弹一个空面板"。交互一律交回 v1 那个站点。
		var v2s := s as LogiSiteV2
		if v2s != null and v2s.role() == LogiSitesV2.ROLE_TRADER:
			continue
		var d := global_position.distance_to(s.global_position)
		if d <= float(s.reach()) + 0.001 and d < bd:
			bd = d
			best = s
	return best


## 停手：从采集点走到仓库按 E、开始搜东西、上车，都不该还在挖。
## "走开就断"由采集点自己判（`LogiNodeSite._far`），这里只管主动收手。
func _logi_stop_harvest() -> void:
	for n in get_tree().get_nodes_in_group("logi_site"):
		var s := n as LogiNodeSite
		if s != null and s.harvesting(self):
			s.stop()
	for n in get_tree().get_nodes_in_group("logi_v2_site"):
		var s2 := n as LogiSiteV2
		if s2 != null and s2.harvesting(self):
			s2.stop()


## 面板开着时的每帧维护：人走开就自动收面板，进度 / 库存按 0.5 s 重画。
## 面板自己不接信号也不落账，重画一次是最不会漏的做法。
## 两个面板共用这一套：哪个开着维护哪个。任务日志页（J 开的）不跟着走开收，
## `closes_on_walk_away()` 就是为它留的口子。
func _logi_tick(delta: float) -> void:
	if TraderPanel.is_open:
		if TraderPanel.current == null:
			return
		if TraderPanel.current.closes_on_walk_away() and _logi_near() == null:
			TraderPanel.current.close()
			return
	elif LogiPanel.is_open:
		if LogiPanel.current == null:
			return
		if _logi_near() == null:
			LogiPanel.current.close()
			return
	elif LogiV2Panel.is_open:
		# v2 设施面板：走开就关；原地时 0.5s 轮询一次重画（库存 / 进度会自己变）
		if _logi_near() == null:
			LogiV2Panel.close_current()
			return
	else:
		return
	_logi_poll += delta
	if _logi_poll < 0.5:
		return
	_logi_poll = 0.0
	if TraderPanel.is_open and TraderPanel.current != null:
		TraderPanel.current.refresh()
	elif LogiPanel.current != null:
		LogiPanel.current.refresh()
	elif LogiV2Panel.is_open:
		LogiV2Panel.current.refresh()


## 站在站点前那行提示。正在挖的采集点显示读条百分比，其余三种站点自己报。
func _logi_hint(site: Node3D) -> String:
	var nd := site as LogiNodeSite
	if nd != null and nd.harvesting(self):
		return "采集中 %d%%（走开即停）" % int(roundf(nd.progress() * 100.0))
	var v2 := site as LogiSiteV2
	if v2 != null and v2.harvesting(self):
		return "采集中 %d%%（走开即停）" % int(roundf(v2.progress() * 100.0))
	if v2 != null and v2.role() != LogiSitesV2.ROLE_FIELD:
		var svc := LogiServiceV2.of(get_tree())
		if svc != null and not svc.can_use(FactionDefs.faction_of(self), v2.site_id):
			return "敌队设施（%s）· 不能操作" % FactionDefs.display_name(
				svc.faction_of(v2.site_id))
	return site.logi_prompt() if site.has_method("logi_prompt") else ""


## 屏幕下方那行提示：能搜写搜索，能捡写捡起，都没有就空着。
func _update_prompt() -> void:
	if _hud == null:
		return
	# 区域提示（S-36）：安全区 / 主战场 / 野外，跟着人走，不受下面这些分支影响
	_hud.set_zone_hint(str(zone_hint_provider.call()) if zone_hint_provider.is_valid() else RaidZone.hint_at(global_position))
	# BUG-226：把完整候选列表 + 选中项推给现成 HUD 提示层绘制（单列高亮）。
	# 倒地 / 阵亡 / 救援读条期间不显示列表；其余状态每帧刷新（走开即清空）。
	var show_opts := (_medical == null or (not _medical.is_dead() and not _medical.is_downed())) and not is_rescuing()
	if not show_opts: _store_focus.highlight(self,null,false,"")
	_hud.set_interact_options(_e_candidates() if show_opts else [], _e_index if show_opts else 0)
	# BUG.45：DEAD 是终态，不显示倒计时 / 救助读条，也不允许被搜索提示覆盖。
	if _medical != null and _medical.is_dead():
		_hud.set_prompt(ShootingHud.DEAD_PROMPT)
		return
	if _medical != null and _medical.is_downed():
		_hud.set_prompt("%.0fs · %s" % [_medical.remaining(), ShootingHud.DOWNED_PROMPT])
		return
	if is_rescuing():
		var pct := int(round(_rescue_target.get_medical_state().rescue_progress * 100.0))
		_hud.set_prompt("%s %s %d%%（移动 / 开火 / 受伤会中断）" % [
			"电击" if _rescue_mode == PlayerMedicalState.RescueMode.AED else "扶起",
			_target_name(_rescue_target), pct])
		return
	var downed_ally := _nearest_downed_ally(RescueTuning.MARKER_RANGE)
	if downed_ally != null:
		var d := global_position.distance_to(downed_ally.global_position)
		var prompt := ""
		if d <= RescueTuning.REVIVE_RANGE:
			prompt = "按 E 扶起 %s（%.0fs）" % [
				_target_name(downed_ally), RescueTuning.REVIVE_TIME]
			if has_aed():
				prompt += " · X 除颤"
		else:
			prompt = "%s 倒地 %.0fm · 靠近后 E 扶起 / X 除颤" % [
				_target_name(downed_ally), d]
		_hud.set_prompt(prompt)
		return
	if _search != null:
		_hud.set_prompt("")
		return
	if not _store_focus.status.is_empty():
		_hud.set_prompt(_store_focus.status)
		return
	# 正在读条（吃东西 / 包扎）：提示行让给它，玩家得看见还剩多久
	if _inventory != null and _inventory.is_using():
		_hud.set_prompt("%s（别动：开火 / 翻滚 / 挨打都会中断）" % _inventory.use_hint())
		return
	# BUG.62：「何时可卸货」提示，优先于搜刮（与 _e_candidate 同源），
	# 文案与 raid_zone.gd HINT_SAFE 的「卸货」口径一致。
	var trader := _unload_trader()
	if trader != null:
		_hud.set_prompt(_unload_hint(trader))
		return
	var s := SearchState.nearest(global_position)
	if s != null:
		_hud.set_prompt("按 E 搜索 %s" % s.label)
		return
	var lg := _logi_near()
	if lg != null:
		_hud.set_prompt(_logi_hint(lg))
		return
	var wi := WorldItem.nearest(global_position)
	if wi != null and wi.stack != null and wi.stack.data != null:
		_hud.set_prompt("按 E 捡起 %s x%d" % [wi.stack.data.display_name, wi.stack.count])
		return
	_hud.set_prompt("")


## 走过去按 E 把最近的那坨捡起来，捡不完的留在地上。
func _try_pickup() -> void:
	var item := WorldItem.nearest(global_position)
	if item == null or item.stack == null or item.stack.data == null:
		return
	# NET-14：权威侧先抢 200 ms 所有者锁。抢不到说明同一落点刚被别人
	# 受理过 —— 下一帧再试，而不是各拿一半。
	var ns0 := NetService.of(get_tree())
	if ns0 != null and not ns0.acquire_pickup_lock(item.global_position, net_id):
		return
	var data := item.stack.data
	var want := item.stack.count
	var left := _inventory.pickup(data, want)
	var got := want - left
	if got > 0:
		# 联机：捡走多少要广播给客户端跟着减。落点先取好 —— 捡空的那坨当场排队删除，
		# 等删完再问位置就问不到了（两端一致的是落点，不是自动生成的节点名）。
		var at := item.global_position
		item.take(got)
		var ns := NetService.of(get_tree())
		if ns != null:
			ns.note_loot_taken(at, got)
		_inventory.notice.emit("捡起 %s x%d" % [data.display_name, got])
		# 搜刮价值（S-05 结算统计）：按物品单价 × 数量记，账只记在 RaidService 上
		var raid := RaidService.of(get_tree())
		if raid != null:
			raid.add_loot_value(float(data.value) * float(got))
	elif left > 0:
		_inventory.notice.emit("背包满了，捡不下 %s" % data.display_name)


# ---------- animation ----------

func _clip(anim_name: String) -> AnimationNodeAnimation:
	var n := AnimationNodeAnimation.new()
	n.animation = LIB + "/" + anim_name
	return n


func _build_anim_tree() -> void:
	var bs := AnimationNodeBlendSpace2D.new()
	bs.min_space = Vector2(-1.0, -1.0)
	bs.max_space = Vector2(1.0, 1.0)
	bs.auto_triangles = true
	bs.add_blend_point(_clip("Idle"), Vector2(0.0, 0.0))
	bs.set_blend_point_name(0, "Idle")
	bs.add_blend_point(_clip("Walk_Forward"), Vector2(0.0, 1.0))
	bs.set_blend_point_name(1, "Walk_Forward")
	bs.add_blend_point(_clip("Walk_Backward"), Vector2(0.0, -1.0))
	bs.set_blend_point_name(2, "Walk_Backward")
	bs.add_blend_point(_clip("Walk_Left"), Vector2(-1.0, 0.0))
	bs.set_blend_point_name(3, "Walk_Left")
	bs.add_blend_point(_clip("Walk_Right"), Vector2(1.0, 0.0))
	bs.set_blend_point_name(4, "Walk_Right")

	var dodge := AnimationNodeOneShot.new()
	# the clip is short (0.35 s); long fades would swallow the roll itself
	dodge.fadein_time = 0.05
	dodge.fadeout_time = 0.08

	var tree := AnimationNodeBlendTree.new()
	tree.add_node("Locomotion", bs)
	tree.add_node("Dodge", dodge)
	tree.add_node("DodgeClip", _clip("DodgeRoll_Forward"))
	tree.connect_node("Dodge", 0, "Locomotion")
	tree.connect_node("Dodge", 1, "DodgeClip")
	tree.connect_node("output", 0, "Dodge")
	_anim_tree.tree_root = tree


func _update_anim() -> void:
	var speed := _last_speed
	var ratio := clampf(speed / maxf(current_walk_speed(), 0.001), 0.0, 1.0)
	var local := Vector3(velocity.x, 0.0, velocity.z)
	var blend := Vector2.ZERO
	if local.length_squared() > 0.0001:
		local = Basis(Vector3.UP, -_facing_yaw) * local.normalized()
		blend = Vector2(local.x, local.z) * ratio
	_anim_tree.set("parameters/Locomotion/blend_position", blend)


# ---------- movement ----------

## 倒地原地等待：只保留重力与落地校正，不读任何移动 / 动作输入。
func _downed_move(delta: float) -> void:
	_tick_fall(delta)
	_probe_ground()
	var vel := velocity
	var flat := Vector2(vel.x, vel.z).move_toward(Vector2.ZERO,
		_accel_now(false) * delta)
	vel.x = flat.x
	vel.z = flat.y
	vel = _vehicle_exit_motion(vel, delta)
	vel.y -= GRAVITY * delta
	velocity = vel
	move_and_slide()
	_last_speed = Vector2(velocity.x, velocity.z).length()
	_sprinting = false
	if _attributes != null:
		_attributes.running = false
		_attributes.dodging = false
	_update_anim()
	if global_position.y < fall_reset_y:
		global_position = _spawn
		velocity = Vector3.ZERO
		_last_speed = 0.0


func _physics_process(delta: float) -> void:
	# 木偶不自己解算物理：位置由 20 Hz 的权威包插值过去，
	# 自己再跑一遍移动只会和服务器下发的位姿互相拽。
	if net_role == NetDefs.Avatar.PUPPET:
		_puppet_tick(delta)
		return
	# BUG.45：DEAD 期间同样只保留重力，不允许任何位移 / 开火。
	if _medical != null and (_medical.is_downed() or _medical.is_dead()):
		_downed_move(delta)
		return
	if _manual_lock:
		# 手册打开时只锁本机操作：车上继续跟随座位，车下只保留重力。
		if _vehicle != null:
			_riding_tick(delta)
			if _weapon != null:
				_weapon.set_move_ratio(0.0)
			_sprinting = false
			if _attributes != null:
				_attributes.running = false
				_attributes.dodging = false
			return
		var hold := velocity
		hold.x = 0.0
		hold.z = 0.0
		hold.y -= GRAVITY * delta
		velocity = hold
		move_and_slide()
		_last_speed = 0.0
		_sprinting = false
		if _attributes != null:
			_attributes.running = false
			_attributes.dodging = false
		return
	_flash_blind_left = maxf(_flash_blind_left - delta, 0.0)
	_weapon_tick(delta)
	if _vehicle != null:
		_riding_tick(delta)
		return
	_tick_fall(delta)
	_probe_ground()
	if _search_lock:
		# 搜索中定身：输入一律不读，只剩重力把自己压在地上
		var hold := velocity
		hold.x = 0.0
		hold.z = 0.0
		hold.y -= GRAVITY * delta
		velocity = hold
		move_and_slide()
		_last_speed = 0.0
		_sprinting = false
		if _attributes != null:
			_attributes.running = false
			_attributes.dodging = false
		return
	var input := _move_vec()
	var wish := Vector3(input.x, 0.0, input.y)
	if absf(_view_yaw) > 0.0001:
		wish = wish.rotated(Vector3.UP, _view_yaw)
	# 落地硬直（F-05）：这一段时间人不听使唤，只能站住挨摔
	if _stun_time > 0.0:
		_stun_time -= delta
		wish = Vector3.ZERO
	if wish.length() > 1.0:
		wish = wish.normalized()

	if _dodge_cooldown > 0.0:
		_dodge_cooldown -= delta

	var vel := velocity

	# 冲刺：按住 sprint + 有移动输入 + 耐力够（本体 CanRun()：低于 20% 起不来）
	# BUG-244：力竭闩。用 _pressed（按住语义）而非 _just，不消费上升沿，
	# 避免重演 11/18 的吞键事故；松开且耐力回到 20% 才允许再次起跑。
	if not _pressed("sprint") \
			and (_attributes == null or _attributes.stamina.ratio() >= 0.2):
		_sprint_locked = false
	_sprinting = _dodge_time <= 0.0 and wish.length_squared() > 0.01 \
		and _pressed("sprint") \
		and not _sprint_locked \
		and (not FeelTuning.FRACTURE_NO_SPRINT or not _fractured()) \
		and (_attributes == null or _attributes.stamina.can_run())
	# BUG-244：归零瞬间强制退跑，不等下一物理帧被动重算 can_run()。
	# 消耗在渲染帧、判定在物理帧，跨帧会让「耐力 0 却还在跑」持续数帧。
	if _attributes != null and _attributes.stamina.current <= 0.0:
		_sprinting = false
		_sprint_locked = true
	if _attributes != null:
		_attributes.running = _sprinting
		# 翻滚标志是本地 UI 镜像（不进协议），与动画同源：_dodge_time>0 即翻滚。
		_attributes.dodging = _dodge_time > 0.0

	if _dodge_time > 0.0:
		_dodge_elapsed += delta
		_dodge_time -= delta
		# 本体 `CA_Dash` 的速度是 `speedCurve` 驱动的（IL 4408 / 4428）：
		# 起步满速、末段收力，鱼跃感就是这么来的；不是一条恒定速度。
		var sp := _dodge_speed() \
			* FeelTuning.dash_curve_at(_dodge_elapsed / maxf(FeelTuning.DASH_TIME, 0.0001)) \
			* FeelTuning.ground_speed_mult(_ground_kind)
		vel.x = _dodge_dir.x * sp
		vel.z = _dodge_dir.z * sp
		_face_dodge(delta)
		if _dodge_time <= 0.0:
			_end_dodge()
			# 翻滚结束把速度交还给正常移动（本体 `CA_Dash.OnStop` IL 4420）
			var out := _dodge_dir * current_run_speed()
			vel.x = out.x
			vel.z = out.z
	elif _just("dodge") and _dodge_cooldown <= 0.0 and _can_dodge():
		_start_dodge(wish)
		vel.x = _dodge_dir.x * _dodge_speed() * FeelTuning.dash_curve_at(0.0)
		vel.z = _dodge_dir.z * _dodge_speed() * FeelTuning.dash_curve_at(0.0)
	else:
		_update_facing(delta)
		var speed_scale := 1.0 if _weapon == null else _weapon.get_move_multiplier()
		# 负重 / buff / 装备的修正都已经在属性表里算完，这里只乘武器自身的系数
		var goal := wish * _move_speed() * speed_scale * FeelTuning.ground_speed_mult(_ground_kind)
		# 本体是 `Vector3.MoveTowards(velocity, target, acc * dt)`（IL 10719）——
		# **线性**加速，不是 lerp：lerp 是指数逼近，起步快、到顶前一段慢吞吞，
		# 而且永远到不了目标速度。地面材质只压加速度这一档。
		var acc := _accel_now(wish.length_squared() > 0.01) * FeelTuning.ground_acc_mult(_ground_kind)
		var flat := Vector2(vel.x, vel.z).move_toward(Vector2(goal.x, goal.z), acc * delta)
		vel.x = flat.x
		vel.z = flat.y

	# 翻滚时收起模型自带的那把枪：它会跟着手骨甩到地面以下
	if _model_gun != null:
		_model_gun.visible = _dodge_time <= 0.0

	vel = _vehicle_exit_motion(vel, delta)
	vel.y -= GRAVITY * delta
	velocity = vel
	# move_and_slide 会把撞墙方向的速度清零，所以先留一份"想走多远"
	var want_flat := Vector2(vel.x, vel.z)
	var before := global_position
	move_and_slide()
	_try_step(before, want_flat * delta)

	_last_speed = Vector2(velocity.x, velocity.z).length()
	_emit_move_noise(delta)
	_update_anim()
	# 掉出世界的兜底：低于 fall_reset_y 直接回出生点。这段原本就挂在
	# _physics_process 尾部，被 rust_ratio 插队后成了够不着的死代码，放回原位。
	if global_position.y < fall_reset_y:
		global_position = _spawn
		velocity = Vector3.ZERO
		_last_speed = 0.0
		_end_dodge(_dodge_time > 0.0)


## 这一帧的加 / 减速度（m/s²）。本体 `UpdateNormalMove`（IL 10689-10719）：
## 有输入时 `num = running ? runAcc : walkAcc`，**没有输入时也是 walkAcc**
## （IL 10693）—— 也就是说本体没有独立的刹车常量，刹车和起步一样快。
func _accel_now(has_input: bool) -> float:
	if _attributes != null:
		if _sprinting and has_input:
			return _attributes.stats.run_acc()
		return _attributes.stats.walk_acc()
	if _sprinting and has_input:
		return FeelTuning.RUN_ACC
	return FeelTuning.WALK_ACC


## 骨折没有？骨折的人跑不起来，走路也瘸（F-08）。
func _fractured() -> bool:
	return _attributes != null and _attributes.fractured()


## 走路 / 奔跑发出震动（文档 §2.2：蹲行 1 / 步行 3 / 奔跑 6，有效半径 8~35 m）。
## 站着不动几乎不产生震动 —— "沉默是真实资源"这条设计就是从这儿来的。
## 骑乘时车自己会发声（vehicle.gd 的 vehicle_move / vehicle_idle），人不重复发。
func _emit_move_noise(delta: float) -> void:
	if _vehicle != null:
		_noise_timer = 0.0
		return
	_noise_timer -= delta
	if _noise_timer > 0.0:
		return
	# F-10：跑起来的步频比走路快一点，翻滚另算一档
	if _dodge_time > 0.0:
		_noise_timer = FeelTuning.NOISE_INTERVAL
	elif _sprinting:
		_noise_timer = FeelTuning.NOISE_INTERVAL_SPRINT
	else:
		_noise_timer = FeelTuning.NOISE_INTERVAL
	# 锈住了的人更吵（S3 §3.2）：只放大强度，不放大半径 —— 你的动作更响，
	# 不是你的声音传得更远。被咬 → 更响 → 更大 POI → 更多蜂群 → 被咬更多。
	var sc := RustRepair.noise_scale(rust_ratio())
	if _dodge_time > 0.0:
		sc *= FeelTuning.NOISE_DODGE_SCALE
		NoiseBus.emit("run", global_position, str(get_instance_id()), sc)
	elif _last_speed > 0.2:
		sc *= FeelTuning.NOISE_RUN_SCALE if _sprinting else FeelTuning.NOISE_WALK_SCALE
		NoiseBus.emit("run" if _sprinting else "walk", global_position, str(get_instance_id()), sc)


## 跌落（F-05）：离地时记下最高点，落地时拿它算落差。
## 只有"这一帧刚落地"才结算，站在地上不动不会反复扣血。
func _tick_fall(delta: float) -> void:
	if _vehicle_exit_pending:
		_tick_vehicle_exit_fall()
		return
	var on_floor := is_on_floor()
	if not on_floor:
		_fall_apex = maxf(_fall_apex, global_position.y)
	elif not _was_on_floor:
		_apply_fall(_fall_apex - global_position.y)
		_fall_apex = global_position.y
	_was_on_floor = on_floor


## 按落差给硬直 / 扣血（F-05）。三档阈值都写在 `FeelTuning` 里。
## 回归测试读 `_last_fall_damage` / `_last_fall_stun`。
func _apply_fall(drop: float) -> void:
	_last_fall_damage = 0.0
	_last_fall_stun = 0.0
	if drop <= FeelTuning.FALL_SAFE_HEIGHT:
		return
	if drop >= FeelTuning.FALL_STUN_HEIGHT:
		_last_fall_stun = FeelTuning.FALL_STUN_TIME
		_stun_time = maxf(_stun_time, _last_fall_stun)
	if drop < FeelTuning.FALL_DAMAGE_HEIGHT:
		return
	var dmg := minf(
		(drop - FeelTuning.FALL_DAMAGE_HEIGHT) * FeelTuning.FALL_DAMAGE_PER_M,
		FeelTuning.FALL_MAX_DAMAGE)
	_last_fall_damage = dmg
	if _attributes == null or _attributes.health == null:
		return
	# 摔伤是真实伤害：不吃护甲，本体也是这么走的
	var info := DamageInfo.new()
	info.damage_value = dmg
	info.damage_type = DamageInfo.DamageType.REAL
	info.ignore_armor = true
	info.damage_point = global_position
	_attributes.health.hurt(info)


## 脚下是什么地面（F-09）。水体 / 泥 / 雪各压一档速度与加速度，
## 判定靠物理层 + 碰撞体上的 `ground` 元数据（`water` / `mud` / `snow`）。
func _probe_ground() -> void:
	if get_world_3d() == null:
		return
	if not is_on_floor():
		return
	var q := PhysicsRayQueryParameters3D.create(
		global_position + Vector3.UP * 0.6,
		global_position + Vector3.DOWN * 0.9)
	q.collision_mask = FeelTuning.GROUND_MASK
	var excl: Array[RID] = [get_rid()]
	# F-33：GROUND_MASK 与部位命中盒同为第 8 层，脚下射线会先撞到自己的
	# 腹部盒，读出来的"地面材质"永远是 default，把水/泥/雪判定吃掉了。
	excl.append_array(hit_box_rids())
	q.exclude = excl
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	if hit.is_empty():
		_ground_kind = "default"
		return
	var body := hit["collider"] as Node
	_ground_kind = str(body.get_meta(&"ground", "default")) if body != null else "default"


## 被蜂群咬中：加锈蚀（§3.4）。掉的是钱包不是血条。
func add_rust(amount: float) -> float:
	var attrs := get_attributes()
	return attrs.add_rust(amount) if attrs != null else 0.0


func rust_value() -> float:
	var attrs := get_attributes()
	return attrs.rust if attrs != null else 0.0


## 当前所在位置的锈雾浓度 0..1（S2）。HUD 的腐蚀读数、S3 的卡壳率都读它。
func fog_density() -> float:
	return RustFog.density_at(global_position)


## 站在雾里就灌锈蚀（S2 §3.2）。速率 × 浓度 × delta，浓度 1.0 下约 4.8 分钟满。
func _tick_fog(delta: float) -> void:
	if _attributes == null:
		return
	RustFog.corrode(_attributes, global_position, delta)



## 锈蚀比例 0~1（S3：走路更响、枪更容易卡都读它）。
func rust_ratio() -> float:
	return 0.0 if _attributes == null else _attributes.rust_ratio()


## 这一帧的移动速度上限：冲刺用 RunSpeed，否则 WalkSpeed。
## 两条都已经在属性表里乘过 Moveability 和 Buff_Weight_* 的修正。
func _move_speed() -> float:
	var base := current_run_speed() if _sprinting else current_walk_speed()
	# 骨折（F-08）：腿断了就是瘸，直接压目标速度
	if _fractured():
		base *= FeelTuning.FRACTURE_SPEED_MULT
	# 导线草（锈潮 S2b / 设定 §4.2）：徒步也减速，但比车轻 —— 草主要缠轮子
	# 背着主城核心时再乘一层（锈潮 S7 / 设定 §6.5-2「核心会拖慢你」）：
	# 没背核心时 RustCore.carrier_speed_mult() 返回 1.0，等于没改
	var out := base * RustWire.foot_mult(global_position) * RustCore.carrier_speed_mult(self)
	if LogiVehicleBridge.carrying_crate(self):
		out *= 0.7
	return out


## 翻滚速度用属性表的 DashSpeed（本体 `CA_Dash` 读的也是这条）。
func _dodge_speed() -> float:
	return _attributes.stats.dash_speed() if _attributes != null else FeelTuning.DASH_SPEED


## 翻滚无敌帧（F-03）。本体没有显式无敌，是靠 hitbox 在翻滚中挪开躲伤害的；
## 这里按动画的离地段给一段，起止写在 `FeelTuning.DASH_INVULN_*`。
func dodge_invulnerable() -> bool:
	if _dodge_time <= 0.0:
		return false
	var t := _dodge_elapsed
	return t >= FeelTuning.DASH_INVULN_START and t <= FeelTuning.DASH_INVULN_END


## 翻滚一次扣 10 点耐力，不够就起不来（本体 `CA_Dash.OnStart()`）。
func _can_dodge() -> bool:
	if LogiVehicleBridge.carrying_crate(self):
		return false
	if _attributes == null:
		return true
	# F-06：超重到 DashSpeed 归零时，翻滚本身就起不来
	if _attributes.stats.dash_speed() <= 0.001:
		return false
	# BUG.66：翻滚与奔跑共用同一份 _attributes.stamina 账本，耐力不足必须被拒。
	# 不能只依赖 use()：use() 对 amount<=0 无条件放行（item_defs.gd 的
	# DASH_STAMINA_COST 是运行时可变 static var），运行时一旦被热改成 <=0 就会
	# 「零消耗、无条件」放行翻滚，出现「耐力 0 仍能翻滚」。这里先把消耗值与当前
	# 耐力在同一份账本上显式卡死；use() 对外「够就扣 10、不够就拒绝不扣」的
	# 语义保持不变。
	var cost := ItemDefs.DASH_STAMINA_COST
	if cost <= 0.0 or _attributes.stamina.current < cost:
		return false
	return _attributes.stamina.use(cost)


## 骑乘时角色不参与任何移动：位置由载具每帧按到座位锚点上，
## 这里只处理朝向（司机跟车头、乘客跟准星）和动画（坐着 = idle）。
func _riding_tick(delta: float) -> void:
	_last_speed = absf(_vehicle.speed())
	if _seat_index == 0:
		_facing_yaw = _vehicle.heading()
		_model_pivot.rotation.y = _facing_yaw
	else:
		_update_facing(delta)
	_anim_tree.set("parameters/Locomotion/blend_position", Vector2.ZERO)
	if _model_gun != null:
		_model_gun.visible = true
	if _weapon != null:
		_weapon.set_move_ratio(clampf(_last_speed / maxf(_vehicle.max_speed(), 0.001), 0.0, 1.0))


# 被矮台挡住时，向前探一个高度差不超过 STEP_HEIGHT 的落脚面并抬上去。
# 只做垂直抬升：抬起来后就不被挡了，接下来的正常移动会把角色推到台面上。
func _try_step(before: Vector3, want: Vector2) -> void:
	if want.length() < 0.001:
		return
	var got := Vector2(global_position.x - before.x, global_position.z - before.z)
	if got.length() > want.length() * 0.7:
		return
	if not is_on_floor():
		return
	var world := get_world_3d()
	if world == null:
		return
	var dir3 := Vector3(want.x, 0.0, want.y).normalized()
	var probe := global_position + dir3 * FeelTuning.STEP_REACH
	var q := PhysicsRayQueryParameters3D.create(
		probe + Vector3.UP * (FeelTuning.STEP_HEIGHT + 0.1),
		probe + Vector3.DOWN * 0.1)
	var excl: Array[RID] = [get_rid()]
	q.exclude = excl
	var hit := world.direct_space_state.intersect_ray(q)
	if hit.is_empty():
		return
	var surface := hit.get("collider") as CollisionObject3D
	if surface != null and surface.is_in_group(&"no_auto_step"):
		return
	var top: float = (hit["position"] as Vector3).y
	var rise := top - global_position.y
	if rise <= FeelTuning.STEP_EPS or rise > FeelTuning.STEP_HEIGHT:
		return
	var saved := global_position
	global_position.y = top + FeelTuning.STEP_EPS
	if test_move(global_transform, Vector3.ZERO):
		global_position = saved
		return
	# 抬起的同时把这一帧的水平位移补上。只垂直瞬移的话，下一帧move_and_slide
	# 又会贴着台阶立面被弹回来，门框、地坪边缘这种窄地方会原地卡住。
	var move3 := Vector3(want.x, 0.0, want.y)
	if not test_move(global_transform, move3):
		global_position += move3
	else:
		for f in [0.6, 0.3]:
			if not test_move(global_transform, move3 * f):
				global_position += move3 * f
				break
	velocity.y = 0.0


func _update_facing(delta: float) -> void:
	var to_aim := _aim_point - global_position
	to_aim.y = 0.0
	# 本体 `UpdateAiming`（IL 10620）：0.6 m 以内不转向准星，
	# 否则贴脸时目标角会围着自己抖，模型原地抽搐。
	if to_aim.length_squared() < AIM_FACE_MIN_DIST * AIM_FACE_MIN_DIST:
		return
	var target_yaw := atan2(to_aim.x, to_aim.z)
	# 两档转向（F-04）：瞄准 / 举枪时快得多，保证枪口方向跟得上手。
	# 条件本体是 `IsAiming()`（IL 7888），不是"按住开火键"
	var rate := _turn_speed()
	# 本体是 `Quaternion.RotateTowards(rotation, to, turnSpeed * dt)`（IL 10752）：
	# **匀速**转向，不是 lerp_angle —— lerp 是越接近越慢，转不到位也拖泥带水
	_facing_yaw = FeelTuning.rotate_toward_angle(_facing_yaw, target_yaw, deg_to_rad(rate) * delta)
	# 转身绕模型自身的可视中心（ModelPivot），而不是碰撞体原点
	_model_pivot.rotation.y = _facing_yaw


## 这一帧的身体转向速度（度/秒）。属性表里的 TurnSpeed / AimTurnSpeed
## 已经乘过 Moveability，所以负重会自然地把转身也一起拖慢（F-06）。
func _turn_speed() -> float:
	if _attributes != null:
		return _attributes.stats.aim_turn_speed() if is_aiming() else _attributes.stats.turn_speed()
	return FeelTuning.AIM_TURN_SPEED if is_aiming() else FeelTuning.TURN_SPEED


func _start_dodge(wish: Vector3) -> void:
	if wish.length_squared() > 0.01:
		_dodge_dir = wish.normalized()
	else:
		_dodge_dir = Vector3(sin(_facing_yaw), 0.0, cos(_facing_yaw))
	_dodge_time = FeelTuning.DASH_TIME
	_dodge_elapsed = 0.0
	# 冷却是从**动作结束**起算的（IL 4384），起手这里不预扣
	_dodge_cooldown = 0.0
	# 本体的 `DashCanControl = 0`，所以 `CA_Dash.OnStart` 走 `ForceTurnTo`
	# （IL 4411）起手瞬间就把身体对齐到翻滚方向；能控向的角色才走匀速转向
	if _attributes == null or not _attributes.stats.dash_can_control():
		_facing_yaw = atan2(_dodge_dir.x, _dodge_dir.z)
		_model_pivot.rotation.y = _facing_yaw
	# the gun hangs off the Player node and would stay bolt upright while the
	# duck tumbles, and it cannot fire anyway during a dodge
	if _weapon != null:
		_weapon.visible = false
	_anim_tree.set("parameters/Dodge/request", AnimationNodeOneShot.ONE_SHOT_REQUEST_FIRE)


## 翻滚结束。冷却从这一刻起算（本体 `Time.time - lastEndTime < coolTime`，IL 4384），
## 原实现写成 `DODGE_TIME + DODGE_COOLDOWN` 是把冷却当成"从起手算"才多添的那一次时长。
## `from_roll`：这次调用是不是真的在收一次翻滚。冷却只能在这种时候起算 ——
## 不能在这里再判 `_dodge_time > 0.0`，因为正常结束那条路径是先把 `_dodge_time`
## 减到 <= 0 才调过来的，在函数里看它已经是 0，冷却就永远起不来（F-03）。
func _end_dodge(from_roll := true) -> void:
	_dodge_time = 0.0
	_dodge_elapsed = 0.0
	if from_roll:
		_dodge_cooldown = FeelTuning.DASH_COOLDOWN
	if _weapon != null:
		_weapon.visible = true


# The roll always plays along the character's local +Z, so the body has to be
# turned onto the dodge direction or the duck would tumble sideways.
# 和平时转身一样只转 ModelPivot：转 Player 根节点的话，翻滚结束后那个偏转角
# 会永久留在根节点上，模型朝向就变成「残留偏转 + 瞄准偏转」，再也跟不准准星。
func _face_dodge(delta: float) -> void:
	# DashCanControl = 0：起手已经 ForceTurnTo 对齐过，翻滚中不再转向
	if _attributes == null or not _attributes.stats.dash_can_control():
		return
	var target_yaw := atan2(_dodge_dir.x, _dodge_dir.z)
	_facing_yaw = FeelTuning.rotate_toward_angle(
		_facing_yaw, target_yaw, deg_to_rad(FeelTuning.DODGE_TURN_SPEED) * delta)
	_model_pivot.rotation.y = _facing_yaw
