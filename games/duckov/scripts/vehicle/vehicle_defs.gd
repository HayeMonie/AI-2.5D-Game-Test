class_name VehicleDefs
extends RefCounted
## 载具六档配表。数值与规则从 origin/Warducks 平移：
##   Shared/src/vehicle/VehicleTable.ts（档位表）
##   Docs/design/载具系统_策划案_v1.md（v1.2 驾驶驱动模型）
##   Docs/design/载具内容补强_策划案_v1.md（B1 资源闭环 / B3 座位 / B4 档位 3→6）
##   Docs/design/车载武器系统_策划案_v1.md（C1 车体固定挂点）
##
## 单位换算：origin 是 2D 俯视（px），这里是 3D（m）。origin 步行基准 150 px/s
## 对齐本项目的 Player.WALK_SPEED = 4.5 m/s，于是 1 m ≈ 33.3 px：
##   速度 = speedMul × 4.5     加速度 = accelPxSec / 33.3     噪音半径 = px / 33.3
## 油量 / 耐久 / 油耗 / 磨损是按秒或按里程的标量，原样搬过来。
##
## V-06 ｜ 六档表接入数值编辑器：`data/tuning/vehicle_defs.tres`。
## 走的是锈潮（RustDefs）/ 后勤（LogiDefs）那条老路 —— **不跑生成器**：
##   `DEFS` 是策划案基线（唯一真相源），表里的 `defaults` / `by_id[档位 id]`
##   盖在它上面，`boot()` 把两份并成一份运行时字典 `_runtime`。
##   改完调 `apply()`（重读 + 重并），下一次 `get_def()` 就吃到新值；
##   场上已经在跑的车由 `VehicleTuning.refresh_live()` 就地刷新。
## ⚠ 表是空的（或没这个文件）时，逐键等于 `DEFS` —— 六档健康车数值 0 偏差，
##   这是 V-49 的回归底线，别在表里塞默认值。

const PX_PER_METER := 33.3
const WALK_SPEED := 4.5
## 松油门后的滑行：指数项（drag）无限逼近 0，再叠一个线性尾项保证真正停住
const DRAG_LINEAR := 4.0 / PX_PER_METER
## 上下车交互半径（origin 是 90 px ≈ 2.7 m，这里取 3 m，车是大件）
const INTERACT_RANGE := 3.0
## 噪音半径**不**走 PX_PER_METER 换算：origin 的 2D 地图宽 3000 px，本项目
## LEVEL34 宽 680 m（data/level_map.tres 的 world_rect），两张图不是一个尺度。
## 所以按"噪音半径占地图宽度的比例"平移，保住 origin 的设计意图
## （开车 ≈ 图宽的 10~15% 内可闻）。若直接套 33.3 px/m，轿车只有 10.8 m，
## 在 680 m 宽的图上等于引不到怪。
const NOISE_ORIGIN_MAP_PX := 3000.0
const NOISE_MAP_WIDTH_M := 680.0

## BUG.51 ｜ 四档油耗系数：唯一数值源，改这里不要散到脚本里。
## 结算只在权威侧（C4），按固定步长 FUEL_STEP 累加，避免每帧 delta 过小被
## 浮点 / 取整吃掉；客户端只按位姿包下发的权威值刷新 HUD。
##   drive  行驶 / 水平巡航（有水平速度）
##   hover  悬停（飞行器离地、水平速度≈0）
##   climb  爬升（飞行器离地且垂直速度 > FUEL_CLIMB_VARIO）
##   idle   怠速（有人乘车但静止）—— 0.0 是**明确口径**：停车不烧油，
##          与 vehicle_test「分层 静置不烧油」既有断言一致，面板会标注。
##   none   无油 / 已损毁 / 无人停机
## 旧构建没有这张表时由 vehicle_fuel.gd 的同名兜底常量接管，不会崩。
const FUEL_STEP := 0.25
const FUEL_DRIVE_MIN_SPEED := 0.2
const FUEL_CLIMB_VARIO := 0.05
const FUEL_BURN_MODES := {
	"drive": 1.0,
	"hover": 0.85,
	"climb": 1.25,
	"idle": 0.0,
	"none": 0.0,
}
const FUEL_MODE_LABELS := {
	"drive": "行驶", "hover": "悬停", "climb": "爬升", "idle": "怠速", "none": "停机",
}

const FLEET_MODELS := "res://games/duckov/art/vehicle/fleet_lightai/assemblies/"
const JetR02 := preload("res://games/duckov/scripts/vehicle/jet_r02_envelope.gd")

const DEFS := {
	"vehicle_moto": {
		"id": "vehicle_moto", "name": "摩托",
		"speed": 11.25, "accel": 7.81, "brake": 12.61, "reverse_mul": 0.40,
		"drag": 0.55, "turn_rate": 0.50, "turn_mul": 0.85,
		# 轻型车方向建立快，高速满舵限速，避免持续转圈过敏。
		"steer_response": 10.0, "steer_return": 14.0, "steer_full_speed": 1.4,
		"steer_max_yaw_deg": 150.0,
		"vision_mul": 0.80, "noise_interval": 2.0, "noise_radius": 95.2,  # origin 420 px
		"fuel_max": 1000.0, "fuel_burn": 1.6, "hp_max": 120.0, "wear": 0.4,
		"trunk": 0, "no_rider_fire": true,
		# V-03 席位声明化：摩托只一个司机席（骑乘禁火走 no_rider_fire）
		"seats": [
			{"role": "driver", "drive": true},
		],
		"logi_crates": 0, "logi_forms": [],
		"length": 2.0, "width": 0.832, "height": 1.377,
		"collision_size": Vector3(0.8, 1.15, 2.0),
		"body_model": FLEET_MODELS + "moto.tscn",
		"palette": {"body": Color("#b8452e"), "hi": Color("#d96a4a"),
			"lo": Color("#7d2c1a"), "glass": Color("#a8c4d8")},
		"glass": false,
		"prompt": "按 E 驾驶摩托",
	},
	"vehicle_sedan": {
		"id": "vehicle_sedan", "name": "轿车",
		"speed": 9.0, "accel": 5.41, "brake": 9.61, "reverse_mul": 0.35,
		"drag": 0.45, "turn_rate": 0.90, "turn_mul": 0.80,
		# 首轮轿车手感候选：方向渐入/回正，低速连续起效；其余车型缺省沿用旧驾驶。
		"steer_response": 6.0, "steer_return": 10.0, "steer_full_speed": 2.0,
		"steer_collision_guard": true, "drive_contact_feedback": true,
		"vision_mul": 0.90, "noise_interval": 3.0, "noise_radius": 81.6,  # origin 360 px
		"fuel_max": 1400.0, "fuel_burn": 1.2, "hp_max": 250.0, "wear": 0.3,
		"trunk": 8, "no_rider_fire": false,
		"seats": [
			{"role": "driver", "drive": true},
			{"role": "passenger", "handheld": true},
			{"role": "passenger", "handheld": true},
		],
		"logi_crates": 2, "logi_forms": ["crate", "bulk"],
		"length": 3.2, "width": 1.781, "height": 1.612,
		"collision_size": Vector3(1.78, 1.6, 3.2),
		"body_model": FLEET_MODELS + "sedan.tscn",
		"glass": false,
		"palette": {"body": Color("#3e6fa8"), "hi": Color("#5a8fc9"),
			"lo": Color("#28497a"), "glass": Color("#a8c4d8")},
		"prompt": "按 E 驾驶轿车",
	},
	"vehicle_van": {
		"id": "vehicle_van", "name": "面包车",
		"speed": 8.1, "accel": 4.20, "brake": 7.81, "reverse_mul": 0.30,
		"drag": 0.40, "turn_rate": 1.40, "turn_mul": 0.75,
		"steer_response": 4.5, "steer_return": 7.0, "steer_full_speed": 2.6,
		"vision_mul": 0.95, "noise_interval": 4.0, "noise_radius": 72.5,  # origin 320 px
		"fuel_max": 1800.0, "fuel_burn": 1.0, "hp_max": 320.0, "wear": 0.25,
		"trunk": 16, "no_rider_fire": false,
		"seats": [
			{"role": "driver", "drive": true},
			{"role": "passenger", "handheld": true},
			{"role": "passenger", "handheld": true},
			{"role": "passenger", "handheld": true},
		],
		"logi_crates": 4, "logi_forms": ["crate", "bulk", "dump"],
		"length": 4.2, "width": 2.281, "height": 3.082,
		"collision_size": Vector3(2.0, 1.99, 4.2),
		"body_model": FLEET_MODELS + "van.tscn",
		"glass": false,
		"palette": {"body": Color("#c9a03e"), "hi": Color("#e0bd5e"),
			"lo": Color("#8f702a"), "glass": Color("#a8c4d8")},
		"prompt": "按 E 驾驶面包车",
	},
	"vehicle_pickup": {
		"id": "vehicle_pickup", "name": "皮卡",
		"speed": 8.55, "accel": 5.11, "brake": 9.01, "reverse_mul": 0.35,
		"drag": 0.45, "turn_rate": 1.00, "turn_mul": 0.80,
		"steer_response": 5.5, "steer_return": 9.0, "steer_full_speed": 2.2,
		"vision_mul": 0.90, "noise_interval": 3.0, "noise_radius": 86.1,  # origin 380 px
		"fuel_max": 1600.0, "fuel_burn": 1.3, "hp_max": 400.0, "wear": 0.3,
		"trunk": 12, "no_rider_fire": false,
		"seats": [
			{"role": "driver", "drive": true},
			{"role": "gunner", "hardpoint": true},
		],
		"logi_crates": 4, "logi_forms": ["crate", "bulk", "dump"],
		"length": 3.921, "width": 2.079, "height": 2.018,
		"collision_size": Vector3(1.94, 1.8, 3.9),
		"body_model": FLEET_MODELS + "pickup.tscn",
		"glass": false,
		"palette": {"body": Color("#c4762a"), "hi": Color("#dd9346"),
			"lo": Color("#8a4f18"), "glass": Color("#a8c4d8")},
		# 后斗架设机枪（technical 语义）：副驾独占，弹仓是车的资源
		# V-27：E2 有限射界 ±70° —— 枪架能转，但车身仍得大致对着敌人
		"hardpoint": {"weapon": "rpd", "mag": 100, "spread_mul": 1.2, "arc_deg": 70.0},
		"turret_visual": false,
		"prompt": "按 E 驾驶皮卡",
	},
	"vehicle_buggy": {
		"id": "vehicle_buggy", "name": "越野车",
		"speed": 9.9, "accel": 9.01, "brake": 13.81, "reverse_mul": 0.45,
		"drag": 0.60, "turn_rate": 0.45, "turn_mul": 0.90,
		"steer_response": 9.0, "steer_return": 12.0, "steer_full_speed": 1.6,
		"steer_max_yaw_deg": 140.0,
		"vision_mul": 0.85, "noise_interval": 2.0, "noise_radius": 104.3,  # origin 460 px
		"fuel_max": 1100.0, "fuel_burn": 1.9, "hp_max": 160.0, "wear": 0.5,
		"trunk": 4, "no_rider_fire": false,
		"seats": [
			{"role": "driver", "drive": true},
			{"role": "gunner", "hardpoint": true},
		],
		"logi_crates": 2, "logi_forms": ["crate", "bulk"],
		"length": 3.008, "width": 1.833, "height": 2.26,
		"collision_size": Vector3(1.8, 1.4, 3.0),
		"body_model": FLEET_MODELS + "buggy.tscn",
		"glass": false,
		"palette": {"body": Color("#a89454"), "hi": Color("#c2b070"),
			"lo": Color("#6f6134"), "glass": Color("#a8c4d8")},
		# 敞篷越野：火力最猛但最晃（散布最高 + 车速最快，车速因子叠满）
		# V-27：E1 固定朝车身（0°）—— 火力最猛但只能用车头对准，压迫感来自这个
		"hardpoint": {"weapon": "rpk16", "mag": 60, "spread_mul": 1.5, "arc_deg": 0.0},
		"turret_visual": false,
		"prompt": "按 E 驾驶越野车",
	},
	"vehicle_apc": {
		"id": "vehicle_apc", "name": "装甲运兵车",
		"speed": 6.75, "accel": 3.30, "brake": 6.61, "reverse_mul": 0.25,
		"drag": 0.35, "turn_rate": 1.80, "turn_mul": 0.70,
		"steer_response": 3.5, "steer_return": 5.5, "steer_full_speed": 2.8,
		"vision_mul": 0.75, "noise_interval": 4.0, "noise_radius": 77.1,  # origin 340 px
		"fuel_max": 2200.0, "fuel_burn": 1.4, "hp_max": 900.0, "wear": 0.2,
		"trunk": 10, "no_rider_fire": false,
		"seats": [
			{"role": "driver", "drive": true},
			{"role": "gunner", "hardpoint": true},
			{"role": "engineer", "repair_inside": true},
			{"role": "passenger", "handheld": true},
			{"role": "passenger", "handheld": true},
			{"role": "passenger", "handheld": true},
		],
		"logi_crates": 8, "logi_forms": ["crate", "bulk", "dump", "liquid"],
		"length": 6.8, "width": 3.2, "height": 4.095,
		"collision_size": Vector3(3.2, 2.83, 6.8),
		"body_model": FLEET_MODELS + "apc.tscn",
		# 半长 3.4 m：车头 / 车尾按 E 的交互半径同步放宽，避免贴着车却没反应。
		"interact_range": 5.8,
		# 六个座位按新车体重排：司机 / 炮手在前部驾驶舱（+Z 车头），其余分两排。
		# y = 1.4 m 是车内地板高度，不再用 SEAT_UP × height（那会把人放到车顶外）。
		"seat_offsets": [
			Vector3(-0.70, 1.40, 2.10),
			Vector3(0.70, 1.40, 2.10),
			Vector3(-0.70, 1.40, 0.60),
			Vector3(0.70, 1.40, 0.60),
			Vector3(-0.70, 1.40, -0.90),
			Vector3(0.70, 1.40, -0.90),
		],
		# 玻璃烘焙在模型贴图里，不走程序化 _glass 裂纹替换。
		"glass": false,
		"palette": {"body": Color("#5d6b55"), "hi": Color("#75866b"),
			"lo": Color("#3c4738"), "glass": Color("#a8c4d8")},
		# 最慢最稳 = 散布最优，唯一稳定的火力平台；origin 里是 M249，这里用 RPD 近似
		# V-27：E3 全回转 ±180° —— 独立回转 + 独立视角，车长席标记
		"hardpoint": {"weapon": "rpd", "mag": 200, "spread_mul": 1.0, "arc_deg": 180.0},
		# 整车 GLB 已自带炮塔，不再叠一层程序化枪架；火力 / 弹道 / Muzzle 逻辑不变。
		"turret_visual": false,
		"prompt": "按 E 驾驶装甲运兵车",
	},
	# 多功能战车（multigunner）：八联装导弹舱 + 车长 / 炮手双座。合并回灌：
	# 载具乙线的 8 档表里没有它，从 HEAD 线原样搬回，数值 / 模型路径未动。
	# 车体本身比皮卡快、比装甲车脆，火力强但只有 8 发，需要弹药箱续弹。
	"vehicle_multigunner": {
		"id": "vehicle_multigunner", "name": "多功能战车",
		"speed": 9.60, "accel": 5.80, "brake": 10.50, "reverse_mul": 0.38,
		"drag": 0.48, "turn_rate": 0.95, "turn_mul": 0.82,
		"steer_response": 5.0, "steer_return": 8.0, "steer_full_speed": 2.4,
		"vision_mul": 0.88, "noise_interval": 2.5, "noise_radius": 90.0,
		"fuel_max": 1500.0, "fuel_burn": 1.5, "hp_max": 320.0, "wear": 0.32,
		"trunk": 6, "no_rider_fire": false,
		"seats": [
			{"role": "driver", "drive": true},
			{"role": "gunner", "hardpoint": true},
		],
		"logi_crates": 2, "logi_forms": ["crate", "bulk"],
		"length": 3.51, "width": 2.682, "height": 2.669,
		"collision_size": Vector3(2.68, 1.92, 3.51),
		"body_model": FLEET_MODELS + "multigunner.tscn",
		# 3.55 m 长的车在车头/车尾按 E 时，中心距离比旧车更远；
		# 交互半径单独放宽，避免"看起来贴着车、E 却没反应"。
		"interact_range": 4.2,
		"palette": {"body": Color("#5a6672"), "hi": Color("#7d8a96"),
			"lo": Color("#39424c"), "glass": Color("#a8c4d8")},
		# 两个座位都在前部驾驶舱；y 是玩家脚底高度，0.95 m 让上半身露出舱口。
		"seat_offsets": [
			Vector3(-0.42, 0.95, 0.65),
			Vector3(0.42, 0.95, 0.65),
		],
		# 玻璃烘焙在模型贴图里，不走程序化 _glass 裂纹替换。
		"glass": false,
		# 八联装导弹舱：模型枢轴 / 炮口偏移与 GLB 的枢轴一致；
		# 弹仓 8 发，RPG-7 火箭弹道（碰撞爆炸、无制导）。
		"hardpoint": {
			"weapon": "rpg7", "mag": 8, "spread_mul": 0.75, "arc_deg": 180.0,
			"projectile_skin": &"multigunner_amber",
			"muzzle": Vector3(0.0, 1.916, -0.84),
			"tip": Vector3(0.0, 0.51, 0.87),
		},
		# C4 ｜ F2 自动副驾：本车炮手席是真人火力位，八联装导弹舱不交给自动射击
		# （8 发打空等于废掉整车）。由 VehicleAutoGun.eligible() 读这个键；
		# 别的档位没配这个键，行为不变。
		"allow_auto_gunner": false,
		# C4 ｜ 炮塔 GLB 的轮廓钳制：1.0 = 回转时也不越出车体轮廓，
		# 可按档位放宽（VehicleTurretVisual 的 turret_fit_ratio）。
		"turret_fit_ratio": 1.0,
		"turret_visual": false,
		"prompt": "按 E 驾驶多功能战车",
	},
	# V-36 ｜ 第七档：油罐车（tanker）。定位 = 六档之外补的那个「移动加油站」：
	# 最慢最笨（turn_rate 1.6 只比装甲好一点）、油最多（260，全场第一）、
	# 没挂点（它不打架，它就是一罐油）。它的战斗力全在那根软管上。
	"vehicle_tanker": {
		"id": "vehicle_tanker", "name": "油罐车",
		"speed": 7.20, "accel": 3.75, "brake": 7.21, "reverse_mul": 0.28,
		"drag": 0.38, "turn_rate": 1.60, "turn_mul": 0.72,
		"steer_response": 3.0, "steer_return": 5.0, "steer_full_speed": 3.0,
		"vision_mul": 0.95, "noise_interval": 4.0, "noise_radius": 79.3,  # origin 350 px
		"fuel_max": 2600.0, "fuel_burn": 1.5, "hp_max": 520.0, "wear": 0.28,
		"trunk": 12, "no_rider_fire": false,
		"seats": [
			{"role": "driver", "drive": true},
			{"role": "passenger", "handheld": true},
		],
		"length": 5.6, "width": 2.916, "height": 3.352,
		"collision_size": Vector3(2.82, 3.32, 5.6),
		"body_model": FLEET_MODELS + "tanker.tscn",
		"palette": {"body": Color("#c8b23a"), "hi": Color("#e2cd5e"),
			"lo": Color("#8d7c26"), "glass": Color("#a8c4d8")},
		# V-36 软管：泵给别的车 / 发电机。数值全在这张表里，`vehicle_hose.gd` 只管怎么判。
		#   range      连接距离上限（**世界坐标中心距**，和 length/width 同一张表）
		#              —— 车身半宽 1.2 m，跟皮卡（半宽 1.0 m）并排贴进 5 m 才连得上，
		#              净空只剩 2.8 m：软管不是隔空加油，得停稳贴上去。
		#   rate       泵油速率（油量/秒）
		#   stop_speed 视为「行驶中」的速度门（m/s），任一方超过就断开
		"hose": {"range": 5.0, "rate": 250.0, "stop_speed": 0.5},
		"glass": false,
		"prompt": "按 E 驾驶油罐车",
	},
	# V-56 ｜ 第八档：运输直升机（heli_transport）。
	# 定位 = 后勤线上的「垂直运力」：不打架（无硬点 + `no_rider_fire` 全员禁火），
	# 只负责把 5 个人 + 4 箱货跨地形送过去。顶层 `speed` 是空中极速，`brake` 是
	# 滑橇着地的摩擦；V-66 起接地不再滑行、不读 turn_rate / turn_mul。
	# 飞行相关的数值全在 `flight` 里，表驱动：
	#   climb_rate    爬升速度 m/s
	#   descend_rate  下降速度 m/s
	#   max_alt       升限 m
	#   cruise_alt    巡航参考高度 m（V-63：目前松杆是保持当前高度悬停，此值预留未读）
	#   takeoff_time  旋翼加速到能离地的时间 s
	#   land_slope    可落地的最大地面坡度 deg（row 40 的 ≤10°）
	#   land_clear    落地所需的头顶净空 m（row 40 的 ≥3 m）
	#   land_probe    四周无障碍探测半径（按机身 footprint 走）
	#   spool_lift    升力随旋翼转速渐入的强度（0 = 满升力，1 = 完全渐入）
	# V-66 手感键见下方 `flight` 段行尾注释（周期变距 / 机头跟移动 / 升降惯性 / 镜头）。
	# ⚠ 只进 `ORDER_ALL`，`ORDER` 保持六档：V-49 的六档基线断言不能带上它。
	"vehicle_heli_transport": {
		"id": "vehicle_heli_transport", "name": "运输直升机",
		"air_crash": {"landing_safe": 3.0, "landing_fatal": 8.0, "landing_damage": 8.0,
			"obstacle_safe": 2.0, "obstacle_fatal": 12.0, "obstacle_damage": 3.0,
			"land_horizontal_safe": 4.0, "land_horizontal_fatal": 12.0, "land_horizontal_damage": 2.0,
			"cooldown": 0.5, "separation": 0.2, "crew_damage": 200.0},
		"speed": 14.0, "accel": 3.20, "brake": 4.00, "reverse_mul": 0.30,
		"drag": 0.55, "turn_rate": 1.30, "turn_mul": 0.85,
		"vision_mul": 1.0, "noise_interval": 1.0, "noise_radius": 140.0,
		"fuel_max": 3000.0, "fuel_burn": 2.2, "hp_max": 600.0, "wear": 0.2,
		# V-59 ｜ 货舱：4 格后备箱 = 4 箱后勤当量（row 43）。crate_cap 读
		# `logi_crates` = 4，箱只从这 4 格进，与战利品格分离的规则由 V-31 的
		# 弹槽逻辑管（直升机没有弹槽，这里 4 格全是货舱）。
		"trunk": 4, "no_rider_fire": true,
		"seats": [
			{"role": "driver", "drive": true},
			{"role": "passenger", "handheld": true},
			{"role": "passenger", "handheld": true},
			{"role": "passenger", "handheld": true},
			{"role": "passenger", "handheld": true},
			{"role": "passenger", "handheld": true},
		],
		"logi_crates": 4, "logi_forms": ["crate"],
		# BUG 11.19：机身半长 4.0m，碰撞盒把玩家挡在离车心 4.45m 外，缺省
		# INTERACT_RANGE=3.0 时 nearest_vehicle() 永远返回 null、按 E 上不了车。
		# 与喷气机 V-68（本文件 398 行）同一口径，表驱动放宽到 8.0。
		"interact_range": 8.0,
		"length": 8.291, "width": 5.698, "height": 3.761,
		"collision_size": Vector3(2.88, 3.39, 8.0),
		"body_model": FLEET_MODELS + "heli_transport.tscn",
		"palette": {"body": Color("#4f5b46"), "hi": Color("#6d7d5f"),
			"lo": Color("#333c2d"), "glass": Color("#b8cfd8")},
		"flight": {
			"climb_rate": 6.0, "descend_rate": 5.0,
			"max_alt": 120.0, "cruise_alt": 40.0,
			"takeoff_time": 2.0,
			"land_slope": 10.0, "land_clear": 3.0, "land_probe": 6.0,
			"spool_lift": 1.0,    # 升力随旋翼转速 0→1 渐入（0 = 满升力）
			# V-66 ｜ Cleared Hot 式手感（vehicle_flight.gd 的周期变距层）。
			# WASD = 屏幕方向，机头只跟实际移动方向、不随准星；极速仍是上面的 `speed`。
			"cyclic_accel": 10.0,   # 满倾角水平加速度 m/s²（越大越「轻快」）
			"tilt_response": 3.5,   # 机身倾角追输入的速率 1/s（越小越「沉」、甩得越明显）
			"hover_brake": 0.85,    # 本项目松杆自稳候选，保留惯性滑行
			"brake_response": 5.0,  # 松杆/反打的倾角响应 /s，正常起步仍用tilt_response
			"hover_stop_speed": 0.08, # 无输入接近静止才收口，m/s（0=关闭）
			"hover_stop_tilt": 0.02, # 同时要求倾角输入接近零，避免截断明显惯性
			# BUG.37 复核：yaw 由权威 vel_h 直接算，下面三个追角参数保留给
			# 旧存档 / 数值对拍兼容，飞行层已不读取。
			"yaw_rate": 150.0,      # 旧追角最大角速度 deg/s（停用）
			"yaw_accel": 540.0,     # 旧追角角加速度 deg/s²（停用）
			"yaw_gain": 5.0,        # 旧追角比例（停用）
			"lift_response": 14.0,  # 升降速度变化率 m/s²（集体桨惯性）
			"flare_k": 1.2,         # 落地拉平：离地 h 米时下降率上限 = h × flare_k（最低 1.5）
			"flare_min_speed": 0.6, # 末段拉平最低下降率 m/s
			"touchdown_speed": 0.6, # 最后接地段慢沉速度 m/s
			"unmanned_gravity": 9.8, "unmanned_terminal_speed": 25.0,
			"pitch_mul": 18.0,      # 满倾角低头角 deg（纯视觉）
			"roll_mul": 18.0,       # 满倾角侧倾角 deg（纯视觉）
			"cam_mul": 1.7,         # 升空后镜头距离倍率
			"cam_alt_full": 12.0,   # 离地多少米时镜头拉到满倍率
		},
		"glass": false,
		"prompt": "按 E 驾驶运输直升机 · 空格上升 C 下降 · WASD 平移、机头跟移动方向（不随鼠标）",
		"heading_source": "velocity",
	},
	# V-65 ｜ 第十档：喷气式固定翼（jet）。定位 = 高速突防 / 快速转场，
	# 与运输直升机互补：直升机靠旋翼垂直起降、能悬停；固定翼必须沿跑道滑跑
	# 到 rotate_speed 才能抬轮，空中靠空速维持升力、掉到 stall_speed 以下就失速
	# 下沉，不能悬停。单座、无硬点、全员禁火（首版不打架，跟 heli 一致）。
	# ⚠ 三处结构，别合：
	#   · 顶层 `fixed_wing: true`  —— vehicle.gd 的分流开关，保证 jet 永不进
	#     VehicleFlight.drive() 的直升机状态机；
	#   · `flight` 段只放 `{"fixed_wing": true}` —— 非空即可被全项目判定为
	#     「飞行器」（GM 刷机坪 / 商店停机坪 / UI 写落机坪），数值一个都不塞；
	#   · 独立的 `jet` 字典 —— 固定翼全部数值，键名刻意不复用 heli 的
	#     climb_rate / takeoff_time / max_alt，避免两套飞行层读串。
	# 只进 `ORDER_ALL`，`ORDER` 保持六档（V-49 六档基线断言不带它）。
	"vehicle_jet": {
		"id": "vehicle_jet", "name": "喷气式战斗机",
		"air_crash": {"landing_safe": 3.0, "landing_fatal": 8.0, "landing_damage": 8.0,
			"obstacle_safe": 2.0, "obstacle_fatal": 12.0, "obstacle_damage": 3.0,
			"cooldown": 0.5, "separation": 0.2, "crew_damage": 200.0},
		"speed": 55.0, "accel": 16.0, "brake": 12.0, "reverse_mul": 0.0,
		"drag": 0.35, "turn_rate": 0.90, "turn_mul": 0.90,
		"vision_mul": 1.30, "noise_interval": 0.8, "noise_radius": 210.0,
		"fuel_max": 3800.0, "fuel_burn": 4.2, "hp_max": 300.0, "wear": 0.35,
		"trunk": 0, "no_rider_fire": true,
		"seats": [
			{"role": "driver", "drive": true},
		],
		"logi_crates": 0, "logi_forms": [],
		"length": 12.0, "width": JetR02.WIDTH, "height": JetR02.HEIGHT,
		"collision_size": JetR02.HULL_SIZE, "art_revision": "jet_r02",
		"seat_offsets": [JetR02.PILOT_FEET],
		"body_model": FLEET_MODELS + "jet.tscn",
		# A pilot walking up at the nose or tail is still six metres from the vehicle origin.
		# Keep the boarding radius independent of the narrower R02 cabin collision proxy.
		"interact_range": 8.0,
		"palette": {"body": Color("#8a96a6"), "hi": Color("#b7c2d0"),
			"lo": Color("#4a5566"), "glass": Color("#9fc4d8")},
		"fixed_wing": true,
		"flight": {"fixed_wing": true},
		# V-66 ｜ Foxhole 式手感（vehicle_jet.gd）：W/S 推拉油门杆（松手保持），
		# A/D 压坡度协调转弯，空格/C 拉推杆改航迹角；这些按键与常数为本项目设计。
		# 满油门平飞极速 = 顶层 `speed`（55 m/s ≈ 200 km/h，约地面车的 5 倍）。
		"jet": {
			"throttle_accel": 16.0,   # 满油门推力加速度 m/s²（同时决定二次阻力系数）
			"throttle_rate": 0.8,     # 本项目油门杆0→100%约1.25s；松手保持
			"brake_decel": 12.0,      # 油门收到底再按 S：地面刹车减速度 m/s²
			"airbrake_decel": 6.0,    # 油门收到底再按 S：空中减速板 m/s²
			"roll_friction": 0.6,     # 滑跑滚动摩擦 m/s²
			"rotate_speed": 24.0,     # 抬轮离地所需地速 m/s
			"stall_speed": 16.0,      # 失速速度：空速低于它升力不足、机头下坠
			"stall_recover_speed": 18.0, # 改出迟滞，避免边界反复进入失速
			"climb_speed": 14.0,      # 爬升率上限 m/s
			"dive_speed": 11.0,       # 失速时额外下沉率 m/s（越慢沉得越快）
			"climb_angle": 16.0,      # 满拉杆航迹角 deg
			"dive_angle": 22.0,       # 满推杆航迹角 deg
			"pitch_rate": 20.0,       # 航迹角变化率 deg/s
			"stall_dive_angle": 35.0, # 失速时机头自己掉到的角度 deg
			"max_bank": 60.0,         # 满舵坡度 deg
			"roll_rate": 100.0,       # 压坡度逐渐建立，deg/s
			"roll_return_rate": 140.0, # 松杆改平较快，deg/s
			"unmanned_glide_angle": 12.0, # 无人时无动力滑降，不悬停
			"turn_g": 2.0,            # 转弯过载系数（街机化，越大转弯半径越小）
			"max_turn_rate": 60.0,    # 转弯角速度上限 deg/s
			"turn_bleed": 4.0,        # 满坡度转弯的额外掉速 m/s²
			"taxi_turn": 50.0,        # 地面前轮转向角速度 deg/s（越快越钝）
			"service_ceiling": 220.0, # 升限 m
			"runway_clear": 24.0,     # 机头/两翼前方净空与支持面采样长度 m
			"runway_slope": 8.0, "takeoff_roll": 35.0, # 本项目平地连续滑跑门槛
			"cam_mul": 1.8,           # 升空后镜头距离倍率
			"cam_alt_full": 15.0,     # 离地多少米时镜头拉到满倍率
			"cam_speed_zoom": 1.35,   # 满速时镜头再拉远的倍率
		},
		"glass": true,
		"prompt": "按 E 驾驶喷气机 · W 推油门连续滑跑35m，到速后空格拉杆 · S 收油/制动 · A/D 压坡度 · C 推杆",
	},
}

## 六档的展示顺序（定位三角：速度 ↔ 隐蔽 ↔ 容量，每档唯一落点）
## ⚠ 这六条就是 V-49「六档健康车 0 偏差」回归的遍历集合（vehicle_test.gd 的
## `BASELINE`），**别往里加档**：加了它会在「基线缺这一档」上红。V-36 的第七档
## 走下面的 `ORDER_ALL`。等六档基线补上油罐车那一档，两个常量再并回一个。
const ORDER: Array[String] = [
	"vehicle_moto", "vehicle_sedan", "vehicle_van",
	"vehicle_pickup", "vehicle_buggy", "vehicle_apc",
]

## V-36 ｜ 全集（六档 + 多功能战车 + 油罐车 + V-56 直升机 + V-65 喷气机 = 十档）。
## 新写的遍历一律用这个，老代码继续用 `ORDER` —— 那是为了保住六档回归，
## 不是漏了后面几档。⚠ catalog / 货架 / 生成器的款数都跟着这张表走。
const ORDER_ALL: Array[String] = [
	"vehicle_moto", "vehicle_sedan", "vehicle_van",
	"vehicle_pickup", "vehicle_buggy", "vehicle_apc",
	"vehicle_multigunner",
	"vehicle_tanker",
	"vehicle_heli_transport",
	"vehicle_jet",
]


# ---------------------------------------------------------------- 数值表（V-06）

const TABLE := "vehicle_defs"
const DIR := "res://games/duckov/data/tuning"

## 自检用：非空时 `table()` 改读这个路径，避免测试把真配置改了
## （同 `tuning_editor.gd` 的 `_save_override` 一个路子）。
static var path_override := ""

static var _cache: TuningTable = null
## 并完表之后的运行时字典：档位 id -> 最终 def。`boot()` 整份重建。
static var _runtime: Dictionary = {}
static var _booted := false
## 每次 `boot()` 递增：面板 / 自检靠它判断"表是不是刚变过"。
static var seq := 0


## ⚠ 外部别直接调这个：`VehicleDefs.reload()` 会命中 GDScript 原生的 `reload()`
## （重编译脚本 + 静态变量归零），要调 `apply()`（内部调才是自己这个静态）。
## 座位锚点（车体局部坐标）：0 = 司机，1 = 副驾，2.. = 后排。
## 座位抬高系数（跟 Vehicle / VehicleCrew 的旧常量一致）。
const SEAT_UP := 0.72

## Mirrors, cargo accessories, blades and the tall fin belong to the visual envelope.
## Door clearance and ground collision instead use the load-bearing hull.
static func hull_size(def: Dictionary) -> Vector3:
	return def.get("collision_size", Vector3(float(def.get("width", 1.8)),
			float(def.get("height", 1.3)), float(def.get("length", 3.2))))


static func seat_anchor(def: Dictionary, index: int) -> Vector3:
	var custom := def.get("seat_offsets", []) as Array
	if index >= 0 and index < custom.size():
		var v: Variant = custom[index]
		if v is Vector3:
			return v
	var hull := hull_size(def)
	var l := hull.z
	var w := hull.x
	var h := hull.y
	var side := maxf(w * 0.5 - 0.45, 0.22)
	var y := h * SEAT_UP
	var n := maxi((def.get("seats", []) as Array).size(), 1)
	if n <= 1:
		return Vector3(0.0, y, l * 0.05)
	match index:
		0: return Vector3(-side, y, l * 0.18)
		1: return Vector3(side, y, l * 0.18)
		2: return Vector3(-side, y, -l * 0.20)
		3: return Vector3(side, y, -l * 0.20)
		4: return Vector3(-side, y, -l * 0.34)
		5: return Vector3(side, y, -l * 0.34)
	return Vector3(0.0, y, 0.0)

static func reload() -> void:
	_cache = null


## 表当前实际读的路径（保存也写这里，跟着 `path_override` 走）。
static func path_of() -> String:
	return path_override if path_override != "" else "%s/%s.tres" % [DIR, TABLE]


## 读表。文件不存在时给一张空的（编辑器里可以照样往里加条目）。
static func table() -> TuningTable:
	if _cache != null:
		return _cache
	var path := path_of()
	var t := load(path) as TuningTable
	if t == null:
		push_warning("[vehicle-defs] 读不到 %s，按代码基线跑" % path)
		t = TuningTable.new()
		t.title = "载具档位"
	_cache = t
	return t


## 把表并进运行时字典：`defaults` 每档都盖，`by_id[档位 id]` 只盖那一档。
## ⚠ 每次都整份重建 `_runtime`：旧字典直接丢，不留悬挂引用。
static func boot() -> void:
	_runtime.clear()
	var t := table()
	for tid in ORDER_ALL:
		var id := str(tid)
		var merged: Dictionary = (DEFS.get(id, {}) as Dictionary).duplicate(true)
		var over := t.merged(id, -1, "")
		for k in over:
			merged[k] = over[k]
		_runtime[id] = merged
	_booted = true
	seq += 1


## "应用到数据"：重读 + 重并。场上实例由 `VehicleTuning.refresh_live()` 推。
static func apply() -> void:
	reload()
	boot()


static func get_def(id: String) -> Dictionary:
	if not _booted:
		boot()
	return _runtime.get(id, {}) as Dictionary


static func def_name(id: String) -> String:
	return str(get_def(id).get("name", id))


static func hardpoint_of(id: String) -> Dictionary:
	return get_def(id).get("hardpoint", {}) as Dictionary


## V-27 ｜ 武器站射界（方案 §4.4）：枪架能偏离车身中轴多少度。
## | 档位 | arc_deg | 说明 |
## | --- | --- | --- |
## | 越野车 | 0（E1） | 固定朝车身，只能用车头对准 |
## | 皮卡 | 70（E2） | 有限射界，枪架可转但车身仍需大致对敌 |
## | 装甲运兵车 | 180（E3） | 全回转 |
## ⚠ 没配的一律按 **0（固定）** 算，不要默认成全回转 —— 那会把每辆车都变成炮塔。
static func hardpoint_arc_deg(id: String) -> float:
	var hpd := get_def(id).get("hardpoint", {}) as Dictionary
	return float(hpd.get("arc_deg", 0.0))


## 策划案基线（不含表的覆盖）。面板列可填字段 / 灰字初值用它。
static func base_def(id: String) -> Dictionary:
	return DEFS.get(id, {}) as Dictionary


## 当前生效值（基线 + 表覆盖）：只留数值键，给面板与自检看。
static func effective(id: String) -> Dictionary:
	var out: Dictionary = {}
	var d := get_def(id)
	for k in d:
		var v: Variant = d[k]
		if v is float or v is int:
			out[str(k)] = float(v)
	return out


## 面板按一个字段取当前生效值（喂给 SpinBox 当灰字初值）。
static func value(id: String, key: String) -> float:
	return float(get_def(id).get(key, 0.0))


# ---------------------------------------------------------------- 编辑器（V-06 挂面板用）

## 面板里能改的字段。只放数值键 —— `seats` / `palette` / `hardpoint` / `hose`
## 是结构不是数值，改它们等于改设计，不进数值表（要改去 `DEFS`）。
const FIELDS: Array[String] = [
	"speed", "accel", "brake", "reverse_mul", "drag", "turn_rate", "turn_mul",
	"steer_response", "steer_return", "steer_full_speed", "steer_max_yaw_deg",
	"vision_mul", "noise_interval", "noise_radius",
	"fuel_max", "fuel_burn", "hp_max", "wear", "trunk",
]

## 字段名 -> 中文标签。没列出的就显示字段名本身。
const LABELS := {
	"speed": "极速 m/s", "accel": "加速度 m/s²", "brake": "刹车减速度 m/s²",
	"reverse_mul": "倒车极速倍率", "drag": "松油门滑行阻力系数",
	"turn_rate": "原地转 180° 秒数（越大越笨）", "turn_mul": "行驶中转向倍率",
	"steer_response": "方向建立速率 /秒（0=即时）", "steer_return": "方向回正速率 /秒",
	"steer_full_speed": "转向完整起效车速 m/s（0=旧模式）",
	"steer_max_yaw_deg": "玩家转向角速上限 度/秒（0=不限）",
	"vision_mul": "视野倍率", "noise_interval": "行驶噪音间隔 秒",
	"noise_radius": "行驶噪音半径 m",
	"fuel_max": "油箱容量", "fuel_burn": "行驶油耗 每秒",
	"hp_max": "车体耐久上限", "wear": "每米磨损", "trunk": "后备箱格数",
}


## 面板的档位下拉（V-36 起七档全给，方便调油罐车）。
static func group_keys() -> PackedStringArray:
	var out := PackedStringArray()
	for t in ORDER_ALL:
		out.append(str(t))
	return out


## 某一档能填哪些字段。
static func field_keys(_id := "") -> PackedStringArray:
	var out := PackedStringArray()
	for f in FIELDS:
		out.append(str(f))
	return out


static func label_of(key: String) -> String:
	return str(LABELS.get(key, key))


static func group_label(id: String) -> String:
	return "%s（%s）" % [def_name(id), id]


# ---------------------------------------------------------------- 席位（V-03）

## 席位角色。`seats` 从"几个座"变成"每个座是什么角色 + 能干什么"，
## 权限按 role 查（V-21），不再按座号硬编码 `seat == 1`。
## ⚠ 六档的座位数与改造前逐档一致：1 / 3 / 4 / 2 / 2 / 6 —— 这是
## `vehicle_test` 座位断言与"六档健康车数值不变"契约的一部分，别乱动。
const ROLE_DRIVER := "driver"
const ROLE_GUNNER := "gunner"
const ROLE_ENGINEER := "engineer"
const ROLE_PASSENGER := "passenger"

## 席位表里能挂的权限位
const CAP_DRIVE := "drive"                    # 能不能开车
const CAP_HARDPOINT := "hardpoint"            # 能不能操车载挂点
const CAP_REPAIR_INSIDE := "repair_inside"    # 能不能在车内修部件（V-22）
const CAP_HANDHELD := "handheld"              # 能不能在车上用自己的枪


## 某档的席位表：一张 [{role, 权限位...}, ...] 的列表
static func seat_table(id: String) -> Array:
	return get_def(id).get("seats", []) as Array


## 座位数 = 席位表长度。未知档位给 1，跟改造前的 `maxi(int(seats), 1)` 一致。
static func seat_count(id: String) -> int:
	return maxi(seat_table(id).size(), 1)


## 第 index 席的角色；越界或没配返回空串
static func seat_role(id: String, index: int) -> String:
	var t := seat_table(id)
	if index < 0 or index >= t.size():
		return ""
	return str((t[index] as Dictionary).get("role", ""))


## 第 index 席有没有某个权限位
static func seat_can(id: String, index: int, cap: String) -> bool:
	var t := seat_table(id)
	if index < 0 or index >= t.size():
		return false
	return bool((t[index] as Dictionary).get(cap, false))


## 某档有没有这个角色的席位（V-22 工程师席 / V-26 自动副驾按这个判）
static func has_role(id: String, role: String) -> bool:
	for s in seat_table(id):
		if str((s as Dictionary).get("role", "")) == role:
			return true
	return false


## 油桶 / 维修包 / 弹药箱的补给数值（origin 载具补强案 §5.1）
const JERRYCAN_FUEL := 500.0
const REPAIR_KIT_HP := 40.0
const AMMO_BOX_ROUNDS := 100
const REFUEL_TIME := 2.0
const REPAIR_TIME := 3.0
const REARM_TIME := 3.0


# ---------------------------------------------------------------- 软管（V-36）

## 软管的配表挂在档位上（`DEFS[id]["hose"]`），只有油罐车有。这条常量是
## `vehicle_hose.gd` 读不到表时的兜底 —— 真实数值一律以配表为准，别在这儿改。
const HOSE_FALLBACK := {"range": 5.0, "rate": 250.0, "stop_speed": 0.5}


## 某档的软管配表；没软管返回空字典
static func hose_of(id: String) -> Dictionary:
	return get_def(id).get("hose", {}) as Dictionary


static func hose_num(id: String, key: String) -> float:
	var h := hose_of(id)
	if not h.has(key):
		return float(HOSE_FALLBACK.get(key, 0.0))
	return float(h[key])


## 这个档位有没有软管
static func has_hose(id: String) -> bool:
	return not hose_of(id).is_empty()
