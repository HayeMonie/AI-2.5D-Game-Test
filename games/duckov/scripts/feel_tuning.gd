class_name FeelTuning
extends RefCounted
## FEEL 手感校准（F-01 ~ F-32）的常量总表。
##
## 数值写在 `data/tuning/feel.tres`（手感常量表），启动时 `boot()` 读进来 ——
## 改表即改手感，不用改代码。表丢了就退回下面的代码基线。
##
## 出处写法沿用 `item_defs.gd` 的约定：`类名.字段（IL 行号）`，
## IL = `docs/ref/il/TeamSoda.Duckov.Core.cs`（ECM2 = `docs/ref/il/ECM2.cs`）。
## 角色的加速度 / 转向速度本体都从角色 StatCollection 读（`GetFloatStatValue`），
## IL 只能证明"哪个属性读哪个 stat"，数字本身拿不到；这类值的推导方式写在
## 每条注释里，方便以后拿到真相源直接替换。

const FEEL_TABLE := "res://games/duckov/data/tuning/feel.tres"

# ---------------------------------------------------------------- 移动（F-01 ~ F-06）
## 步行加速度 m/s²。出处：`MovementControl.UpdateNormalMove`（IL 10689）里
## `Vector3.MoveTowards(velocity, targetVelocity, walkAcc * dt)`（IL 10719）——
## 是**线性**加速，不是 lerp；原实现写成 `lerpf(vel, goal, ACCEL*delta)` 是错的。
## 数字来自角色 StatCollection（`character_stats.gd` 的 `BASE_VALUES["WalkAcc"]`，
## 原表 `StatCollection_#95653.txt`）= 50，读的是 `CharacterWalkAcc`（IL 6755）。
static var WALK_ACC := 50.0
## 奔跑加速度 m/s²。出处同上：`num = running ? runAcc : walkAcc`（IL 10701）。
## StatCollection 的 `RunAcc` = 70。
static var RUN_ACC := 70.0
## 松手时的减速度 m/s²。本体没有独立的刹车常量：无输入时 `num = walkAcc`
## （IL 10693），所以默认跟 WALK_ACC 一致，单独留字段只为方便调手感。
static var BRAKE_ACC := 50.0
## 身体转向速度（度/秒）。出处：`MovementControl.UpdateRotation`（IL 10752）
## `Quaternion.RotateTowards(rotation, to, turnSpeed * dt)` —— 是**匀速**转向，
## 不是 lerp；原实现用 `lerp_angle` 也是错的。
## 数字 = StatCollection 的 `TurnSpeed` = 200（`CharacterTurnSpeed` =
## `TurnSpeed × Moveability`，IL 6679），Moveability 基准 1.0。
static var TURN_SPEED := 200.0
## 瞄准时的转向速度（度/秒）。出处：`num = aimTurnSpeed`（IL 10761），
## 条件是 `IsAiming()`（IL 7888）而不是"按住开火键"。
## 数字 = StatCollection 的 `AimTurnSpeed` = 1200（IL 6681）。
static var AIM_TURN_SPEED := 1200.0
## 翻滚中的转向速度（度/秒）。本体 `StatCollection.DashCanControl = 0`，所以
## `CA_Dash.OnStart` 走 `ForceTurnTo(dashDirection)`（IL 4411）**瞬间对齐**；
## 这一档只在 `DashCanControl > 0`（能控向的翻滚）时才用得到。
static var DODGE_TURN_SPEED := 1400.0
## 翻滚速度 m/s。出处：`CA_Dash` 读 `DashSpeed` stat（IL 4398），
## StatCollection 的 `DashSpeed` = 10。
static var DASH_SPEED := 10.0
## 翻滚时长 s。出处：`CA_Dash.dashTime`（IL 4316，实际值由动画曲线决定）。
static var DASH_TIME := 0.35
## 翻滚冷却 s，**从动作结束起算**。出处：`CA_Dash.coolTime = 0.5f`（IL 4318）
## 且判定是 `Time.time - lastEndTime < coolTime`（IL 4384）—— 原实现写成
## `DODGE_TIME + DODGE_COOLDOWN` 是把它当成"从起手算"才加的那一次时长。
static var DASH_COOLDOWN := 0.5
## 翻滚无敌帧起止（秒，相对翻滚开始）。本体没有显式无敌帧，靠 hitbox 位移；
## 这里按动画的离地段给一段（0.06 ~ 0.28）。
static var DASH_INVULN_START := 0.06
static var DASH_INVULN_END := 0.28
## 翻滚速度曲线上的采样点（t: 0~1 -> 速度倍率）。本体是 `speedCurve`
## （IL 4314 / 4408 / 4428）：起步满速、末段收力，鱼跃感就是这么来的。
static var DASH_CURVE: Array[Vector2] = [
	Vector2(0.0, 1.0), Vector2(0.35, 1.05), Vector2(0.7, 0.85),
	Vector2(0.9, 0.5), Vector2(1.0, 0.28),
]

# ---------------------------------------------------------------- 地形（F-05 / F-09）
## 可跨上的台阶高度 m。出处：ECM2 `stepOffset`（IL 3283），原实现 0.7。
static var STEP_HEIGHT := 0.7
## 向前探台阶的水平距离 m。
static var STEP_REACH := 0.75
## 抬升后多留的一点余量，免得又插回地面里。
static var STEP_EPS := 0.02
## 可站立的最大坡度（度）。出处：ECM2 `slopeLimit`（IL 3270，Clamp(0,89)），
## 组件默认 50°。
static var SLOPE_LIMIT := 50.0
## 跌落：低于这个高度不硬直、不扣血（米）。
static var FALL_SAFE_HEIGHT := 3.0
## 跌落：超过这个高度开始落地硬直（米），硬直时长见 FALL_STUN_TIME。
static var FALL_STUN_HEIGHT := 5.0
static var FALL_STUN_TIME := 0.4
## 跌落：超过这个高度开始扣血（米），每米伤害见 FALL_DAMAGE_PER_M。
static var FALL_DAMAGE_HEIGHT := 6.0
static var FALL_DAMAGE_PER_M := 3.0
static var FALL_MAX_DAMAGE := 40.0
## 地面材质 -> 速度 / 加速度倍率（F-09）。
## 出处：`MovementControl` 的水体分支（IL 10703-10717）：
## 头在水里 target×0.3 acc×0.3；身体在水里 target×0.6 acc×0.75；
## 游泳 target×0.8 acc×0.5。泥地 / 雪地本体没有这套表，按同一量级补。
static var GROUND_SPEED_MULT := {"default": 1.0, "water": 0.6, "mud": 0.75, "snow": 0.85}
static var GROUND_ACC_MULT := {"default": 1.0, "water": 0.75, "mud": 0.8, "snow": 0.9}
## 地面材质判定用的物理层（第 4 层 = 水体 / 泥 / 雪的体积块）。
static var GROUND_MASK := 1 << 3

# ---------------------------------------------------------------- 噪音（F-10）
## 脚步噪音的间隔 s。文档 §2.2：脚步 POI 只活 10 s，太密会把同一个点一直刷成
## 新的，稀一点更像"一串脚步"而不是"一声持续警报"。
static var NOISE_INTERVAL := 0.3
static var NOISE_INTERVAL_SPRINT := 0.26
## 噪音强度分级（F-10）：半径比照 StatCollection 的
## `WalkSoundRange = 8` / `RunSoundRange = 16`，所以奔跑正好是步行的 2 倍；
## 翻滚是"整个人砸在地上"，再上一档。
static var NOISE_WALK_SCALE := 1.0
static var NOISE_RUN_SCALE := 2.0
static var NOISE_DODGE_SCALE := 2.4

# ---------------------------------------------------------------- 相机（F-11 / F-15 ~ F-17）
static var CAM_PITCH := -62.0
static var CAM_YAW := 30.0
static var CAM_DISTANCE := 19.0
## 上下车后的机位距离 m（F-17）：19 -> 25。
static var CAM_VEHICLE_DISTANCE := 25.0
## 上下车机位过渡的阻尼系数（越大越快到位）。
static var CAM_MOUNT_DAMPING := 5.0
static var CAM_FOLLOW_DAMPING := 6.0
static var CAM_DISTANCE_DAMPING := 5.0
static var CAM_AIM_LEAD := 0.6
static var CAM_FOV := 35.0
static var SHAKE_DECAY := 2.6
static var SHAKE_MAX := 0.5
## 三种来源的震动幅度倍率（F-15）。
static var SHAKE_FIRE_SCALE := 1.0
static var SHAKE_HIT_SCALE := 1.4
static var SHAKE_EXPLODE_SCALE := 2.2
## 相机不穿墙（F-16）：从目标点往机位打一条射线，撞到东西就把机位拉到撞点前。
static var CAM_COLLIDE := true
static var CAM_COLLIDE_RADIUS := 0.35
static var CAM_COLLIDE_MASK := 1 << 0
static var CAM_MIN_DISTANCE := 4.0
## 防穿墙允许的最近机位 = 当前机位距离 × 这个比例（同时不低于 CAM_MIN_DISTANCE）。
## 这个值就是"靠近建筑最多放大几倍"：0.8 对应最多 1 / 0.8 = 1.25 倍，
## 挡点比它还近就完全不动镜头（交给遮挡系统淡出）。调到 1.0 等于彻底不收机位。
static var CAM_MIN_RATIO := 0.8
## 机位被挡体收近 / 推回默认距离的阻尼（越大越快到位）。收远比收近慢，
## 走到"挡 / 不挡"的边界上时才不会逐帧弹。
static var CAM_CLIP_IN_DAMPING := 9.0
static var CAM_CLIP_OUT_DAMPING := 3.5
## 恢复默认机位前，"没有挡体"要连续保持这么久（秒）。
static var CAM_CLIP_HOLD := 0.2

# ---------------------------------------------------------------- 瞄准（F-12 ~ F-14）
## 鼠标射线打到地面时，把落点抬高一点，免得贴地目标被地面盖住。
static var AIM_PLANE_OFFSET := 0.5
## ADS 缩放的上下限（F-12）。
static var ADS_ZOOM_MIN := 0.5
static var ADS_ZOOM_MAX := 4.0
## ADS 基准开镜时长 s：真正的开镜快慢 = 基准 / 武器自己的 ads_time。
static var ADS_TIME_BASE := 0.22
## 瞄准距离指示器的三档距离（米）：近 = 绿 / 中 = 白 / 远 = 红。
static var ADS_RANGE_NEAR := 12.0
static var ADS_RANGE_FAR := 45.0
## 命中盒吸附扇形（F-14）。
static var AIM_FAN_STEP := 2.0
static var AIM_FAN_UP := 46.0
static var AIM_FAN_DOWN := 42.0
## 扇形从枪口前方多远开始扫（米）：太近会被自己脚下的命中盒吸走。
static var AIM_SNAP_START := 1.5
## 枪线收敛的最小水平距离（米）：比这还近就用朝向，不然抖动会被放大。
static var CONVERGE_MIN := 1.2
## 准星（F-13）：位置平滑速度与像素半径上下限。
static var CROSSHAIR_SMOOTH := 18.0
static var CROSSHAIR_MIN_PX := 5.0
static var CROSSHAIR_MAX_PX := 260.0
## 命中准星时向外弹一下的倍率和回弹速度（F-30）。
static var CROSSHAIR_HIT_EXPAND := 1.35
static var CROSSHAIR_HIT_DECAY := 9.0

# ---------------------------------------------------------------- 武器（F-18 / F-26 ~ F-28）
## 切枪时长 s。
static var SWITCH_TIME := 0.28
## 收枪后的移动倍率。仅改移动，不改冲刺与翻滚上限。
static var HOLSTER_MOVE_MULT := 1.15
## 从按下到松开投掷键的蓄力窗口与最短/最长出手速度倍率。
static var THROW_CHARGE_TIME := 0.75
static var THROW_MIN_POWER := 0.55
static var THROW_MAX_POWER := 1.35
## 护甲吸收的物理动能中，传到身体的钝伤比例。
static var BLUNT_TRANSFER_RATIO := 0.10
## 局部受击顿帧与血花存活时间（秒）。
static var HITSTOP_TIME := 0.045
static var BLOOD_LIFE := 0.36
## 近战挥砍时长 s。
static var SWING_TIME := 0.22
## 首发延迟 s（F-18）：扣扳机到出膛之间的机械延迟。
static var FIRST_SHOT_DELAY := 0.0
## 连发间隔抖动比例（F-18）：0 = 严格按射速，0.05 = ±5%。
static var RPM_JITTER := 0.0
## 消音判定（F-28）：结算后枪声半径 <= 空枪 × 这个比例就算消音。
static var SILENCED_RATIO := 0.6
## 穿透的逐层衰减（F-22）：每穿一个目标，后面的目标伤害乘这个系数。
## 层数本身由武器表 `penetrate` 决定，这里只管"穿一层掉多少"。
static var PIERCE_DAMAGE_MULT := 0.75
## 材质对穿透的额外影响（F-22）：命中盒上写 `meta "material"`。
## 数值按"越硬越难穿"给一档，原表没落库，集中在表里方便改。
static var PIERCE_MATERIAL_MULT := {
	"default": 1.0, "flesh": 1.0, "wood": 0.9, "metal": 0.7, "stone": 0.55, "armor": 0.5,
}
## 枪口焰 / 弹壳 / 弹着的出现时长（F-29），武器表里没有时按这些兜底。
## 数值取自现在这版 `combat_fx.gd` / `weapon.gd` 的实测值（枪口焰 0.05 s、
## 弹壳 1.1 s、弹着光斑 0.28 s），改表即改，不用改代码。
static var MUZZLE_FLASH_TIME := 0.05
static var CASING_LIFE := 1.1
static var IMPACT_LIFE := 0.28
## 枪械特效（曳光 / 枪口焰 / 烟 / 弹孔）。画质档决定"最多给多少"，
## 这里决定"要不要给、给多大"。两项相乘才是最终值。
## `FX_DECAL_MAX` 是硬上限（0 = 完全不出弹孔），和画质档取较小者。
static var FX_TRACER_ON := true
static var FX_TRACER_WIDTH := 1.0
static var FX_TRACER_LENGTH := 1.0
static var FX_FLASH_SCALE := 1.0
static var FX_SMOKE_ON := true
static var FX_DECAL_LIFE := 12.0
static var FX_DECAL_MAX := 64.0
## 0 = 跟随画质档；>0 = 强制每发弹着出这么多颗火星。
static var FX_SPARK_COUNT := 0.0
## 伤害数字的飘字时长与上升高度（F-30）。
static var DAMAGE_NUMBER_LIFE := 0.75
## 飘字在 `DAMAGE_NUMBER_LIFE` 这段时间里总共往上飘多少**米**。
static var DAMAGE_NUMBER_RISE := 0.85

# ---------------------------------------------------------------- 状态（F-07 / F-08）
## 能量 / 水分对耐力恢复的影响（F-07）：低于这个比例开始拖慢恢复，
## 归零时恢复速率乘 RECOVER_STARVE_MULT。
static var STAMINA_ENERGY_LOW := 0.25
static var STAMINA_WATER_LOW := 0.25
static var STAMINA_LOW_RECOVER_MULT := 0.7
static var STAMINA_STARVE_RECOVER_MULT := 0.4
## 骨折 / 体温（F-08）。
static var FRACTURE_SPEED_MULT := 0.65
static var FRACTURE_NO_SPRINT := true
static var TEMP_COLD_THRESHOLD := 36.0
static var TEMP_HEAT_THRESHOLD := 38.5
static var TEMP_COLD_STAMINA_MULT := 0.8
## 过热时每秒多消耗的水分（F-08）：出汗。
static var TEMP_HEAT_WATER_COST := 0.25
## 体温向"能维持的那一档"漂移的速度（度/秒）。
static var TEMP_DRIFT_RATE := 0.35
## 正常体温（度）：喝水吃饭正常时身体往这个温度拉。
static var TEMP_NORMAL := 37.0

static var _table: TuningTable = null


## 读手感常量表。文件丢了就给一张空表（此时全部退回代码基线）。
static func feel_table() -> TuningTable:
	if _table != null:
		return _table
	var t := load(FEEL_TABLE) as TuningTable
	if t == null:
		push_warning("[feel] 读不到 %s，按代码基线跑" % FEEL_TABLE)
		t = TuningTable.new()
		t.title = "手感常量"
	_table = t
	return _table


static func boot() -> void:
	feel_table()
	WALK_ACC = _f("walk_acc", WALK_ACC)
	RUN_ACC = _f("run_acc", RUN_ACC)
	BRAKE_ACC = _f("brake_acc", BRAKE_ACC)
	TURN_SPEED = _f("turn_speed", TURN_SPEED)
	AIM_TURN_SPEED = _f("aim_turn_speed", AIM_TURN_SPEED)
	DODGE_TURN_SPEED = _f("dodge_turn_speed", DODGE_TURN_SPEED)
	DASH_SPEED = _f("dash_speed", DASH_SPEED)
	DASH_TIME = _f("dash_time", DASH_TIME)
	DASH_COOLDOWN = _f("dash_cooldown", DASH_COOLDOWN)
	DASH_INVULN_START = _f("dash_invuln_start", DASH_INVULN_START)
	DASH_INVULN_END = _f("dash_invuln_end", DASH_INVULN_END)

	STEP_HEIGHT = _f("step_height", STEP_HEIGHT)
	STEP_REACH = _f("step_reach", STEP_REACH)
	STEP_EPS = _f("step_eps", STEP_EPS)
	SLOPE_LIMIT = _f("slope_limit", SLOPE_LIMIT)
	FALL_SAFE_HEIGHT = _f("fall_safe_height", FALL_SAFE_HEIGHT)
	FALL_STUN_HEIGHT = _f("fall_stun_height", FALL_STUN_HEIGHT)
	FALL_STUN_TIME = _f("fall_stun_time", FALL_STUN_TIME)
	FALL_DAMAGE_HEIGHT = _f("fall_damage_height", FALL_DAMAGE_HEIGHT)
	FALL_DAMAGE_PER_M = _f("fall_damage_per_m", FALL_DAMAGE_PER_M)
	FALL_MAX_DAMAGE = _f("fall_max_damage", FALL_MAX_DAMAGE)

	NOISE_INTERVAL = _f("noise_interval", NOISE_INTERVAL)
	NOISE_INTERVAL_SPRINT = _f("noise_interval_sprint", NOISE_INTERVAL_SPRINT)
	NOISE_WALK_SCALE = _f("noise_walk_scale", NOISE_WALK_SCALE)
	NOISE_RUN_SCALE = _f("noise_run_scale", NOISE_RUN_SCALE)
	NOISE_DODGE_SCALE = _f("noise_dodge_scale", NOISE_DODGE_SCALE)

	CAM_PITCH = _f("cam_pitch", CAM_PITCH)
	CAM_YAW = _f("cam_yaw", CAM_YAW)
	CAM_DISTANCE = _f("cam_distance", CAM_DISTANCE)
	CAM_VEHICLE_DISTANCE = _f("cam_vehicle_distance", CAM_VEHICLE_DISTANCE)
	CAM_MOUNT_DAMPING = _f("cam_mount_damping", CAM_MOUNT_DAMPING)
	CAM_FOLLOW_DAMPING = _f("cam_follow_damping", CAM_FOLLOW_DAMPING)
	CAM_DISTANCE_DAMPING = _f("cam_distance_damping", CAM_DISTANCE_DAMPING)
	CAM_AIM_LEAD = _f("cam_aim_lead", CAM_AIM_LEAD)
	CAM_FOV = _f("cam_fov", CAM_FOV)
	SHAKE_DECAY = _f("shake_decay", SHAKE_DECAY)
	SHAKE_MAX = _f("shake_max", SHAKE_MAX)
	SHAKE_FIRE_SCALE = _f("shake_fire_scale", SHAKE_FIRE_SCALE)
	SHAKE_HIT_SCALE = _f("shake_hit_scale", SHAKE_HIT_SCALE)
	SHAKE_EXPLODE_SCALE = _f("shake_explode_scale", SHAKE_EXPLODE_SCALE)
	CAM_COLLIDE_RADIUS = _f("cam_collide_radius", CAM_COLLIDE_RADIUS)
	CAM_MIN_DISTANCE = _f("cam_min_distance", CAM_MIN_DISTANCE)
	CAM_MIN_RATIO = _f("cam_min_ratio", CAM_MIN_RATIO)
	CAM_CLIP_IN_DAMPING = _f("cam_clip_in_damping", CAM_CLIP_IN_DAMPING)
	CAM_CLIP_OUT_DAMPING = _f("cam_clip_out_damping", CAM_CLIP_OUT_DAMPING)
	CAM_CLIP_HOLD = _f("cam_clip_hold", CAM_CLIP_HOLD)

	AIM_PLANE_OFFSET = _f("aim_plane_offset", AIM_PLANE_OFFSET)
	ADS_ZOOM_MIN = _f("ads_zoom_min", ADS_ZOOM_MIN)
	ADS_ZOOM_MAX = _f("ads_zoom_max", ADS_ZOOM_MAX)
	ADS_TIME_BASE = _f("ads_time_base", ADS_TIME_BASE)
	ADS_RANGE_NEAR = _f("ads_range_near", ADS_RANGE_NEAR)
	ADS_RANGE_FAR = _f("ads_range_far", ADS_RANGE_FAR)
	AIM_FAN_STEP = _f("aim_fan_step", AIM_FAN_STEP)
	AIM_FAN_UP = _f("aim_fan_up", AIM_FAN_UP)
	AIM_FAN_DOWN = _f("aim_fan_down", AIM_FAN_DOWN)
	AIM_SNAP_START = _f("aim_snap_start", AIM_SNAP_START)
	CONVERGE_MIN = _f("converge_min", CONVERGE_MIN)
	CROSSHAIR_SMOOTH = _f("crosshair_smooth", CROSSHAIR_SMOOTH)
	CROSSHAIR_MIN_PX = _f("crosshair_min_px", CROSSHAIR_MIN_PX)
	CROSSHAIR_MAX_PX = _f("crosshair_max_px", CROSSHAIR_MAX_PX)
	CROSSHAIR_HIT_EXPAND = _f("crosshair_hit_expand", CROSSHAIR_HIT_EXPAND)
	CROSSHAIR_HIT_DECAY = _f("crosshair_hit_decay", CROSSHAIR_HIT_DECAY)

	SWITCH_TIME = _f("switch_time", SWITCH_TIME)
	HOLSTER_MOVE_MULT = _f("holster_move_mult", HOLSTER_MOVE_MULT)
	THROW_CHARGE_TIME = _f("throw_charge_time", THROW_CHARGE_TIME)
	THROW_MIN_POWER = _f("throw_min_power", THROW_MIN_POWER)
	THROW_MAX_POWER = _f("throw_max_power", THROW_MAX_POWER)
	BLUNT_TRANSFER_RATIO = _f("blunt_transfer_ratio", BLUNT_TRANSFER_RATIO)
	HITSTOP_TIME = _f("hitstop_time", HITSTOP_TIME)
	BLOOD_LIFE = _f("blood_life", BLOOD_LIFE)
	SWING_TIME = _f("swing_time", SWING_TIME)
	FIRST_SHOT_DELAY = _f("first_shot_delay", FIRST_SHOT_DELAY)
	RPM_JITTER = _f("rpm_jitter", RPM_JITTER)
	SILENCED_RATIO = _f("silenced_ratio", SILENCED_RATIO)
	PIERCE_DAMAGE_MULT = _f("pierce_damage_mult", PIERCE_DAMAGE_MULT)
	var mats: Variant = feel_table().value("pierce_material_mult", null)
	if mats is Dictionary and not (mats as Dictionary).is_empty():
		PIERCE_MATERIAL_MULT = mats as Dictionary
	MUZZLE_FLASH_TIME = _f("muzzle_flash_time", MUZZLE_FLASH_TIME)
	CASING_LIFE = _f("casing_life", CASING_LIFE)
	IMPACT_LIFE = _f("impact_life", IMPACT_LIFE)
	FX_TRACER_ON = _f("fx_tracer_on", 1.0 if FX_TRACER_ON else 0.0) > 0.5
	FX_TRACER_WIDTH = _f("fx_tracer_width", FX_TRACER_WIDTH)
	FX_TRACER_LENGTH = _f("fx_tracer_length", FX_TRACER_LENGTH)
	FX_FLASH_SCALE = _f("fx_flash_scale", FX_FLASH_SCALE)
	FX_SMOKE_ON = _f("fx_smoke_on", 1.0 if FX_SMOKE_ON else 0.0) > 0.5
	FX_DECAL_LIFE = _f("fx_decal_life", FX_DECAL_LIFE)
	FX_DECAL_MAX = _f("fx_decal_max", FX_DECAL_MAX)
	FX_SPARK_COUNT = _f("fx_spark_count", FX_SPARK_COUNT)
	DAMAGE_NUMBER_LIFE = _f("damage_number_life", DAMAGE_NUMBER_LIFE)
	DAMAGE_NUMBER_RISE = _f("damage_number_rise", DAMAGE_NUMBER_RISE)

	STAMINA_ENERGY_LOW = _f("stamina_energy_low", STAMINA_ENERGY_LOW)
	STAMINA_WATER_LOW = _f("stamina_water_low", STAMINA_WATER_LOW)
	STAMINA_LOW_RECOVER_MULT = _f("stamina_low_recover_mult", STAMINA_LOW_RECOVER_MULT)
	STAMINA_STARVE_RECOVER_MULT = _f("stamina_starve_recover_mult", STAMINA_STARVE_RECOVER_MULT)
	FRACTURE_SPEED_MULT = _f("fracture_speed_mult", FRACTURE_SPEED_MULT)
	TEMP_COLD_THRESHOLD = _f("temp_cold_threshold", TEMP_COLD_THRESHOLD)
	TEMP_HEAT_THRESHOLD = _f("temp_heat_threshold", TEMP_HEAT_THRESHOLD)
	TEMP_COLD_STAMINA_MULT = _f("temp_cold_stamina_mult", TEMP_COLD_STAMINA_MULT)
	TEMP_DRIFT_RATE = _f("temp_drift_rate", TEMP_DRIFT_RATE)
	TEMP_NORMAL = _f("temp_normal", TEMP_NORMAL)
	TEMP_HEAT_WATER_COST = _f("temp_heat_water_cost", TEMP_HEAT_WATER_COST)

	var curve: Variant = feel_table().value("dash_curve", null)
	if curve is Array and (curve as Array).size() >= 2:
		var pts: Array[Vector2] = []
		for p in curve as Array:
			if p is Array and (p as Array).size() >= 2:
				pts.append(Vector2(float((p as Array)[0]), float((p as Array)[1])))
			elif p is Vector2:
				pts.append(p as Vector2)
		if pts.size() >= 2:
			DASH_CURVE = pts


## 丢掉缓存重新读表。
static func reload() -> void:
	_table = null
	boot()


## 翻滚速度曲线求值：t 是 0~1 的进度，返回速度倍率。
static func dash_curve_at(t: float) -> float:
	var x := clampf(t, 0.0, 1.0)
	var pts := DASH_CURVE
	if pts.is_empty():
		return 1.0
	if x <= pts[0].x:
		return pts[0].y
	for i in range(1, pts.size()):
		var a: Vector2 = pts[i - 1]
		var b: Vector2 = pts[i]
		if x <= b.x:
			var span := maxf(b.x - a.x, 0.0001)
			return lerpf(a.y, b.y, (x - a.x) / span)
	return pts[pts.size() - 1].y


## 地面材质 -> 速度倍率（F-09）。
static func ground_speed_mult(kind: String) -> float:
	return float(GROUND_SPEED_MULT.get(kind, 1.0))


## 匀速转向：从 `from` 转向 `to`，最多转 `max_step` **弧度**。
## 对应本体 `Quaternion.RotateTowards(rotation, to, turnSpeed * dt)`（IL 10752）——
## 恒角速度、走最短弧；`lerp_angle` 是越接近越慢，转不到位还拖泥带水。
## 只处理绕 Y 的偏航，和角色转向的用法一致。
static func rotate_toward_angle(from: float, to: float, max_step: float) -> float:
	if max_step <= 0.0:
		return from
	var d := wrapf(to - from, -PI, PI)
	if absf(d) <= max_step:
		return to
	return from + signf(d) * max_step


static func ground_acc_mult(kind: String) -> float:
	return float(GROUND_ACC_MULT.get(kind, 1.0))


## 把表里的值导出一份（审计脚本 / 回归测试用）。
static func values() -> Dictionary:
	return {
		"walk_acc": WALK_ACC,
		"run_acc": RUN_ACC,
		"brake_acc": BRAKE_ACC,
		"turn_speed": TURN_SPEED,
		"aim_turn_speed": AIM_TURN_SPEED,
		"dodge_turn_speed": DODGE_TURN_SPEED,
		"dash_speed": DASH_SPEED,
		"dash_time": DASH_TIME,
		"dash_cooldown": DASH_COOLDOWN,
		"step_height": STEP_HEIGHT,
		"step_reach": STEP_REACH,
		"slope_limit": SLOPE_LIMIT,
		"fall_safe_height": FALL_SAFE_HEIGHT,
		"fall_stun_height": FALL_STUN_HEIGHT,
		"fall_stun_time": FALL_STUN_TIME,
		"fall_damage_height": FALL_DAMAGE_HEIGHT,
		"fall_damage_per_m": FALL_DAMAGE_PER_M,
		"noise_interval": NOISE_INTERVAL,
		"cam_pitch": CAM_PITCH,
		"cam_yaw": CAM_YAW,
		"cam_distance": CAM_DISTANCE,
		"cam_vehicle_distance": CAM_VEHICLE_DISTANCE,
		"cam_fov": CAM_FOV,
		"cam_follow_damping": CAM_FOLLOW_DAMPING,
		"cam_distance_damping": CAM_DISTANCE_DAMPING,
		"cam_aim_lead": CAM_AIM_LEAD,
		"cam_min_distance": CAM_MIN_DISTANCE,
		"cam_min_ratio": CAM_MIN_RATIO,
		"cam_clip_in_damping": CAM_CLIP_IN_DAMPING,
		"cam_clip_out_damping": CAM_CLIP_OUT_DAMPING,
		"cam_clip_hold": CAM_CLIP_HOLD,
		"shake_decay": SHAKE_DECAY,
		"shake_max": SHAKE_MAX,
		"aim_plane_offset": AIM_PLANE_OFFSET,
		"ads_time_base": ADS_TIME_BASE,
		"ads_zoom_min": ADS_ZOOM_MIN,
		"ads_zoom_max": ADS_ZOOM_MAX,
		"ads_range_near": ADS_RANGE_NEAR,
		"ads_range_far": ADS_RANGE_FAR,
		"aim_fan_step": AIM_FAN_STEP,
		"aim_fan_up": AIM_FAN_UP,
		"aim_fan_down": AIM_FAN_DOWN,
		"aim_snap_start": AIM_SNAP_START,
		"converge_min": CONVERGE_MIN,
		"crosshair_smooth": CROSSHAIR_SMOOTH,
		"switch_time": SWITCH_TIME,
		"holster_move_mult": HOLSTER_MOVE_MULT,
		"throw_charge_time": THROW_CHARGE_TIME,
		"throw_min_power": THROW_MIN_POWER,
		"throw_max_power": THROW_MAX_POWER,
		"blunt_transfer_ratio": BLUNT_TRANSFER_RATIO,
		"hitstop_time": HITSTOP_TIME,
		"blood_life": BLOOD_LIFE,
		"swing_time": SWING_TIME,
		"first_shot_delay": FIRST_SHOT_DELAY,
		"rpm_jitter": RPM_JITTER,
		"silenced_ratio": SILENCED_RATIO,
		"pierce_damage_mult": PIERCE_DAMAGE_MULT,
		"pierce_material_mult": PIERCE_MATERIAL_MULT,
		"fx_tracer_on": FX_TRACER_ON,
		"fx_tracer_width": FX_TRACER_WIDTH,
		"fx_tracer_length": FX_TRACER_LENGTH,
		"fx_flash_scale": FX_FLASH_SCALE,
		"fx_smoke_on": FX_SMOKE_ON,
		"fx_decal_life": FX_DECAL_LIFE,
		"fx_decal_max": FX_DECAL_MAX,
		"fx_spark_count": FX_SPARK_COUNT,
		"stamina_energy_low": STAMINA_ENERGY_LOW,
		"stamina_water_low": STAMINA_WATER_LOW,
		"stamina_low_recover_mult": STAMINA_LOW_RECOVER_MULT,
		"stamina_starve_recover_mult": STAMINA_STARVE_RECOVER_MULT,
		"fracture_speed_mult": FRACTURE_SPEED_MULT,
		"temp_cold_threshold": TEMP_COLD_THRESHOLD,
		"temp_heat_threshold": TEMP_HEAT_THRESHOLD,
		"temp_cold_stamina_mult": TEMP_COLD_STAMINA_MULT,
		"temp_normal": TEMP_NORMAL,
	}


## 字段中文名（数值面板 / 审计报告用）。
const LABELS := {
	"walk_acc": "步行加速度 m/s²",
	"run_acc": "奔跑加速度 m/s²",
	"brake_acc": "刹车减速度 m/s²",
	"turn_speed": "身体转向 度/秒",
	"aim_turn_speed": "瞄准转向 度/秒",
	"dodge_turn_speed": "翻滚转向 度/秒",
	"dash_speed": "翻滚速度 m/s",
	"dash_time": "翻滚时长 s",
	"dash_cooldown": "翻滚冷却 s",
	"step_height": "台阶高度 m",
	"step_reach": "台阶探距 m",
	"slope_limit": "可站坡度 度",
	"fall_safe_height": "安全落差 m",
	"fall_stun_height": "硬直落差 m",
	"fall_damage_height": "扣血落差 m",
	"noise_interval": "脚步噪音间隔 s",
	"cam_pitch": "相机俯角 度",
	"cam_yaw": "相机水平偏转 度",
	"cam_distance": "相机距离 m",
	"cam_vehicle_distance": "载具相机距离 m",
	"cam_fov": "相机 FOV 度",
	"cam_follow_damping": "跟随阻尼",
	"cam_distance_damping": "距离阻尼",
	"cam_aim_lead": "预瞄前移 m",
	"shake_decay": "震动衰减",
	"shake_max": "震动上限",
	"aim_plane_offset": "瞄准平面抬高 m",
	"ads_time_base": "开镜基准时长 s",
	"ads_zoom_min": "开镜缩放下限",
	"ads_zoom_max": "开镜缩放上限",
	"ads_range_near": "指示器近界 m",
	"ads_range_far": "指示器远界 m",
	"aim_fan_step": "吸附扇形步长 度",
	"aim_fan_up": "吸附扇形上界 度",
	"aim_fan_down": "吸附扇形下界 度",
	"aim_snap_start": "吸附起始距离 m",
	"converge_min": "枪线收敛距离 m",
	"crosshair_smooth": "准星平滑速度",
	"switch_time": "切枪时长 s",
	"swing_time": "挥砍时长 s",
	"silenced_ratio": "消音判定比",
	"pierce_damage_mult": "穿透逐层衰减",
	"fx_tracer_on": "曳光开关 1/0",
	"fx_tracer_width": "曳光宽度 倍率",
	"fx_tracer_length": "曳光长度 倍率",
	"fx_flash_scale": "枪口焰 倍率",
	"fx_smoke_on": "烟尘开关 1/0",
	"fx_decal_life": "弹孔寿命 s",
	"fx_decal_max": "弹孔数量上限",
	"fx_spark_count": "火星数 0=跟画质",
}


## 穿透的材质系数（F-22）。
static func pierce_material_mult(kind: String) -> float:
	return float(PIERCE_MATERIAL_MULT.get(kind, 1.0))


static func _f(field: String, fallback: float) -> float:
	var v: Variant = feel_table().value(field, fallback)
	return float(v)


static func _static_init() -> void:
	boot()
