class_name NetDefs
extends RefCounted
## 联机常量表：角色、按键位、同步频率、通道名字、AI 种类表。
##
## 单独成一个文件而不是塞进 `net_service.gd`，是因为 `player.gd` / `vehicle.gd` /
## `rust_unit.gd` 都要读里面的按键位与组名，而它们不该反向依赖服务本体。

## 进程角色。
## · OFFLINE：不开 ENet，权威模拟就在本进程里跑（等于现状单机，零行为变化）；
## · LISTEN：内嵌服务器 —— 本进程既跑权威逻辑又有一个本地玩家，同时开放端口等人连；
## · SERVER：专用服务器，headless，没有本地玩家，只有远端替身；
## · CLIENT：纯客户端，逻辑只跑表现，权威状态全靠服务器下发。
enum Role { OFFLINE, LISTEN, SERVER, CLIENT }

## 玩家替身在网络里的三种身份（写在 `Player.net_role` 上）。
## · LOCAL：本机操作的那个（读真实 Input）；
## · PROXY：服务器上的远端替身（吃网络输入，产出**权威**结果，同样跑完整逻辑）；
## · PUPPET：客户端上的别人的替身（只插值表现，不跑任何权威逻辑）。
enum Avatar { LOCAL, PROXY, PUPPET }

const DEFAULT_PORT := 7777
## 每队人数（12 人 = 蓝 6 + 橙 6）
const TEAM_SIZE := 6
const TEAM_BLUE := "ally"
const TEAM_ORANGE := "enemy"

## 权威状态下发频率（Hz）。物理仍是引擎默认 60 Hz，这里只是"往外发"的频率。
## 30 Hz：20 Hz 时 puppet 每 50 ms 才收一帧，加上插值缓冲就是肉眼可见的拖尾；
## 实测服务端上行只有 ~15 KB/s，留了足够余量。
const STATE_HZ := 30.0
## 锈潮批量位姿下发频率（Hz）
const AI_HZ := 20.0
## 只发这个半径内的锈潮单位给某个客户端（视野裁剪）
const AI_VIEW_RADIUS := 120.0
## 载具状态下发（Hz）
const VEHICLE_HZ := 30.0
## 锈雾状态下发（Hz）。雾只有 0.8 m/s，2 Hz 的纠正足够，
## 客户端在包之间按权威速度自行推进（确定性积分，不会跑偏）。
const FOG_HZ := 2.0
## 导线草累积网格下发周期（秒）。它改变脚速 / 车速乘区，
## 客户端预测要用同一份，否则会在长满草的地面上被服务器反复拉回。
const WIRE_SYNC_INTERVAL := 10.0

## 客户端预测校正阈值（米）：小于 SOFT 不校正，SOFT~HARD 之间平滑拉近，大于 HARD 直接吸附
const CORRECT_SOFT := 0.05
const CORRECT_HARD := 0.75

# ---------------------------------------------------------------- NET v1（NET-01～24）
## 协议版本：握手时两端各报一次，不一致直接拒绝（NET-04）。改协议时 +1。
## v3：增加 C 收枪输入位；旧客户端不得将它误读为其他动作。
## v4：锈雾 / 导线草改为服务器权威下发（_cli_fog / _cli_wire），
##     玩家插值改为快照插值；旧客户端收不到这两个新通道，必须强制更新。
## v5：输入包带上客户端相机偏航 —— 服务器替身没有相机，缺这一项会按 yaw=0 解算，
##     与客户端预测差一个机位角度（WASD 方向偏 + 每帧被拉回）。
## v6：服务器 GM 控制口（HTTP）+ 客户端自身向 GM 指令（自增序号回执）；
##     世界摘要补上权威相位，GM 强制昼夜时客户端不再按时钟猜。
## v7：客户端命中请求（PvP 以客户端看到的命中为准，服务器做范围 / 阵营 / 视线校验）。
## v8：射击轨迹广播（远端玩家也能看到弹道）与服务器伤害回执（飘字用真实 final_damage）。
## v9：远端射击事件带武器伤害，服务器对可破坏墙 / 锈蚀设施 / AI 做射线结算，
##     并把被破坏墙体的 HP/消失状态同步给所有客户端。
## v10：选队改成"面板优先 + 迟到选择可换队"（`_cli_team` 新通道）；
##      关卡建筑件（墙 / 木板 / 路障 / 集装箱壁 / 围栏）按网格名兜底成可破坏。
## v11：兜底名单反转为"除地形外全部可破坏"（罐体 / 管道 / 棚板 / 车 / 栏杆等）；
##      协议位兼作上线验证标记。
## 新增 RPC 会改变 Godot 的 RPC 校验和，必须强制两端同版本，旧客户端在握手阶段被拒。
## 载具侧输入位（与 v8 同批）：BTN_TEAMLOGI 23 / BTN_CORE 24 / BTN_MEDEVAC 25 /
##     BTN_HITCH 26。旧客户端没有这些动作的映射，收到带这些位的按键包只会忽略，
##     不会误读成别的动作；新增 RPC 仍须两端同版本，握手强校验保留。
## v12：合入载具线（车库购买 RPC），RPC 校验和变化，两端必须同版。
## v13：后勤 v2 账本镜像 + 玩家背包增量（NET-16），两端必须同版。
## v14：世界目标（主城核心 / 能源设施 / 防御设备）权威血量下发（NET-25）；
##      新增 `_cli_world_hp` RPC，两端必须同版。
## v15：贴脸射击命中修复（枪口在核心 / 墙体碰撞体内部时射线仍结算）；
##      入场后补发世界目标全量血量。两端必须同版才能保证客户端反馈也一致。
## v16：主城核心 / 建筑坐标统一到 world 分区布局。客户端不摆 RustField 时
##      ZoneMap 会退回 level34，主城与服务器差 500/320 m；现在两端在摆核心前
##      都显式加载同一张 world 布局。两端必须同版。
## v17：20261109 地图 / 雨点 / 亮度修复后，NetService 的 RPC 方法集与
##      20261105 服务端不一致（_cli_vehicles 等），旧服务端会让新客户端
##      握手成功但所有 _cli_* 包校验失败，表现是有 roster、无替身、卡在
##      “入场中”。协议位升到 17，强制服务端与客户端同版。
## v18：F-33 玩家分部位命中盒上线后，权威 PvP 视线校验、远端弹道和世界伤害
##      都要排除射手自己的部位盒；服务器与客户端必须同版，旧客户端会被拒绝。
## v19：BUG.19 会话 / 房间边界；新增 RPC（hello/welcome 带房间 ID）与摘要房间字段，
##      旧客户端在握手阶段拒绝，避免旧局重连令牌与掉线快照串进同进程新建的房间。
## v20：BUG.24 / BUG.34 药品服务器权威结算、GM 敌情图标专用下发；新增可靠 RPC
##     与权限回执，旧客户端在握手阶段拒绝，避免药品账本和敌情权限两侧不一致。
## v21：BUG.30R 后备箱装卸意图与带序号的 V-07 权威快照，旧客户端会被拒绝，
##      避免纯客户端本地装卸与服务器账本互相回退。同版 BUG.23：载具位姿包
##      追加座位序号，VEHICLE_EVENT 扩成 [载具名, 动作, net_id, 序号, 座位表]，
##      快照不再携带席位。
## v22：BUG.24R 药品 / 食物 / 维修统一为按物品 ID 的权威结算意图，背包可靠
##      通道带快捷栏 ID，旧客户端会在握手阶段被拒，避免两套账本混跑。
## v23：BUG.37 载具位姿包追加权威 yaw（弧度）与世界系水平速度向量 (m/s)，
##      客户端不按移动方向反推机头、不按机头外推侧飞 / 倒飞位移。
## v24：BUG-248R 完整敌人名册 + 蜂群逐只权威位姿/血量，不再只传随机槽位的簇脑。
## 旧客户端看不到补簇或无法对应个体，必须更新后才能入局。
## v25：握手匹配对局地图，防止不同地形的客户端加入同一局。
const PROTOCOL_VERSION := 25
## 后勤 v2 账本差异包频率（NET-16）。生产 / 基地消耗这类自推进状态靠它补；
## 意图回执会立即带一次受影响站点，不等这个周期。
const LOGI_HZ := 1.0
## 玩家背包增量频率（NET-16 / 商店入包 / 捡拾）：权威侧 0.2 s 合并一次。
const PACK_HZ := 5.0
## 断线重连窗口（秒，NET-10）：窗口内重连按掉线快照恢复，窗口外按死亡掉落结算。
const RECONNECT_WINDOW := 60.0
## 服务器给离线玩家留快照的时长（秒），与重连窗口同长。
const LEFT_TTL := 60.0
## 应用层 ping 周期（秒）。ENet 层的"5 s × 3 判超时"由引擎心跳兜底，
## 这里只负责把 RTT 量出来给 HUD 显示（NET-20 / NET-22）。
const PING_INTERVAL := 2.0
## puppet 插值缓冲（秒，NET-06）：状态包到达后先压一小段再消费。
## 100 ms 会直接变成手感上的延迟（30 Hz 下发本身只隔 33 ms），
## 压到 50 ms 仍能吸掉抖动；丢包时由外推兜底。
const INTERP_DELAY := 0.07
## 插值缓冲吃空后的最大外推时长（秒）：按最后一包的速度继续走一小段，
## 追上来的权威包再把它拉回去，比原地停顿自然得多。
const MAX_EXTRAPOLATE := 0.18
## 拾取所有者锁（毫秒，NET-14）：权威侧受理某人的拾取请求后，
## 200 ms 内同一落点只认他一个人，防双开同帧抢拾各拿一半。
const PICKUP_LOCK_MS := 200
## 聊天单条最大长度（NET-21）。
const CHAT_MAX := 120
## 最小屏蔽词表（NET-21）。命中就整条吞掉，v1 不做打码。
const BAN_WORDS: Array[String] = ["傻逼", "他妈的", "cnm", "nmsl"]
## 世界事件种类（NET-07 / NET-18）：可靠 RPC + 自增序号，客户端按序号去重。
enum WorldEvent {
	CHAT,          ## args: [from_id, from_name, text]
	PING_MARK,     ## args: [from_id, pos, tag]  tag: 0 集合 / 1 敌情 / 2 物资 / 3 危险 / 4 支援
	CORE_CARRIED,  ## args: [carrier_node_name]
	CORE_DROPPED,  ## args: [pos]
	CORE_DESTROYED,## args: [pos, state, holder_name, mirror_pos]（与 rust_core.gd / net_sync.gd 实际一致）
	RAID_RESOLVED, ## args: [winner, stats]
	STORM_WARN,    ## args: [stage]
	## args: [vehicle_name, verb, net_id, seat_seq, seats]
	## verb: 0 登车 / 1 换座 / 2 下车；seat_seq 服务器单调递增，seats 为整张座位表。
	VEHICLE_EVENT,
	REVIVE,        ## args: [rescuer_id, victim_id, mode]  mode: 0 空手 / 1 除颤仪
	## BUG.56 ｜ args: [round_index, round_seed, reason]。
	## 刻意走既有事件通道而不新增 RPC：Godot 的节点方法表校验和一旦两端不一致，
	## 整条 NetService/NetSession RPC 会全部失效（实机已复现）。
	NEW_ROUND,
	## BUG.62 r2（附 A）｜ 权威卸货结果回执，args: [net_id, ok:int, units:int, gold:int]。
	## 复用 note_event / _cli_events 既有事件通道，不新增 @rpc（C3）；纯客户端按
	## args[0]==本机 net_id 过滤后给 HUD 文案，权威侧本进程由即时 notice 覆盖。
	UNLOAD_DONE,
}
## 快捷 ping 的文案（NET-21），下标即 PING_MARK 的 tag。
const PING_TAGS: Array[String] = ["集合!", "发现敌人!", "这里有物资!", "危险!", "需要支援!"]

## 组名：本地操作的那个玩家（AI 索敌 / UI / 遮挡都认它）
const GROUP_LOCAL := "player"
## 组名：场上所有玩家替身（含本地）
const GROUP_AVATAR := "net_player"
## 组名：NetService 自己（给 `of()` 用，和 SignalService 一个路子）
const GROUP_SERVICE := "net_service"

# ---------------------------------------------------------------- 按键位
## 一个 int 打包一帧的全部按键，边沿（just_pressed）由"这一帧 & ~上一帧"算出来，
## 所以网络上只传"按住"，服务器 / puppet 各自就能还原出"刚按下"。
const BTN_FIRE := 1 << 0
const BTN_ADS := 1 << 1
const BTN_RELOAD := 1 << 2
const BTN_WPN1 := 1 << 3
const BTN_WPN2 := 1 << 4
const BTN_WPN3 := 1 << 5
const BTN_AMMO := 1 << 6
const BTN_MODE := 1 << 7
const BTN_INTERACT := 1 << 8
const BTN_QUICK1 := 1 << 9
const BTN_QUICK2 := 1 << 10
const BTN_QUICK3 := 1 << 11
const BTN_QUICK4 := 1 << 12
const BTN_DODGE := 1 << 13
const BTN_SPRINT := 1 << 14
const BTN_DRAG := 1 << 15
## 载具那几个键也打包进同一帧按键位：上下车 / 换座 / 后备箱 / 补给 / 车内维修都要由
## 服务器重放（它们会改世界），所以必须走和开火同一条上传通道，不能留在 `Input` 里。
const BTN_VEHICLE := 1 << 16
const BTN_SEAT := 1 << 17
const BTN_TRUNK := 1 << 18
const BTN_SUPPLY := 1 << 19
## 除颤仪救助（X）。和交互 / 快捷栏一样只在权威侧重放，木偶不自己扣物。
const BTN_AED := 1 << 20
const BTN_HOLSTER := 1 << 21
## V-22 工程师席车内维修（V 键）。会吃维修包、改部件血量，同样只许服务器跑。
## 位 20 已由除颤仪占用（master 侧），维修顺延到 22 —— 位值进协议，不能两边各占 20。
const BTN_REPAIR := 1 << 22
## 队伍物资面板（L）。纯本地 UI，不上传、不改世界；但本地玩家在联机下也走
## `PlayerNetInput`，不登记就永远读不到这一下按键（`just()` 只认 ACTION_BITS）。
const BTN_TEAMLOGI := 1 << 23
## V-55 ｜ 核心挂载（H）：背着核心靠近停稳的车挂上去 / 卸下来
const BTN_CORE := 1 << 24
## V-58 ｜ 伤员装载（J）：把 2 m 内的倒地队友装上接地的直升机 / 卸下来
const BTN_MEDEVAC := 1 << 25
## V-39 ｜ 拖挂（K）：开着车对 10 m 内的瘫车 / 残骸挂绞盘，再按一次解挂
const BTN_HITCH := 1 << 26
## V-63 ｜ 直升机升降（空格 / C）。这是持续输入，和 move 一样走同一条上传通道：
## 飞行解算只在权威侧跑，服务器上的驾驶员替身必须收到客户端的拉杆状态，
## 否则飞行层会去读服务器本机的 Input，客户端按什么键都传不上去。
const BTN_HELI_UP := 1 << 27
const BTN_HELI_DOWN := 1 << 28
## BUG.58 ｜ 倒地期间唯一放行的输入位：长按「主动死亡」意图。
## 只走既有 `_srv_input` 通道，不新增 RPC（RPC 方法表校验和必须保持不动）；
## 旧客户端 / 旧服务器不认识这一位时等价于全零，混版不会越权。
const BTN_GIVE_UP := 1 << 29
## puppet 重放时要剥掉的位：这些动作会改权威世界（搜刮 / 吃药 / 拖尸体），
## 客户端重放它们等于本地私开一次交互，必须只由服务器跑。
const BTN_LOCAL_ONLY := BTN_INTERACT | BTN_QUICK1 | BTN_QUICK2 | BTN_QUICK3 | BTN_QUICK4 \
	| BTN_VEHICLE | BTN_SEAT | BTN_TRUNK | BTN_SUPPLY | BTN_AED | BTN_REPAIR | BTN_TEAMLOGI \
	| BTN_CORE | BTN_MEDEVAC | BTN_HITCH | BTN_GIVE_UP
## BUG.24R：快捷栏 4~7 改走带物品 ID 的显式意图；这四位不再上传给 PROXY 重放。
const BTN_QUICK_MASK := BTN_QUICK1 | BTN_QUICK2 | BTN_QUICK3 | BTN_QUICK4
## BUG.38：1/2/3 改走带槽位的显式意图；输入位不再让 PROXY 重放一次切枪。
const BTN_WPN_MASK := BTN_WPN1 | BTN_WPN2 | BTN_WPN3

## 按键名 → 位。改键位只动这张表。
const ACTION_BITS := {
	"fire": BTN_FIRE,
	"ads": BTN_ADS,
	"reload": BTN_RELOAD,
	"weapon_1": BTN_WPN1,
	"weapon_2": BTN_WPN2,
	"weapon_3": BTN_WPN3,
	"switch_ammo": BTN_AMMO,
	"fire_mode": BTN_MODE,
	"holster": BTN_HOLSTER,
	"interact": BTN_INTERACT,
	"quick_1": BTN_QUICK1,
	"quick_2": BTN_QUICK2,
	"quick_3": BTN_QUICK3,
	"quick_4": BTN_QUICK4,
	"dodge": BTN_DODGE,
	"sprint": BTN_SPRINT,
	"drag_body": BTN_DRAG,
	"vehicle_interact": BTN_VEHICLE,
	"vehicle_seat": BTN_SEAT,
	"vehicle_trunk": BTN_TRUNK,
	"vehicle_supply": BTN_SUPPLY,
	"rescue_aed": BTN_AED,
	"vehicle_repair": BTN_REPAIR,
	"team_logi": BTN_TEAMLOGI,
	"vehicle_core": BTN_CORE,
	"medevac_load": BTN_MEDEVAC,
	"vehicle_hitch": BTN_HITCH,
	"heli_lift_up": BTN_HELI_UP,
	"heli_lift_down": BTN_HELI_DOWN,
	"give_up_death": BTN_GIVE_UP,
}

## 读真实 Input 打包成一帧按键位（本地玩家上报、单机自检都走它）。
static func poll_buttons() -> int:
	var bits := 0
	for action in ACTION_BITS:
		if Input.is_action_pressed(action as String):
			bits |= int(ACTION_BITS[action])
	return bits

## 本地玩家的移动向量。注意顺序：`get_vector(左, 右, 前, 后)`，
## 和 `player.gd` 的 `_physics_process` 用的是同一套（y 为正 = 往后）。
static func poll_move() -> Vector2:
	return Input.get_vector("move_left", "move_right", "move_forward", "move_back")

## 驾驶向量（y 为正 = W / 油门），由移动向量换个 y 符号得到，
## 免得客户端和服务器各存一份方向约定。
static func drive_of(move: Vector2) -> Vector2:
	return Vector2(move.x, -move.y)

# ---------------------------------------------------------------- 交互动作
## 走同一条"客户端请求 → 服务器校验执行"通道的动作。
enum Action { INTERACT, SEARCH_CANCEL, PICKUP, LOGI, VEHICLE_ENTER, VEHICLE_EXIT, VEHICLE_SWAP, QUICK_USE }

# ---------------------------------------------------------------- 锈潮种类
## 批量位姿里只带一个种类下标（int），不带场景路径 —— 40 只单位 × 15 Hz，
## 每包省下来的字符串很可观。顺序即下标，不要随便插。
const AI_SCENES := [
	"res://games/duckov/scenes/rust_swarm.tscn",
	"res://games/duckov/scenes/rust_gnawer.tscn",
	"res://games/duckov/scenes/rust_butcher.tscn",
	"res://games/duckov/scenes/rust_husk.tscn",
	"res://games/duckov/scenes/rust_wreck.tscn",
]

static func ai_kind_of(node: Node) -> int:
	if node == null:
		return -1
	var s := node.scene_file_path
	for i in AI_SCENES.size():
		if AI_SCENES[i] == s:
			return i
	# 名字兜底：动态生成的单位可能没挂 scene_file_path 的路径
	var n := node.name
	if n.begins_with("Swarm"):
		return 0
	if n.begins_with("Gnawer"):
		return 1
	if n.begins_with("Butcher"):
		return 2
	if n.begins_with("Husk"):
		return 3
	if n.begins_with("RustWreck"):
		return 4
	return -1

## 本进程是不是"跑权威模拟的那一侧"。客户端不算。
static func simulates(role: int) -> bool:
	return role != Role.CLIENT
