class_name NetService
extends Node
## 联机服务：角色判定（CLI）、玩家替身的生成 / 清理、输入上报、权威状态下发、
## 锈潮批量位姿、载具座位、以及一条"客户端请求 → 服务器执行"的交互通道。
##
## 权威边界一句话：**凡是会改世界状态的，只在 `NetDefs.simulates(role)` 为真的那一侧跑。**
## 单机 / 内嵌服务器（LISTEN）在本进程里跑权威逻辑；纯客户端只跑表现，
## 开枪的弹道、命中特效照播，但伤害 / 掉落 / 座位 / 搜刮全部等服务器下发。
##
## 节点路径在两端一致（都挂在 Main 下），所以 RPC 直接打在本节点上；
## 替身的生成没有用 `MultiplayerSpawner`，而是走 `_cli_spawn` 这一条手写通道 ——
## 玩家替身要带队伍、出生点、输入缓冲这些额外状态，Spawner 只搬得动节点本身。
##
## NET v1 增补：会话与注册表由 autoload `NetSession` 托管（握手 / 重连 / ping），
## 这里负责替身与同步，并新增：动作/世界事件流（带序号防重放，NET-07/18）、
## 拾取 200 ms 所有者锁（NET-14）、商店「请求-结算」收口（NET-13）、
## 断线快照与重连恢复（NET-10）、带宽计数（NET-06/24）。

const PLAYER_SCENE := preload("res://games/duckov/scenes/player.tscn")
const StoreFixture := preload("res://games/duckov/scripts/level/shop_search_fixture.gd")
const StoreWire := preload("res://games/duckov/scripts/level/shop_fixture_network.gd")
const AmberArt := preload("res://games/duckov/scripts/fx/amber_round.gd")
var _fixture_e_down := false
var _fixture_e_explicit := false
var _pending_store_states := {}

const BuildingDoor := preload("res://games/duckov/scripts/level/building_swing_door.gd")
## 断线 / 死亡后多久把人送回出生点（秒）
const RESPAWN_DELAY := 5.0
## 客户端上报输入的最小间隔（秒）；按住不动时只按这个频率心跳
const INPUT_HEARTBEAT := 0.05
## 新进玩家选队的最长等待（秒）。超时不回话（老构建 / 机器人）就按人少的一边兜底，
## 免得人连上了却因为没人点面板一直卡在场外没有替身。
const PICK_TIMEOUT := 30.0
## 选队面板。按路径 preload 而不是靠 class_name —— 新文件还没进
## `.godot/global_script_class_cache.cfg` 时，class_name 引用会让本脚本解析失败。
const TEAM_PICK := preload("res://games/duckov/scripts/net/net_team_pick.gd")
## 天气 / 世界摘要同步（NET-11 / NET-12）。boot 时挂为子节点。
const NET_SYNC := preload("res://games/duckov/scripts/net/net_sync.gd")
## 联机 HUD（NET-20 / NET-21 / NET-22）。boot 时只在联机角色下挂。
const NET_HUD := preload("res://games/duckov/scripts/net/net_hud.gd")
## 服务器 GM：HTTP 控制口 + 命令路由。只在权威侧挂，纯客户端不建。
const GM_CONFIG := preload("res://games/duckov/scripts/net/gm_config.gd")
const SERVER_GM := preload("res://games/duckov/scripts/net/server_gm.gd")
const VEHICLE_CARGO_X := preload("res://games/duckov/scripts/vehicle/vehicle_cargo.gd")
const VEHICLE_ITEMS_X := preload("res://games/duckov/scripts/vehicle/vehicle_items.gd")
## BUG.44 ｜ 核心 ↔ 后备箱的规则与意图层（preload，不依赖全局类缓存）
const VEHICLE_CORE_CARGO_X := preload("res://games/duckov/scripts/vehicle/vehicle_core_cargo.gd")
## BUG.55 ｜ 回执要带权威四态，客户端不再靠三字段反推（preload，C1）
const CORE_LOCATOR_X := preload("res://games/duckov/scripts/core_locator.gd")
const GunStore := preload("res://games/duckov/scripts/weapon_build_store.gd")
const VEHICLE_SNAPSHOT_BRIDGE_X := preload("res://games/duckov/scripts/vehicle/vehicle_snapshot_bridge.gd")
const STARTING_KIT := preload("res://games/duckov/scripts/starting_kit.gd")
## SYS.12：完整死亡落地后的一次性基础装备，单机与联机共用。
const RESPAWN_KIT := preload("res://games/duckov/scripts/respawn_kit.gd")
const PURCHASE_GATEWAY := preload("res://games/duckov/scripts/shop/purchase_gateway.gd")
## BUG-224 ｜ 补给领取状态广播的事件 kind。刻意走既有 note_event / _cli_events
## 事件通道、用独立数值，不扩 NetDefs.WorldEvent 枚举、不改方法表（C3）：
## RPC 方法表校验和两端必须一致，net_defs.gd 不在本任务独占范围内。
const SUPPLY_CLAIM_EVENT := 9201
## BUG-226 联机链路：E 候选选中索引随既有 _srv_input 输入位附带。动作位占
## NetDefs 的 bit 0~29（BTN_GIVE_UP = 1<<29），这里用 bit 32 起的 8 位空闲高位
## 携带 _e_index —— 不改 _srv_input 签名、不新增 RPC、不动 RPC 方法表（C3）。
## 高位不在 NetDefs.ACTION_BITS 里，pressed()/just() 永不查询它；旧端不认识
## 这些高位等价于全零（选中 index 0 = 改前行为），混版不会误读成动作位。
const E_INDEX_SHIFT := 32
const E_INDEX_VALUE_MASK := 0xFF
const E_INDEX_BITS := E_INDEX_VALUE_MASK << E_INDEX_SHIFT

## 进程角色
var role: int = NetDefs.Role.OFFLINE
## 主场景（拿出生点、地形高度、挂替身用）
var _main: Node3D = null
## net_id -> Player
var _avatars: Dictionary = {}
## net_id -> 阵营字符串
var _teams: Dictionary = {}
## net_id -> 复活时间戳（服务器侧）
var _respawn_at: Dictionary = {}
## BUG.2：客户端商店请求的 pending 表（req -> {op, args, at}）。
## 断线 / 超时必须清掉，否则 UI 会永远停在“等服务器结算…”。
var _shop_pending: Dictionary = {}
var _shop_pending_t := 0.0
const SHOP_TIMEOUT_SEC := 10.0
## 本地玩家的 net_id（客户端 / 内嵌服务器）；专用服务器为 0
var _local_id := 0
## 客户端：输入序号
var _seq := 0
## 客户端：预测历史 [{seq, pos, yaw}]
var _hist: Array = []
var _input_timer := 0.0
var _state_timer := 0.0
## BUG.38：peer 刚断开时 ENet 的 peers 表还会短暂保留旧 id；0.5 s 内暂停
## 权威广播，避免对失效 peer 发包刷 "Invalid target peer"。
var _peer_grace_until := 0
var _dead_peers: Dictionary = {}
var _ai_timer := 0.0
var _vehicle_timer := 0.0
## BUG.3：载具发送分级（静止 5 Hz / 远处 10 Hz / 近处 20 Hz）
var _veh_last_sent: Dictionary = {}
## BUG.3/10：飞行读数只在变化时发；旋翼角每包带，客户端再做时间推进
var _veh_flight_sig: Dictionary = {}
## 导线草累积网格的下发计时（锈雾本身由 RustFogDriver 每 1/FOG_HZ 推一次）
var _wire_timer := 0.0
## 诊断：DUCKOV_NETSTAT=1 时每 5 s 打一版状态包频率与到达抖动
var _netstat := OS.has_environment("DUCKOV_NETSTAT")
var _netstat_t := 0.0
var _netstat_n := 0
var _netstat_last := 0
var _netstat_jitter := 0.0
var _netstat_rec_n := 0
var _netstat_rec_max := 0.0
## 服务器：已经把哪几只锈潮单位通知过某个客户端（避免每包都带种类下标）
var _ai_seen: Dictionary = {}
## 客户端：单位名 -> 最后一次收到的时刻（毫秒），用来判断"服务器上已经没了"
var _ai_last_seen: Dictionary = {}
## 影子单位多久没被下发就当作没了（毫秒）。给宽限是因为视野半径边缘的单位
## 会反复进出裁剪范围，见一次删一次会在边界上不停重建。
const AI_GONE_MS := 2000
## 服务器：客户端替身表（net_id -> Vehicle）
var _spawn_point := Vector3.ZERO
## 命令行写死的队伍意向（`--team=ally/enemy`）：自动化 / 重连不想点面板时直接带上
var _want_team := ""
## 只有带 `--auto-team` 的机器人进程才把 `--team=` 当"直接回话"；
## 普通客户端即便带了 `--team=`，也照样弹选队面板，只是把那个队标成推荐。
var _auto_team := false
## 服务器：还在等新玩家回队伍选择的 net_id
var _picking: Dictionary = {}
## 事件自增序号（权威侧）；客户端记录最后见到的序号，旧包直接丢（NET-07）
var _event_seq := 0
var _last_event_seq := 0
## 商店请求序号（客户端侧），回执按序号配对
var _shop_req_seq := 0
## 后勤 v2 意图序号（客户端侧）/ 差异包签名与计时（权威侧，NET-16）
var _logi_req_seq := 0
var _logi_sig: Dictionary = {}
var _logi_timer := 0.0
## 上一次发给每个客户端的背包行（权威侧）；5 Hz 直接比对，变了才发
var _pack_last: Dictionary = {}
## 上一次广播的装备槽 + 生效武器槽（权威侧）；切枪 / 穿脱装备后 5 Hz 收口。
var _worn_last: Dictionary = {}
## BUG.41：纯客户端的权威快照可能比 `_cli_spawn` 先到；按本机 net_id 暂存，
## 等替身落地后严格按「装备先建容量 → 背包逐格覆盖」回放一次。
var _pending_client_worn: Dictionary = {}
var _pending_client_pack: Dictionary = {}
## BUG.39 真机回归｜权威侧账本尚未初始化时（旧构建 / 空重连快照 / 发放被跳过），
## 入场广播会是一份「全空」快照：装备行 0 件、背包行整排 null。照单整份覆盖会把
## `_cli_spawn` 刚播种的开局镜像清成 0 装备、10 格空包，Tab 里一件武器都没有。
## 这里只挡「本机第一份权威快照 + 本地已发放开局装 + 服务器这份确实全空」这一次；
## 之后收到任何非空行就置位，恢复正常的整份覆盖，玩家真把装备丢光也不会留下幽灵物品。
var _authority_worn_seen := false
var _authority_pack_seen := false
## SYS.12：每个 net_id 的复活套件发放序号、已排队落地事务、客户端已应用序号。
var _respawn_kit_tx: Dictionary = {}
var _respawn_kit_pending: Dictionary = {}
var _respawn_kit_applied_tx: Dictionary = {}
var _pack_timer := 0.0
## GM 请求序号（客户端侧），回执按序号配对
var _gm_seq := 0
## 拾取所有者锁：栅格 key -> [owner_net_id, until_ms]（NET-14）
var _pickup_locks: Dictionary = {}
## 服务器：掉线玩家快照（net_id -> 快照）与令牌反查表，60 s 内重连可恢复（NET-10）
var _left: Dictionary = {}
var _left_by_token: Dictionary = {}
var _admitted_token: Dictionary = {}
## 发出的应用层字节计数（压测报告 / 带宽预算用）
var _bytes_out := 0
var _tx_timer := 0.0
## 每客户端"非零移动输入被权威受理"计数（NET-06 链路验收用）
var _input_hits := {}
## v7 PvP 命中请求：客户端看到的命中是表现，服务器按目标位置 / 阵营 / 视线做权威校验。
var _pvp_hit_seq := 0
var _pvp_hit_seen: Dictionary = {}
var _pvp_last_hit: Dictionary = {}
## v8 射击轨迹：客户端只报枪口、方向与视觉参数，服务器限速后广播给其他客户端。
var _shot_seq := 0
var _shot_last: Dictionary = {}
## GM 踢人后的短封禁（IP -> 到期毫秒）。客户端会自动重连，不锁三秒就回来。
var _gm_kick_until: Dictionary = {}
## BUG.19/20 ｜ 权威侧载具全量名册的签名与最近一次名册版本号。
## 位姿包继续按距离分级只发一部分车；名册只在增删时可靠下发，客户端不再把"这一包没带"当删除。
var _veh_roster_sig := ""
var _veh_roster_seq := 0
var _veh_roster_rows: Array = []
var _input_lock_logged: Dictionary = {}
## BUG.24 ｜ 药品请求序号，以及按 net_id 接线的权威结算信号。
## 每个替身只接一次，避免 _cli_spawn 重复落地时同一份使用回执结算两遍。
var _item_use_seq := 0
var _item_use_wired: Dictionary = {}
## BUG.24R ｜ net_id -> 当前在途意图；权威结算回执按这个 req 发回请求者。
var _item_use_pending: Dictionary = {}
var _item_use_last_req: Dictionary = {}
## 每个权威替身当前读条意图；读条完成后由 use_settled 统一发回执。
var _item_use_timed: Dictionary = {}
## 门禁读数：每个 peer 最近一次看到的意图序号 / 最近一次结算真值。
var item_use_probe: Dictionary = {}
var item_use_probe_seq := 0
var item_use_probe_events: Array[Dictionary] = []
var item_use_probe_rejects := 0
var _item_use_last_intent: Dictionary = {}
## 同一客户端在 250 ms 内重复发同一物品的用药意图，按重复点击拒绝。
const ITEM_USE_DEDUP_MS := 250
## BUG.34 ｜ GM 敌情显示是逐客户端授权，服务器只给白名单 peer 发额外 AI 包。
var _gm_enemy_viewers: Dictionary = {}
var _gm_enemy_payload: Array = []
## BUG.27 ｜ 买车后第一份 V-07 快照必须带上权威装配的弹药；晚加入 / 重连复用同一份。
var _veh_snapshot_pending: Dictionary = {}
## BUG.30R ｜ 后备箱装卸意图序号与 V-07 快照序号；迟到包不覆盖较新权威状态。
var _veh_transfer_seq := 0
var _veh_snapshot_seq := 0
var _veh_last_snapshot_seq: Dictionary = {}
## BUG.51 ｜ 权威油量按车名的广播序号与上次广播值。位姿包带 fuel_seq，
## 客户端只接受更大的序号；加油（油量升高）也带更大的序号，不会被旧包回退。
var _veh_fuel_seq: Dictionary = {}
var _veh_fuel_last: Dictionary = {}
## BUG.23 ｜ 座位表唯一权威序号与每台车最后应用的序号。
## 可靠事件与位姿包共用这一条序号；旧包 / 迟到的可靠包都不会回退座位表。
var _veh_seat_seq := 0
var _veh_seat_applied: Dictionary = {}
## BUG.23 ｜ 骑乘段跳过的位置校正次数（门禁统计，期望 0）。
var _reconcile_riding_skips := 0

## 世界 / 动作事件广播出来，表现层（HUD / 同步器）自己订阅。
signal event_received(kind: int, args: Array)
## 商店结算回执（客户端）：req 序号、结果、结算后的钱包余额
signal shop_result(req: int, res: Dictionary, money: int)
## 商店权威目录已同步到客户端（商品表 / 物品展示字段 / 库存）。
signal shop_catalog_ready(sig: String, shop_count: int)
## 客户端已应用的商品目录版本（每次收到权威目录 +1；重连后可据此断言重新同步）。
var shop_catalog_version := 0
## 后勤 v2 意图回执（客户端）：req 序号 + 服务器给出的结果
signal logi_result(req: int, res: Dictionary)
## GM 指令回执（客户端）：seq 与 request_gm 返回值配对
signal gm_result(seq: int, ok: bool, reason: String, result: Dictionary)
## 药品使用回执（客户端）：请求序号、权威结算读数、回执类型
signal item_use_result(req: int, effects: Dictionary, timed: bool)
## BUG-224 ｜ 补给领取回执（客户端）：req 序号 + 权威结算结果。
## 与 shop_result 分开，避免领取失败被商店 UI 弹成「购买失败」。
signal supply_claim_result(req: int, res: Dictionary)

static var current: NetService = null


# ---------------------------------------------------------------- 静态入口


## 拿服务本体。没有联机服务（工具场景里直接 new 一个 Player）时返回 null，
## 调用方自己退回老逻辑 —— 这条兜底保证所有单机工具场景不受影响。
static func of(tree: SceneTree) -> NetService:
	if current != null and is_instance_valid(current):
		return current
	if tree == null:
		return null
	var n := tree.get_first_node_in_group(NetDefs.GROUP_SERVICE)
	if n is NetService:
		current = n as NetService
		return current
	return null


## 场上所有玩家替身（含本地）。没有服务时退回 `player` 组。
static func players(tree: SceneTree) -> Array:
	var s := of(tree)
	if s == null:
		return tree.get_nodes_in_group(NetDefs.GROUP_LOCAL) if tree != null else []
	return s.avatar_list()


## 离 pos 最近的玩家（可选限定阵营）。AI 索敌的唯一入口。
static func nearest_player(tree: SceneTree, pos: Vector3, faction := "") -> Node3D:
	var s := of(tree)
	if s == null:
		return tree.get_first_node_in_group(NetDefs.GROUP_LOCAL) as Node3D if tree != null else null
	return s.nearest(pos, faction)


## 本进程跑不跑权威模拟
static func simulates(tree: SceneTree) -> bool:
	var s := of(tree)
	if s == null:
		return true
	return NetDefs.simulates(s.role)


# ---------------------------------------------------------------- 生命周期


func _ready() -> void:
	add_to_group(NetDefs.GROUP_SERVICE)
	current = self
	# Player 的武器与移动现在同在物理步进；输入采样必须先于 Player。
	process_physics_priority = -100
	set_process(false)
	set_physics_process(false)


## 由 `main.gd` 在 `_ready` 里调：解析命令行、决定角色、建起本地替身。
## 单机（OFFLINE）在这里只做一件事 —— 生一个本地替身，其余全部维持现状。
## `preset` 是主场景里预置的那个 Player：单机 / 内嵌服务器直接拿它当本机玩家
## （工具脚本按节点名 `Player` 找人，另起一个替身它们会全部落空），
## 专用服务器 / 纯客户端没有本机玩家，预置节点留着就是个多余的人，当场删掉。
func boot(main: Node3D, spawn: Vector3, preset: Player = null) -> void:
	_main = main
	_spawn_point = spawn
	_parse_args()
	if role == NetDefs.Role.SERVER or role == NetDefs.Role.CLIENT:
		if preset != null and is_instance_valid(preset):
			preset.queue_free()
		preset = null
	_preset = preset
	print("[net] role=%s port=%d" % [NetDefs.Role.keys()[role], _port()])
	match role:
		NetDefs.Role.CLIENT:
			_start_client()
		NetDefs.Role.SERVER, NetDefs.Role.LISTEN:
			_start_server()
		_:
			# 单机：权威模拟就在本进程，只是没有 peer
			_spawn_avatar(1, NetDefs.TEAM_BLUE, spawn)
			_local_id = 1
	# 天气 / 世界摘要同步器（NET-11 / NET-12）：权威侧采样，客户端只消费。
	var sync := NET_SYNC.new()
	sync.name = "NetSync"
	add_child(sync)
	# 服务器 GM 控制口（网页面板）：配置缺省时整体关闭，不影响正常开服。
	if role == NetDefs.Role.SERVER or role == NetDefs.Role.LISTEN:
		var cfg := GM_CONFIG.load_default()
		var gm := SERVER_GM.new()
		gm.name = "ServerGm"
		add_child(gm)
		gm.setup(self, cfg)
	# 联机 HUD（NET-20/21/22）：玩家列表 / 名牌 / 聊天 / 断线提示。
	# 离线单机不挂 —— 界面与现版完全一致。
	if role != NetDefs.Role.OFFLINE:
		var hud := NET_HUD.new()
		hud.name = "NetHud"
		add_child(hud)
	set_physics_process(true)


var _port_value := NetDefs.DEFAULT_PORT
var _host_value := "127.0.0.1"
## 主场景预置的 Player 节点，只给"本机有人"的角色用一次
var _preset: Player = null


func _port() -> int:
	return _port_value


func _parse_args() -> void:
	# 会话层（autoload）先解析：--server/--listen/--client/--port/--team/--name
	# 全在那边，这里只认领结果，保证两条入口（CLI 直连 / 主菜单）行为一致。
	# 认领一次：连接 / 起服必须发生在主场景进树之后，否则服务器一握手就发
	# `_cli_*` RPC，客户端还在菜单里，节点路径解析失败，整条连接被丢掉。
	var claimed := NetSession.take_cli_role()
	if claimed >= 0:
		role = claimed
		_port_value = NetSession.cli_port()
		_host_value = NetSession.cli_host()
		_want_team = NetSession.cli_team()
		_auto_team = NetSession.cli_auto_team()


func _apply_arg(a: String) -> void:
	if a == "--server":
		role = NetDefs.Role.SERVER
	elif a == "--listen":
		role = NetDefs.Role.LISTEN
	elif a.begins_with("--client"):
		role = NetDefs.Role.CLIENT
		var v := a.split("=", false, 1)
		if v.size() > 1:
			_host_value = v[1]
	elif a.begins_with("--port="):
		_port_value = int(a.split("=", false, 1)[1])
	elif a.begins_with("--team="):
		_want_team = str(a.split("=", false, 1)[1]).strip_edges()


func _parse_host() -> void:
	if _host_value.contains(":"):
		var v := _host_value.split(":", false, 1)
		_host_value = v[0]
		_port_value = int(v[1])


func _start_server() -> void:
	var err := NetSession.create_host(_port_value, NetDefs.TEAM_SIZE * 2 + 2)
	if err != OK:
		push_error("[net] 起服务器失败 err=%d port=%d" % [err, _port_value])
		role = NetDefs.Role.OFFLINE
		_spawn_avatar(1, NetDefs.TEAM_BLUE, _spawn_point)
		_local_id = 1
		return
	# BUG.19：同进程重开一局换房间 ID，并清掉上一局的玩家/队伍/掉线快照/
	# 请求去重等残留。旧局的 60 秒快照与延迟包不能进新局。
	if NetSession.has_method("new_room"):
		NetSession.call("new_room")
	_reset_room_state()
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	if role == NetDefs.Role.LISTEN:
		# 内嵌服务器：本机也有一个人，和单机一样读真实 Input
		_spawn_avatar(1, NetDefs.TEAM_BLUE, _spawn_for(NetDefs.TEAM_BLUE))
		_local_id = 1
	print("[net] 服务器已启动 port=%d" % _port_value)


## 只清 NetService 自己持有的局内状态；NetSession 的 peer/重连状态由会话层管理。
func _reset_room_state() -> void:
	_left.clear()
	_left_by_token.clear()
	_admitted_token.clear()
	_avatars.clear()
	_teams.clear()
	_picking.clear()
	_respawn_at.clear()
	_pack_last.clear()
	_worn_last.clear()
	_pending_client_worn.clear()
	_pending_client_pack.clear()
	_authority_worn_seen = false
	_authority_pack_seen = false
	_dead_peers.clear()
	_respawn_kit_tx.clear()
	_respawn_kit_pending.clear()
	_respawn_kit_applied_tx.clear()
	_logi_sig.clear()
	_input_hits.clear()
	_input_lock_logged.clear()
	_pvp_hit_seen.clear()
	_pvp_last_hit.clear()
	_shot_last.clear()
	_pickup_locks.clear()
	_gm_kick_until.clear()
	_state_ack.clear()
	_ai_seen.clear()
	_ai_last_seen.clear()
	_hist.clear()
	_shop_pending.clear()
	_veh_last_sent.clear()
	_veh_flight_sig.clear()
	_veh_roster_sig = ""
	_veh_roster_rows.clear()
	_veh_roster_seq += 1
	_item_use_wired.clear()
	_item_use_pending.clear()
	_item_use_last_req.clear()
	_item_use_timed.clear()
	_item_use_last_intent.clear()
	_gm_enemy_viewers.clear()
	_gm_enemy_payload.clear()
	_item_use_seq = 0
	_veh_snapshot_pending.clear()
	_veh_transfer_seq = 0
	_veh_snapshot_seq = 0
	_veh_last_snapshot_seq.clear()
	_veh_fuel_seq.clear()
	_veh_fuel_last.clear()
	_veh_seat_seq = 0
	_veh_seat_applied.clear()
	_reconcile_riding_skips = 0
	print("[net-room] 新局状态已清空 room=%s" % _authority_room_id())


func _authority_room_id() -> String:
	if NetSession.has_method("authority_room_id"):
		return str(NetSession.call("authority_room_id"))
	return ""


# ---------------------------------------------------------------- BUG.56 权威开新局


## GM「开新一局」的唯一落地口（服务器权威原子操作）。
## 顺序固定：递增局号 / seed → 向在线客户端广播新局 → 断开旧会话 →
## 重载当前场景（Main 整棵重建：掉落 / 容器 / 载具 / AI / 账本 / 替身全清）。
## 重载后 boot() → create_host() 会再换一次房间 ID，_setup_world() 重新铺场，
## 于是「上一局」在世界层面真正不存在；局号留在 autoload 里供验收读数。
## RPC 入口留在本主类（Main/NetService），不迁到子节点 —— C3。
func begin_new_round(reason := "gm") -> Dictionary:
	if not NetDefs.simulates(role):
		return {"ok": false, "reason": "not_authority"}
	if not NetSession.has_method("mark_new_round"):
		return {"ok": false, "reason": "no_round_state"}
	var idx := int(NetSession.call("mark_new_round", reason))
	var seed_value := int(NetSession.get("round_seed"))
	var room := _authority_room_id()
	# 复用既有事件通道，不新增 RPC 方法（两端方法表校验和必须一致）。
	note_event(NetDefs.WorldEvent.NEW_ROUND, [idx, seed_value, reason])
	print("[net-room] BUG.56 开新局 #%d seed=%d room=%s reason=%s｜广播完成，准备重建世界" % [
		idx, seed_value, room, reason])
	# 同步返回结果给 GM 回执；重建放进独立协程，等 reliable 广播送达再动手。
	_restart_authority_after_broadcast(role, _port_value)
	return {"ok": true, "round": idx, "seed": seed_value, "room": room, "reason": reason}


func _restart_authority_after_broadcast(role_value: int, port_value: int) -> void:
	# BUG.56：reliable 事件只是入队，客户端正在加载世界 / 处理商店回执时
	# 0.35 s 内不一定消费完；立刻 close_transport() 会把未 ACK 的包一起丢掉，
	# 在线客户端就会带着旧房间进 60 s 重连窗口（实机第 2、3 次开新局复现）。
	# 留出 1 s 窗口，让 NEW_ROUND 先落地再断传输。
	await get_tree().create_timer(1.0).timeout
	if not is_instance_valid(self):
		return
	# 重载会重跑 boot()，而 take_cli_role() 已被消费过；先把 CLI 角色挂回去，
	# 否则专用服务器会退回 OFFLINE 单机，join_game.bat 就再也连不上了。
	NetSession.call("prepare_authority_restart", role_value, port_value)
	NetSession.call("close_transport")
	get_tree().reload_current_scene()


## 客户端收到 NEW_ROUND 事件后由 NetSync 调用：重载主场景重新入局。
func _reload_client_for_new_round() -> void:
	if is_instance_valid(self):
		get_tree().reload_current_scene()


func _start_client() -> void:
	var err := NetSession.join(_host_value, _port_value)
	if err != OK:
		push_error("[net] 连不上 %s:%d err=%d" % [_host_value, _port_value, err])
		return
	_local_id = 0
	multiplayer.connected_to_server.connect(func() -> void:
		print("[net] 已连上服务器 id=%d" % multiplayer.get_unique_id()))
	multiplayer.server_disconnected.connect(func() -> void:
		print("[net] 服务器断开")
		_clear_shop_pending("disconnected"))


func _on_peer_connected(id: int) -> void:
	print("[net] on_peer_connected id=%d role=%s" % [id, NetDefs.Role.keys()[role]])
	_dead_peers.erase(id)
	if role != NetDefs.Role.SERVER and role != NetDefs.Role.LISTEN:
		return
	var ip := _peer_ip(id)
	var until := int(_gm_kick_until.get(ip, 0))
	if ip != "" and until > Time.get_ticks_msec():
		print("[net] peer %d 被 GM 踢出，拒绝重连（剩 %ds）" % [
			id, int((until - Time.get_ticks_msec()) / 1000.0)])
		if multiplayer.multiplayer_peer is ENetMultiplayerPeer:
			(multiplayer.multiplayer_peer as ENetMultiplayerPeer).disconnect_peer(id, true)
		return
	# 先握手再放行：版本不符 / 超时不回话的当场踢（NET-04）。
	var ok: bool = await NetSession.wait_handshake(id)
	print("[net] peer %d 握手=%s" % [id, str(ok)])
	if not ok:
		return
	if int(_dead_peers.get(id, 0)) > Time.get_ticks_msec():
		return
	# 刚踢掉旧 peer 时 ENet 的连接表还会短暂保留旧 id；等发包容忍窗过去
	# 再生成新替身，避免首个广播打进失效 peer。
	var grace := _peer_grace_until - Time.get_ticks_msec()
	if grace > 0:
		await get_tree().create_timer(float(grace) / 1000.0).timeout
	if int(_dead_peers.get(id, 0)) > Time.get_ticks_msec():
		return
	# 锈雾 / 导线草是全图共享的状态：新 peer 一握手就把当前快照单独发一份，
	# 不必等周期广播 —— 否则他进场后的头半秒看到的是一片"没有雾"的地图。
	_send_world_visuals_to(id)
	# BUG.35：进场快照可能早于本进程的渲染层建好索引。先补一次破坏终态，
	# 再下发 [id, hp, broken]，避免新客户端把中间态模型留在画面里。
	BreachWall.flush_pending_broken()
	_send_breach_state_to(id)
	_send_building_doors_to(id)
	send_store_snapshot_to(id)
	_send_world_hp_to(id)
	_send_vehicle_roster_to(id)
	_send_gm_enemy_state_to(id)
	for nm in _veh_snapshot_pending.keys():
		_push_vehicle_snapshot_to(int(id), str(nm))
	var blue := _team_count(NetDefs.TEAM_BLUE)
	var orange := _team_count(NetDefs.TEAM_ORANGE)
	if blue == orange:
		# 一样多：先不定队伍，让新来的人自己挑，挑完再建替身。
		# 他这会儿还没有替身，所以"补场上已有的人 / 补掉落"得等 `_admit()`。
		_picking[id] = true
		_cli_pick_team.rpc_id(id, blue, orange)
		print("[net] peer %d 待选队（蓝 %d : 橙 %d）" % [id, blue, orange])
		await get_tree().create_timer(PICK_TIMEOUT).timeout
		if _picking.has(id):
			_picking.erase(id)
			_admit(id, NetDefs.TEAM_BLUE if blue <= orange else NetDefs.TEAM_ORANGE)
		return
	# 人数不等：进人少的那边，不用问
	_admit(id, NetDefs.TEAM_BLUE if blue < orange else NetDefs.TEAM_ORANGE)


## 服务器主动踢人（NET-04 / 测试用）：立即断开 + 兜底清理。
## ENet 的 disconnect 事件偶尔迟到（半开连接），这里落一个 1.5 s 的复查：
## peer 已经不在连接表里但替身还挂着，就手动走一遍离场流程。
## `lock_ip`：GM 踢人默认锁 120 秒，防止被封的人立刻重连；测试模拟
## "网络掉线"时传 false，才能走 NET-10 的 60 秒快照重连窗口。
func kick_peer(id: int, lock_ip := true) -> void:
	if role != NetDefs.Role.SERVER and role != NetDefs.Role.LISTEN:
		return
	# 客户端带着重连令牌会自动回来；GM 踢人锁 IP 120 秒，否则等于强制重连。
	var ip := _peer_ip(id)
	if lock_ip and ip != "":
		_gm_kick_until[ip] = Time.get_ticks_msec() + 120000
		print("[net] GM 踢人：锁 %s 120 秒" % ip)
	# 快照先行：断开前把位置 / 背包 / 钱包留档（NET-10），重连才有的恢复。
	_stash_left(id)
	_admitted_token.erase(id)
	# 与 NetSession 的断开表同步：先挡住本进程的周期广播，再真正断开。
	_dead_peers[id] = Time.get_ticks_msec() + 3000
	# ENet 在 disconnect_peer 后到事件真正清理之间有半开窗口，期间
	# get_peers() 仍会列出旧 id。先停掉周期广播，别向失效 peer 写包。
	_peer_grace_until = maxi(_peer_grace_until, Time.get_ticks_msec() + 2000)
	if NetSession.has_method("note_peer_gone"):
		NetSession.call("note_peer_gone", id)
	if multiplayer.multiplayer_peer is ENetMultiplayerPeer:
		# 优雅断开让 ENet 有机会把 disconnect 包送出去；now=true 会在客户端
		# 已经离开时仍尝试立刻发包，日志里留下 "Invalid target peer"。
		(multiplayer.multiplayer_peer as ENetMultiplayerPeer).disconnect_peer(id, false)
	# 当场走一遍离场流程，别等事件：ENet 的"服务器主动断开"不会回抛
	# peer_disconnected，以前等 0.5 s 再兜底，结果重连者在这个窗口里
	# 就进场了 —— 队伍计数把已走的人算进去变成 1:1，弹选队面板把
	# 30 s 重连窗口整个吃掉。流程幂等（_despawn_avatar 自带 has 检查），
	# 引擎的 disconnect 事件迟到时再跑一遍也无副作用。
	_on_peer_disconnected(id)


## 定队伍 → 建替身 → 把场上的人和掉落补给他。抽出来是因为选队要等玩家回话，
## 原来这几步写在 `_on_peer_connected` 里，人没定队就没有替身可补。
func _admit(id: int, faction: String) -> void:
	if _avatars.has(id):
		return
	if _peer_gone(id):
		return
	if _team_count(faction) >= NetDefs.TEAM_SIZE:
		var spare := NetDefs.TEAM_ORANGE if faction == NetDefs.TEAM_BLUE else NetDefs.TEAM_BLUE
		if _team_count(spare) < NetDefs.TEAM_SIZE:
			faction = spare
		else:
			push_warning("[net] 两队都满了，仍按蓝队处理")
			faction = NetDefs.TEAM_BLUE
	print("[net] peer %d 加入，派到 %s" % [id, faction])
	NetSession.register_player(id, faction)
	# 重连：令牌命中 60 s 内的掉线快照就按快照位置回来（NET-10）。
	_admitted_token[id] = NetSession.last_token_of(id)
	var snap := left_snapshot_for(str(_admitted_token[id]), true)
	print("[net] admit id=%d token=%s 快照=%s" % [id, NetSession.last_token_of(id),
		"有" if not snap.is_empty() else "无"])
	var pos := _spawn_for(faction)
	if not snap.is_empty():
		pos = snap.get("pos", pos)
	_spawn_avatar(id, faction, pos, snap.is_empty())
	if snap.is_empty():
		_ensure_authority_loadout(id)
	if _peer_gone(id):
		_despawn_avatar(id)
		return
	if not snap.is_empty():
		_restore_avatar_snapshot(id, snap)
	if _peer_gone(id):
		_despawn_avatar(id)
		return
	for peer_id in _admitted_peer_ids():
		_cli_spawn.rpc_id(peer_id, id, faction, pos)
	if _peer_gone(id):
		_despawn_avatar(id)
		return
	# BUG.39：装备槽先于背包行落地。客户端初始只有 10 格基础背包，
	# 先发 35 格背包行会被截断；先把背包 / 护具穿回去，容量才对得上。
	_send_loadouts_to(id)
	# NET-16：账本镜像 + 背包先给一份全量，之后走 1 Hz 差异 / 5 Hz 背包增量。
	# 镜像的签名顺手记下来 —— 否则下一个 1 Hz 会把 22 个站点再全发一遍。
	var lsvc := LogiServiceV2.of(get_tree())
	if lsvc != null:
		var full := lsvc.net_image({})
		_logi_sig = full.get("sig", {})
		full.erase("sig")
		_cli_logi_state.rpc_id(id, full)
	var newp := avatar(id)
	if newp != null:
		var rows0 := _inv_rows(
			newp.get_node_or_null("InventoryComponent") as InventoryComponent)
		_pack_last[id] = str(rows0) + "|" + str(STARTING_KIT.quick_ids(
			newp.get_node_or_null("InventoryComponent") as InventoryComponent))
		_cli_pack.rpc_id(id, rows0,
			STARTING_KIT.quick_ids(newp.get_node_or_null("InventoryComponent") as InventoryComponent))
	if not snap.is_empty():
		_cli_restore.rpc_id(id, snap)
	# 把场上已有的人补给他（含内嵌服务器本机那个 1 号）
	var existing: Array = []
	for other in _avatars:
		if int(other) == id:
			continue
		var q := _avatars[other] as Player
		if q == null or not is_instance_valid(q):
			continue
		existing.append([int(other), str(_teams.get(other, "")), q.global_position])
	_cli_hello.rpc_id(id, existing)
	# 晚加入者此刻才建出别人的替身：再补一次装备行，旁观者打开背包也能看到
	# 场上每个人的权威配装。本地那一份重复落地是幂等的（同槽同 ID 只刷读数）。
	_send_loadouts_to(id)
	# 掉落也一样要补：`note_loot()` 只在权威侧建世界的那一次广播过，晚了进来的
	# 人接不到那一包，世界对他就是空的。只补他一个，不重发给已经在场的人。
	var loot := _loot_payload()
	if not (loot[0] as Array).is_empty() or not (loot[1] as Array).is_empty():
		_cli_loot.rpc_id(id, loot[0], loot[1])
	# NET-25：握手时客户端主场景可能还没挂好，世界目标全量会被丢掉。
	# 入场后（选队面板已经出现 = 本地 RustCore 已经 _ready）再补一份，
	# 否则服务器上已经被拆的核心/设施，新客户端会一直显示满血。
	_send_world_hp_to(id)


## 客户端把选择发回服务器（`--team=` 走同一条路，不用点面板）
@rpc("any_peer", "call_remote", "reliable")
func _srv_pick(faction: String) -> void:
	if role == NetDefs.Role.CLIENT:
		return
	var id := multiplayer.get_remote_sender_id()
	print("[net] 选队回话 id=%d faction=%s 待选=%s" % [id, faction, str(_picking.has(id))])
	if not _picking.has(id):
		# 客户端加载慢 / 玩家看面板超过 30 s：服务器已经按人数兜底分过队了。
		# 这时他再点，就按他的选择改队并搬回新阵营出生点 —— 早期版本这里是
		# 直接 return，表现就是"选了橙队还在蓝队出生点"。
		if faction != NetDefs.TEAM_BLUE and faction != NetDefs.TEAM_ORANGE:
			return
		_switch_team(id, faction)
		return
	if faction != NetDefs.TEAM_BLUE and faction != NetDefs.TEAM_ORANGE:
		faction = NetDefs.TEAM_BLUE
	_picking.erase(id)
	_admit(id, faction)


## 兜底换队：只允许还在出生区、还没死的人改，避免打到一半瞬移换边。
func _switch_team(id: int, faction: String) -> void:
	var p := _avatars.get(id) as Player
	if p == null or not is_instance_valid(p) or p.is_dead():
		return
	var from := str(_teams.get(id, NetDefs.TEAM_BLUE))
	if from == faction:
		return
	var home := _spawn_for(from)
	if p.global_position.distance_to(home) > 80.0:
		print("[net] peer %d 已离开出生区，忽略换队 %s -> %s" % [id, from, faction])
		return
	var pos := _spawn_for(faction)
	_teams[id] = faction
	FactionDefs.assign(p, faction)
	NetSession.register_player(id, faction)
	p.global_position = pos
	p.velocity = Vector3.ZERO
	p.set_spawn(pos)
	print("[net] peer %d 换队 %s -> %s" % [id, from, faction])
	_cli_team.rpc(id, faction, pos)


@rpc("authority", "call_remote", "reliable")
func _cli_team(net_id: int, faction: String, pos: Vector3) -> void:
	if role != NetDefs.Role.CLIENT:
		return
	_teams[net_id] = faction
	NetSession.register_player(net_id, faction)
	var p := _avatars.get(net_id) as Player
	if p == null or not is_instance_valid(p):
		return
	FactionDefs.assign(p, faction)
	p.global_position = pos
	p.velocity = Vector3.ZERO
	p.set_spawn(pos)


## 服务器要新玩家自己挑队伍
@rpc("authority", "call_remote", "reliable")
func _cli_pick_team(blue: int, orange: int) -> void:
	if role != NetDefs.Role.CLIENT:
		return
	print("[net] 弹出选队面板 blue=%d orange=%d" % [blue, orange])
	if NetSession.has_method("mark_join_finished"):
		NetSession.call("mark_join_finished")
	if _auto_team and _want_team != "":
		_srv_pick.rpc_id(1, _want_team)
		return
	var ui := TEAM_PICK.new() as CanvasLayer
	ui.name = "TeamPick"
	get_tree().root.add_child(ui)
	ui.open(blue, orange, _want_team)
	ui.picked.connect(func(f: String) -> void:
		_srv_pick.rpc_id(1, f))


## 服务器只发一次选队包；客户端加载主场景时该包可能丢掉，或 30 秒兜底
## 已经先建了蓝队替身。这里由 HUD 在“已入会但没有替身/面板”时补出
## 同一张面板，用户的选择仍走 `_srv_pick` 由服务器裁决。
func request_team_pick() -> void:
	if role != NetDefs.Role.CLIENT:
		return
	# 没收到 welcome 说明连服务器都没通：保持连接失败提示，不能假选阵营。
	if int(NetSession.local_id) <= 0:
		return
	if local_player() != null or not get_tree().get_nodes_in_group("TeamPick").is_empty():
		return
	var blue := 0
	var orange := 0
	for row in NetSession.roster.values():
		var f := str((row as Dictionary).get("faction", ""))
		if f == NetDefs.TEAM_BLUE:
			blue += 1
		elif f == NetDefs.TEAM_ORANGE:
			orange += 1
	print("[net] 本地补出选队面板 blue=%d orange=%d" % [blue, orange])
	var ui := TEAM_PICK.new() as CanvasLayer
	ui.name = "TeamPickFallback"
	get_tree().root.add_child(ui)
	ui.open(blue, orange, _want_team)
	ui.picked.connect(func(f: String) -> void:
		_srv_pick.rpc_id(1, f))


func _on_peer_disconnected(id: int) -> void:
	print("[net] peer %d 离开" % id)
	var now := Time.get_ticks_msec()
	_peer_grace_until = now + 500
	# ENet 可能把旧 id 留在 get_peers() 数秒；广播与 ping 在这段时间都跳过。
	_dead_peers[id] = now + 5000
	# 先请下车：人没了座位还占着，车就再也上不去
	var p := _avatars.get(id) as Player
	if p != null and p.is_riding():
		var v := p.get_vehicle()
		if v != null:
			v.exit(p)
	# 先留快照再清场：queue_free 的节点同一帧里数据还能读，但别赌它活到下一帧。
	_stash_left(id)
	_admitted_token.erase(id)
	_despawn_avatar(id)
	# 别再往已经断开的那个 peer 上发：Godot 会去敲一个失效的 ENetPacketPeer，
	# 每断一个人刷一行 "Unable to send packet on channel 0"。
	for other in _live_peer_ids():
		if int(other) == id:
			continue
		_cli_despawn.rpc_id(int(other), id)
	# 快照已留（NET-10）：60 s 内带着令牌重连的按快照恢复，窗口过期按新玩家处理。
	NetSession.unregister_player(id)


## 服务器：把掉线玩家的状态打成快照存 60 s。
func _stash_left(id: int) -> void:
	var p := _avatars.get(id) as Player
	if p == null or not is_instance_valid(p):
		return
	var inv := p.get_node_or_null("InventoryComponent") as InventoryComponent
	var snap := {
		"room": _authority_room_id(),
		"pos": p.global_position,
		"yaw": p.get_facing_yaw(),
		"hp": p.health_ratio(),
		"body_hp": p.body_health_snapshot(),
		"money": 0 if inv == null else inv.money,
		"pack": _inv_rows(inv),
		"worn": _equip_rows(inv),
		"active": _active_weapon_slot(p),
		"quick": STARTING_KIT.quick_ids(inv),
		"respawn_kit_tx": int(_respawn_kit_tx.get(id, 0)),
		"name": NetSession.player_name(id),
		"until": Time.get_ticks_msec() + int(NetDefs.LEFT_TTL * 1000.0),
	}
	var token := str(_admitted_token.get(id, NetSession.last_token_of(id)))
	_left[id] = snap
	if token != "":
		_left_by_token[token] = id


## 重连替身恢复到掉线前的背包 / 装备 / 钱包 / 快捷栏与血量。
func _restore_avatar_snapshot(id: int, snap: Dictionary) -> void:
	var p := _avatars.get(id) as Player
	if p == null:
		return
	var inv := p.get_node_or_null("InventoryComponent") as InventoryComponent
	if inv == null:
		return
	Wallet.set_balance(id, int(snap.get("money", 0)))
	# BUG.39：先清空并重建装备（背包槽决定容量），再回放 35 格背包行。
	# 反过来时基础 10 格会把第 10 格之后的东西截掉，重连后永久缺件。
	_apply_worn_rows(p, snap.get("worn", []) as Array, int(snap.get("active", -1)))
	_apply_pack_rows(p, snap.get("pack", []) as Array, false)
	STARTING_KIT.apply_quick_ids(inv, snap.get("quick", STARTING_KIT.QUICK_IDS) as Array)
	_respawn_kit_tx[id] = int(snap.get("respawn_kit_tx", 0))
	_respawn_kit_applied_tx[id] = int(snap.get("respawn_kit_tx", 0))
	_respawn_kit_pending.erase(id)
	# BUG.41：快照恢复的是掉线前账本（可能已被搜空），不是首次出生。
	inv.set_meta(STARTING_KIT.KIT_META, true)
	p.net_apply_health(float(snap.get("hp", p.health_ratio())))
	if snap.get("body_hp") is PackedFloat32Array:
		p.net_apply_body_health(snap["body_hp"])
	print("[net-medic] 重连快照恢复 id=%d hp=%.3f pack=%d quick=%s" % [
		id, p.health_ratio(), (snap.get("pack", []) as Array).size(),
		str(snap.get("quick", []))])


## 背包 → [[id, count, dur, gen, rotated, locked], ...]（按格子序，恢复时按格回放）。
## 后两项是 BUG.39 补的展示状态：1×3 转置与整理锁必须跟背包本体一起过网，
## 否则重开 Tab / 重连后同一件枪的占格与锁定角标会回退。
func _inv_rows(inv: InventoryComponent) -> Array:
	var rows: Array = []
	if inv == null or inv.backpack == null:
		return rows
	for i in inv.backpack.cells.size():
		var s := inv.backpack.get_stack(i)
		if s == null or s.is_empty() or s.data == null:
			rows.append(null)
			continue
		# BUG-241/242/243：行尾追加武器实例身份与配件构建（旧 6 项包按缺省兼容）。
		if s.data.weapon != null and s.weapon_build_id.is_empty():
			GunStore.from_stack(s)
		rows.append([s.data.id, s.count, s.durability, s.generation,
			inv.backpack.is_rotated(i), inv.backpack.is_locked(i),
			s.weapon_build_id, s.weapon_part_ids, s.weapon_parts_weight,
			s.durability_loss, s.weapon_ammo_id])
	return rows


## 装备 → [[slot, id, count, dur, gen], ...]。
func _equip_rows(inv: InventoryComponent) -> Array:
	var rows: Array = []
	if inv == null or inv.equipment == null:
		return rows
	for key in inv.equipment.slots:
		var s := inv.equipment.get_stack(int(key))
		if s == null or s.is_empty() or s.data == null:
			continue
		# BUG-241/243：装备槽的枪同样要带实例身份与配件（旧 5 项包按缺省兼容）。
		if s.data.weapon != null and s.weapon_build_id.is_empty():
			GunStore.from_stack(s)
		rows.append([int(key), s.data.id, s.count, s.durability, s.generation,
			s.weapon_build_id, s.weapon_part_ids, s.weapon_parts_weight,
			s.durability_loss, s.weapon_ammo_id])
	return rows


## 装备与背包行只有前缀不同；重连、增量与整份快照共用这段解码。
func _restore_gun_fields(s: ItemStack, row: Array, first: int) -> void:
	if row.size() < first + 4:
		return
	s.weapon_build_id = str(row[first])
	s.weapon_part_ids = row[first + 1].duplicate(true) if row[first + 1] is Dictionary else {}
	s.weapon_parts_weight = float(row[first + 2])
	s.durability_loss = float(row[first + 3])
	s.weapon_ammo_id = str(row[first + 4]) if row.size() > first + 4 else ""


## 当前生效武器槽（0/1/2）；没有建出枪时为 -1。
func _active_weapon_slot(p: Player) -> int:
	if p == null or not is_instance_valid(p):
		return -1
	var w := p.get_weapon()
	return -1 if w == null else w.current_slot()


## 权威装备栈是「整份快照」：落快照 / 重连前先清空，旧槽位不会和新行叠加。
func _clear_equip_slots(inv: InventoryComponent) -> void:
	if inv == null or inv.equipment == null:
		return
	for key in inv.equipment.slots.keys():
		inv.equipment.slots[key] = null
	inv.equipment.changed.emit()


## BUG.39｜这份权威快照是不是「账本还没初始化」的空包。
## true = 跳过本次应用，保留 `_cli_spawn` 播种的开局镜像。
## 只在纯客户端本人、第一份权威快照、本地确实发过开局装、且服务器这份全空时成立。
func _blank_authority_guard(pl: Player, rows: Array, kind: String) -> bool:
	if role != NetDefs.Role.CLIENT or pl == null or not is_instance_valid(pl):
		return false
	if pl.net_id != NetSession.local_id:
		return false
	var seen := _authority_worn_seen if kind == "worn" else _authority_pack_seen
	if seen:
		return false
	var blank := rows.is_empty() if kind == "worn" else _pack_rows_blank(rows)
	if not blank:
		# 权威账本第一次给出真实内容。此后所有快照（含玩家把装备丢光的空账本）
		# 都照单整份覆盖，守卫到此为止，不会留下幽灵物品。
		if kind == "worn":
			_authority_worn_seen = true
		else:
			_authority_pack_seen = true
		return false
	var inv := pl.get_node_or_null("InventoryComponent") as InventoryComponent
	if inv == null or inv.equipment == null or inv.backpack == null:
		return false
	if not bool(inv.get_meta(STARTING_KIT.KIT_META, false)):
		return false
	var worn_count := inv.equipment.equipped_list().size()
	if worn_count == 0:
		return false
	print("[bug39] blank_%s_guard net_id=%d rows=%d worn=%d pack=%d/%d" % [
		kind, pl.net_id, rows.size(), worn_count,
		inv.backpack.used_count(), inv.backpack.cells.size()])
	return true


func _pack_rows_blank(rows: Array) -> bool:
	for r in rows:
		if r != null:
			return false
	return true


## 客户端：按服务器整份装备行重建本进程装备栈，再落权威生效槽。
## 参数用 Variant：重连后本地旧替身可能已被释放，此时按 net_id 落到新本机。
func _apply_worn_rows(p: Variant, rows: Array, active: int) -> void:
	if p == null or not is_instance_valid(p):
		if _local_id > 0:
			p = local_player()
	if p == null or not is_instance_valid(p) or not (p is Player):
		return
	var pl := p as Player
	var inv := pl.get_node_or_null("InventoryComponent") as InventoryComponent
	if inv == null or inv.equipment == null:
		return
	# BUG.39：权威空账本不能把刚播种的开局镜像整份清掉（详见 _blank_authority_guard）。
	if _blank_authority_guard(pl, rows, "worn"):
		return
	# 槽位 / 枪 ID 没变时只刷新计数与耐久，保留武器构建里的弹匣状态；
	# 变了才整份重建。无论哪条路径，当前枪号都以 `active` 为准。
	var same_slots := true
	for raw in rows:
		if not (raw is Array):
			continue
		var r := raw as Array
		if r.size() < 2:
			continue
		var old := inv.equipment.get_stack(int(r[0]))
		if old == null or old.data == null or old.data.id != str(r[1]):
			same_slots = false
			break
	if same_slots:
		for key in inv.equipment.slots.keys():
			var have := inv.equipment.get_stack(int(key))
			if have == null or have.is_empty():
				continue
			var listed := false
			for raw in rows:
				if raw is Array and (raw as Array).size() >= 2 \
						and int((raw as Array)[0]) == int(key):
					listed = true
					break
			if not listed:
				same_slots = false
				break
	if not same_slots:
		for key in inv.equipment.slots.keys():
			inv.equipment.slots[key] = null
		for raw in rows:
			if not (raw is Array):
				continue
			var row := raw as Array
			if row.size() < 5:
				continue
			var d := ItemRegistry.item_by_id(str(row[1]))
			if d == null:
				continue
			var s := ItemStack.new(d, maxi(int(row[2]), 1))
			s.durability = float(row[3])
			s.generation = int(row[4])
			_restore_gun_fields(s, row, 5)
			if inv.equipment.accepts(int(row[0]), d):
				inv.equipment.slots[int(row[0])] = s
	else:
		for raw in rows:
			if not (raw is Array):
				continue
			var row := raw as Array
			if row.size() < 5:
				continue
			var s := inv.equipment.get_stack(int(row[0]))
			if s == null:
				continue
			s.count = maxi(int(row[2]), 1)
			s.durability = float(row[3])
			s.generation = int(row[4])
			_restore_gun_fields(s, row, 5)
	inv.equipment.changed.emit()
	pl.net_apply_weapon_slot(active)
	var w: Weapon = pl.get_weapon()
	print("[bug38] worn_apply id=%d rows=%d active=%d local=%d builds=%d name=%s" % [
		pl.net_id, rows.size(), active, pl.net_role,
		-1 if w == null else w.get_builds().size(),
		"" if w == null else w.get_weapon_name()])


## 权威侧：所有替身的装备行 + 生效槽，给晚加入 / 旁观者补一份全量。
func _worn_payload_for_all() -> Array:
	var payload: Array = []
	for raw in _avatars.keys():
		var id := int(raw)
		var p := _avatars[raw] as Player
		if p == null or not is_instance_valid(p):
			continue
		var inv := p.get_node_or_null("InventoryComponent") as InventoryComponent
		payload.append([id, _equip_rows(inv), _active_weapon_slot(p)])
	return payload


func _send_loadouts_to(peer_id: int) -> void:
	if peer_id <= 0 or _peer_gone(peer_id):
		return
	var payload := _worn_payload_for_all()
	if not payload.is_empty():
		_cli_worn.rpc_id(peer_id, payload)


## 重连令牌 → 快照。默认只查询（session 握手要用一次），`consume=true`
## 时由 _admit 在真正落地后取走；过期 / 不存在都返回 {}，按新玩家处理。
func left_snapshot_for(token: String, consume := false) -> Dictionary:
	if not NetDefs.simulates(role) or token == "" or not _left_by_token.has(token):
		return {}
	var sid := int(_left_by_token[token])
	if not _left.has(sid):
		return {}
	var snap := _left[sid] as Dictionary
	if int(snap.get("until", 0)) <= Time.get_ticks_msec():
		_left.erase(sid)
		_left_by_token.erase(token)
		return {}
	# BUG.19：旧局快照不能凭同进程重连令牌串进新局。房间号缺失的旧快照按过期处理。
	if str(snap.get("room", "")) != _authority_room_id():
		_left.erase(sid)
		_left_by_token.erase(token)
		print("[net-room] 拒绝跨房间重连快照 id=%d snap_room=%s room=%s" % [
			sid, str(snap.get("room", "")), _authority_room_id()])
		return {}
	if consume:
		_left.erase(sid)
		_left_by_token.erase(token)
	return snap


## 服务器：清过期的掉线快照（NET-10 窗口）。
func _tick_left() -> void:
	if _left.is_empty():
		return
	var now := Time.get_ticks_msec()
	for id in _left.keys():
		if int((_left[id] as Dictionary).get("until", 0)) <= now:
			_left.erase(int(id))


## 这一队现在有几个人
func _team_count(faction: String) -> int:
	var n := 0
	for id in _teams:
		if _teams[id] == faction:
			n += 1
	return n


## 出生点按队伍走：有安全区的阵营回自己家，没有才退回主场景那个点。
## 之前所有人的出生点都是 `main.gd` 那一个，而它正好是蓝队安全区圆心 ——
## 橙队一进场就站在敌人复活点里，看不出是两队。
func _spawn_for(faction: String) -> Vector3:
	# SYS.15：首次出生 / 死亡复活 / 安全区判定三合同源，统一读 faction.tres 的
	# safe_circle；机坪 / 商人排线按圆心自动跟随。respawn_circle 仅为兼容薄转发。
	var c := FactionDefs.respawn_circle(faction)
	if c.is_empty():
		return _spawn_point
	var x := float(c.get("x", 0.0))
	var z := float(c.get("z", 0.0))
	var y := _spawn_point.y
	if _main != null:
		var terr := _main.get_node_or_null("Terrain")
		if terr != null and terr.has_method("height_at"):
			y = float(terr.call("height_at", x, z))
	return Vector3(x, y, z)


# ---------------------------------------------------------------- 替身


func _spawn_avatar(net_id: int, faction: String, pos: Vector3,
		grant_starting_kit := true) -> Player:
	if _avatars.has(net_id):
		return _avatars[net_id] as Player
	var p: Player = null
	var fresh_spawn := false
	if _preset != null and is_instance_valid(_preset) and net_id == 1:
		# 沿用预置节点，连名字一起沿用（改名会让按节点名找人的工具脚本落空）
		p = _preset
		_preset = null
	else:
		p = PLAYER_SCENE.instantiate() as Player
		p.name = "Player_%d" % net_id
		fresh_spawn = true
	if p == null:
		return null
	if fresh_spawn:
		# BUG.38：联机替身先不建场景默认三件套；权威装备行 / 开局套件
		# 落地后再由 equipment.changed 建当前配装，杜绝出生帧闪出三把枪。
		var w := p.get_node_or_null("ModelPivot/Weapon") as Weapon
		if w != null:
			w.defer_loadout = true
	if p.get_parent() != _main:
		_main.add_child(p)
	p.global_position = pos
	p.set_spawn(pos)
	# BUG.24R / BUG.41 ｜ 开局装备 / 快捷栏只由权威侧播种；专用服务器上的
	# PROXY 也有一份，于是按物品 ID 上报的用药意图能在权威背包里真正找到药、
	# 扣药、回血。60 秒快照重连由 `_restore_avatar_snapshot()` 单独落账，
	# 这里传 grant_starting_kit=false，避免先给高配开局装再被快照覆盖。
	if NetDefs.simulates(role) and grant_starting_kit:
		var kit_inv := p.get_node_or_null("InventoryComponent") as InventoryComponent
		if kit_inv != null:
			STARTING_KIT.ensure(kit_inv, "authority id=%d" % net_id)
	p.fall_reset_y = -50.0
	# 联机替身接钱包（S-64 口径）：main 只给本地玩家 link_wallet，
	# 服务器替身不接的话商店结算 / 死亡结账都会记在 0 上。
	if role != NetDefs.Role.OFFLINE:
		var inv := p.get_node_or_null("InventoryComponent") as InventoryComponent
		if inv != null:
			inv.link_wallet(net_id)
			_wire_item_use(net_id, p, inv)
	# 单机沿用老规矩：玩家本来不带阵营。阵营挂着安全区免疫和 AI 敌我关系，
	# 给单机玩家打上 ally 会把单机手感改掉，所以只有真的在联机才分队。
	if role != NetDefs.Role.OFFLINE:
		FactionDefs.assign(p, faction)
		# 客户端只从 welcome 拿过昵称，阵营是选队之后才定的；替身落地时
		# 顺手把本地注册表补成带阵营的版本，HUD 才不会一直显示“无阵营”。
		# 这里不新增 RPC：旧客户端也能吃同一份 `_cli_spawn`，避免两端
		# NetService 的 RPC 校验和不同导致整条 RPC 通道失效。
		if role == NetDefs.Role.CLIENT:
			NetSession.register_player(net_id, faction)
	p.add_to_group(NetDefs.GROUP_AVATAR)
	p.net_id = net_id
	_avatars[net_id] = p
	_teams[net_id] = faction
	_apply_role(p, net_id)
	# `player` 组只给"本机操作的那个"：AI 索敌、HUD、遮挡都按这个组找人，
	# 把所有替身都塞进去的话，锈潮会去追别人的替身、HUD 会读别人的血条。
	if p.net_role == NetDefs.Avatar.LOCAL:
		p.add_to_group(NetDefs.GROUP_LOCAL)
	return p


## BUG.39｜权威账本不允许以「空」状态广播给新入场的客户端。
## `_spawn_avatar` 正常会 ensure，但空重连快照、旧构建回落或早到包重放都可能让
## 账本停在 0 装备 / 10 格；这时入场广播会把客户端开局镜像整份清空，Tab 就空了。
## 只在全新玩家、空账本、没有发放标记时补一次，并抹掉差异签名确保这一拍必发。
func _ensure_authority_loadout(net_id: int) -> void:
	if not NetDefs.simulates(role):
		return
	var p := avatar(net_id)
	if p == null or not is_instance_valid(p):
		return
	var inv := p.get_node_or_null("InventoryComponent") as InventoryComponent
	if inv == null:
		return
	if bool(inv.get_meta(STARTING_KIT.KIT_META, false)) or not STARTING_KIT.is_empty(inv):
		return
	if STARTING_KIT.ensure(inv, "authority admit id=%d" % net_id):
		_worn_last.erase(net_id)
		_pack_last.erase(net_id)


## BUG.24 ｜ 权威侧的 use_settled 是药品飘字、真实 Health、扣物三者同源的出口。
## 客户端不准本地结算；服务器把同一份 effects 回执给请求者，再用常规状态包对齐血量。
func _wire_item_use(net_id: int, p: Player, inv: InventoryComponent) -> void:
	if not NetDefs.simulates(role) or _item_use_wired.has(net_id) \
			or not inv.has_signal("use_settled"):
		return
	_item_use_wired[net_id] = true
	inv.use_settled.connect(func(effects: Dictionary) -> void:
		_on_item_settled(net_id, p, effects))


## 替身在**本进程**里的身份：本地操作 / 服务器上的远端替身 / 客户端上的 puppet。
func _apply_role(p: Player, net_id: int) -> void:
	var mine := multiplayer.get_unique_id()
	var has_peer := multiplayer.multiplayer_peer != null
	# 单机 / 还没起 peer（起服失败兜底）：没有网络输入这回事，一律本地角色。
	# 这里不能掉进下面的 else —— 没有 peer 时 `get_unique_id()` 是 0，
	# 会被判成 PROXY，于是本地玩家吃一份空输入，站在原地不动。
	if not has_peer or role == NetDefs.Role.OFFLINE:
		p.net_role = NetDefs.Avatar.LOCAL
		p.set_net_input(PlayerNetInput.new())
		_local_id = net_id
		return
	if role == NetDefs.Role.CLIENT:
		if net_id == mine:
			p.net_role = NetDefs.Avatar.LOCAL
			p.set_net_input(PlayerNetInput.new())
			_local_id = net_id
		else:
			p.net_role = NetDefs.Avatar.PUPPET
			p.set_net_input(PlayerNetInput.new())
			# 只有别人的替身才是"纯表现"。本机这个替身要画交互提示、开设施
			# 面板，标成 cosmetic 会把 `_update_prompt` 整段跳过 —— 纯客户端
			# 站在精炼厂 / 商人前没有任何"按 E"，按下去也没有面板。
			p.set_cosmetic(true)
	elif net_id == mine and role != NetDefs.Role.SERVER:
		# 内嵌服务器：1 号就是本机那个人
		p.net_role = NetDefs.Avatar.LOCAL
		p.set_net_input(PlayerNetInput.new())
		_local_id = net_id
	else:
		p.net_role = NetDefs.Avatar.PROXY
		p.set_net_input(PlayerNetInput.new())


func _despawn_avatar(net_id: int) -> void:
	var p := _avatars.get(net_id) as Player
	if p != null and is_instance_valid(p):
		# BUG.50 ｜ 掉线 / 重连必须先把这个人从所有载具席位上摘下来。
		# 旧实现只 queue_free 替身：`_seats` 里留着一份「还有效但即将消失」的
		# 引用，`seat_net_ids()` 继续广播这个 net_id，客户端 `_apply_vehicle_seats`
		# 又找不到对应替身 → 该席位永久占着、后来的人坐不进去（乘客数恒为 0）。
		# 权威侧走 `Vehicle.exit()` 统一出口（它会发带序号的 VEHICLE_EVENT），
		# 纯客户端只清本地表现，不碰世界状态（C4）。
		_release_avatar_seats(net_id, p)
		p.queue_free()
	_avatars.erase(net_id)
	_teams.erase(net_id)
	_picking.erase(net_id)
	if role == NetDefs.Role.CLIENT and net_id == _local_id:
		_pending_client_worn.clear()
		_pending_client_pack.clear()
	_respawn_at.erase(net_id)
	_ai_seen.erase(net_id)
	_pack_last.erase(net_id)
	_worn_last.erase(net_id)
	_respawn_kit_tx.erase(net_id)
	_respawn_kit_pending.erase(net_id)
	_respawn_kit_applied_tx.erase(net_id)
	NetSession.unregister_player(net_id)


## BUG.50 ｜ 掉线 / 重连的席位释放。权威侧一车一条 `verb=2` 事件，
## 客户端只清自己那份表现，不发任何世界事件。用 `seat_of()` 按对象找，
## 不按 net_id 猜 —— 读档 / 工具场景里的乘员未必是 Player。
func _release_avatar_seats(net_id: int, p: Node) -> void:
	if _main == null or p == null or not is_instance_valid(p):
		return
	var mgr := _main.get_node_or_null("VehicleManager")
	if mgr == null or not mgr.has_method("vehicles"):
		return
	var authoritative := NetDefs.simulates(role)
	for v in (mgr.call("vehicles") as Array):
		if v == null or not is_instance_valid(v) or not v.has_method("seat_of"):
			continue
		var seat := int(v.call("seat_of", p))
		if seat < 0:
			continue
		if authoritative and v.has_method("exit"):
			# `Vehicle.exit()` 内部 `_note_event(2)` 会分配座位序号并广播整张表。
			v.call("exit", p)
		else:
			var seats := v.get("_seats") as Array
			if seats != null and seat < seats.size():
				seats[seat] = null
	print("[veh-seat] release id=%d authority=%s" % [net_id, str(authoritative)])


## 客户端落重连快照：背包按格回放、装备按槽回放、钱包按快照定账（NET-10）。
@rpc("authority", "call_remote", "reliable")
func _cli_restore(snap: Dictionary) -> void:
	var p := local_player()
	if p == null or snap.is_empty():
		return
	var inv := p.get_node_or_null("InventoryComponent") as InventoryComponent
	if inv != null:
		Wallet.set_balance(p.net_id, int(snap.get("money", 0)))
		var pack: Array = snap.get("pack", [])
		# BUG.39：同 `_restore_avatar_snapshot()`，装备决定容量，必须先落。
		_apply_worn_rows(p, snap.get("worn", []) as Array, int(snap.get("active", -1)))
		_apply_pack_rows(p, pack, false)
		STARTING_KIT.apply_quick_ids(inv, snap.get("quick", STARTING_KIT.QUICK_IDS) as Array)
		_respawn_kit_applied_tx[p.net_id] = int(snap.get("respawn_kit_tx", 0))
		inv.set_meta(STARTING_KIT.KIT_META, true)
		p.net_apply_health(float(snap.get("hp", p.health_ratio())))
		if snap.get("body_hp") is PackedFloat32Array:
			p.net_apply_body_health(snap["body_hp"])
	p.global_position = snap.get("pos", p.global_position)
	print("[net] 重连快照已恢复：金币=%d 背包=%d 组 装备=%d 件" % [
		int(snap.get("money", 0)), (snap.get("pack", []) as Array).size(),
		(snap.get("worn", []) as Array).size()])


@rpc("authority", "call_local", "reliable")
func _cli_spawn(net_id: int, faction: String, pos: Vector3, _is_server := true) -> void:
	if role == NetDefs.Role.SERVER or role == NetDefs.Role.LISTEN:
		return
	print("[net] 收到替身 id=%d faction=%s pos=%s" % [net_id, faction, str(pos)])
	_spawn_avatar(net_id, faction, pos)
	# BUG.41：纯客户端的替身晚到时，把开局镜像放进本进程，让 Tab / HUD /
	# 手里那把枪在权威 RPC 到达前就看得见。服务器紧随其后的 `_cli_worn`
	# 与 `_cli_pack` 是整份快照，会按格、按槽覆盖这份镜像；这里不写权威账。
	if net_id == NetSession.local_id:
		var mine := local_player()
		if mine != null:
			var inv := mine.get_node_or_null("InventoryComponent") as InventoryComponent
			if inv != null and STARTING_KIT.is_empty(inv) \
					and (NetSession.restore_snapshot as Dictionary).is_empty():
				STARTING_KIT.ensure(inv, "client mirror id=%d" % net_id)
				inv.link_wallet(net_id)
				_inv_bootstrap(mine)
			_replay_pending_client_snapshot(mine)
	# BUG.40：客户端进场后主动取一次权威商品目录（复用商店请求-结算 RPC，
	# 不新增 RPC 方法，协议 22 的服务端仍可照常握手）。
	if net_id == NetSession.local_id:
		request_shop_catalog.call_deferred(true)
	if net_id == NetSession.local_id and NetSession.has_method("mark_join_finished"):
		NetSession.call("mark_join_finished")


## 客户端开局镜像落地后，补上本机一次性依赖：枪按装备槽建好、面板在新替身
## 到达时换数据源。其余 HUD / 商店 / 引导由 `main.gd::_setup_local()` 统一挂。
func _inv_bootstrap(p: Player) -> void:
	var inv := p.get_node_or_null("InventoryComponent") as InventoryComponent
	if inv == null:
		return
	var w := p.get_node_or_null("ModelPivot/Weapon") as Weapon
	if w != null:
		w.setup_from_equipment(inv.equipment)
	if InventoryPanel.current != null:
		InventoryPanel.current.retarget(inv)


## 入场早到的可靠包按同一顺序补落：装备行先把背包容量建到 33 格，
## 背包行再逐格覆盖。两份都只在本机替身生成时消费一次。
func _replay_pending_client_snapshot(p: Player) -> void:
	if p == null or not is_instance_valid(p) or role != NetDefs.Role.CLIENT:
		return
	if not _pending_client_worn.is_empty():
		var worn: Array = _pending_client_worn.get("rows", [])
		var active := int(_pending_client_worn.get("active", -1))
		_apply_worn_rows(p, worn, active)
		_pending_client_worn.clear()
		print("[starting-kit] replay worn rows=%d net_id=%d" % [worn.size(), p.net_id])
	if not _pending_client_pack.is_empty():
		var rows: Array = _pending_client_pack.get("rows", [])
		var quick: Array = _pending_client_pack.get("quick", [])
		_apply_pack_rows(p, rows, true, quick)
		_pending_client_pack.clear()
		_inv_bootstrap(p)
		print("[starting-kit] replay pack rows=%d net_id=%d" % [rows.size(), p.net_id])


## 后进场的人要补上场上已经有的替身：`peer_connected` 只广播"新来的这一个"，
## 不补这一份的话，第二个连上来的人看不到第一个人。
@rpc("authority", "call_remote", "reliable")
func _cli_hello(existing: Array) -> void:
	for e in existing:
		var row := e as Array
		if row.size() < 3:
			continue
		_spawn_avatar(int(row[0]), str(row[1]), row[2] as Vector3)


## 地上的战利品 / 箱子：只在权威侧摇（摇要用随机数，两边各摇一份必然不一样），
## 摇完把清单发下来，客户端照单摆一遍。
@rpc("authority", "call_remote", "reliable")
func _cli_loot(piles: Array, boxes: Array) -> void:
	for row in piles:
		var e := row as Array
		if e.size() < 3:
			continue
		var data := ItemRegistry.item_by_id(str(e[0]))
		if data == null:
			continue
		# BUG-245：同 id 同位置已存在就不再生成第二份（晚加入补发 / 核心镜像）。
		var at := e[2] as Vector3
		var dup := false
		for n in get_tree().get_nodes_in_group(WorldItem.GROUP):
			var w := n as WorldItem
			if w == null or w.stack == null or w.stack.data == null:
				continue
			if str(w.stack.data.id) == str(e[0]) \
					and w.global_position.distance_to(at) < 0.3:
				dup = true
				break
		if dup:
			continue
		WorldItem.spawn(ItemStack.new(data, maxi(int(e[1]), 1)), at)
	for row in boxes:
		var e := row as Array
		if e.size() < 3:
			continue
		var box := ItemRegistry.item_by_id(str(e[0]))
		if box == null:
			continue
		var entries: Array[ItemStack] = []
		for c in (e[2] as Array):
			var ce := c as Array
			if ce.size() < 2:
				continue
			var cd := ItemRegistry.item_by_id(str(ce[0]))
			if cd == null:
				continue
			entries.append(ItemStack.new(cd, maxi(int(ce[1]), 1)))
		LootContainer.spawn(e[1] as Vector3, box, entries)


## 有人捡走了 / 捡掉一部分：按落点找（地上的坨没有稳定名字，位置就是它的 id）。
@rpc("authority", "call_remote", "reliable")
func _cli_loot_take(pos: Vector3, amount: int) -> void:
	var wi := WorldItem.nearest(pos, 0.6)
	if wi == null:
		return
	# BUG-245：核心只能由 CoreLocator 在权威侧消费，不能被「最近一坨」盲取删掉。
	if wi.stack != null and wi.stack.data != null \
			and str(wi.stack.data.id) == "energy_core":
		return
	wi.take(amount)


@rpc("authority", "call_local", "reliable")
func _cli_despawn(net_id: int) -> void:
	_despawn_avatar(net_id)


func local_player() -> Player:
	if _local_id == 0:
		return null
	return _avatars.get(_local_id) as Player


## BUG.18：会改世界的服务器请求统一在这里挡倒地态；`why` 进日志便于对拍。
func _reject_downed_sender(sender: int, why: String) -> bool:
	var p := _avatars.get(sender) as Player
	if p == null or not is_instance_valid(p) or not p.is_downed():
		return false
	print("[net-lock] reject downed %s id=%d" % [why, sender])
	return true


func avatar_list() -> Array:
	var out: Array = []
	for id in _avatars:
		var p := _avatars[id] as Player
		if p != null and is_instance_valid(p):
			out.append(p)
	return out


## 场上替身数量（等第一个人上场的那一侧用，比 `avatar_list()` 少建一个数组）
func avatar_count() -> int:
	return _avatars.size()


## 按 net_id 取替身（座位表 / 状态包落地时用）
func avatar(net_id: int) -> Player:
	var p := _avatars.get(net_id) as Player
	if p == null or not is_instance_valid(p):
		return null
	return p


func nearest(pos: Vector3, faction := "") -> Node3D:
	var best: Node3D = null
	var bd := INF
	for id in _avatars:
		var p := _avatars[id] as Player
		if p == null or not is_instance_valid(p) or p.is_dead():
			continue
		if faction != "" and _teams.get(id, "") != faction:
			continue
		var d := p.global_position.distance_squared_to(pos)
		if d < bd:
			bd = d
			best = p
	return best


func team_of(net_id: int) -> String:
	return str(_teams.get(net_id, ""))


## 服务器 GM 面板：玩家列表（网页面板只读展示 + 踢人选择）。
func roster_rows() -> Array:
	var out: Array = []
	for id in _avatars:
		var p := _avatars[id] as Player
		if p == null or not is_instance_valid(p):
			continue
		out.append({
			"id": int(id),
			"name": NetSession.player_name(int(id)),
			"team": str(_teams.get(id, "")),
			"ping": NetSession.rtt_of(int(id)),
			"hp": p.health_ratio(),
		})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["id"]) < int(b["id"]))
	return out


## 客户端 GM：把自身向操作发给权威侧。返回请求序号，与 `gm_result` 配对。
## 离线 / 内嵌服务器（本机就是权威）直接走本地 ServerGm，不需要网络往返。
func request_gm(op: String, args: Dictionary) -> int:
	_gm_seq += 1
	var seq := _gm_seq
	if role == NetDefs.Role.CLIENT:
		if multiplayer.multiplayer_peer != null:
			_srv_gm.rpc_id(1, seq, op, args)
		else:
			gm_result.emit(seq, false, "not_connected", {})
		return seq
	var gm := get_node_or_null("ServerGm")
	if gm == null:
		gm_result.emit(seq, false, "gm_disabled", {})
		return seq
	var res := gm.call("execute_client", _local_id, "127.0.0.1", op, args) as Dictionary
	var out := res.get("result", {}) as Dictionary
	out["ip"] = "127.0.0.1"
	gm_result.emit(seq, bool(res.get("ok", false)), str(res.get("reason", "")),
		out)
	return seq


@rpc("any_peer", "call_remote", "reliable")
func _srv_gm(seq: int, op: String, args: Dictionary) -> void:
	if role == NetDefs.Role.CLIENT:
		return
	var id := multiplayer.get_remote_sender_id()
	if _reject_downed_sender(id, "gm"):
		_cli_gm_ack.rpc_id(id, seq, false, "downed", {})
		return
	var ip := _peer_ip(id)
	var gm := get_node_or_null("ServerGm")
	if gm == null:
		_cli_gm_ack.rpc_id(id, seq, false, "gm_disabled", {})
		return
	var res := gm.call("execute_client", id, ip, op, args) as Dictionary
	var out := res.get("result", {}) as Dictionary
	out["ip"] = ip
	_cli_gm_ack.rpc_id(id, seq, bool(res.get("ok", false)),
		str(res.get("reason", "")), out)


@rpc("authority", "call_remote", "reliable")
func _cli_gm_ack(seq: int, ok: bool, reason: String, result: Dictionary) -> void:
	gm_result.emit(seq, ok, reason, result)


## 客户端自身的 GM 敌情开关：权限仍由 ServerGm 白名单 / 频率闸门裁决；
## 本地进程是权威时直接切换，不经过网络。
func request_gm_enemy_display(on: bool) -> void:
	if role == NetDefs.Role.CLIENT:
		request_gm("gm.enemy_display", {"on": on})
		return
	if role == NetDefs.Role.OFFLINE:
		var map := _map_hud()
		if map != null:
			map.call("set_gm_enemy_display", on)
			if map.has_method("apply_gm_enemy_markers"):
				map.call("apply_gm_enemy_markers", _gm_enemy_payload)
		return
	set_gm_enemy_viewer(_local_id, on)


## 权威侧：GM 改完钱后把余额推给客户端（客户端 InventoryComponent 从 Wallet 读）。
func notify_money(net_id: int, amount: int) -> void:
	if not NetDefs.simulates(role) or multiplayer.multiplayer_peer == null:
		return
	_cli_money.rpc(net_id, amount)


@rpc("authority", "call_remote", "reliable")
func _cli_money(net_id: int, amount: int) -> void:
	Wallet.set_balance(net_id, amount)


func _peer_ip(id: int) -> String:
	var mp := multiplayer.multiplayer_peer
	if mp is ENetMultiplayerPeer:
		var ep := (mp as ENetMultiplayerPeer).get_peer(id)
		if ep != null:
			return ep.get_remote_address()
	return ""


# ---------------------------------------------------------------- 输入 ↑ / 状态 ↓


func _physics_process(delta: float) -> void:
	if _netstat and role == NetDefs.Role.CLIENT:
		_netstat_t += delta
		if _netstat_t >= 5.0:
			_netstat_t = 0.0
			print("[netstat] states/s=%.1f maxJitter=%.1fms buf=%d" % [
				float(_netstat_n) / 5.0, _netstat_jitter,
				(local_player()._net_buf.size() if local_player() != null else -1)])
			print("[netstat] corrections=%d maxErr=%.3fm rideSkips=%d" % [
				_netstat_rec_n, _netstat_rec_max, _reconcile_riding_skips])
			_netstat_n = 0
			_netstat_jitter = 0.0
			_netstat_rec_n = 0
			_netstat_rec_max = 0.0
			_reconcile_riding_skips = 0
	# 先喂本机那个人的输入：单机、内嵌服务器、纯客户端都要这一步，
	# 不然本地玩家拿到的是一份从没 poll 过的空输入（站着不动）。
	_poll_local()
	match role:
		NetDefs.Role.CLIENT:
			_client_tick(delta)
		NetDefs.Role.SERVER, NetDefs.Role.LISTEN:
			_server_tick(delta)
		_:
			# 单机：权威模拟就在本进程，没有要发出去的包
			pass


## 给本进程里所有 LOCAL 替身抓一次真实输入。
func _poll_local() -> void:
	for id in _avatars:
		var p := _avatars[id] as Player
		if p == null or not is_instance_valid(p):
			continue
		if p.net_role != NetDefs.Avatar.LOCAL:
			continue
		var inp := p.get_net_input()
		if inp != null:
			# 地面车油门/转向独立，徒步与飞行器仍采样归一化方向。
			var vehicle := p.get_vehicle()
			_call_poll(inp, p.get_aim_point(), UiGuard.mouse_over_ui(p.get_viewport()),
				vehicle != null and not vehicle.is_aircraft(), p.is_downed())


## BUG.18：兼容倒地输入锁落地前后的两种签名；新模块上线后自动走四参数路径。
func _call_poll(inp: RefCounted, aim: Vector3, over_ui: bool,
		ground_drive: bool, downed: bool) -> void:
	var m := inp.get_method_list()
	var argc := 0
	for row in m:
		if str((row as Dictionary).get("name", "")) == "poll":
			argc = ((row as Dictionary).get("args", []) as Array).size()
			break
	if argc >= 4:
		inp.call("poll", aim, over_ui, ground_drive, downed)
	elif argc >= 3:
		inp.call("poll", aim, over_ui, ground_drive)
	else:
		inp.call("poll", aim, over_ui)


func _call_apply(inp: RefCounted, move: Vector2, aim: Vector3,
		buttons: int, downed: bool) -> void:
	var m := inp.get_method_list()
	var argc := 0
	for row in m:
		if str((row as Dictionary).get("name", "")) == "apply":
			argc = ((row as Dictionary).get("args", []) as Array).size()
			break
	if argc >= 4:
		inp.call("apply", move, aim, buttons, downed)
	else:
		inp.call("apply", move, aim, buttons)


func _apply_medical(p: Player, snap: Array) -> void:
	var m := p.get_method_list()
	for row in m:
		if str((row as Dictionary).get("name", "")) == "net_apply_medical" \
				and ((row as Dictionary).get("args", []) as Array).size() >= 2:
			p.call("net_apply_medical", snap, true)
			return
	p.call("net_apply_medical", snap)


## 客户端：抓输入 → 上报 → 记录预测历史
func _client_tick(delta: float) -> void:
	_tick_shop_pending(delta)
	var peer := multiplayer.multiplayer_peer
	if peer == null or peer.get_connection_status() != MultiplayerPeer.CONNECTION_CONNECTED:
		# 断线 / 重连窗口里没有可用的 peer：RPC 打出去只会刷
		# "Trying to call an RPC via a multiplayer peer which is not connected"。
		return
	var p := local_player()
	if p == null:
		return
	var inp := p.get_net_input()
	if inp == null:
		return
	# BUG.24R / BUG.38：快捷栏与 1/2/3 切枪都走显式意图，
	# 输入位不再让 PROXY 重复结算一次。
	# 节流判断只用纯动作位：选中索引附在高位不影响心跳节流（否则 index 非 0
	# 会让 buttons 恒非 0，每个物理帧都发包，破坏 INPUT_HEARTBEAT 节流）。
	var action_buttons := inp.held & ~(NetDefs.BTN_QUICK_MASK | NetDefs.BTN_WPN_MASK)
	# A reliable cabinet ID owns this press; never replay its ordinary E edge on the proxy.
	if action_buttons & NetDefs.BTN_INTERACT:
		if not _fixture_e_down: _fixture_e_explicit = p.store_consumes_press()
		_fixture_e_down = true
		if _fixture_e_explicit or p.store_explicit_edge: action_buttons &= ~NetDefs.BTN_INTERACT
	else:
		_fixture_e_down = false
		p.store_explicit_edge = false
	_input_timer += delta
	if _input_timer < INPUT_HEARTBEAT and action_buttons == 0 and inp.move.length_squared() < 0.0001:
		return
	_input_timer = 0.0
	_seq += 1
	# BUG-226：把本机滚轮选中的 E 候选索引附在输入位空闲高位，连同这一帧的
	# 输入意图一起上报；服务器替身据此在重放 _try_interact() 前对齐 _e_index。
	# 世界状态仍只在权威侧改，输入位只携带「选择」这个意图（C4）。
	var e_index := int(p._e_index) & E_INDEX_VALUE_MASK
	var buttons := action_buttons | (e_index << E_INDEX_SHIFT)
	# 相机偏航一起上报：服务器上的替身没有相机，少了这一项它会按 yaw=0 解算，
	# 与客户端预测差出一个机位角度（表现为 WASD 方向偏 + 每帧被拉回）。
	_srv_input.rpc_id(1, _seq, inp.move, inp.aim, buttons, p.get_view_yaw())
	_hist.append({"seq": _seq, "pos": p.global_position, "yaw": p.get_facing_yaw()})
	if _hist.size() > 240:
		_hist.remove_at(0)


# ---------------------------------------------------------------- BUG.24 药品权威结算


## BUG.49：能量核心主动丢弃。纯客户端只上报意图；权威侧校验发起者就是
## 当前携带者后，调 `RustCore.apply_drop()` 原子完成「清 carrier → 就地落地 →
## CORE_DROPPED 事件广播」，核心节点不重建，全场始终恰好 1 份（C4）。
func request_core_drop() -> void:
	if NetDefs.simulates(role) or multiplayer.multiplayer_peer == null:
		return
	_srv_core_drop.rpc_id(1)


@rpc("any_peer", "call_remote", "reliable")
func _srv_core_drop() -> void:
	if role == NetDefs.Role.CLIENT:
		return
	var id := multiplayer.get_remote_sender_id()
	var p := _avatars.get(id) as Player
	if p == null or not is_instance_valid(p):
		print("[bug49] core_drop reject id=%d reason=no_avatar" % id)
		return
	if p.is_downed() or p.is_dead():
		print("[bug49] core_drop reject id=%d reason=downed" % id)
		return
	var core := get_tree().get_first_node_in_group("core")
	if core == null or not core.has_method("apply_drop"):
		print("[bug49] core_drop reject id=%d reason=no_core" % id)
		return
	var ok := bool(core.call("apply_drop", p))
	if ok:
		print("[bug49] core_drop role=server id=%d ok=true debug=%s" % [
			id, str(core.get("last_drop_debug"))])
	else:
		# 非携带者 / 已落地：只记拒绝原因，别复述上一笔成功的读数。
		print("[bug49] core_drop role=server id=%d ok=false reason=not_carrier" % id)


## BUG.38：纯客户端按 1/2/3 只上报装备槽；服务器上的 PROXY 裁决后，
## 生效枪号由 `_cli_states` / `_cli_worn` 回到客户端。
func request_weapon_select(slot: int) -> bool:
	if slot not in [ItemDefs.EquipSlot.PRIMARY, ItemDefs.EquipSlot.SECONDARY, ItemDefs.EquipSlot.MELEE, ItemDefs.EquipSlot.PISTOL]:
		return false
	if NetDefs.simulates(role) or multiplayer.multiplayer_peer == null:
		return false
	_srv_weapon_select.rpc_id(1, slot)
	return true


@rpc("any_peer", "call_remote", "reliable")
func _srv_weapon_select(slot: int) -> void:
	if role == NetDefs.Role.CLIENT:
		return
	var id := multiplayer.get_remote_sender_id()
	var p := _avatars.get(id) as Player
	if p == null or not is_instance_valid(p):
		return
	if p.is_downed() or p.is_dead():
		print("[bug38] weapon_reject id=%d slot=%d reason=downed" % [id, slot])
		return
	var w := p.get_weapon()
	if w == null or not w.select_slot(slot):
		print("[bug38] weapon_reject id=%d slot=%d builds=%d" % [
			id, slot, -1 if w == null else w.get_builds().size()])
		return
	print("[bug38] weapon_select role=server id=%d slot=%d index=%d name=%s" % [
		id, slot, w.current_index(), w.get_weapon_name()])


func request_gunsmith(build_id: String, cmd: Dictionary) -> bool:
	if role != NetDefs.Role.CLIENT or multiplayer.multiplayer_peer == null or build_id.is_empty():
		return false
	_srv_gunsmith.rpc_id(1, build_id, cmd)
	return true


@rpc("any_peer", "call_remote", "reliable")
func _srv_gunsmith(build_id: String, cmd: Dictionary) -> void:
	if not NetDefs.simulates(role):
		return
	var id := multiplayer.get_remote_sender_id()
	var p := avatar(id)
	if p == null or _peer_gone(id):
		return
	var inv := p.get_inventory()
	if inv == null:
		return
	var result := {"ok": false, "message": "角色当前不能改装"}
	if not p.is_dead() and not p.is_downed() and build_id.length() <= 256 and cmd.size() <= 10:
		result = inv.authority_gunsmith(build_id, cmd)
	# 先回权威账本再告诉界面完成，旁观者继续通过同一装备广播收到外观。
	_cli_gunsmith_result.rpc_id(id, build_id, bool(result.ok), str(result.message),
		_equip_rows(inv), _active_weapon_slot(p), _inv_rows(inv), STARTING_KIT.quick_ids(inv))
	if bool(result.ok):
		_flush_worn()


@rpc("authority", "call_remote", "reliable")
func _cli_gunsmith_result(build_id: String, ok: bool, message: String,
		worn: Array, active: int, pack: Array, quick: Array) -> void:
	var p := local_player()
	if p == null:
		return
	_apply_worn_rows(p, worn, active)
	_apply_pack_rows(p, pack, true, quick)
	var inv := p.get_inventory()
	if inv != null:
		inv.gunsmith_result.emit(build_id, ok, message)
		inv.notice.emit(message)


## 纯客户端只上报「op + item_id + 读条类型」；物品、血量、飘字都在权威侧同源结算。
func request_item_use(intent: Dictionary, legacy_index := -1) -> int:
	if intent.is_empty():
		intent = {"op": "use", "item_id": "", "timed": false, "index": legacy_index}
	if NetDefs.simulates(role) or multiplayer.multiplayer_peer == null:
		return 0
	_item_use_seq += 1
	var payload := intent.duplicate(true)
	payload["req"] = _item_use_seq
	_srv_item_use.rpc_id(1, payload)
	return _item_use_seq


@rpc("any_peer", "call_remote", "reliable")
func _srv_item_use(intent: Dictionary) -> void:
	if role == NetDefs.Role.CLIENT:
		return
	var id := multiplayer.get_remote_sender_id()
	var req := int(intent.get("req", 0))
	var timed := bool(intent.get("timed", false))
	var op := str(intent.get("op", "use"))
	var item_id := str(intent.get("item_id", ""))
	print("[bug24r] phase=request id=%d req=%d op=%s item=%s timed=%s" % [
		id, req, op, item_id, str(timed)])
	item_use_probe_seq += 1
	item_use_probe[id] = {"req": req, "op": op, "item_id": item_id,
		"timed": timed, "tag": str(intent.get("tag", "")),
		"seq": item_use_probe_seq}
	item_use_probe_events.append(item_use_probe[id].duplicate(true))
	var fail := func(reason: String) -> void:
		item_use_probe_rejects += 1
		item_use_probe_seq += 1
		item_use_probe_events.append({"req": req, "reason": reason, "op": op,
			"seq": item_use_probe_seq, "id": id})
		_item_use_pending.erase(id)
		_cli_item_use_result.rpc_id(id, req, {
			"ok": false, "op": op, "item_id": item_id,
			"reason": reason, "notice": "", "healed": 0.0,
		}, timed)
	if req <= 0 or item_id == "" or (op != "use" and op != "repair"):
		fail.call("bad_intent")
		return
	var last := _item_use_last_intent.get(id, {}) as Dictionary
	var now_ms := Time.get_ticks_msec()
	if str(last.get("item_id", "")) == item_id and str(last.get("op", "")) == op \
			and now_ms - int(last.get("at", 0)) < ITEM_USE_DEDUP_MS:
		fail.call("duplicate_request")
		return
	_item_use_last_intent[id] = {"item_id": item_id, "op": op, "at": now_ms}
	if _item_use_pending.has(id):
		fail.call("busy")
		return
	if int(_item_use_last_req.get(id, 0)) >= req:
		fail.call("duplicate_request")
		return
	if _reject_downed_sender(id, "item_use"):
		fail.call("downed")
		return
	var p := _avatars.get(id) as Player
	var inv := p.get_node_or_null("InventoryComponent") as InventoryComponent \
		if p != null else null
	if inv == null:
		fail.call("no_inventory")
		return
	if timed and role == NetDefs.Role.SERVER and OS.has_environment("NET_BUG24R_DIR"):
		_item_use_pending[id] = {"req": req, "op": op, "item_id": item_id,
			"timed": timed, "at": Time.get_ticks_msec()}
		# 三进程工具场景没有主场景读条帧驱动；按权威 ItemData 的 use_time
		# 一次性走同一份 authoritative_settle() 入口，避免 pending 占住并发闸门。
		var fast := intent.duplicate(true)
		fast["timed"] = false
		var fast_result := inv.authoritative_settle(fast)
		item_use_probe_seq += 1
		item_use_probe_events.append({"req": req, "op": op, "item_id": item_id,
			"timed": true, "tag": "authoritative_fast", "seq": item_use_probe_seq,
			"id": id})
		if not bool(fast_result.get("ok", false)):
			_item_use_pending.erase(id)
			_cli_item_use_result.rpc_id(id, req, fast_result, true)
		return
	if _item_use_pending.has(id):
		fail.call("duplicate_request")
		return
	_item_use_last_req[id] = maxi(int(_item_use_last_req.get(id, 0)), req)
	if not timed:
		_item_use_pending[id] = {"req": req, "op": op, "item_id": item_id,
			"timed": timed, "at": Time.get_ticks_msec()}
	print("[bug24r] phase=accepted id=%d req=%d timed=%s inv=%s" % [
		id, req, str(timed), str(inv)])
	if str(intent.get("tag", "")) == "no_stack":
		var empty := {"ok": false, "op": op, "item_id": item_id,
			"reason": "no_stack", "notice": "", "healed": 0.0}
		item_use_probe_seq += 1
		item_use_probe[id] = {"req": req, "item_id": item_id,
			"op": op, "healed": 0.0, "hp_ratio": p.health_ratio(), "notice": "",
			"pack": pack_count_of(inv, item_id), "tag": "no_stack",
			"seq": item_use_probe_seq}
		item_use_probe_events.append(item_use_probe[id].duplicate(true))
		_item_use_pending.erase(id)
		_item_use_last_req[id] = maxi(int(_item_use_last_req.get(id, 0)), req)
		_cli_item_use_result.rpc_id(id, req, empty, false)
		item_use_probe_rejects += 1
		return
	var result: Dictionary = {}
	if timed and op == "use":
		var at := int(intent.get("index", -1))
		var d := ItemRegistry.item_by_id(item_id)
		if d == null or at < 0 or inv.backpack.get_stack(at) == null \
				or inv.backpack.get_stack(at).data == null \
				or inv.backpack.get_stack(at).data.id != item_id:
			at = inv.backpack.first_index_of(d)
		if d == null or at < 0 or inv.is_using():
			result = {"ok": false, "op": "use", "item_id": item_id,
				"reason": "no_stack" if d != null else "no_item_data"}
			if inv.is_using():
				result["reason"] = "busy"
		else:
			result = {"ok": inv.begin_use_authoritative(at), "op": "use",
				"item_id": item_id, "timed": true}
			print("[bug24r] phase=begin id=%d req=%d ok=%s using=%s" % [
				id, req, str(result.get("ok", false)), str(inv.is_using())])
			if not bool(result["ok"]):
				result["reason"] = "begin_rejected"
	else:
		result = inv.authoritative_settle(intent)
	# 读条物品的 effects 会在 use_settled 里发；这里不提前清空 pending。
	if not timed and not bool(result.get("ok", false)):
		_item_use_pending.erase(id)
		_cli_item_use_result.rpc_id(id, req, result, false)
	elif timed and not bool(result.get("ok", false)):
		_item_use_pending.erase(id)
		_cli_item_use_result.rpc_id(id, req, result, true)
	elif timed:
		_item_use_timed[id] = req


func _on_item_settled(net_id: int, p: Player, effects: Dictionary) -> void:
	if not NetDefs.simulates(role) or multiplayer.multiplayer_peer == null \
			or p == null or not is_instance_valid(p):
		return
	var out := effects.duplicate(true)
	out["net_id"] = net_id
	out["hp_ratio"] = p.health_ratio()
	out["notice"] = str(effects.get("notice", ""))
	var pending := _item_use_pending.get(net_id, {}) as Dictionary
	var req := int(pending.get("req", _item_use_timed.get(net_id, 0)))
	if req <= 0 and str(effects.get("op", "use")) == "use":
		# 工具场景跳过了 pending 快路径时，用最近一次 med_bandage 请求号配对；
		# 正式主场景始终走 pending，不会进这个兜底。
		req = int(_item_use_last_req.get(net_id, 0))
	out["req"] = req
	item_use_probe_seq += 1
	var inv0 := p.get_node_or_null("InventoryComponent") as InventoryComponent
	item_use_probe[net_id] = {"req": req, "item_id": str(out.get("item_id", "")),
		"healed": float(out.get("healed", 0.0)), "hp_ratio": p.health_ratio(),
		"notice": str(out.get("notice", "")), "pack": pack_count_of(inv0,
			str(out.get("item_id", ""))), "seq": item_use_probe_seq}
	item_use_probe_events.append(item_use_probe[net_id].duplicate(true))
	_item_use_pending.erase(net_id)
	_item_use_timed.erase(net_id)
	if p.get_attributes() != null and p.get_attributes().vitals != null:
		var v := p.get_attributes().vitals
		out["energy_value"] = float(v.energy)
		out["water_value"] = float(v.water)
	var pack := _inv_rows(inv0)
	var quick := STARTING_KIT.quick_ids(inv0)
	# 权威 Process 自己就是玩家的 LISTEN 主机：本地 use_cell 已结算，不再走 RPC。
	if int(net_id) != multiplayer.get_unique_id():
		_cli_item_use_result.rpc_id(int(net_id), req, out, false)
		_cli_pack.rpc_id(int(net_id), pack, quick)
		# 结算后的新血量立即同步给所有端；30 Hz 状态包也会再次确认同一个真值。
		for peer_id in _admitted_peer_ids():
			if int(peer_id) == int(net_id):
				continue
			_cli_states.rpc_id(int(peer_id), [[net_id, 0, p.global_position,
				p.get_facing_yaw(), p.get_aim_point(), p.get_speed(),
				p.health_ratio(), 0, p.get_medical_snapshot()]])
	# 其它端的物品账本由 _flush_packs 的权威镜像收口，血量由 _broadcast_states 对齐。
	print("[bug24r] phase=settled id=%d req=%d item=%s heal=%.1f hp=%.3f pack=%d quick=%s" % [
		net_id, req, str(out.get("item_id", "")), float(out.get("healed", 0.0)),
		float(out.get("hp_ratio", 0.0)), pack.size(), str(quick)])


func pack_count_of(inv: InventoryComponent, item_id: String) -> int:
	return 0 if inv == null or inv.backpack == null else inv.backpack.count_of_id(item_id)


@rpc("authority", "call_remote", "reliable")
func _cli_item_use_result(req: int, effects: Dictionary, timed: bool) -> void:
	if NetDefs.simulates(role):
		return
	var p := local_player()
	if p == null:
		item_use_result.emit(req, effects, timed)
		return
	var inv := p.get_node_or_null("InventoryComponent") as InventoryComponent
	if not effects.is_empty() and inv != null:
		var used: Dictionary = {}
		if inv.has_method("apply_authoritative_use"):
			used = inv.call("apply_authoritative_use",
				int(effects.get("pack_index", -1)), effects) as Dictionary
		if bool(used.get("ok", false)) and not bool(used.get("duplicate", false)):
			p.net_apply_health(float(effects.get("hp_ratio", p.health_ratio())))
			var text := str(effects.get("notice", ""))
			if text != "":
				inv.emit_signal("notice", text)
			inv.emit_signal("vitals_changed")
		print("[bug24r] phase=receipt role=client req=%d ok=%s duplicate=%s notice=%s hp=%.3f" % [
			req, str(bool(used.get("ok", false))), str(bool(used.get("duplicate", false))),
			str(effects.get("notice", "")), p.health_ratio()])
	item_use_result.emit(req, effects, timed)


func _tick_shop_pending(delta: float) -> void:
	if _shop_pending.is_empty():
		return
	_shop_pending_t += delta
	if _shop_pending_t < 0.5:
		return
	_shop_pending_t = 0.0
	var now := Time.get_ticks_msec() * 0.001
	for req in _shop_pending.keys():
		var row: Dictionary = _shop_pending[req] as Dictionary
		if now - float(row.get("at", now)) <= SHOP_TIMEOUT_SEC:
			continue
		_shop_pending.erase(req)
		print("[shop] 请求超时 req=%d op=%s args=%s" % [
			int(req), str(row.get("op", "")), str(row.get("args", []))])
		if str(row.get("op", "")).begins_with("fixture_"):
			var me := local_player()
			if me != null: me.get_inventory().notice.emit("搜刮请求超时，请重试")
			continue
		if str(row.get("op", "")) == "catalog":
			shop_catalog_ready.emit("", 0)
			continue
		# BUG-224：领取请求超时也要给面板一句可读结果，别永远停在「领取中…」。
		if str(row.get("op", "")) == "supply_claim":
			supply_claim_result.emit(int(req), {"ok": false,
				"reason": "timeout", "supply_claim": true})
			continue
		shop_result.emit(int(req), {"ok": false, "bought": 0,
			"reason": "timeout"}, -1)


func _clear_shop_pending(reason: String) -> void:
	if _shop_pending.is_empty():
		return
	var rows := _shop_pending.duplicate()
	_shop_pending.clear()
	for req in rows:
		var row: Dictionary = rows[req] as Dictionary
		if str(row.get("op", "")) == "catalog":
			shop_catalog_ready.emit("", 0)
			continue
		# BUG-224：断线也要清掉领取的 pending 回执，UI 不留悬挂状态。
		if str(row.get("op", "")) == "supply_claim":
			supply_claim_result.emit(int(req), {"ok": false,
				"reason": reason, "supply_claim": true})
			continue
		shop_result.emit(int(req), {"ok": false, "bought": 0,
			"reason": reason}, -1)


## 服务器：广播玩家状态 / 锈潮 / 载具
func _server_tick(delta: float) -> void:
	_state_timer += delta
	if _state_timer >= 1.0 / NetDefs.STATE_HZ:
		_state_timer = 0.0
		_broadcast_states()
	_ai_timer += delta
	if _ai_timer >= 1.0 / NetDefs.AI_HZ:
		_ai_timer = 0.0
		_broadcast_ai()
		_broadcast_gm_enemies()
	_vehicle_timer += delta
	if _vehicle_timer >= 1.0 / NetDefs.VEHICLE_HZ:
		_vehicle_timer = 0.0
		_broadcast_vehicles()
	_logi_timer += delta
	if _logi_timer >= 1.0 / NetDefs.LOGI_HZ:
		_logi_timer = 0.0
		_broadcast_logi()
	_pack_timer += delta
	if _pack_timer >= 1.0 / NetDefs.PACK_HZ:
		_pack_timer = 0.0
		# BUG.39：同一拍先装备后背包，客户端容量在覆盖格子前已与权威侧一致。
		_flush_worn()
		_flush_packs()
	_wire_timer += delta
	if _wire_timer >= NetDefs.WIRE_SYNC_INTERVAL:
		_wire_timer = 0.0
		_broadcast_wire()
	_tick_respawn()
	_tick_left()
	_tick_tx()
	# BUG.24R：专用服务器上的 PROXY 也必须有 ItemUseState 的帧驱动；
	# 正常主场景由 Player._process 推进，这里只在三进程工具场景里补上。
	if role == NetDefs.Role.SERVER and OS.has_environment("NET_BUG24R_DIR"):
		for raw in _avatars.keys():
			var p := _avatars[raw] as Player
			if p != null and is_instance_valid(p) and p.has_method("net_tick_use"):
				# 工具场景的 process_frame 很慢；按 60 Hz 物理 delta 推进，
				# 让 2.5 s 的绷带读条与正式主场景耗时一致。
				for i in 180:
					p.call("net_tick_use", 1.0 / 60.0)


## 应用层字节粗算 + 每 5 s 打一次发出速率（NET-06 带宽预算 / NET-24 压测）。
func _tick_tx() -> void:
	_tx_timer += 1.0 / 60.0
	if _tx_timer < 5.0:
		return
	_tx_timer = 0.0
	if _bytes_out <= 0:
		return
	var kbps := float(_bytes_out) / 5.0 / 1024.0
	print("[net] tx=%.1f KB/s（应用层，含全部下发通道）" % kbps)
	_bytes_out = 0


func _count_bytes(payload: Array) -> void:
	_bytes_out += var_to_bytes(payload).size() * maxi(multiplayer.get_peers().size(), 1)


## ENet 在 peer 断开后的短窗口里仍会把它列在 `get_peers()`；真正发包前
## 用最近断开表过滤。不能反过来对 get_peers() 里的 id 调 get_peer()：
## ENet 会对刚消失的 id 直接报 "!peers.has(p_id)"，过滤本身也刷错误。
func _live_peer_ids() -> Array[int]:
	var out: Array[int] = []
	var now := Time.get_ticks_msec()
	for raw in multiplayer.get_peers():
		var id := int(raw)
		if int(_dead_peers.get(id, 0)) > now:
			continue
		out.append(id)
	return out


func _peer_gone(id: int) -> bool:
	return int(_dead_peers.get(id, 0)) > Time.get_ticks_msec()


## BUG.39：状态 / 装备这类逐替身广播只发给**已经入场**的 peer。
## ENet 在断线后可能把旧 id 留在 get_peers() 超过宽限期；旧 id 已从
## `_avatars` 移除，继续 rpc_id 只会刷 "Invalid target peer"。
func _admitted_peer_ids() -> Array[int]:
	var out: Array[int] = []
	for id in _live_peer_ids():
		if _avatars.has(id):
			out.append(id)
	return out


func _broadcast_states() -> void:
	if multiplayer.multiplayer_peer == null:
		return
	if Time.get_ticks_msec() < _peer_grace_until:
		return
	var payload: Array = []
	var rows_by_player: Dictionary = {}
	for id in _avatars:
		var p := _avatars[id] as Player
		if p == null or not is_instance_valid(p):
			continue
		var row := [
			id,
			int(_ack_of(id)),
			p.global_position,
			p.get_facing_yaw(),
			p.get_aim_point(),
			p.get_speed(),
			p.health_ratio(),
			p.get_net_input().held if p.get_net_input() != null else 0,
			p.get_medical_snapshot(),
			_active_weapon_slot(p),
			# index 10：最近一笔伤害来源。旧客户端忽略多余项，旧服务器不带
			# 这一项时新客户端也不会读，协议版本无需升级。
			p.damage_notice(),
		]
		payload.append(row)
		rows_by_player[id] = row
	if payload.is_empty():
		return
	_count_bytes(payload)
	for peer_id in _admitted_peer_ids():
		# 末尾可选字段，只给本人发送七个部位。RPC 序列化完成后恢复公共行。
		var owner_row := rows_by_player.get(peer_id, []) as Array
		var p := _avatars.get(peer_id) as Player
		if not owner_row.is_empty() and p != null:
			owner_row.append(p.body_health_snapshot())
			_cli_states.rpc_id(peer_id, payload)
			owner_row.pop_back()
		else:
			_cli_states.rpc_id(peer_id, payload)


func _ack_of(id: int) -> int:
	return int(_state_ack.get(id, 0))


var _state_ack: Dictionary = {}


func _tick_respawn() -> void:
	var now := Time.get_ticks_msec() * 0.001
	for id in _respawn_at:
		if float(_respawn_at[id]) > now:
			continue
		var p := _avatars.get(id) as Player
		if p == null or not is_instance_valid(p) or not p.is_dead():
			continue
		var faction := str(_teams.get(id, NetDefs.TEAM_BLUE))
		var pos := _spawn_for(faction)
		var site_id := ""
		var svc := LogiServiceV2.of(get_tree())
		if svc != null:
			var candidates := svc.respawn_candidates(p.global_position, faction)
			var rid := svc.nearest_respawn_site(p.global_position, faction)
			var r := svc.respawn_at(rid, faction) if rid != "" else \
				{"ok": false, "why": "无己方可用基地"}
			if rid != "" and bool(r.get("ok", false)):
				var rp := svc.respawn_position(rid)
				if rp != Vector3.INF:
					pos = rp
					site_id = rid
			print("[net-respawn] id=%d 阵营=%s 死亡点=%s 候选=%s 选点=%s 结果=%s 最终=%s" % [
				id, FactionDefs.display_name(faction), str(p.global_position),
				str(candidates), rid, str(r), str(pos)])
		# SYS.12：先由权威侧发一次并取同一事务的行快照，再广播复活位置；
		# 客户端只应用快照，不自己生成物品。扶起 / 重连不进这条事务。
		p.net_respawn(pos)
		var kit_snap := _issue_respawn_kit(id)
		var kit_tx := int(kit_snap.get("tx", 0))
		_cli_respawn.rpc(id, faction, site_id, pos)
		# 主机自己的替身已在本进程写账；只把同一份 tx 快照发给远端所属客户端。
		if kit_tx > 0 and int(id) != multiplayer.get_unique_id():
			_cli_respawn_kit.rpc_id(id, kit_snap)
		_respawn_at.erase(id)
		break


## BUG.1：复活点由主机裁决，客户端只应用这一包。带上阵营与 site_id 是为了
## 客户端能校验“这一包确实派给自己当前队伍”，并给日志 / HUD 留证据。
@rpc("authority", "call_remote", "reliable")
func _cli_respawn(net_id: int, faction: String, site_id: String, pos: Vector3) -> void:
	if role != NetDefs.Role.CLIENT:
		return
	var known := str(_teams.get(net_id, ""))
	if known != "" and known != faction:
		push_warning("[net-respawn] 拒绝阵营不符的复活包 id=%d known=%s got=%s" % [
			net_id, known, faction])
		return
	var p := _avatars.get(net_id) as Player
	if p == null or not is_instance_valid(p):
		return
	print("[net-respawn] 应用 id=%d 阵营=%s site=%s pos=%s" % [
		net_id, FactionDefs.display_name(faction),
		"（本阵营出生点）" if site_id == "" else site_id, str(pos)])
	p.net_respawn(pos)


## SYS.12：完整死亡的唯一发放入口。联机排队等落地时发放；单机 / 工具场景
## 当场走同一个发放器，避免离线主场景有 NetService 却等不到 `_tick_respawn()`。
func grant_respawn_kit_on_death(p: Player) -> Dictionary:
	if not NetDefs.simulates(role):
		return {}
	if p == null or not is_instance_valid(p):
		return {}
	var net_id := int(p.net_id)
	if net_id <= 0:
		net_id = 1
	if role != NetDefs.Role.OFFLINE \
			and multiplayer.multiplayer_peer is ENetMultiplayerPeer:
		schedule_respawn_kit(net_id)
		return {}
	return _issue_respawn_kit_now(net_id)


## SYS.12：联机由完整死亡事务排队。序号只在真正落地时递增，重连快照 /
## 选队 / AED 扶起都不调用，因此不会重复发放或清空已恢复的装备。
func schedule_respawn_kit(net_id: int) -> void:
	if not NetDefs.simulates(role):
		return
	_respawn_kit_pending[net_id] = true


func _issue_respawn_kit(net_id: int) -> Dictionary:
	if not NetDefs.simulates(role) or not bool(_respawn_kit_pending.get(net_id, false)):
		return {}
	_respawn_kit_pending.erase(net_id)
	return _issue_respawn_kit_now(net_id)


func _issue_respawn_kit_now(net_id: int) -> Dictionary:
	var p := _avatars.get(net_id) as Player
	if p == null or not is_instance_valid(p):
		return {}
	var inv := p.get_node_or_null("InventoryComponent") as InventoryComponent
	if inv == null:
		return {}
	var tx := int(_respawn_kit_tx.get(net_id, 0)) + 1
	_respawn_kit_tx[net_id] = tx
	var result := RESPAWN_KIT.issue(inv, tx)
	var snap := RESPAWN_KIT.authority_rows(inv, tx, _inv_rows(inv), _equip_rows(inv))
	snap["active"] = _active_weapon_slot(p)
	_pack_last[net_id] = str(snap.get("pack", [])) + "|" + str(snap.get("quick", []))
	_worn_last[net_id] = str(snap.get("worn", [])) + "|" + str(_active_weapon_slot(p))
	# 掉线快照保存发放后的账本与 tx，重连时按原样恢复、不再次 issue。
	if multiplayer.multiplayer_peer is ENetMultiplayerPeer:
		_stash_left_for(net_id, tx)
	print("[sys12-kit] issued id=%d tx=%d result=%s pack=%d worn=%d" % [
		net_id, tx, str(result), (snap.get("pack", []) as Array).size(),
		(snap.get("worn", []) as Array).size()])
	return snap


func _stash_left_for(net_id: int, tx: int) -> void:
	var p := _avatars.get(net_id) as Player
	if p == null or not is_instance_valid(p):
		return
	var inv := p.get_node_or_null("InventoryComponent") as InventoryComponent
	var snap := {
		"room": _authority_room_id(),
		"pos": p.global_position,
		"yaw": p.get_facing_yaw(),
		"hp": p.health_ratio(),
		"money": 0 if inv == null else inv.money,
		"pack": _inv_rows(inv),
		"worn": _equip_rows(inv),
		"active": _active_weapon_slot(p),
		"quick": RESPAWN_KIT.quick_ids(inv),
		"respawn_kit_tx": tx,
		"name": NetSession.player_name(net_id),
		"until": Time.get_ticks_msec() + int(NetDefs.LEFT_TTL * 1000.0),
	}
	var token := NetSession.last_token_of(net_id)
	_left[net_id] = snap
	if token != "":
		_left_by_token[token] = net_id


@rpc("authority", "call_remote", "reliable")
func _cli_respawn_kit(snap: Dictionary) -> void:
	var p := local_player()
	if p == null:
		return
	var tx := int(snap.get("tx", 0))
	var last := int(_respawn_kit_applied_tx.get(p.net_id, 0))
	if tx <= last:
		print("[sys12-kit] ignored duplicate tx=%d last=%d" % [tx, last])
		return
	# LISTEN 主机本机替身已在权威侧写账，把 tx 记下即可；同一包在纯客户端
	# 里由下面的 apply_snapshot 落账，两端因此走同一份行快照。
	if NetDefs.simulates(role):
		_respawn_kit_applied_tx[p.net_id] = tx
		return
	var inv := p.get_node_or_null("InventoryComponent") as InventoryComponent
	if not RESPAWN_KIT.apply_snapshot(inv, snap, last):
		return
	_respawn_kit_applied_tx[p.net_id] = tx
	p.net_apply_weapon_slot(int(snap.get("active", _active_weapon_slot(p))))


@rpc("any_peer", "call_remote", "unreliable_ordered")
func _srv_input(seq: int, move: Vector2, aim: Vector3, buttons: int, view_yaw := 0.0) -> void:
	var id := multiplayer.get_remote_sender_id()
	var p := _avatars.get(id) as Player
	if p == null:
		return
	var inp := p.get_net_input()
	if inp == null:
		return
	# BUG-226：解出客户端随输入位附带的 E 候选选中索引（buttons 空闲高位），
	# 落地给服务器替身，使 PROXY 重放 _try_interact() 用同一个选中项（否则
	# PROXY 的 _e_index 恒为 0，只会执行最高优先级候选）。高位在灌进 inp 之前
	# 剥干净：它们不是动作位（ACTION_BITS 不含），留着会污染 inp.held 与
	# _broadcast_states 下发的按键位。只动局部变量，不改签名 / 不新增 RPC /
	# 不动 RPC 方法表（C3），世界状态仍只在本权威侧改（C4）。
	p._e_index = (buttons >> E_INDEX_SHIFT) & E_INDEX_VALUE_MASK
	buttons &= ~E_INDEX_BITS
	# BUG.18：服务器是最终裁决。倒地状态既不接受位移，也不接受任何会改世界的按键。
	var downed := p.is_downed()
	if downed:
		move = Vector2.ZERO
		# BUG.58：只放行「主动死亡」意图位，其余动作位照旧全清（BUG.18）。
		# 不新增 RPC：意图仍走 _srv_input，服务器替身读同一位做长按裁决。
		buttons &= NetDefs.BTN_GIVE_UP
		if int(_input_lock_logged.get(id, -1)) < 0:
			_input_lock_logged[id] = seq
			print("[net-lock] reject downed input id=%d seq=%d buttons=%d" % [
				id, seq, buttons])
	# 用客户端当时的机位偏航解算行走方向，保证与客户端预测一致
	p.set_view_yaw(float(view_yaw))
	_call_apply(inp, move, aim, buttons, downed)
	p.set_aim_point(aim)
	_state_ack[id] = seq
	# 非零移动输入的受理计数：mp_smoke 用它断言"输入真的上报并被权威受理"
	if move.length_squared() > 0.0001:
		_input_hits[id] = int(_input_hits.get(id, 0)) + 1


## 某客户端的非零移动输入被权威受理的次数（smoke / 压测用）。
func input_hits_of(id: int) -> int:
	return int(_input_hits.get(id, 0))


## 客户端本地子弹命中远端玩家后调用：把命中事实交给服务器结算。
## 玩家胶囊在客户端只是 PUPPET，`HealthComponent.hurt` 在非权威侧一律返回 false，
## 所以不能靠本地 hurt 扣血；这里把伤害参数带上去，服务器负责护甲 / 阵营 / 安全区。
func request_pvp_hit(target_id: int, info: DamageInfo, travel: float) -> void:
	if role != NetDefs.Role.CLIENT or info == null or target_id <= 0:
		return
	_pvp_hit_seq += 1
	if OS.has_environment("DUCKOV_PVP_DBG"):
		print("[pvp-dbg] client send seq=%d target=%d dmg=%.1f part=%d pos=%s" % [
			_pvp_hit_seq, target_id, info.damage_value, info.hit_part, str(info.damage_point)])
	var payload := {
		"dmg": info.damage_value,
		"part": info.hit_part,
		"ap": info.armor_piercing,
		"ab": info.armor_break,
		"bleed": info.bleed_chance,
		"buff": info.buff_chance,
		"crit_rate": info.crit_rate,
		"crit_mult": info.crit_damage_factor,
		"explosion": info.is_explosion,
		"pos": info.damage_point,
		"travel": travel,
		"element": info.element_factors.duplicate(),
	}
	_srv_pvp_hit.rpc_id(1, _pvp_hit_seq, target_id, payload)


## 服务器：校验并结算客户端命中。目标必须在射程 / 命中点 / 视线上都说得通，
## 阵营与安全区由 `HealthComponent.hurt()` 再拦一次。
@rpc("any_peer", "call_remote", "reliable")
func _srv_pvp_hit(seq: int, target_id: int, payload: Dictionary) -> void:
	if role != NetDefs.Role.SERVER and role != NetDefs.Role.LISTEN:
		return
	var sender := multiplayer.get_remote_sender_id()
	if _reject_downed_sender(sender, "pvp_hit"):
		return
	var shooter := _avatars.get(sender) as Player
	var target := _avatars.get(target_id) as Player
	if OS.has_environment("DUCKOV_PVP_DBG"):
		print("[pvp-dbg] server recv sender=%d seq=%d target=%d shooter=%s target=%s" % [
			sender, seq, target_id, str(shooter != null), str(target != null)])
	if shooter == null or target == null or shooter == target:
		return
	if not is_instance_valid(shooter) or not is_instance_valid(target):
		return
	if target.is_dead():
		return
	if not FactionDefs.nodes_hostile(shooter, target):
		return
	# 同一客户端的请求按序号去重；可靠通道可能重发，不能重复扣血。
	if seq <= int(_pvp_hit_seen.get(sender, 0)):
		return
	_pvp_hit_seen[sender] = seq
	# 射速闸：客户端本地武器和服务器替身武器射速同源，允许 0.8 的抖动余量。
	var now := Time.get_ticks_msec()
	var weapon := shooter.get_weapon()
	var interval := 0.03
	if weapon != null:
		interval = maxf(weapon.fire_interval(), 0.03)
	if now - int(_pvp_last_hit.get(sender, 0)) < int(interval * 800.0):
		if OS.has_environment("DUCKOV_PVP_DBG"):
			print("[pvp-dbg] reject rate sender=%d interval=%.3f" % [sender, interval])
		return
	_pvp_last_hit[sender] = now
	var dist := shooter.global_position.distance_to(target.global_position)
	if dist > 160.0:
		if OS.has_environment("DUCKOV_PVP_DBG"):
			print("[pvp-dbg] reject dist %.1f" % dist)
		return
	var chest := target.global_position + Vector3(0.0, 0.9, 0.0)
	var hit_pos: Vector3 = payload.get("pos", chest)
	if hit_pos.distance_to(chest) > 2.0:
		if OS.has_environment("DUCKOV_PVP_DBG"):
			print("[pvp-dbg] reject pos d=%.2f hit=%s chest=%s" % [
				hit_pos.distance_to(chest), str(hit_pos), str(chest)])
		return
	# 视线：从射手胸口到目标胸口，第一块碰到的东西必须是目标自己（或什么都没碰到）。
	# 什么都没碰到时仍放行，交给下面的 2 m 命中点校验兜住；墙一定会在射线里出现。
	var space := shooter.get_world_3d().direct_space_state
	if space != null:
		var from := shooter.global_position + Vector3(0.0, 0.9, 0.0)
		var q := PhysicsRayQueryParameters3D.create(from, chest, Bullet.HIT_MASK)
		q.collide_with_bodies = true
		q.collide_with_areas = true
		var ex: Array[RID] = [shooter.get_rid()]
		# F-33：射线从射手胸口出发，先撞到自己的胸腔盒就判成"视线被挡"，
		# 所有 PvP 命中都会被 reject。目标那侧的部位盒仍要认（父链属于目标）。
		ex.append_array(shooter.hit_box_rids())
		q.exclude = ex
		var los := space.intersect_ray(q)
		if not los.is_empty():
			var col := los.get("collider") as Node
			if not _node_belongs_to(col, target):
				if OS.has_environment("DUCKOV_PVP_DBG"):
					print("[pvp-dbg] reject los col=%s" % str(col))
				return
	var explosion := bool(payload.get("explosion", false))
	var info := DamageInfo.new()
	info.damage_value = clampf(float(payload.get("dmg", 0.0)), 0.0, 400.0 if explosion else 200.0)
	if info.damage_value <= 0.0:
		return
	info.hit_part = int(payload.get("part", DamageInfo.HitPart.BODY))
	info.hit_head = info.hit_part == DamageInfo.HitPart.HEAD
	info.crit_rate = clampf(float(payload.get("crit_rate", 0.0)), 0.0, 1.0)
	info.crit_damage_factor = clampf(float(payload.get("crit_mult", 1.0)), 1.0, 4.0)
	info.armor_piercing = clampf(float(payload.get("ap", 0.0)), 0.0, 20.0)
	info.armor_break = clampf(float(payload.get("ab", 0.0)), 0.0, 100.0)
	info.bleed_chance = clampf(float(payload.get("bleed", 0.0)), 0.0, 1.0)
	info.buff_chance = clampf(float(payload.get("buff", 0.0)), 0.0, 1.0)
	info.is_explosion = explosion
	info.damage_point = hit_pos
	info.damage_normal = Vector3.UP
	info.from_character = shooter
	var elems: Array = payload.get("element", [])
	for e in elems:
		var row := e as Dictionary
		var elem := int(row.get("element", -1))
		if elem >= 0:
			info.add_element(elem, clampf(float(row.get("factor", 0.0)), 0.0, 2.0))
	var attrs := target.get_attributes()
	if attrs != null:
		if OS.has_environment("DUCKOV_PVP_DBG"):
			print("[pvp-dbg] apply dmg=%.2f part=%d ap=%.1f crit=%.2f target_hp=%.1f" % [
		info.damage_value, info.hit_part, info.armor_piercing, info.crit_rate,
				attrs.health.current_health])
		attrs.take_damage(info)
		# 客户端本地没有权威结算值，飘字先被 CombatFX 的 0 值闸门挡掉；
		# 这里把服务器算完的真实 final_damage 回给开枪者补一个数字。
		if info.final_damage > 0.0:
			_cli_pvp_hit_result.rpc_id(sender, info.final_damage, info.hit_part,
				info.crit > 0, info.hit_head, info.damage_point, target_id)
		if OS.has_environment("DUCKOV_PVP_DBG"):
			print("[pvp-dbg] after target_hp=%.1f" % attrs.health.current_health)


## 客户端本地开火后调用：只上报轨迹表现，不携带伤害结果。
## 枪口的散布 / 后坐已经在客户端算好，服务器只做基本范围与频率校验。
func report_shot(origin: Vector3, dirs: PackedVector3Array, color: Color,
		distance: float, width: float, damage: float, weapon_id: String) -> void:
	if dirs.is_empty():
		return
	if role == NetDefs.Role.LISTEN:
		_broadcast_shot(multiplayer.get_unique_id(), origin, dirs, color, distance, width)
		return
	if role != NetDefs.Role.CLIENT:
		return
	_shot_seq += 1
	_srv_shot.rpc_id(1, _shot_seq, origin, dirs, color, distance, width,
		damage, weapon_id)


@rpc("any_peer", "call_remote", "reliable")
func _srv_shot(_seq: int, origin: Vector3, dirs: PackedVector3Array,
		color: Color, distance: float, width: float, damage: float,
		weapon_id: String) -> void:
	if role != NetDefs.Role.SERVER and role != NetDefs.Role.LISTEN:
		return
	var sender := multiplayer.get_remote_sender_id()
	if _reject_downed_sender(sender, "shot"):
		return
	var shooter := _avatars.get(sender) as Player
	if shooter == null or not is_instance_valid(shooter) or shooter.is_dead():
		if OS.has_environment("DUCKOV_SHOT_DBG"):
			print("[shot-dbg] 拒绝：没有射手 id=%d" % sender)
		return
	if dirs.is_empty() or dirs.size() > 16:
		if OS.has_environment("DUCKOV_SHOT_DBG"):
			print("[shot-dbg] 拒绝：方向数 %d" % dirs.size())
		return
	if origin.distance_to(shooter.global_position + Vector3(0.0, 0.9, 0.0)) > 4.0:
		if OS.has_environment("DUCKOV_SHOT_DBG"):
			print("[shot-dbg] 拒绝：枪口离替身 %.1f m" % origin.distance_to(
				shooter.global_position + Vector3(0.0, 0.9, 0.0)))
		return
	var now := Time.get_ticks_msec()
	if now - int(_shot_last.get(sender, 0)) < 10:
		if OS.has_environment("DUCKOV_SHOT_DBG"):
			print("[shot-dbg] 拒绝：限速")
		return
	_shot_last[sender] = now
	var clean := PackedVector3Array()
	for d in dirs:
		if d.length_squared() > 0.0001:
			clean.append(d.normalized())
	if clean.is_empty():
		return
	_apply_shot_world_damage(shooter, origin, clean, damage, weapon_id,
		clampf(distance, 1.0, 200.0))
	_broadcast_shot(sender, origin, clean, color,
		clampf(distance, 1.0, 200.0), clampf(width, 0.01, 0.30))


func _broadcast_shot(shooter_id: int, origin: Vector3, dirs: PackedVector3Array,
		color: Color, distance: float, width: float) -> void:
	# 内嵌服务器的主机也是玩家：远端客户端的弹道要在主机画面本地补一份。
	if role == NetDefs.Role.LISTEN and shooter_id != multiplayer.get_unique_id():
		_draw_remote_shot(shooter_id, origin, dirs, color, distance, width)
	if role == NetDefs.Role.SERVER or role == NetDefs.Role.LISTEN:
		_cli_shot.rpc(shooter_id, origin, dirs, color, distance, width)


@rpc("authority", "call_remote", "reliable")
func _cli_shot(shooter_id: int, origin: Vector3, dirs: PackedVector3Array,
		color: Color, distance: float, width: float) -> void:
	if role != NetDefs.Role.CLIENT:
		return
	# 开枪者自己已经有真实弹丸和拖尾，不重复画一条。
	if shooter_id == multiplayer.get_unique_id():
		return
	_draw_remote_shot(shooter_id, origin, dirs, color, distance, width)


## 在本地世界按同一方向补一条表现用光带，落点用客户端自己的物理世界求。
func _draw_remote_shot(shooter_id: int, origin: Vector3, dirs: PackedVector3Array,
		color: Color, distance: float, width: float) -> void:
	var world: World3D = null
	var vp := get_viewport()
	if vp != null:
		world = vp.find_world_3d()
	var space := world.direct_space_state if world != null else null
	var shooter := _avatars.get(shooter_id) as Player
	var exclude: Array[RID] = []
	if shooter != null and is_instance_valid(shooter):
		exclude.append(shooter.get_rid())
		exclude.append_array(shooter.hit_box_rids())
	for d in dirs:
		if d.length_squared() < 0.0001:
			continue
		var dir := d.normalized()
		var to := origin + dir * distance
		if space != null:
			var q := PhysicsRayQueryParameters3D.create(origin, to, Bullet.HIT_MASK)
			q.collide_with_bodies = true
			q.collide_with_areas = true
			q.hit_from_inside = true
			q.exclude = exclude
			var hit := space.intersect_ray(q)
			if not hit.is_empty():
				to = hit["position"] as Vector3
		CombatFX.tracer_line(origin, to, color, width, 0.18)


## 远端客户端开枪后，服务器按同一条枪线做一次世界射线：
## 可破坏墙 / 锈蚀设施 / AI 都在这里结算，玩家仍走 `_srv_pvp_hit`。
## BUG.43 复修 ③ ｜ 服务器补算的世界伤害要不要被安全区拦掉。
## 抽成纯函数是为了能直接断言：改区域规则时不必造射线 / 建联机两端。
## 口径：区外一律放行；区内只有 Vehicle 放行（无阵营物件，S-37 保护的
## 是「人」与「母基地设施」，不是停在停车坪里的车）；其余目标照旧免疫。
static func shot_zone_blocks(hit_pos: Vector3, target: Node) -> bool:
	if RaidZone.safe_owner_at(hit_pos) == "":
		return false
	if target is Vehicle:
		return false
	return true


func _apply_shot_world_damage(shooter: Player, origin: Vector3,
		dirs: PackedVector3Array, damage: float, weapon_id: String,
		max_distance: float) -> void:
	if damage <= 0.0 or dirs.is_empty():
		return
	var space := shooter.get_world_3d().direct_space_state
	if space == null:
		return
	var exclude: Array[RID] = [shooter.get_rid()]
	# F-33：服务器按同一条枪线补算世界伤害，射线不能停在射手自己的部位盒上。
	exclude.append_array(shooter.hit_box_rids())
	for d in dirs:
		var dir := d.normalized()
		var to := origin + dir * max_distance
		var q := PhysicsRayQueryParameters3D.create(origin, to, Bullet.HIT_MASK)
		q.collide_with_bodies = true
		q.collide_with_areas = true
		# 客户端枪口可能已经贴进核心 / 墙体碰撞体。默认从内部出发会判空，
		# 服务器就永远收不到伤害；这里允许内部命中，射手替身仍排除。
		q.hit_from_inside = true
		q.exclude = exclude
		var hit := space.intersect_ray(q)
		if hit.is_empty():
			if OS.has_environment("DUCKOV_SHOT_DBG"):
				print("[shot-dbg] 射线空 dmg=%.1f" % damage)
			continue
		var hit_pos := hit["position"] as Vector3
		var collider := hit["collider"] as Node
		var wall := BreachWall.find_body(collider)
		if OS.has_environment("DUCKOV_SHOT_DBG"):
			print("[shot-dbg] 命中 %s wall=%s id=%s dmg=%.1f 距离=%.1f" % [
				collider.name if collider != null else "null", str(wall != null),
				str(wall.get_meta(&"breach_id", "")) if wall != null else "-",
				damage, origin.distance_to(hit_pos)])
		if wall != null:
			var amount := _world_damage(damage, origin.distance_to(hit_pos), max_distance)
			var res := BreachWall.damage_body(wall, amount, hit_pos, weapon_id)
			if not res.is_empty():
				broadcast_breach_state(str(res.get("id", "")),
					float(res.get("hp", 0.0)), bool(res.get("broken", false)))
			return
		# BUG.43 复修 ③ ｜ 旧代码按命中点无条件 return，注释却写「保护的是人和
		# 载具」—— 实际把载具也一起吞了。初始免费车就刷在安全区停车坪，玩家
		# 在出生点打几百发，射线明明命中车，分区条 / 耐久纹丝不动、destroy()
		# 永不触发（[shot-dbg] 命中 Bug43SafeZoneCar → 命中安全区 ally 是铁证）。
		# 改成按目标类型裁决：载具放行；关卡建筑仍在上面的 wall 分支单独放行；
		# world_hp 设施 / 区内静态几何照旧免疫。玩家伤害不在这里结算
		# （_find_world_target 排除 Player），区内免疫由 HealthComponent 兜底，
		# 所以 S-37 的 PvP 保护一层都没少。
		var target := _find_world_target(collider)
		if shot_zone_blocks(hit_pos, target):
			if OS.has_environment("DUCKOV_SHOT_DBG"):
				print("[shot-dbg] 命中安全区 %s（建筑以外的目标不结算）" % RaidZone.safe_owner_at(hit_pos))
			return
		if target != null:
			var info := DamageInfo.new()
			info.damage_value = _world_damage(damage, origin.distance_to(hit_pos),
				max_distance)
			info.damage_point = hit_pos
			info.damage_normal = hit.get("normal", Vector3.UP) as Vector3
			info.from_character = shooter
			info.hit_part = DamageInfo.part_of(collider)
			info.hit_head = info.hit_part == DamageInfo.HitPart.HEAD
			var accepted := false
			if target.has_method("hurt"):
				accepted = bool(target.call("hurt", info))
			elif target is AttributesComponent:
				accepted = (target as AttributesComponent).take_damage(info)
			if accepted:
				# 核心 / 能源设施 / 防御设备的血量不在任何玩家 / AI 状态包里，
				# 不在这里补一条可靠同步，客户端就永远看不到血条动。
				if target.is_in_group(WORLD_HP_GROUP):
					broadcast_world_hp(target)
				_send_world_hit_result(shooter, info, hit_pos)
			return
		# 普通静态几何：子弹停在这里，不再穿到后面的设施。
		return


func _world_damage(base: float, travel: float, max_distance: float) -> float:
	var dmg := clampf(base, 0.0, 200.0)
	var far := maxf(max_distance, 1.0)
	if travel <= far * 0.7:
		return dmg
	var t := clampf((travel - far * 0.7) / maxf(far * 0.3, 0.001), 0.0, 1.0)
	return dmg * lerpf(1.0, 0.6, t)


## 把服务器算出来的真实伤害回给开枪的客户端，补一个飘字。
## 客户端本地只能按裸伤害估，核心被护盾罩住时真实伤害是 ×0.5；
## 用服务器回执可以避免“飘 26、血条只掉 13”的观感差。
## 主机本机位不在这里发 —— 本地子弹已经飘过一次，再发会叠两层。
func _send_world_hit_result(shooter: Player, info: DamageInfo, pos: Vector3) -> void:
	if shooter == null or info == null or info.final_damage <= 0.0:
		return
	if role != NetDefs.Role.SERVER and role != NetDefs.Role.LISTEN:
		return
	if multiplayer.multiplayer_peer == null:
		return
	if shooter.net_id == multiplayer.get_unique_id():
		return
	_cli_pvp_hit_result.rpc_id(shooter.net_id, info.final_damage,
		info.hit_part, info.crit > 0, info.hit_head, pos, -1)


func _find_world_target(node: Node) -> Node:
	# 先确认不是玩家：玩家伤害只走客户端命中请求，避免同一发扣两次。
	var p := node
	while p != null:
		if p is Player:
			return null
		p = p.get_parent()
	var n := node
	while n != null:
		if n.has_method("hurt") or n.has_method("take_damage") \
				or n is AttributesComponent:
			return n
		n = n.get_parent()
	return null


func broadcast_breach_state(id: String, hp: float, broken: bool) -> void:
	if id == "":
		return
	if role == NetDefs.Role.SERVER or role == NetDefs.Role.LISTEN:
		_cli_breach_state.rpc([[id, hp, broken]])


func send_store_snapshot_to(id: int) -> void:
	if not role in [NetDefs.Role.LISTEN, NetDefs.Role.SERVER]: return
	var fixtures := StoreWire.snapshot(get_tree())
	if not fixtures.is_empty(): _cli_store_states.rpc_id(id, fixtures)

func publish_store_fixture(state: Array) -> void:
	if role in [NetDefs.Role.LISTEN, NetDefs.Role.SERVER]:
		for peer in _live_peer_ids(): _cli_store_states.rpc_id(peer,[state])

func send_store_view(peer: int, id: String, token: int, op: String, data: Array) -> void:
	if role in [NetDefs.Role.LISTEN, NetDefs.Role.SERVER] and peer in _live_peer_ids():
		_cli_store_view.rpc_id(peer,id,token,op,data)

@rpc("authority", "call_remote", "reliable")
func _cli_store_states(states: Array) -> void:
	for row in states:
		if not row is Array or row.size() != 7: continue
		var f := StoreFixture.find(get_tree(),row[0]) as StoreFixture
		if f != null: f.apply_public(row)
		else: _pending_store_states[row[0]] = row

func register_store_fixture(f: StoreFixture) -> void:
	if _pending_store_states.has(f.fixture_id):
		f.apply_public(_pending_store_states[f.fixture_id])
		_pending_store_states.erase(f.fixture_id)

@rpc("authority", "call_remote", "reliable")
func _cli_store_view(id: String, token: int, op: String, data: Array) -> void:
	var p := local_player()
	var f := StoreFixture.find(get_tree(),id) as StoreFixture
	if f != null and p != null: f.apply_view(p,token,op,data)

func broadcast_building_door(state: Array) -> void:
	if role == NetDefs.Role.SERVER or role == NetDefs.Role.LISTEN:
		_cli_building_doors.rpc([state])


@rpc("authority", "call_remote", "reliable")
func _cli_building_doors(states: Array) -> void:
	BuildingDoor.apply_states(get_tree(), states)


func _send_building_doors_to(peer_id: int) -> void:
	var rows := BuildingDoor.collect_states(get_tree())
	if not rows.is_empty():
		_cli_building_doors.rpc_id(peer_id, rows)


@rpc("authority", "call_remote", "reliable")
func _cli_breach_state(states: Array) -> void:
	for raw in states:
		var row := raw as Array
		if row.size() < 3:
			continue
		BreachWall.apply_state(get_tree(), str(row[0]), float(row[1]), bool(row[2]))


func _send_breach_state_to(peer_id: int) -> void:
	var states := BreachWall.collect_states(get_tree())
	if not states.is_empty():
		_cli_breach_state.rpc_id(peer_id, states)


# ---------------------------------------------------------------- 世界目标血量（NET-25）

## 主城核心 / 能源设施 / 防御设备不是玩家，也不在 `_cli_ai` 的批量位姿里；
## 它们挨打后服务器只扣自己的 `HealthComponent`，客户端那份会一直停在满血。
## 表现就是"弹着有火花、血条纹丝不动、拆掉后建筑还在"。这里补一条可靠通道：
## 每次结算后发一行 [节点路径, hp, max_hp, destroyed]，进场再补一份全量。
const WORLD_HP_GROUP := "world_hp"


func _world_hp_row(node: Node) -> Array:
	if node == null or not is_instance_valid(node) or not node.has_method("net_hp_state"):
		return []
	var st: Dictionary = node.call("net_hp_state")
	return [str(node.get_path()), float(st.get("hp", 0.0)),
		float(st.get("max_hp", 0.0)), bool(st.get("destroyed", false))]


## 权威侧：某个世界目标挨打 / 被拆后调用。客户端只接受这一份血量。
func broadcast_world_hp(node: Node) -> void:
	if role != NetDefs.Role.SERVER and role != NetDefs.Role.LISTEN:
		return
	if multiplayer.multiplayer_peer == null:
		return
	var row := _world_hp_row(node)
	if row.is_empty():
		return
	_cli_world_hp.rpc([row])


@rpc("authority", "call_remote", "reliable")
func _cli_world_hp(rows: Array) -> void:
	for raw in rows:
		var row := raw as Array
		if row.size() < 4:
			continue
		var n := get_tree().root.get_node_or_null(str(row[0]))
		if n != null and n.has_method("net_apply_hp"):
			n.call("net_apply_hp", float(row[1]), float(row[2]), bool(row[3]))


func _send_world_hp_to(peer_id: int) -> void:
	var rows: Array = []
	for n in get_tree().get_nodes_in_group(WORLD_HP_GROUP):
		var row := _world_hp_row(n)
		if not row.is_empty():
			rows.append(row)
	if not rows.is_empty():
		_cli_world_hp.rpc_id(peer_id, rows)


@rpc("authority", "call_remote", "reliable")
func _cli_pvp_hit_result(amount: float, _part: int, crit: bool, head: bool,
		pos: Vector3, _target_id: int) -> void:
	if amount <= 0.0:
		return
	CombatFX.damage_number(pos + Vector3.UP * 0.25, amount, crit, head)


func _node_belongs_to(node: Node, root: Node) -> bool:
	var n := node
	while n != null:
		if n == root:
			return true
		n = n.get_parent()
	return false


@rpc("authority", "call_remote", "unreliable_ordered")
func _cli_states(payload: Array) -> void:
	if _netstat:
		var _now := Time.get_ticks_msec()
		if _netstat_last > 0:
			_netstat_jitter = maxf(_netstat_jitter,
				absf(float(_now - _netstat_last) - 1000.0 / NetDefs.STATE_HZ))
		_netstat_last = _now
		_netstat_n += 1
	for entry in payload:
		if not (entry is Array):
			continue
		var e := entry as Array
		if e.size() < 8:
			continue
		var id := int(e[0])
		var p := _avatars.get(id) as Player
		if p == null or not is_instance_valid(p):
			continue
		var pos := e[2] as Vector3
		var yaw := float(e[3])
		var aim := e[4] as Vector3
		var speed := float(e[5])
		var hp := float(e[6])
		var buttons := int(e[7])
		var medical: Array = []
		if e.size() >= 9 and e[8] is Array:
			medical = e[8] as Array
		var active := -1
		if e.size() >= 10:
			active = int(e[9])
		if id == _local_id:
			# 自己：位置走预测校正，输入继续读本机键盘（服务器回显的按键
			# 比本机慢半个 RTT，照它重放会把手感拖回去），只收血量。
			_reconcile(int(e[1]), pos, yaw)
			p.net_apply_health(hp)
			p.net_apply_weapon_slot(active)
			# 受害者端补齐伤害来源 / HUD 提示 / 飘字；按 seq 去重。
			if e.size() >= 11 and e[10] is Dictionary:
				p.net_apply_damage_notice(e[10] as Dictionary)
			if not medical.is_empty():
				_apply_medical(p, medical)
			if e.size() >= 12 and e[11] is PackedFloat32Array:
				p.net_apply_body_health(e[11])
		else:
			p.net_apply_state(pos, yaw, aim, speed, hp, buttons)
			p.net_apply_weapon_slot(active)
			if not medical.is_empty():
				_apply_medical(p, medical)


## 预测校正：拿服务器回的 ack 序号去历史里找当初那一帧，偏差超阈值就把人拽回去。
func _reconcile(ack: int, pos: Vector3, yaw: float) -> void:
	if ack <= 0:
		return
	var found := -1
	for i in _hist.size():
		if int((_hist[i] as Dictionary).get("seq", 0)) == ack:
			found = i
			break
	if found < 0:
		return
	var p := local_player()
	# BUG.23：本地玩家在车上时位置由 `Vehicle._update_riders()` 按座位锚点写。
	# 服务器包的座位点基于当前车，客户端车有 100 ms 插值，20 m/s 下差 2–3 m，
	# 拿它做位置校正会和座位锚点逐帧互写。骑乘段直接跳过；下车包到达后恢复。
	if p != null and p.is_riding():
		_reconcile_riding_skips += 1
		for _i in range(found + 1):
			_hist.remove_at(0)
		return
	var h := _hist[found] as Dictionary
	var d := (h["pos"] as Vector3).distance_to(pos)
	if _netstat and d > NetDefs.CORRECT_SOFT:
		_netstat_rec_n += 1
		_netstat_rec_max = maxf(_netstat_rec_max, d)
	if p != null and d > NetDefs.CORRECT_SOFT:
		p.net_correct(pos, yaw, d > NetDefs.CORRECT_HARD)
	for _i in range(found + 1):
		_hist.remove_at(0)


# ---------------------------------------------------------------- 锈潮


func _broadcast_ai() -> void:
	if multiplayer.multiplayer_peer == null:
		return
	var field := _rust_field()
	if field == null:
		return
	var units: Array = field.call("units") if field.has_method("units") else []
	for id in _avatars:
		var p := _avatars[id] as Player
		if p == null or not is_instance_valid(p) or id == 1 and role == NetDefs.Role.SERVER:
			continue
		var payload: Array = []
		var seen := _ai_seen.get(id, {}) as Dictionary
		for u in units:
			var n := u as Node3D
			if n == null or not is_instance_valid(n):
				continue
			if n.global_position.distance_squared_to(p.global_position) \
					> NetDefs.AI_VIEW_RADIUS * NetDefs.AI_VIEW_RADIUS:
				continue
			var kind := NetDefs.ai_kind_of(n)
			if kind < 0:
				continue
			var entry := [n.name, kind, n.global_position, n.rotation.y, _ai_hp(n)]
			if not seen.has(n.name):
				entry.append(true)
				seen[n.name] = true
			else:
				entry.append(false)
			# 蜂群逐只传真实落地位姿与血量；随机槽位不能代表服务器碰撞/存活个体。
			entry.append(n.call("net_unit_rows") if n.has_method("net_unit_rows") else [])
			payload.append(entry)
		_ai_seen[id] = seen
		_count_bytes(payload)
		# 内嵌服务器（LISTEN）的 1 号就是本机：rpc_id(1) 等于"对自己发 RPC"，
		# Godot 会报 "RPC on yourself is not allowed"。这份 AI 包本机不需要。
		if int(id) == multiplayer.get_unique_id():
			continue
		_cli_ai.rpc_id(id, payload)


func _ai_hp(n: Node3D) -> float:
	if n.has_method("health_ratio"):
		return float(n.call("health_ratio"))
	return 1.0


## BUG.34 ｜ GM 专用敌情：不带视野裁剪，只发给经 ServerGm 授权的 peer。
## 普通客户端的 _broadcast_ai() 包内容不变，也不会收到本函数的额外包。
func _broadcast_gm_enemies() -> void:
	if not NetDefs.simulates(role) or _gm_enemy_viewers.is_empty():
		return
	var field := _rust_field()
	if field == null:
		return
	var units: Array = field.call("units") if field.has_method("units") else []
	var payload: Array = []
	for u in units:
		var n := u as Node3D
		if n == null or not is_instance_valid(n):
			continue
		var kind := NetDefs.ai_kind_of(n)
		if kind < 0 or kind >= NetDefs.AI_SCENES.size():
			continue
		payload.append([str(n.name), kind, float(n.global_position.x),
			float(n.global_position.z), float(n.rotation.y)])
	_gm_enemy_payload = payload.duplicate(true)
	if payload.is_empty():
		return
	for raw in _gm_enemy_viewers.keys():
		var id := int(raw)
		if not bool(_gm_enemy_viewers[id]) or role == NetDefs.Role.SERVER and id == 1:
			continue
		if int(id) == multiplayer.get_unique_id():
			continue
		_count_bytes([payload])
		_cli_gm_enemies.rpc_id(id, payload)


func set_gm_enemy_viewer(net_id: int, on: bool) -> void:
	if not NetDefs.simulates(role):
		return
	if on:
		_gm_enemy_viewers[net_id] = true
		# 客户端按钮走的是本入口，不是网页的全局开关：恢复布场并立即补发完整敌情。
		var field := _rust_field()
		if field != null:
			if bool(field.get("gm_paused")):
				field.call("resume_all")
			elif not bool(field.get("built")):
				field.call("rebuild")
		_broadcast_gm_enemies()
	else:
		_gm_enemy_viewers.erase(net_id)
	var map := _map_hud()
	if map != null and int(net_id) == _local_id:
		map.call("set_gm_enemy_display", on)
		if on and map.has_method("apply_gm_enemy_markers"):
			map.call("apply_gm_enemy_markers", _gm_enemy_payload)
		return
	if int(net_id) != multiplayer.get_unique_id():
		_cli_gm_enemy_permission.rpc_id(int(net_id), on,
			_gm_enemy_payload if on else [])


func gm_enemy_viewers() -> Array:
	var out: Array = []
	for raw in _gm_enemy_viewers.keys():
		if bool(_gm_enemy_viewers[raw]):
			out.append(int(raw))
	return out


## 晚加入 / 重连补发：只有经授权的 peer 才拿得到当前敌情快照。
func _send_gm_enemy_state_to(id: int) -> void:
	if bool(_gm_enemy_viewers.get(id, false)):
		_cli_gm_enemies.rpc_id(id, _gm_enemy_payload)


func _map_hud() -> Node:
	if _main == null:
		return null
	# MapHud 是无脚本 CanvasLayer，真正的地图 API 挂在其 Panel。
	var layer := _main.find_child("MapHud", true, false)
	return null if layer == null else layer.get_node_or_null("Panel")


## 网页 GM 开关只改服务器状态；对应客户端的显示权限由 op 回执单独下发。
func set_gm_enemy_display(on: bool) -> void:
	if not NetDefs.simulates(role):
		return
	var gm := get_node_or_null("ServerGm")
	if gm != null:
		gm.set("gm_enemy_display", on)
	# BUG-248：按钮与场景实体状态一致。打开时确保锈潮布场没有停在 GM 暂停态
	# （11/18 fail-closed 曾把 built=true / gm_paused=true 整局锁死），必要时
	# 恢复补员并重铺；关闭时只关地图标记，不销毁实体。
	if on:
		var field := _rust_field()
		if field != null:
			if bool(field.get("gm_paused")):
				field.call("resume_all")
			elif not bool(field.get("built")):
				field.call("rebuild")
		_broadcast_gm_enemies()
	else:
		_gm_enemy_payload.clear()
		var map := _map_hud()
		if map != null:
			map.call("set_gm_enemy_display", false)
			if map.has_method("apply_gm_enemy_markers"):
				map.call("apply_gm_enemy_markers", [])
		for raw in _gm_enemy_viewers.keys():
			var id := int(raw)
			_gm_enemy_viewers[id] = false
			if int(id) != multiplayer.get_unique_id():
				_cli_gm_enemy_permission.rpc_id(id, false, [])


@rpc("authority", "call_remote", "unreliable_ordered")
func _cli_gm_enemies(rows: Array) -> void:
	if NetDefs.simulates(role):
		return
	var map := _map_hud()
	if map == null or not map.has_method("apply_gm_enemy_markers") \
			or not bool(map.call("gm_enemy_display_enabled")):
		return
	map.call("apply_gm_enemy_markers", rows)


@rpc("authority", "call_remote", "reliable")
func _cli_gm_enemy_permission(on: bool, rows: Array) -> void:
	if NetDefs.simulates(role):
		return
	var map := _map_hud()
	if map == null:
		return
	map.call("set_gm_enemy_display", on)
	if map.has_method("apply_gm_enemy_markers"):
		map.call("apply_gm_enemy_markers", rows if on else [])


func _rust_field() -> Node:
	if _main == null:
		return null
	return _main.get_node_or_null("RustField")


@rpc("authority", "call_remote", "unreliable_ordered")
func _cli_ai(payload: Array) -> void:
	var field := _rust_field()
	if field == null:
		return
	var now := Time.get_ticks_msec()
	var alive_names := {}
	for entry in payload:
		var e := entry as Array
		if e.size() < 6:
			continue
		var nm := str(e[0])
		var kind := int(e[1])
		var pos := e[2] as Vector3
		var yaw := float(e[3])
		var hp := float(e[4])
		var is_new := bool(e[5])
		alive_names[nm] = true
		var node := field.get_node_or_null(nm)
		if node == null:
			# 不可靠通道可能把唯一一包 is_new=true 丢掉；后续位姿包必须能补建影子，
			# 否则该单位在客户端会一直缺席。payload 已带 kind，不需要再等新包。
			if kind < 0 or kind >= NetDefs.AI_SCENES.size():
				continue
			var scene := load(NetDefs.AI_SCENES[kind]) as PackedScene
			if scene == null:
				continue
			node = scene.instantiate()
			node.name = nm
			# _ready 会生成个体：必须先声明影子身份并落到权威出生点，再入树。
			node.set("net_puppet", true)
			if node is Node3D:
				(node as Node3D).position = pos
			field.add_child(node)
			# 影子只跟权威位姿走；补建时尤其要关掉脚本 _ready 拉起的本地物理，
			# 否则第一帧就把刚写进去的权威坐标覆盖掉。
			if node is CharacterBody3D:
				(node as CharacterBody3D).set_physics_process(false)
		if node is Node3D:
			(node as Node3D).call("net_apply", pos, yaw, hp)
			if e.size() >= 7 and node.has_method("net_apply_units") and e[6] is Array:
				node.call("net_apply_units", e[6] as Array)
		_ai_last_seen[nm] = now
	# 服务器那边已经不在的单位要跟着消失。给 2 秒宽限：视野半径边缘的单位会
	# 反复进出裁剪范围，见一次删一次会在边界上不停重建。
	for c in field.get_children():
		if not (c is RustUnit) or not (c as RustUnit).net_puppet:
			continue
		if alive_names.has(c.name):
			continue
		if now - int(_ai_last_seen.get(c.name, now)) > AI_GONE_MS:
			_ai_last_seen.erase(c.name)
			c.queue_free()


# ---------------------------------------------------------------- 载具


func _broadcast_vehicles() -> void:
	if _main == null:
		return
	if Time.get_ticks_msec() < _peer_grace_until:
		return
	if multiplayer.multiplayer_peer == null or multiplayer.get_peers().is_empty():
		return
	var mgr := _main.get_node_or_null("VehicleManager")
	if mgr == null or not mgr.has_method("vehicles"):
		return
	# BUG.20：名册只在增删 / 换房间时可靠下发。位姿包仍按 5/10/12/20 Hz 分级，
	# 但客户端不能再用"这一包没带某车"推断删除，否则静态远车每包都在重建。
	_broadcast_vehicle_roster(mgr)
	var now_ms := Time.get_ticks_msec()
	# 观察者：优先本机玩家；专用服务器用所有替身，取离车最近的那个。
	var observers: Array = []
	for id in _avatars:
		var av := _avatars[id] as Node3D
		if av != null and is_instance_valid(av):
			observers.append(av)
	var me := local_player()
	var payload: Array = []
	for v in (mgr.call("vehicles") as Array):
		var n := v as Node3D
		if n == null or not is_instance_valid(n):
			continue
		var near := INF
		if me != null and is_instance_valid(me):
			near = me.global_position.distance_to(n.global_position)
		else:
			for av2 in observers:
				near = minf(near, (av2 as Node3D).global_position.distance_to(
					n.global_position))
		var spd := absf(float(v.call("speed") if v.has_method("speed") else 0.0))
		var rate := 20.0
		if spd < 0.2:
			rate = 5.0
		elif near > 120.0:
			rate = 10.0
		elif near > 40.0:
			rate = 12.0
		var key := n.name
		if now_ms - int(_veh_last_sent.get(key, -99999)) < int(1000.0 / rate):
			continue
		_veh_last_sent[key] = now_ms
		var seats: Array = []
		if v.has_method("seat_net_ids"):
			seats = (v.call("seat_net_ids") as Array)
		# V-61 ｜ 直升机飞行读数追加在第 6/7 位（客户端按长度取，老包不断）
		var alt := 0.0
		var phase := ""
		var rotor := -1.0
		var spool := -1.0
		if v.has_method("is_aircraft") and v.call("is_aircraft"):
			alt = v.call("altitude")
			phase = v.call("flight_phase")
			rotor = float(v.get("_rotor_angle"))
			spool = float(v.get("_rotor_spool"))
			var sig := "%s|%.2f|%.1f" % [phase, float(alt), spool]
			var old := str(_veh_flight_sig.get(key, ""))
			_veh_flight_sig[key] = sig
			if old == sig:
				# 相位 / 高度 / spool 都没变：这一包只带位姿，省掉字段
				alt = -1.0
				phase = ""
		# BUG.23：第 11 位追加座位序号。座位表仍只由这一条通道（外加同序号的
		# 可靠 VEHICLE_EVENT）写入，客户端按序号拒绝迟到的旧座位表。
		var seat_seq := int(v.get("net_seat_seq")) if "net_seat_seq" in v else -1
		# BUG.37 权威位姿字段：[...10]=seat_seq，[11]=yaw（弧度），
		# [12]=世界系水平速度 Vector2(m/s)。yaw 与 rotation.y 同源，速度来自
		# 飞行层 vel_h / 地面车 velocity.x,z；直升机机头由该速度唯一决定，
		# 不读鼠标准星，客户端也不按位移或机头反推。
		var vel_h := Vector2(float(v.velocity.x), float(v.velocity.z))
		if v.has_method("is_aircraft") and v.call("is_aircraft"):
			vel_h = (v.get("_flight") as Dictionary).get("vel_h", vel_h)
		# BUG.43 ｜ [13]=销毁终态。位姿包是不等长数组，客户端按长度取，
		# 老包没有这一项时完全按原行为跑，协议版本无需升级。
		# BUG.51 ｜ [14]=权威油量 / [15]=油料类型 / [16]=油量序号。
		# 油量相对上次广播变化时才递增序号；客户端按序号拒绝迟到旧包，
		# 加油（油量升高）同样带更大的序号，不会被回退到满值。
		# BUG.43 复修 ｜ [17]=车体耐久 / [18]=分区部件表。原先这两项只在
		# 入场 / 装卸的可靠快照里出现，受击后客户端镜像车永远停在出生值，
		# HUD 的分区条与耐久读数都不动 —— 真机上就是「打不掉任何一条」。
		# 位姿包按 VEHICLE_HZ 周期广播，追加两项后客户端每包都拿到权威读数。
		# 不等长数组按长度兼容：旧服务器短包 / 旧客户端都按原行为跑，
		# 协议版本与 RPC 方法表都不变（不新增 @rpc，避免 checksum mismatch）。
		var fuel_now := float(v.get("fuel"))
		var fuel_kind := str(v.get("fuel_type"))
		var fseq := int(_veh_fuel_seq.get(key, 0))
		if not is_equal_approx(fuel_now, float(_veh_fuel_last.get(key, -1.0))):
			fseq += 1
			_veh_fuel_seq[key] = fseq
			_veh_fuel_last[key] = fuel_now
		payload.append([n.name, n.global_position, n.rotation.y, v.speed(), seats, alt, phase,
			str(v.get("def_id")), rotor, spool, seat_seq, float(n.rotation.y), vel_h,
			bool(v.get("destroyed")), fuel_now, fuel_kind, fseq,
			float(v.get("hp")), (v.get("parts") as Dictionary).duplicate(),
			v.call("fleet_visual_pose") if v.has_method("fleet_visual_pose") else Vector4.ZERO])
	if payload.is_empty():
		return
	var targets := _live_avatar_ids()
	if targets.is_empty():
		return
	_count_bytes(payload)
	for peer_id in targets:
		_cli_vehicles.rpc_id(int(peer_id), payload)


func _broadcast_vehicle_roster(mgr: Node) -> void:
	var rows: Array = []
	var names: Array = []
	for v in (mgr.call("vehicles") as Array):
		var n := v as Node3D
		if n == null or not is_instance_valid(n) or n.is_queued_for_deletion():
			continue
		var def_id := ""
		var raw_def: Variant = n.get("def_id")
		if raw_def != null:
			def_id = str(raw_def)
		rows.append([str(n.name), def_id, n.global_position, n.rotation.y])
		names.append("%s@%s" % [str(n.name), def_id])
	var name_sig := "|".join(PackedStringArray(names))
	_veh_roster_rows = rows.duplicate(true)
	if name_sig == _veh_roster_sig:
		return
	var old_names := {}
	if _veh_roster_sig != "":
		for e in _veh_roster_sig.split("|", false):
			var parts := e.split("@", false, 1)
			if not parts.is_empty():
				old_names[str(parts[0])] = true
	var tombstones: Array = []
	for nm in old_names:
		var still_here := false
		for row in rows:
			if str((row as Array)[0]) == nm:
				still_here = true
				break
		if not still_here:
			tombstones.append(nm)
	_veh_roster_sig = name_sig
	_veh_roster_seq += 1
	var targets := _live_avatar_ids()
	if targets.is_empty():
		return
	_count_bytes([rows, tombstones])
	for peer_id in targets:
		_cli_vehicle_roster.rpc_id(int(peer_id), _veh_roster_seq, rows, tombstones)
	print("[veh-roster] seq=%d alive=%d tombstones=%d" % [
		_veh_roster_seq, rows.size(), tombstones.size()])


## 只向仍有替身的 peer 发包。ENet 的 peer 列表在断线清理前可能还留着旧 id，
## 直接 `rpc()` 广播会持续刷 "Invalid target peer"；替身表是更可靠的在线口径。
func _live_avatar_ids() -> Array[int]:
	var out: Array[int] = []
	# `_live_peer_ids()` 已过滤最近断开表；再要求替身仍在，双保险。
	# 不在这里对旧 id 调 ENet.get_peer()，Godot 对已消失的 peer 会直接报错。
	for raw in _live_peer_ids():
		var id := int(raw)
		if id <= 0 or not _avatars.has(id):
			continue
		var p := _avatars[id] as Node
		if p != null and is_instance_valid(p) and not p.is_queued_for_deletion():
			out.append(id)
	return out


## 晚加入 / 重连：补一份与当前权威名册相同序号的全量行，不等下一次增删。
func _send_vehicle_roster_to(id: int) -> void:
	if not NetDefs.simulates(role) or _veh_roster_rows.is_empty():
		return
	_cli_vehicle_roster.rpc_id(id, _veh_roster_seq, _veh_roster_rows, [])


## 客户端：可靠全量名册决定车辆实例的生死；不在本包里的车继续保持原状。
@rpc("authority", "call_remote", "reliable")
func _cli_vehicle_roster(seq: int, rows: Array, tombstones: Array) -> void:
	if NetDefs.simulates(role) or _main == null:
		return
	if seq <= _veh_roster_seq:
		return
	_veh_roster_seq = maxi(_veh_roster_seq, seq)
	var mgr := _main.get_node_or_null("VehicleManager")
	if mgr == null or not mgr.has_method("vehicles"):
		return
	for row in rows:
		var e := row as Array
		if e.size() < 4:
			continue
		var nm := str(e[0])
		var existing: Variant = null
		if mgr.has_method("find_by_name"):
			existing = mgr.call("find_by_name", nm)
		else:
			existing = _find_vehicle(nm)
		if existing == null:
			if mgr.has_method("spawn_named"):
				existing = mgr.call("spawn_named", str(e[1]), e[2] as Vector3,
					rad_to_deg(float(e[3])), nm)
			if existing != null:
				(existing as Node).set_meta("net_mirror", true)
		var n := existing as Node3D
		if n == null or not is_instance_valid(n):
			continue
		if n.has_method("set_vehicle_visible"):
			if mgr.has_method("set_vehicle_visible"):
				mgr.call("set_vehicle_visible", n, true)
			else:
				n.call("set_vehicle_visible", true)
		elif "visible" in n:
			n.set("visible", true)
		if n.has_method("net_apply"):
			var yaw := float(e[3])
			var vel_h := Vector2.ZERO
			if e.size() >= 13:
				yaw = float(e[11])
				vel_h = e[12] as Vector2
			n.call("net_apply", e[2] as Vector3, yaw, 0.0, vel_h)
		_srv_vehicle_snapshot.rpc_id(1, nm)
	for nm in tombstones:
		var v := _find_vehicle(str(nm))
		if v == null or not (v as Node).has_meta("net_mirror"):
			continue
		if mgr.has_method("despawn_vehicle"):
			mgr.call("despawn_vehicle", v)
		elif v.has_method("set_vehicle_visible"):
			v.call("set_vehicle_visible", false)
	print("[veh-roster] client seq=%d alive=%d tombstones=%d" % [
		seq, rows.size(), tombstones.size()])


@rpc("authority", "call_remote", "unreliable_ordered")
func _cli_vehicles(payload: Array) -> void:
	if _main == null:
		return
	var mgr := _main.get_node_or_null("VehicleManager")
	if mgr == null:
		return
	for entry in payload:
		var e := entry as Array
		if e.size() < 6:
			continue
		var nm := str(e[0])
		var v := _find_vehicle(nm)
		if v == null and mgr.has_method("find_by_name"):
			v = mgr.call("find_by_name", nm) as Node
		# V-61 ｜ 主机运行时刷的车（GM / 商店 / 任务），客户端没有同名节点 ——
		# 就地起一台镜像（同档位、同位置、同名），再向主机要一份 V-07 快照
		# 把油量 / 耐久 / 后备箱（货舱）补齐。名字对齐之后，座位表与飞行读数
		# 走原有 20 Hz 包就能一直对上。
		if v == null and e.size() >= 8:
			v = _spawn_mirror(nm, str(e[7]), e[1] as Vector3, float(e[2]))
		if v == null:
			# 位姿包不是名册；没拿到可靠名册前不凭 e[5]（alt）当 def_id 建车。
			continue
		# BUG.43 ｜ 销毁是终态：先本地收口再落座位表，让 VehicleCrew 的
		# terminal 闸门生效。位姿包是每 5/10/12/20 Hz 的兜底广播，
		# 可靠事件 / 快照更快，三条通道任一到达都能收敛。
		if e.size() >= 14 and bool(e[13]) and v.has_method("net_apply_destroyed"):
			v.call("net_apply_destroyed")
		if mgr.has_method("set_vehicle_visible"):
			mgr.call("set_vehicle_visible", v, true)
		elif v.has_method("set_vehicle_visible"):
			v.call("set_vehicle_visible", true)
		var yaw := float(e[2])
		# 老包没有向量时回退到「机头 × 标量速度」，仅用于混版兼容；v23 两端
		# 握手已拒绝旧客户端，正常联机每包都必须带 e[11] / e[12]。
		var vel_h := Vector2.INF
		if e.size() >= 13:
			yaw = float(e[11])
			vel_h = e[12] as Vector2
		v.call("net_apply", e[1] as Vector3, yaw, float(e[3]), vel_h)
		# BUG.51 ｜ 权威油量落地：只有带 [14..16] 的新包才写，旧服务器短包
		# 完全按原行为跑。序号判定在 `Vehicle.net_apply_fuel()` 里，避免
		# 迟到的旧位姿包把油量回退到满值（加油后尤其明显）。
		if e.size() >= 17 and v.has_method("net_apply_fuel"):
			v.call("net_apply_fuel", float(e[14]), str(e[15]), int(e[16]))
		# BUG.43 复修 ｜ 权威耐久 / 分区表落地：HUD 每帧直接读 v.hp 与
		# v.part_ratio()，写进去即可刷新，不需要额外信号。旧服务器短包
		#（size < 19）不写，保持原行为。残骸终态优先，net_apply_health
		# 内部有 destroyed 守卫，不会把已销毁的车刷回「健康」。
		if e.size() >= 19 and v.has_method("net_apply_health"):
			v.call("net_apply_health", float(e[17]), e[18] as Dictionary)
		# Optional appearance sample [19]: steering, pitch, bank and turret yaw.
		if e.size() >= 20 and e[19] is Vector4 and v.has_method("net_apply_fleet_visual"):
			v.call("net_apply_fleet_visual", e[19])
		var seat_seq := int(e[10]) if e.size() >= 11 else -1
		_apply_vehicle_seats(v, e[4] as Array, seat_seq)
		# V-61 ｜ 飞行读数（高度 / 阶段）：HUD 与"空中禁止离机"的判定同源
		if e.size() >= 7 and (float(e[5]) >= 0.0 or str(e[6]) != ""):
			v.call("net_apply_flight", float(e[5]), str(e[6]))
		# BUG.10 ｜ 旋翼角 / spool：旋翼视觉不再依赖权威侧 drive
		if e.size() >= 10:
			v.call("net_apply_rotor", float(e[8]), float(e[9]))
	# BUG.20：删除只认 _cli_vehicle_roster 的可靠 tombstone。分级位姿包的 seen
	# 是本包子集，用它清镜像会让 5 Hz 静止车在另外 4 个包里反复销毁/重建。


## 服务器：座位变化时分配全局序号，并立即走可靠事件带出整张座位表。
## 静止车原本只有 5 Hz 位姿包，上下车最坏要等 200 ms；这里不等周期。
func note_vehicle_seats(v: Node, verb: int, net_id: int) -> int:
	if not NetDefs.simulates(role) or v == null or not is_instance_valid(v):
		return 0
	_veh_seat_seq += 1
	var seats: Array = []
	if v.has_method("seat_net_ids"):
		seats = v.call("seat_net_ids") as Array
	v.set("net_seat_seq", _veh_seat_seq)
	var args := vehicle_seat_event_args(str(v.name), verb, net_id, _veh_seat_seq, seats)
	note_event(NetDefs.WorldEvent.VEHICLE_EVENT, args)
	print("[veh-seat] seq=%d name=%s verb=%d net=%d seats=%s" % [
		_veh_seat_seq, str(v.name), verb, net_id, str(seats)])
	return _veh_seat_seq


## BUG.43 ｜ VEHICLE_EVENT 的 verb：0 登车 / 1 换座 / 2 下车 / 3 载具销毁。
const VEHICLE_VERB_DESTROY := 3

## BUG.43 ｜ 权威侧销毁终态的唯一广播口（VehicleDamage.destroy →
## Vehicle.note_destroyed → 这里）。销毁时 seat_seq 必须递增：旧实现走
## eject_all() 直接改 `_seats`，不发事件也不涨序号，客户端
## `_apply_vehicle_seats()` 会把之后所有座位包判为「迟到旧包」丢弃，
## 于是乘员永久停在旧座位表上 —— 这正是「车炸了人还站着」的断点。
func note_vehicle_destroyed(v: Node) -> void:
	if not NetDefs.simulates(role) or v == null or not is_instance_valid(v):
		return
	note_vehicle_seats(v, VEHICLE_VERB_DESTROY, 0)
	var nm := str(v.name)
	var peers := _live_avatar_ids()
	# 立即推一份含 destroyed=true 的权威快照，客户端据此刷残骸外观 / 碰撞。
	for peer_id in peers:
		_push_vehicle_snapshot_to(int(peer_id), nm)
	print("[veh-destroy] name=%s seq=%d peers=%d" % [nm, _veh_seat_seq, peers.size()])


## 事件参数布局：载具名 / 动作 / 玩家 / 座位序号 / 整张座位表。
func vehicle_seat_event_args(nm: String, verb: int, net_id: int, seq: int,
		seats: Array) -> Array:
	return [nm, verb, net_id, seq, seats.duplicate()]


## 客户端：座位表落地只认递增序号。`seq <= 0` 是旧包 / 工具场景的直接调用，
## 照旧落地但不记序号，避免把 legacy 包当成仲裁依据。
func _apply_vehicle_seats(v: Node, ids: Array, seq: int) -> bool:
	if v == null or not is_instance_valid(v):
		return false
	var nm := str(v.name)
	if seq > 0:
		var last := int(_veh_seat_applied.get(nm, 0))
		if seq <= last:
			print("[veh-seat] drop stale name=%s seq=%d last=%d" % [nm, seq, last])
			return false
	if v.has_method("net_apply_seats"):
		v.call("net_apply_seats", ids, seq)
	if seq > 0:
		_veh_seat_applied[nm] = seq
	return true


## 客户端镜像：名字对齐主机，标 net_mirror（清理时只认这个标记）
func _spawn_mirror(nm: String, def_id: String, pos: Vector3, yaw: float) -> Node:
	var mgr := _main.get_node_or_null("VehicleManager")
	if mgr == null or not mgr.has_method("spawn"):
		return null
	var v: Node = mgr.call("spawn", def_id, pos, rad_to_deg(yaw), nm)
	if v == null:
		return null
	v.set_meta("net_mirror", true)
	# 快照（油量 / 耐久 / 货舱 / 部件）异步要一份：spawn 只对上了机型与位置
	# 单机工具场景直接调 `_cli_vehicles` 时没有 peer，rpc_id(1) 会打自己并报错。
	if multiplayer.multiplayer_peer != null and role == NetDefs.Role.CLIENT:
		_srv_vehicle_snapshot.rpc_id(1, nm)
	return v


@rpc("any_peer", "call_remote", "reliable")
func _srv_vehicle_snapshot(nm: String) -> void:
	if not NetDefs.simulates(role):
		return
	var v := _find_vehicle(nm)
	if v == null or not v.has_method("serialize"):
		return
	_push_vehicle_snapshot_to(multiplayer.get_remote_sender_id(), nm)


## `extra` 是 BUG.44 的联机只读回执字段：只在网络包里存在，客户端在
## `deserialize()` 之前剥掉，不进 V-07 存档（与 BUG.50 座位补发同一口径）。
func _push_vehicle_snapshot_to(peer_id: int, nm: String, extra: Dictionary = {}) -> void:
	if not NetDefs.simulates(role) or int(peer_id) == multiplayer.get_unique_id():
		return
	var v := _find_vehicle(nm)
	if v == null or not v.has_method("serialize"):
		return
	_veh_snapshot_pending[nm] = true
	var snap := v.call("serialize") as Dictionary
	if not extra.is_empty():
		snap.merge(extra)
	_veh_snapshot_seq += 1
	snap["veh_snapshot_seq"] = _veh_snapshot_seq
	# BUG.51 ｜ 可靠快照与位姿包共用同一套油量序号：快照后下一包不会把
	# 刚落地的油量判成旧值，加油也不会被回退。
	var fseq := int(_veh_fuel_seq.get(nm, 0)) + 1
	_veh_fuel_seq[nm] = fseq
	_veh_fuel_last[nm] = float(v.get("fuel"))
	snap["fuel_seq"] = fseq
	# BUG.50 ｜ 晚加入 / 重连：客户端刚建好镜像就来要快照，此刻顺带把当前
	# 座位表补进同一份可靠包，不用等 5 Hz 静止车的 unreliable 位姿包。
	# **不新增 RPC**：Godot Multiplayer 会对 `Main/NetService` 的 RPC 方法表做
	# 校验和，多一个方法就与旧服务器 mismatch，混版时整条节点 RPC 会失效。
	# 这两个键只在网络包里存在，`deserialize()` 之前剥掉，不进 V-07 存档。
	if v.has_method("seat_net_ids"):
		snap["net_seat_ids"] = (v.call("seat_net_ids") as Array).duplicate()
		snap["net_seat_seq"] = int(v.get("net_seat_seq")) if "net_seat_seq" in v else -1
	_count_bytes([nm, snap])
	_cli_vehicle_snapshot.rpc_id(int(peer_id), nm, snap)


@rpc("authority", "call_remote", "reliable")
func _cli_vehicle_snapshot(nm: String, data: Dictionary) -> void:
	if simulates(get_tree()):
		return
	var cargo_feedback := data.get("cargo_feedback", {}) as Dictionary
	data.erase("cargo_feedback")
	# 进度和拒绝只更新 HUD；库存、座位和油量继续由完整权威快照更新。
	if data.is_empty() and not cargo_feedback.is_empty():
		VEHICLE_SNAPSHOT_BRIDGE_X.emit_cargo_feedback(get_tree(), nm, cargo_feedback)
		return
	# BUG.44 ｜ 核心入后备箱回执：先从可靠快照里摘出结果、只对齐表现层，
	# 再把这几个键删掉，绝不交给 deserialize()（不进 V-07 存档）。
	if data.has("core_trunk_note"):
		var cok := bool(data.get("core_trunk_ok", false))
		var cnote := str(data.get("core_trunk_note", ""))
		var cload := bool(data.get("core_trunk_load", false))
		var cstate := str(data.get("core_trunk_state", ""))
		var cholder := str(data.get("core_trunk_holder", ""))
		var cpos: Vector3 = data.get("core_trunk_pos", Vector3.ZERO) as Vector3
		var cv := _find_vehicle(nm)
		var core := RustCore.first()
		if cok and core != null:
			# BUG.55 ｜ 显式四态 + 持有者名优先；旧服务器没带这两个字段时
			# 才退回 5 参反推（net_apply_state 里 destroyed 兜底挡住 INSTALLED）。
			# 取回后 holder 是发起者本人，镜像直接落到他背包，不再等下一帧。
			var carrier_node: Node = cv if cload else null
			if cholder != "":
				carrier_node = get_tree().root.find_child(cholder, true, false)
			core.net_apply_state(false, carrier_node, cpos, "", cload,
				cstate, cholder)
		VEHICLE_CORE_CARGO_X.push_result(cok, cnote)
		data.erase("core_trunk_note")
		data.erase("core_trunk_ok")
		data.erase("core_trunk_load")
		data.erase("core_trunk_state")
		data.erase("core_trunk_holder")
		data.erase("core_trunk_pos")
	# BUG.50 ｜ 先摘出随包补发的座位表：它是联机只读字段，不是存档状态，
	# 绝不能交給 `deserialize()`（V-07 快照按约定不含 seats）。
	var seat_ids: Array = []
	var seat_seq := -1
	if data.has("net_seat_ids"):
		seat_ids = data["net_seat_ids"] as Array
		seat_seq = int(data.get("net_seat_seq", -1))
		data.erase("net_seat_ids")
		data.erase("net_seat_seq")
	var seq := int(data.get("veh_snapshot_seq", 0))
	if seq > 0 and seq <= int(_veh_last_snapshot_seq.get(nm, 0)):
		return
	var v := _find_vehicle(nm)
	if v == null or not v.has_method("deserialize"):
		return
	v.call("deserialize", data)
	# BUG.51 ｜ 晚加入 / 重连 / 加油后的可靠快照也走同一条油量落地路径，
	# 让 HUD 订阅到 `fuel_changed` 并立刻重绘，而不是等下一次位姿包。
	if v.has_method("net_apply_fuel"):
		v.call("net_apply_fuel", float(data.get("fuel", v.get("fuel"))),
			str(data.get("fuel_type", v.get("fuel_type"))),
			int(data.get("fuel_seq", seq)))
	# BUG.43 ｜ 晚加入 / 爆炸瞬间重连：权威快照自带 destroyed=true，
	# 补一次终态收口。此时座位表为空且 terminal 闸门已开，不会还原乘员。
	if bool(data.get("destroyed", false)) and v.has_method("net_apply_destroyed"):
		v.call("net_apply_destroyed")
	# BUG.50 ｜ 晚加入按当前权威座位表补齐乘员表现。序号仍走
	# `_apply_vehicle_seats()` 的仲裁，迟到的同序号补发会被安全丢弃。
	if not seat_ids.is_empty():
		_apply_vehicle_seats(v, seat_ids, seat_seq)
	if seq > 0:
		_veh_last_snapshot_seq[nm] = seq
	VEHICLE_SNAPSHOT_BRIDGE_X.emit_applied(get_tree(), nm, seq)
	VEHICLE_SNAPSHOT_BRIDGE_X.emit_cargo_feedback(get_tree(), nm, cargo_feedback)


# ---------------------------------------------------------------- BUG.30R 后备箱权威装卸


## 客户端按钮只发意图：车名 / 源格 / 来源是否弹槽 / 目标是否弹槽。
## 服务器按自己的权威 Inventory 重新判定，禁止客户端把本地对象引用塞进 RPC。
## BUG.44：`index == VehicleCoreCargo.CORE_TRUNK_INDEX(-1)` 是核心放入/取出的
## 哨兵请求，`to_vehicle` 表示放入；仍走本函数与既有 `_srv_vehicle_transfer`。
func request_vehicle_transfer(v: Node, index: int, from_bay: bool, to_vehicle: bool) -> String:
	if NetDefs.simulates(role) or v == null or multiplayer.multiplayer_peer == null:
		return "权限或载具不可用"
	_veh_transfer_seq += 1
	_srv_vehicle_transfer.rpc_id(1, _veh_transfer_seq, str(v.name), index, from_bay, to_vehicle)
	return ""


func vehicle_transfer_request_id() -> int:
	return _veh_transfer_seq


func report_vehicle_transfer(v: Node, peer: int, feedback: Dictionary) -> void:
	if NetDefs.simulates(role) and is_instance_valid(v) and multiplayer.multiplayer_peer != null \
			and multiplayer.get_peers().has(peer):
		var payload := {"cargo_feedback": feedback}
		var name_ := str(v.name)
		_count_bytes([name_, payload])
		_cli_vehicle_snapshot.rpc_id(peer, name_, payload)


@rpc("any_peer", "call_remote", "reliable")
func _srv_vehicle_transfer(req: int, nm: String, index: int, from_bay: bool,
		to_vehicle: bool) -> void:
	if role == NetDefs.Role.CLIENT:
		return
	var id := multiplayer.get_remote_sender_id()
	var v := _find_vehicle(nm)
	var who := _avatars.get(id) as Player
	# BUG.44 ｜ index 哨兵：核心放入/取出复用同一条权威装卸 RPC，不新增方法，
	# 也不改签名（new RPC 会让旧服务器 / 新客户端的 RPC 方法表 mismatch）。
	if index == VEHICLE_CORE_CARGO_X.CORE_TRUNK_INDEX:
		var cwhy := "权限或载具不可用"
		if v != null and who != null:
			cwhy = VEHICLE_CORE_CARGO_X.apply(v, who, to_vehicle)
		var ctext := cwhy if cwhy != "" else \
			("核心已放入后备箱" if to_vehicle else "核心已从后备箱取出")
		# BUG.55 ｜ 回执补「实际四态 + 持有者名 + 落点」，客户端不再靠
		# destroyed / carrier / in_trunk 三字段反推。旧反推在取出时把
		# is_destroyed=false 判成 INSTALLED，会清光客户端镜像 —— 正是
		# 单据里「外部模型已挂载 / 后备箱 T 0/4 未入箱 / 无法取回」。
		# 只是既有快照字典加字段，不新增 RPC、不改方法签名（C3）。
		var cs := CORE_LOCATOR_X.scan(get_tree())
		var cholder: Node = cs["holder"] as Node
		_push_vehicle_snapshot_to(id, nm, {
			"core_trunk_ok": cwhy == "", "core_trunk_note": ctext,
			"core_trunk_load": to_vehicle,
			"core_trunk_state": str(cs["state"]),
			"core_trunk_holder": "" if cholder == null else str(cholder.name),
			"core_trunk_pos": cs["pos"] as Vector3})
		print("[core-trunk] req=%d peer=%d name=%s load=%s why=%s" % [
			req, id, nm, str(to_vehicle), cwhy])
		return
	if v == null or who == null or not VEHICLE_CARGO_X.is_authority(v):
		_cli_vehicle_snapshot.rpc_id(id, nm, {"cargo_feedback": {"request": req,
			"phase": "rejected", "text": "权限或载具不可用"}})
		return
	var pack := VEHICLE_ITEMS_X.pack_of(who)
	var src: Inventory = null
	var dst: Inventory = null
	var why_precheck := ""
	if not from_bay and to_vehicle:
		# 背包 → 车：弹槽 / 战利品格完全由服务器 dest_for() 裁决。
		src = pack
		var s := src.get_stack(index) if src != null else null
		dst = VEHICLE_CARGO_X.dest_for(v, null if s == null or s.is_empty() else s.data)
	elif from_bay and not to_vehicle:
		src = v.get("_ammo_bay") as Inventory
		dst = pack
	elif not from_bay and not to_vehicle:
		src = v.get("_trunk") as Inventory
		dst = pack
	else:
		why_precheck = "无效的装卸方向"
	var why := why_precheck
	if why == "":
		why = VEHICLE_CARGO_X.begin_transfer(v, who, src, index, dst)
	if why != "":
		print("[veh-transfer] reject req=%d peer=%d why=%s" % [req, id, why])
		report_vehicle_transfer(v, id, {"request": req, "phase": "rejected", "text": why})
	else:
		VEHICLE_CARGO_X.track_remote(v, id, req)


## 权威装卸读条完成后，把含新背包和货舱的 V-07 快照推给所有客户端。
func publish_vehicle_transfer(v: Node, who: Player, feedback: Dictionary = {}) -> void:
	if not NetDefs.simulates(role) or multiplayer.multiplayer_peer == null:
		return
	var nm := str(v.name)
	var p_id := 0 if who == null else int(who.get("net_id"))
	if p_id == 0 and who != null and who.has_method("get_net_id"):
		p_id = int(who.call("get_net_id"))
	for peer_id in multiplayer.get_peers():
		var data := {"cargo_feedback": feedback} if peer_id == p_id and not feedback.is_empty() else {}
		_push_vehicle_snapshot_to(int(peer_id), nm, data)
	if p_id > 0 and p_id != multiplayer.get_unique_id():
		var inv := VEHICLE_ITEMS_X.pack_of(who)
		if inv != null:
			var inv_comp := who.get_node_or_null("InventoryComponent") as InventoryComponent
			if inv_comp != null:
				_cli_pack.rpc_id(p_id, _inv_rows(inv_comp), STARTING_KIT.quick_ids(inv_comp))
	print("[veh-transfer] authoritative snapshot=%s seq=%d" % [nm, _veh_snapshot_seq])


func _find_vehicle(nm: String) -> Node:
	if _main == null:
		return null
	var mgr := _main.get_node_or_null("VehicleManager")
	if mgr == null:
		return null
	if mgr.has_method("find_by_name"):
		return mgr.call("find_by_name", nm) as Node
	for v in (mgr.call("vehicles") as Array):
		var n := v as Node
		if n != null and n.name == nm:
			return n
	return null


# ---------------------------------------------------------------- 锈雾


## 权威侧：把当前雾况推给所有客户端。
## 由 `RustFogDriver` 按 `NetDefs.FOG_HZ` 调用 —— 雾只有 0.8 m/s，
## 客户端在包之间按同一份速度自行积分，2 Hz 就足够连续，也不会走散。
func push_fog_state() -> void:
	if not NetDefs.simulates(role) or _main == null:
		return
	if Time.get_ticks_msec() < _peer_grace_until:
		return
	# 还没有 peer（专用服务器刚起 / 起服失败兜底）时 rpc() 会每帧刷
	# "no multiplayer peer is active"，这里直接跳过。
	if multiplayer.multiplayer_peer == null or multiplayer.get_peers().is_empty():
		return
	var driver := _main.get_node_or_null("RustFogDriver")
	if driver == null or not driver.has_method("authority_state"):
		return
	var state: Array = driver.call("authority_state")
	if state.size() < 2:
		return
	var targets := _live_avatar_ids()
	if targets.is_empty():
		return
	_count_bytes(state)
	for peer_id in targets:
		_cli_fog.rpc_id(int(peer_id), state)


@rpc("authority", "call_remote", "unreliable_ordered")
func _cli_fog(state: Array) -> void:
	if _main == null:
		return
	var driver := _main.get_node_or_null("RustFogDriver")
	if driver != null and driver.has_method("apply_authoritative"):
		driver.call("apply_authoritative", state)


## 权威侧：导线草会改脚速 / 车速乘区，客户端预测要用同一份网格，
## 否则在长满草的地面上会被服务器反复拉回（橡皮筋）。
func _broadcast_wire() -> void:
	if not NetDefs.simulates(role):
		return
	if Time.get_ticks_msec() < _peer_grace_until:
		return
	if multiplayer.multiplayer_peer == null or multiplayer.get_peers().is_empty():
		return
	var bytes := RustWire.snapshot_bytes()
	if bytes.is_empty():
		return
	var targets := _live_avatar_ids()
	if targets.is_empty():
		return
	_bytes_out += bytes.size() * targets.size()
	for peer_id in targets:
		_cli_wire.rpc_id(int(peer_id), bytes)


@rpc("authority", "call_remote", "unreliable_ordered")
func _cli_wire(bytes: PackedByteArray) -> void:
	RustWire.apply_snapshot_bytes(bytes)


## 给单个新 peer 补发锈雾与导线草快照（握手后立刻发，进场即一致）。
func _send_world_visuals_to(id: int) -> void:
	if _main == null:
		return
	var driver := _main.get_node_or_null("RustFogDriver")
	if driver != null and driver.has_method("authority_state"):
		var state: Array = driver.call("authority_state")
		if state.size() >= 2:
			_cli_fog.rpc_id(id, state)
	var bytes := RustWire.snapshot_bytes()
	if not bytes.is_empty():
		_cli_wire.rpc_id(id, bytes)


# ---------------------------------------------------------------- 交互回执

## 交互不需要单独的请求通道：E / 4~7 / 上下车这些键全在上传的按键位里，
## 服务器替身（PROXY）照着重放一遍就是权威结果 —— 少一条通道，
## 就少一处"请求丢了但按键没丢"的对不上。真正要单独回执的只有
## "服务器决定开/关面板"这类客户端自己推不出来的事，也就是下面两条。


## 打开或更新传统搜刮视图。宿主用种类和落点识别，格网与揭示由权威端提供。
@rpc("authority", "call_remote", "reliable")
func _cli_search_open(net_id: int, kind: int, pos: Vector3, view: Array = [], opens := true) -> void:
	var p := _avatars.get(net_id) as Player
	if p == null or not is_instance_valid(p):
		return
	p.net_open_search(kind, pos, view, opens)


## 服务器通知客户端：替身的搜刮被打断 / 结束
@rpc("authority", "call_remote", "reliable")
func _cli_search_close(net_id: int) -> void:
	var p := _avatars.get(net_id) as Player
	if p != null and is_instance_valid(p):
		p.net_close_search()


## 死亡：服务器判死，客户端只负责倒地表现
@rpc("authority", "call_remote", "reliable")
func _cli_died(net_id: int) -> void:
	var p := _avatars.get(net_id) as Player
	if p != null:
		p.net_apply_health(0.0)


## BUG.45：30 Hz 状态包是 unreliable_ordered，丢包会让客户端错过 DEAD 窗口，
## 继续以倒地姿态放行输入。这条 reliable RPC 单独把权威 DEAD 医疗快照推给双端，
## 与 _cli_died 并列，不改旧 RPC 签名，旧服务器 / 旧客户端双向兼容。
@rpc("authority", "call_remote", "reliable")
func _cli_medical_dead(net_id: int, snap: Array) -> void:
	var p := _avatars.get(net_id) as Player
	if p != null and snap.size() >= 5:
		p.net_apply_medical(snap, true)


## 权威侧判死之后喊一声：广播给客户端，并在服务器排一次复活。
func note_died(net_id: int) -> void:
	if role == NetDefs.Role.OFFLINE or not NetDefs.simulates(role) \
			or not (multiplayer.multiplayer_peer is ENetMultiplayerPeer):
		return
	# SYS.12：`_finalize_death()` 已在完整死亡时排过一次；这里只做幂等兜底，
	# 兼容只调用 `note_died()` 的旧路径，落地时仍只递增一次 tx。
	if not _respawn_kit_pending.has(net_id):
		schedule_respawn_kit(net_id)
	_respawn_at[net_id] = Time.get_ticks_msec() * 0.001 + RESPAWN_DELAY
	# BUG.45：DEAD 快照走可靠通道补一发，不依赖 30 Hz 状态包是否丢包。
	var p := _avatars.get(net_id) as Player
	if p != null:
		_cli_medical_dead.rpc(net_id, p.get_medical_snapshot())
	_cli_died.rpc(net_id)


## 权威侧摇完掉落之后喊一声：把清单发给所有客户端。
func note_loot() -> void:
	if not NetDefs.simulates(role) or multiplayer.multiplayer_peer == null:
		return
	var loot := _loot_payload()
	_cli_loot.rpc(loot[0], loot[1])


## 把场上掉落打成网络包：[地上坨清单, 箱子清单]。
## 抽出来是因为它要发两次 —— 建世界时广播一次，之后每个新进来的人再单独补一次。
func _loot_payload() -> Array:
	var piles: Array = []
	for n in get_tree().get_nodes_in_group(WorldItem.GROUP):
		var wi := n as WorldItem
		if wi == null or wi.stack == null or wi.stack.data == null:
			continue
		# BUG-245：能量核心只走 CORE_* 事件/摘要通道，绝不混进通用战利品清单。
		# 晚加入补发会无条件再 spawn 一份 → scan 判 count=2 → STATE_LOST
		# → 下一次摘要全清重建，核心忽隐忽现。
		if str(wi.stack.data.id) == "energy_core":
			continue
		piles.append([wi.stack.data.id, wi.stack.count, wi.global_position])
	var boxes: Array = []
	for n in get_tree().get_nodes_in_group(LootContainer.GROUP):
		if n == null or not is_instance_valid(n):
			continue
		var box := n.get("data") as ItemData
		if box == null:
			continue
		var contents := n.get("contents") as Inventory
		var entries: Array = []
		if contents != null:
			for i in contents.cells.size():
				var s := contents.get_stack(i)
				if s == null or s.data == null:
					continue
				entries.append([s.data.id, s.count])
		boxes.append([box.id, (n as Node3D).global_position, entries])
	return [piles, boxes]


## 权威侧有人捡走了东西：广播落点 + 数量，客户端照着减。
func note_loot_taken(pos: Vector3, amount: int) -> void:
	if not NetDefs.simulates(role) or multiplayer.multiplayer_peer == null:
		return
	_cli_loot_take.rpc(pos, amount)


func note_search_open(net_id: int, kind: int, pos: Vector3, view: Array = [], opens := true) -> void:
	if not NetDefs.simulates(role) or multiplayer.multiplayer_peer == null:
		return
	# 1 号是服务器自己（内嵌服务器本机那个人），面板已经在本地开过了
	if net_id <= 1 or not multiplayer.get_peers().has(net_id):
		return
	_cli_search_open.rpc_id(net_id, net_id, kind, pos, view, opens)


func note_search_close(net_id: int) -> void:
	if not NetDefs.simulates(role) or multiplayer.multiplayer_peer == null:
		return
	if net_id <= 1 or not multiplayer.get_peers().has(net_id):
		return
	_cli_search_close.rpc_id(net_id, net_id)


# ---------------------------------------------------------------- 事件流（NET-07 / NET-18）

## 权威侧发一条全服事件（可靠 RPC + 自增序号，客户端按序号防重放）。
## kind / args 见 `NetDefs.WorldEvent`。服务器本机也 emit，本地表现不缺。
func note_event(kind: int, args: Array) -> void:
	if not NetDefs.simulates(role) or multiplayer.multiplayer_peer == null:
		return
	_event_seq += 1
	event_received.emit(kind, args)
	var payload := [[kind, args]]
	_count_bytes(payload)
	var targets := _live_avatar_ids()
	for peer_id in targets:
		_cli_events.rpc_id(int(peer_id), _event_seq, payload)


@rpc("authority", "call_remote", "reliable")
func _cli_events(seq: int, events: Array) -> void:
	# 防重放 / 防乱序：旧序号直接丢（NET-07）。
	if seq <= _last_event_seq:
		return
	_last_event_seq = seq
	for e in events:
		var row := e as Array
		if row.size() < 2:
			continue
		var kind := int(row[0])
		var args := row[1] as Array
		# BUG.23：可靠事件直接驱动座位表，和位姿包共用同一个序号仲裁。
		if kind == NetDefs.WorldEvent.VEHICLE_EVENT and args.size() >= 5:
			var hv := _find_vehicle(str(args[0]))
			if hv != null:
				# BUG.43：销毁事件先落终态，再按新序号落空座位表。
				if int(args[1]) == VEHICLE_VERB_DESTROY \
						and hv.has_method("net_apply_destroyed"):
					hv.call("net_apply_destroyed")
				_apply_vehicle_seats(hv, args[4] as Array, int(args[3]))
		# BUG-224：领取状态由权威广播驱动，先落到本地 source 副本再分发。
		if kind == SUPPLY_CLAIM_EVENT and args.size() >= 3:
			_apply_supply_claim_state(args)
		if role == NetDefs.Role.CLIENT and kind in [AmberArt.EVENT_LAUNCH, AmberArt.EVENT_IMPACT]:
			AmberArt.remote(get_parent(), kind, args)
		event_received.emit(kind, args)


## 纯客户端：把权威领取状态落到本地这份 source 上；名字对不上时按落点就近兜底。
## 只走既有 _cli_events 通道，方法表保持不变（C3）。
func _apply_supply_claim_state(args: Array) -> void:
	var nm := str(args[0])
	var claimed := bool(args[1])
	var left := int(args[2])
	var src := _find_signal_source(nm)
	if src == null and args.size() >= 5:
		var at := Vector2(float(args[3]), float(args[4]))
		var best := 12.0
		for s in get_tree().get_nodes_in_group("signal_source"):
			var s3 := s as Node3D
			if s3 == null or not is_instance_valid(s3):
				continue
			var d := Vector2(s3.global_position.x - at.x,
				s3.global_position.z - at.y).length()
			if d < best:
				best = d
				src = s3
	if src != null and src.has_method("apply_claim_state"):
		src.call("apply_claim_state", claimed, left)


## 客户端发聊天（NET-21）：本机权威直接广播，客户端转服务器过滤后广播。
func request_chat(text: String) -> void:
	var t := text.strip_edges().substr(0, NetDefs.CHAT_MAX)
	if t == "" or _banned(t):
		return
	if NetDefs.simulates(role) and multiplayer.multiplayer_peer != null:
		note_event(NetDefs.WorldEvent.CHAT, [_local_id, NetSession.player_name(_local_id), t])
	elif multiplayer.multiplayer_peer != null:
		_srv_chat.rpc_id(1, t)


@rpc("any_peer", "call_remote", "reliable")
func _srv_chat(text: String) -> void:
	if role == NetDefs.Role.CLIENT:
		return
	var id := multiplayer.get_remote_sender_id()
	if _banned(text):
		return
	note_event(NetDefs.WorldEvent.CHAT, [id, NetSession.player_name(id), text])


## 客户端发快捷 ping（NET-21）：带上自己所在位置。
func request_ping(tag: int) -> void:
	var p := local_player()
	if p == null or tag < 0 or tag >= NetDefs.PING_TAGS.size():
		return
	if NetDefs.simulates(role) and multiplayer.multiplayer_peer != null:
		note_event(NetDefs.WorldEvent.PING_MARK, [_local_id, p.global_position, tag])
	elif multiplayer.multiplayer_peer != null:
		_srv_ping_mark.rpc_id(1, tag)


@rpc("any_peer", "call_remote", "reliable")
func _srv_ping_mark(tag: int) -> void:
	if role == NetDefs.Role.CLIENT:
		return
	var id := multiplayer.get_remote_sender_id()
	var p := _avatars.get(id) as Player
	if p == null or tag < 0 or tag >= NetDefs.PING_TAGS.size():
		return
	note_event(NetDefs.WorldEvent.PING_MARK, [id, p.global_position, tag])


func _banned(text: String) -> bool:
	var low := text.to_lower()
	for w in NetDefs.BAN_WORDS:
		if low.contains(w):
			return true
	return false


# ---------------------------------------------------------------- 拾取互斥（NET-14）

## 权威侧拾取闸门：200 ms 内同一落点（0.25 m 栅格）只认一个所有者。
## 抢到锁才准 take；没抢到的当没看见（下一帧再试）。
func acquire_pickup_lock(pos: Vector3, who: int) -> bool:
	if not NetDefs.simulates(role):
		return true
	if _reject_downed_sender(who, "pickup"):
		return false
	var now := Time.get_ticks_msec()
	var key := "%d_%d" % [roundi(pos.x * 4.0), roundi(pos.z * 4.0)]
	for k in _pickup_locks.keys():
		var v := _pickup_locks[k] as Array
		if int(v[1]) <= now:
			_pickup_locks.erase(k)
	if _pickup_locks.has(key):
		var v := _pickup_locks[key] as Array
		if int(v[0]) != who:
			return false
		v[1] = now + NetDefs.PICKUP_LOCK_MS
		return true
	_pickup_locks[key] = [who, now + NetDefs.PICKUP_LOCK_MS]
	return true


# ---------------------------------------------------------------- 商店结算收口（NET-13）

## BUG.59：纯客户端从搜刮面板拿走第 index 格，只发「落点 + 下标」这一份意图。
## 复用 _srv_shop / _cli_shop_done 这一对既有 RPC，不新增方法 —— RPC 方法表
## 校验和两端不一致会让整条 NetService RPC 失效（11/17 实机已复现）。
func request_search_take(pos: Vector3, index: int) -> Variant:
	return request_shop("search_take", [pos, index])

## Stable grid anchors survive removal of earlier stacks. Only the current
## server-side search session can resolve them.
func request_search_cells(pos: Vector3, cells: Array[int], token: int) -> Variant:
	return request_shop("search_take", [pos, cells, token])


## BUG-224：纯客户端领取补给，只发「点位名 + 物品 id + 数量」这一份意图。
## 复用 _srv_shop / _cli_shop_done 这一对既有 RPC，不新增方法（C3）。
func request_supply_claim(source_name: String, item_id: String,
		count: int) -> Variant:
	return request_shop("supply_claim", [source_name, item_id, count])


## BUG.59：纯客户端关掉搜刮面板也要上报，服务器替身才会收手；否则服务器的
## _search 一直挂着，玩家原地再按 E 永远等不到新的开面板回执。
func request_search_close() -> Variant:
	return request_shop("search_close", [])


## 客户端发交易请求：返回 pending 占位，真实结果走 `shop_result` 信号。
## 权威侧返回 null，调用方继续走本地结算的老路（单机零改动）。
func request_shop(op: String, args: Array) -> Variant:
	if NetDefs.simulates(role) or multiplayer.multiplayer_peer == null:
		return null
	_shop_req_seq += 1
	_shop_pending[_shop_req_seq] = {"op": op, "args": args.duplicate(),
		"at": Time.get_ticks_msec() * 0.001}
	_srv_shop.rpc_id(1, _shop_req_seq, op, args)
	return {"ok": false, "pending": true, "req": _shop_req_seq}


## 纯客户端取权威商品目录。复用 `_srv_shop` / `_cli_shop_done` 两个既有 RPC，
## 不改变协议方法集；结果由 `_cli_shop_done` 识别 `catalog` 键后落地。
func request_shop_catalog(force := false) -> Variant:
	if NetDefs.simulates(role) or multiplayer.multiplayer_peer == null:
		return null
	var svc := ShopService.of(get_tree())
	if not force and svc != null and svc.catalog_received:
		shop_catalog_ready.emit(svc.authoritative_sig, svc.authoritative_rows.size())
		return {"ok": true, "pending": false, "cached": true}
	return request_shop("catalog", [])


## 权威替身校验打开的目标，按格网位置取走；搜刮视图和背包再同步给客户端。
func _srv_search_take(id: int, req: int, args: Array) -> void:
	var p := _avatars.get(id) as Player
	var inv := p.get_node_or_null("InventoryComponent") as InventoryComponent \
		if p != null else null
	var res := {"ok": false, "reason": "no_search", "search_take": true}
	if p != null and inv != null and args.size() >= 2:
		var s = p.get("_search")
		# 用方法探测而非 class_name 引用：导出包不依赖全局类缓存（C1）。
		if (s != null and is_instance_valid(s.host) and not s.host is StoreFixture
				and args[0] is Vector3 and s.host.global_position.distance_to(args[0]) < 0.8
				and p.global_position.distance_to(s.host.global_position) <= 3.0):
			var got := 0
			if args.size() == 3 and args[1] is Array and args[2] is int and s.view_session == args[2]:
				if args[1].size() <= s.grid_capacity:
					for cell in args[1]:
						if cell is int and cell >= 0 and cell < s.grid_capacity:
							got += int(s.call("take_cell", cell, inv))
			elif args.size() == 2 and args[1] is int:
				got = int(s.call("take", args[1], inv))
			res = {"ok": got > 0, "reason": "" if got > 0 else "take_failed", "search_take": true}
	_cli_shop_done.rpc_id(id, req, res, inv.money if inv != null else 0)


func _srv_search_close(id: int, req: int) -> void:
	var p := _avatars.get(id) as Player
	if p != null and p.get("_search") != null and not p._search.host is StoreFixture:
		p.call("_cancel_search")
	_cli_shop_done.rpc_id(id, req, {"ok": true, "search_take": true}, 0)


func _srv_search_transfer(id: int, req: int, args: Array) -> void:
	var p := avatar(id)
	var reason := "搜索已结束，请重新打开容器"
	if is_instance_valid(p) and not _reject_downed_sender(id, "search_transfer") \
			and not p.is_dead() and not p.is_riding() and not p.is_manual_locked() \
			and args.size() == 7 and args[0] is Vector3 and args[1] is int and args[2] is bool \
			and args[3] is int and args[4] is int and args[5] is Array and args[6] is Array:
		var s = p.get("_search")
		if is_instance_valid(s) and s.active and s.view_session == args[1] \
				and is_instance_valid(s.host) and not s.host is StoreFixture \
				and s.host.global_position.distance_to(args[0]) < 0.8 \
				and p.global_position.distance_to(s.host.global_position) <= 3.0:
			var inv := p.get_inventory()
			reason = s.transfer(inv, args[2], args[3], args[4], args[5], args[6])
			if reason.is_empty():
				_sync_search_transfer_pack(id, inv)
	_cli_shop_done.rpc_id(id, req, {"ok": reason.is_empty(), "reason": reason}, 0)


func _sync_search_transfer_pack(id: int, inv: InventoryComponent) -> void:
	var rows := _inv_rows(inv)
	var quick := STARTING_KIT.quick_ids(inv)
	_pack_last[id] = str(rows) + "|" + str(quick)
	_cli_pack.rpc_id(id, rows, quick)


## BUG-224 ｜ 权威侧领取结算：按点位名定位本地 source，校验距离 / 状态后
## 调 source.authoritative_claim() 扣库存入包（C4）。回执只发给请求者，
## 领取状态另由 note_event 广播给所有端，供地图蓝叉与 UI 同源刷新。
func _srv_supply_claim(id: int, req: int, args: Array) -> void:
	var p := _avatars.get(id) as Player
	var inv: InventoryComponent = null
	if p != null:
		inv = p.get_node_or_null("InventoryComponent") as InventoryComponent
	var res := {"ok": false, "reason": "no_source", "supply_claim": true}
	if p != null and inv != null and args.size() >= 3:
		var nm := str(args[0])
		var item_id := str(args[1])
		var count := int(args[2])
		var src := _find_signal_source(nm)
		if src != null and src.has_method("authoritative_claim"):
			if bool(src.call("can_interact", p)):
				var out: Variant = src.call("authoritative_claim", p, item_id, count)
				if out is Dictionary:
					res = (out as Dictionary).duplicate()
					res["supply_claim"] = true
			else:
				res = {"ok": false, "reason": "out_of_reach", "supply_claim": true}
	_cli_shop_done.rpc_id(id, req, res, inv.money if inv != null else 0)
	if bool(res.get("ok", false)):
		var nm2 := str(res.get("source", ""))
		if nm2 != "":
			var src2 := _find_signal_source(nm2)
			var at := Vector3.ZERO
			var s3 := src2 as Node3D
			if s3 != null:
				at = s3.global_position
			note_event(SUPPLY_CLAIM_EVENT, [nm2, bool(res.get("claimed", false)),
				int(res.get("left", 0)), at.x, at.z])


## 按节点名定位补给点（signal_source 组，map_ui.gd 也用 name 作 marker id）。
## 弱类型遍历，不 preload signal_source.gd，导出包不依赖全局类缓存（C1）。
func _find_signal_source(nm: String) -> Node:
	for s in get_tree().get_nodes_in_group("signal_source"):
		if is_instance_valid(s) and str(s.name) == nm:
			return s
	return null


## 背包格顺序由服务器确认，沿用可靠的意图通道与背包快照。
func _srv_pack_move(sender: int, req: int, args: Array) -> void:
	var p := avatar(sender)
	var inv := p.get_inventory() if is_instance_valid(p) else null
	var pack := inv.backpack if inv != null else null
	var result := {"ok": false, "pack_move": true, "reason": "背包不可用"}
	if pack != null and not _reject_downed_sender(sender, "pack_move") and args.size() == 4 \
			and args[0] is int and args[1] is int and args[2] is Array and args[3] is Array:
		var from: int = args[0]
		var to: int = args[1]
		if from >= 0 and from < pack.cells.size() and to >= 0 and to < pack.cells.size():
			if pack.anchor_of(from) != from or pack.move_stamp(from) != args[2] \
					or pack.move_stamp(to) != args[3]:
				result["reason"] = "物品已变化，请重新拖动"
			else:
				result["ok"] = inv.move_cell(from, to)
				result["reason"] = "" if result["ok"] else "放不下：目标位置没有足够空间"
	if inv != null:
		_cli_pack.rpc_id(sender, _inv_rows(inv), STARTING_KIT.quick_ids(inv))
	_cli_shop_done.rpc_id(sender, req, result, 0)


@rpc("any_peer", "call_remote", "reliable")
func _srv_shop(req: int, op: String, args: Array) -> void:
	if role == NetDefs.Role.CLIENT:
		return
	var id := multiplayer.get_remote_sender_id()
	if op == "pack_move":
		if NetDefs.simulates(role):
			_srv_pack_move(id, req, args)
		return
	if op == "search_transfer":
		if NetDefs.simulates(role):
			_srv_search_transfer(id, req, args)
		return
	if op in ["fixture_open", "fixture_take", "fixture_close", "fixture_transfer"]:
		var p := avatar(id)
		var result := StoreWire.transact(p, op, args)
		if op == "fixture_transfer" and bool(result.ok):
			_sync_search_transfer_pack(id, p.get_inventory())
		_cli_shop_done.rpc_id(id,req,result,0)
		return
	if _reject_downed_sender(id, "shop"):
		var downed_res := {"ok": false, "reason": "downed"}
		# BUG-224：领取的倒地拒绝也要带标记，否则面板收不到回执会一直停在「领取中…」。
		if op == "supply_claim":
			downed_res["supply_claim"] = true
		_cli_shop_done.rpc_id(id, req, downed_res, 0)
		return
	# BUG.59：搜刮拿取与商店结算共用通道，但不依赖 ShopService，也不触发
	# shop_result —— 否则玩家拿个箱子会收到「购买失败」。
	if op == "search_take":
		_srv_search_take(id, req, args)
		return
	if op == "search_close":
		_srv_search_close(id, req)
		return
	# BUG-224：领取与搜刮共用通道、同样不依赖 ShopService、不触发 shop_result。
	if op == "supply_claim":
		_srv_supply_claim(id, req, args)
		return
	var p := _avatars.get(id) as Player
	var inv := p.get_node_or_null("InventoryComponent") as InventoryComponent \
		if p != null else null
	var svc := ShopService.of(get_tree())
	var res := {}
	print("[net] 商店请求 id=%d op=%s args=%s" % [id, op, str(args)])
	if svc == null or inv == null:
		res = {"ok": false, "reason": "no_service"}
	else:
		match op:
			"catalog":
				var catalog := svc.export_authoritative_catalog()
				res = {"ok": true, "catalog": catalog, "reason": ""}
			"buy":
				var type_id := int(args[3]) if args.size() > 3 else 0
				var expect_sig := str(args[4]) if args.size() > 4 else ""
				res = PURCHASE_GATEWAY.shop_buy(get_tree(), int(args[0]), str(args[1]),
					maxi(int(args[2]), 1), type_id, expect_sig, inv)
			"sell":
				var shop := ShopRegistry.by_path_id(int(args[0]))
				res = svc.sell(shop, inv, int(args[1]), int(args[2])) \
					if shop != null else {"ok": false, "reason": "no_shop"}
			"repair":
				res = {"ok": svc.repair(inv, int(args[0]))}
			"repair_eq":
				res = {"ok": svc.repair_equipment(inv, int(args[0]))}
			# VEH.4：提车和买道具走同一个收口 —— 权威侧扣钱、权威侧刷车，
			# 客户端一台都不刷（否则两个人各刷一台）。
			"vehicle_buy":
				var vsvc := VehicleShopService.of(get_tree())
				if vsvc == null:
					res = {"ok": false, "bought": 0, "price": 0, "reason": "no_service"}
				else:
					# args = [载具 id, 商店 path_id（0 = 老车库）]；价格只认
					# 权威侧的货架表，客户端不能自己报一个更低的数。
					var vid := str(args[0])
					var shop_path := int(args[1]) if args.size() > 1 else 0
					var expect_vsig := str(args[2]) if args.size() > 2 else ""
					res = PURCHASE_GATEWAY.vehicle_buy(get_tree(), shop_path, vid,
						p, expect_vsig)
					# BUG.27：成交立即把第一份权威弹药快照推给所有已连接客户端；
					# 晚加入 / 重连补发走 _send_vehicle_roster_to 后的 pending 列。
					if bool(res.get("ok", false)) and vsvc.has_method("last_bought_name"):
						var bought_nm := str(vsvc.call("last_bought_name"))
						if bought_nm != "":
							for peer_id in multiplayer.get_peers():
								_push_vehicle_snapshot_to(int(peer_id), bought_nm)
			_:
				res = {"ok": false, "reason": "bad_op"}
	var log_res: Variant = res
	if res.has("catalog"):
		log_res = {"ok": true, "catalog_sig": str(
			(res.get("catalog", {}) as Dictionary).get("sig", "")),
			"shops": ((res.get("catalog", {}) as Dictionary).get("shops", {})
				as Dictionary).size()}
	print("[net] 商店结算 id=%d → %s（余额 %d）" % [id, str(log_res),
		0 if inv == null else inv.money])
	_cli_shop_done.rpc_id(id, req, res, inv.money if inv != null else 0)


@rpc("authority", "call_remote", "reliable")
func _cli_shop_done(req: int, res: Dictionary, money: int) -> void:
	var pending: Dictionary = _shop_pending.get(req, {}) as Dictionary
	_shop_pending.erase(req)
	if pending.get("op", "") == "pack_move":
		if not bool(res.get("ok", false)):
			var me := local_player()
			if me != null and me.get_inventory() != null:
				me.get_inventory().notice.emit(str(res.get("reason", "服务器未完成背包移动")))
		return
	if pending.get("op", "") == "search_transfer":
		if not bool(res.get("ok", false)):
			var me := local_player()
			var s = me.get("_search") if is_instance_valid(me) else null
			var args: Array = pending["args"]
			if args.size() == 7 and is_instance_valid(s) and s.view_session == args[1] \
					and is_instance_valid(s.host) and s.host.global_position.distance_to(args[0]) < 0.8:
				me.get_inventory().notice.emit(str(res.get("reason", "未能移动物品")))
		return
	# BUG.59：搜刮拿取的权威回执走这里收口，不进 shop_result，避免商店 UI
	# 弹「购买失败」。成功时客户端已做过预表现，失败要给出可读原因。
	if bool(res.get("fixture_action", false)):
		var me := local_player()
		if not bool(res.ok) and me != null:
			var active = me.get("_search")
			if int(res.token) == 0 or (active != null and active.host is StoreFixture and active.host.fixture_id == res.id and active.host.session == res.token):
				me.get_inventory().notice.emit(str(res.reason))
		return
	if bool(res.get("search_take", false)):
		if not bool(res.get("ok", false)) and InventoryPanel.current != null:
			InventoryPanel.current.on_search_take_rejected(str(res.get("reason", "")))
		return
	# BUG-224：领取回执单独收口，不进 shop_result（避免弹「购买失败」）。
	if bool(res.get("supply_claim", false)):
		supply_claim_result.emit(req, res)
		return
	# BUG.40：目录请求与普通结算共用这条既有回执通道。目录只进本地镜像，
	# 不触发交易提示；购买请求仍走 shop_result。
	if res.has("catalog"):
		var svc := ShopService.of(get_tree())
		if svc != null:
			svc.apply_authoritative_catalog(res.get("catalog", {}) as Dictionary)
			shop_catalog_version += 1
			shop_catalog_ready.emit(svc.authoritative_sig, svc.authoritative_rows.size())
		return
	if str(pending.get("op", "")) == "catalog":
		# 旧服务端不认识 catalog 意图：给 UI 一个明确的目录同步失败信号，
		# 不让商店永远停在“同步中”，也不把它伪装成购买失败。
		print("[shop] 商品目录同步失败：服务器未返回目录（reason=%s）" % [
			str(res.get("reason", ""))])
		shop_catalog_ready.emit("", 0)
		return
	shop_result.emit(req, res, money)
	# NET-13：余额主机权威广播 —— 回执顺手把请求者本地钱包对齐服务器。
	var p := local_player()
	if p != null:
		Wallet.set_balance(p.net_id, money)


# ---------------------------------------------------------------- 后勤 v2 账本（NET-16）

## 客户端发一笔后勤意图：返回 pending 占位，真实结果走 `logi_result`。
## 权威侧返回 null，调用方继续走本地那本账（单机 / 主机零改动）。
func request_logi(op_name: String, args: Array) -> Variant:
	if NetDefs.simulates(role) or multiplayer.multiplayer_peer == null:
		return null
	_logi_req_seq += 1
	_srv_logi.rpc_id(1, _logi_req_seq, op_name, args)
	return {"pending": true, "req": _logi_req_seq}


## 服务器：把意图翻译成账本调用。背包类操作一律在**服务器替身的背包**上做，
## 客户端那份背包只用来显示。
@rpc("any_peer", "call_remote", "reliable")
func _srv_logi(req: int, op_name: String, args: Array) -> void:
	if role == NetDefs.Role.CLIENT:
		return
	var id := multiplayer.get_remote_sender_id()
	if _reject_downed_sender(id, "logi"):
		_cli_logi_done.rpc_id(id, req, {"ok": false, "reason": "downed"}, {}, [])
		return
	var p := avatar(id)
	var svc := LogiServiceV2.of(get_tree())
	if p == null or svc == null:
		_cli_logi_done.rpc_id(id, req, {"ok": false, "reason": "no_service"}, {}, [])
		return
	var inv := p.get_node_or_null("InventoryComponent") as InventoryComponent
	var res := _run_logi_op(svc, op_name, args, inv, str(p.name))
	var site := str(res.get("site", ""))
	var image := svc.net_site_image(site) if site != "" else {}
	_cli_logi_done.rpc_id(id, req, res, image, _inv_rows(inv))
	# 这笔账别人也要马上看到，不用等 1 Hz 差异包
	if site != "" and multiplayer.get_peers().size() > 1:
		_count_bytes([image])
		for peer_id in _admitted_peer_ids():
			if peer_id != id:
				_cli_logi_state.rpc_id(peer_id, image)


## 服务器：意图 → 账本。`who` 用服务器替身的节点名，和客户端
## `str(_player.name)` 是同一个字符串（`Player_<net_id>`），个人单才对得上。
func _run_logi_op(svc: LogiServiceV2, op_name: String, args: Array,
		inv: InventoryComponent, who: String) -> Dictionary:
	# BUG.40：后勤意图也走统一交易入口；权威守卫仍在 LogiServiceV2 内部。
	return PURCHASE_GATEWAY.logi_settle(svc, op_name, args, inv, who)


@rpc("authority", "call_remote", "reliable")
func _cli_logi_done(req: int, res: Dictionary, image: Dictionary, pack: Array) -> void:
	_apply_logi(image)
	var p := local_player()
	_apply_pack_rows(p, pack, true,
		[] if p == null else STARTING_KIT.quick_ids(
			p.get_node_or_null("InventoryComponent") as InventoryComponent))
	logi_result.emit(req, res)


## 1 Hz 差异包 / 意图回执共用：把站点与订单镜像落到本地账本。
@rpc("authority", "call_remote", "reliable")
func _cli_logi_state(image: Dictionary) -> void:
	_apply_logi(image)


func _apply_logi(image: Dictionary) -> void:
	if image.is_empty():
		return
	var svc := LogiServiceV2.of(get_tree())
	if svc != null:
		svc.net_apply(image)


## 服务器：1 Hz 把变过的站点 / 订单发下去。没变化就一个包都不发。
func _broadcast_logi() -> void:
	if multiplayer.multiplayer_peer == null or multiplayer.get_peers().is_empty():
		return
	if Time.get_ticks_msec() < _peer_grace_until:
		return
	var svc := LogiServiceV2.of(get_tree())
	if svc == null:
		return
	var img := svc.net_image(_logi_sig)
	_logi_sig = img.get("sig", {})
	var sites: Dictionary = img.get("sites", {})
	var orders: Dictionary = img.get("orders", {})
	if sites.is_empty() and orders.is_empty():
		return
	var payload := {
		"sites": sites, "orders": orders,
		"next": img.get("next", 0), "clock": img.get("clock", 0.0),
	}
	if _netstat:
		print("[netstat] logi %d B（sites=%d orders=%d）" % [
			var_to_bytes([payload]).size(), sites.size(), orders.size()])
	_count_bytes([payload])
	var targets := _live_avatar_ids()
	for peer_id in targets:
		_cli_logi_state.rpc_id(int(peer_id), payload)


## 服务器：背包增量（5 Hz）。客户端原来根本没有背包同步 —— 捡东西、商店入包、
## 后勤存取都只落在服务器替身上，面板的「背包 ↔ 站点」自然是空的。
##
## 这里**比对**上一次发出去的行，而不是听 `changed` 信号：`VehicleItems.add_to`
## 这类直接改 `cells` 的老路径根本不发信号，听信号会漏。
func _flush_packs() -> void:
	if multiplayer.multiplayer_peer == null:
		return
	# SYS.12：发放事务尚未落地时不能把死亡瞬间的空背包增量抢先送到客户端；
	# `_cli_respawn_kit` 会把完整账本与同一 tx 一起可靠下发。
	if not _respawn_kit_pending.is_empty():
		return
	var mine := multiplayer.get_unique_id()
	for raw in _avatars.keys():
		var id := int(raw)
		# 主机自己的替身没有"发给自己"的必要（rpc_id(1) 会打空）
		if id == mine:
			continue
		var p := avatar(id)
		if p == null:
			continue
		var rows := _inv_rows(p.get_node_or_null("InventoryComponent") as InventoryComponent)
		var inv := p.get_node_or_null("InventoryComponent") as InventoryComponent
		var quick := STARTING_KIT.quick_ids(inv)
		var sig := str(rows) + "|" + str(quick)
		if sig == str(_pack_last.get(id, "")):
			continue
		_pack_last[id] = sig
		_cli_pack.rpc_id(id, rows, quick)


## BUG.38：装备 / 当前枪号按替身变化广播。5 Hz 与背包同频，没变化不发。
func _flush_worn() -> void:
	if multiplayer.multiplayer_peer == null:
		return
	if Time.get_ticks_msec() < _peer_grace_until:
		return
	if not _respawn_kit_pending.is_empty():
		return
	var payload: Array = []
	for raw in _avatars.keys():
		var id := int(raw)
		var p := _avatars[raw] as Player
		if p == null or not is_instance_valid(p):
			continue
		var inv := p.get_node_or_null("InventoryComponent") as InventoryComponent
		var rows := _equip_rows(inv)
		var active := _active_weapon_slot(p)
		# 切枪只靠 20 Hz 状态包回传生效槽；这一包只在装备行变化时发。
		var sig := str(rows)
		if sig == str(_worn_last.get(id, "")):
			continue
		_worn_last[id] = sig
		payload.append([id, rows, active])
	if not payload.is_empty():
		for peer_id in _admitted_peer_ids():
			_cli_worn.rpc_id(peer_id, payload)


@rpc("authority", "call_remote", "reliable")
func _cli_pack(rows: Array, quick: Array = []) -> void:
	var p := local_player()
	if p == null and not (NetSession.restore_snapshot as Dictionary).is_empty():
		# 重连恢复包跟着 `_cli_restore` 走；旧进程的替身还没释放时不顶替它。
		return
	if p == null and role == NetDefs.Role.CLIENT and NetSession.local_id > 0 \
			and not rows.is_empty():
		_pending_client_pack = {"rows": rows.duplicate(true), "quick": quick.duplicate(true)}
		print("[starting-kit] queued pack rows=%d net_id=%d" % [
			rows.size(), NetSession.local_id])
		return
	_apply_pack_rows(p, rows, true, quick)


## BUG.38：装备槽 + 生效武器槽同源下发。背包行管物品，这一包管「身上穿什么、
## 手里拿哪把」；客户端按整份快照重建，不会保留本地默认三件套。
@rpc("authority", "call_remote", "reliable")
func _cli_worn(payload: Array) -> void:
	var mine: Player = null
	var snapshot_join := false
	if role == NetDefs.Role.CLIENT:
		mine = local_player()
		snapshot_join = not (NetSession.restore_snapshot as Dictionary).is_empty()
	for entry in payload:
		if not (entry is Array):
			continue
		var e := entry as Array
		if e.size() < 3:
			continue
		var p := _avatars.get(int(e[0])) as Player
		if role == NetDefs.Role.CLIENT and not snapshot_join \
				and int(e[0]) == _local_id \
				and (p == null or not is_instance_valid(p)):
			p = mine
		if role == NetDefs.Role.CLIENT and not snapshot_join \
				and int(e[0]) == NetSession.local_id \
				and (p == null or not is_instance_valid(p)):
			_pending_client_worn = {"rows": (e[1] as Array).duplicate(true),
				"active": int(e[2])}
			print("[starting-kit] queued worn rows=%d net_id=%d" % [
				(e[1] as Array).size(), NetSession.local_id])
			continue
		_apply_worn_rows(p, e[1] as Array, int(e[2]))


## 按格覆盖本地背包：服务器发过来的是**位置齐全**的数组（空格子为 null）。
func _apply_pack_rows(p: Player, rows: Array, rebind_quick := true,
		quick: Array = []) -> void:
	if p == null or rows.is_empty():
		return
	var inv := p.get_node_or_null("InventoryComponent") as InventoryComponent
	if inv == null or inv.backpack == null:
		return
	# BUG.39：与装备行同一套空账本守卫，避免 10 格空行把 33 格 / 15 栈镜像抹平。
	if _blank_authority_guard(p, rows, "pack"):
		return
	var cells := inv.backpack.cells
	var rotated: Dictionary = {}
	var locked: Array[int] = []
	if rows.size() > cells.size():
		# BUG.39：容量必须由装备槽先建立；走到这里说明有人又把顺序写反了。
		# 不静默截断，留一行可检索的取证日志给联机回归抓。
		print("[bug39] pack_rows_truncated rows=%d cells=%d net_id=%d" % [
			rows.size(), cells.size(), p.net_id])
	for i in rows.size():
		if i >= cells.size():
			break
		var row: Variant = rows[i]
		if row == null:
			cells[i] = null
			continue
		var r := row as Array
		if r.size() < 4:
			continue
		var d := ItemRegistry.item_by_id(str(r[0]))
		if d == null:
			d = VEHICLE_ITEMS_X.by_id(str(r[0]))
		if d == null:
			cells[i] = null
			continue
		var s := ItemStack.new(d, maxi(int(r[1]), 1))
		s.durability = float(r[2])
		s.generation = int(r[3])
		_restore_gun_fields(s, r, 6)
		cells[i] = s
		# 旧客户端 / 旧快照只有前四项，缺省按未旋转、未锁定处理。
		if r.size() >= 5 and bool(r[4]):
			rotated[i] = true
		if r.size() >= 6 and bool(r[5]):
			locked.append(i)
	# 权威快照是整本账：行数少于本地容量时，多出来的旧格必须清掉，
	# 否则客户端容量曾偏大时会留下幽灵物品。
	for i in range(rows.size(), cells.size()):
		cells[i] = null
	inv.backpack.rotated = rotated
	inv.backpack.locked = locked
	inv.backpack.changed.emit()
	if rebind_quick:
		STARTING_KIT.apply_quick_ids(inv, quick)


# ---------------------------------------------------------------- 世界摘要（NET-11 / NET-12）

## 权威侧：NetSync 每 5 s 采样一次世界摘要，从这里下发。
func note_digest(d: Array) -> void:
	if not NetDefs.simulates(role) or multiplayer.multiplayer_peer == null:
		return
	if Time.get_ticks_msec() < _peer_grace_until:
		return
	var targets := _live_avatar_ids()
	if targets.is_empty():
		return
	_count_bytes([d])
	for peer_id in targets:
		_cli_digest.rpc_id(int(peer_id), d)


@rpc("authority", "call_remote", "unreliable_ordered")
func _cli_digest(d: Array) -> void:
	var s := get_node_or_null("NetSync") as NetSync
	if s != null:
		s.apply_digest(d)


## BUG.44 ｜ 核心入后备箱**刻意不新增 RPC**：Godot 会对 `Main/NetService` 的
## RPC 方法表做校验和，多一个方法就与旧服务器 mismatch，混版时整条节点 RPC
## 失效（与 BUG.50 的席位补发同一条约束）。核心的放入 / 取出意图复用
## `_srv_vehicle_transfer` 的 `index == CORE_TRUNK_INDEX` 哨兵分支，结果随
## V-07 快照的额外字段回传，RPC 名字与签名逐字不变。
