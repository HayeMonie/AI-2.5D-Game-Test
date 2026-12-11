class_name Vehicle
extends CharacterBody3D
## 载具：六档位，驾驶模型与规则从 origin/Warducks 的 Server/src/game/vehicle 平移。
##
## 座位（B3）：seats[]，index 0 = 司机。司机一律禁开火（"握方向盘的手不握枪"），
## 副驾 seats[1] 独占车载挂点 —— "车的火力需要两个人"是刻意的设计压力。
## 资源（B1）：油量 + 耐久双模型，只按行驶里程消耗；油尽熄火，耐久归零 = 损毁爆炸 + 弹出。
## 正式车型由档位表加载 Light AI 拼装场景；轮组和旋翼只读取驾驶 / 飞行状态。
##
## V-05 分层：这个文件只留**档位读数、状态字段、生命周期、联机位姿、外观构建**，
## 规则分四层搬走了（都是纯静态函数，第一个参数是这台车）：
##   vehicle_drive.gd      驾驶积分（油门/刹车/倒车/转向/撞墙/极速与加速乘区）
##   vehicle_damage.gd     部件耐久、车体耐久、损毁转残骸
##   vehicle_crew.gd       座位表、上下车、席位契约、挂点权限
##   vehicle_logistics.gd  油量油耗、后备箱、挂点弹药、噪音与冒烟
## 乙线（V-31~V-38）再加四层：vehicle_cargo.gd（专属弹槽 / 装卸 / 载重）、
## vehicle_fuel.gd（油料类型 / 抽油）、vehicle_salvage.gd（残骸回收）、vehicle_body.gd（外观）。
## 分层只搬"怎么算"，没搬"存在哪"：`parts` / `fuel` / `hp` / `_seats` 仍然挂在这里，
## 外部 UI 与联机的读写方式一个字没变，下面这些同名方法只是转发。

signal rider_changed(vehicle: Vehicle)
signal hardpoint_fired(vehicle: Vehicle)
signal noise_emitted(at: Vector3, radius: float)
signal vehicle_destroyed(vehicle: Vehicle)
## 某个部件被打废了（文档 §5.3）：轮胎 / 引擎 / 装甲 / V-11 起的新部件
signal part_broken(vehicle: Vehicle, part: String)
## V-19 ｜ 部件吃了一发伤害（调试可视化面板订阅）：part = 分区结果，spill = 溢流入 hull 的量
signal part_hit(vehicle: Vehicle, part: String, amount: float, spill: float)
## V-16 ｜ 油箱被点燃（开始倒计时）。声音分层是 V-45（AUD）的事，这里只发信号
signal fuel_ignited(vehicle: Vehicle, fuse: float)
## BUG.51 ｜ 权威油量到达客户端时发一次，让 HUD 立即重绘（不靠每帧轮询）。
## seq 是服务器按车名递增的油量序号，客户端只接受更大的序号。
signal fuel_changed(vehicle: Vehicle, fuel: float, mode: String, seq: int)

const BULLET_SCENE := preload("res://games/duckov/scenes/bullet.tscn")
## 车载重火力的噪音放大倍率（origin VehicleTable.ts 拍板⑤）
const HARDPOINT_NOISE_MUL := 1.5
## 座位抬高系数（origin 拍板）。分层重构时删过，但保留的内联 `_seat_anchor()` 仍在用
const SEAT_UP := 0.72
## 下车侧向偏移（origin 拍板）。同上，内联的 `exit()` 仍在用
const EXIT_SIDE := 1.3
## 旧版外观构建仍使用轮子半径；驾驶 / 碰撞常量统一在 VehicleDrive。
const WHEEL_RADIUS := 0.34

# 四个分层模块。用 `preload` 而不是全局类名，是为了不依赖 `.godot` 的类缓存：
# 新文件在编辑器重新扫盘之前不会进缓存，headless 跑测试会直接解析失败。
const VehicleDrive := preload("res://games/duckov/scripts/vehicle/vehicle_drive.gd")
const FleetMotion := preload("res://games/duckov/scripts/vehicle/vehicle_fleet_motion.gd")
const FleetDefs := preload("res://games/duckov/scripts/vehicle/vehicle_defs.gd")
var rig: FleetMotion
const VehicleDamage := preload("res://games/duckov/scripts/vehicle/vehicle_damage.gd")
const VehicleCrew := preload("res://games/duckov/scripts/vehicle/vehicle_crew.gd")
const VehicleLogistics := preload("res://games/duckov/scripts/vehicle/vehicle_logistics.gd")
const VehicleFX := preload("res://games/duckov/scripts/vehicle/vehicle_fx.gd")
const VehicleTurretVisual := preload("res://games/duckov/scripts/vehicle/vehicle_turret_visual.gd")
const VehicleBody := preload("res://games/duckov/scripts/vehicle/vehicle_body.gd")
const VehicleCargo := preload("res://games/duckov/scripts/vehicle/vehicle_cargo.gd")
const VehicleFuel := preload("res://games/duckov/scripts/vehicle/vehicle_fuel.gd")
const VehicleAudio := preload("res://games/duckov/scripts/vehicle/vehicle_audio.gd")
const VehicleState := preload("res://games/duckov/scripts/vehicle/vehicle_state.gd")
## VEH.4 ｜ 车库的归属门禁（买的车是队伍资产：同阵营都能开，敌对阵营上不去）
const VehicleShop := preload("res://games/duckov/scripts/vehicle/vehicle_shop.gd")
const VehicleHose := preload("res://games/duckov/scripts/vehicle/vehicle_hose.gd")
const VehicleFlight := preload("res://games/duckov/scripts/vehicle/vehicle_flight.gd")
## V-65 ｜ 固定翼层：顶层 `def.fixed_wing` 的档位优先走它，永不进直升机状态机。
const VehicleJet := preload("res://games/duckov/scripts/vehicle/vehicle_jet.gd")
const VehicleHitch := preload("res://games/duckov/scripts/vehicle/vehicle_hitch.gd")
const VehicleCoreMount := preload("res://games/duckov/scripts/vehicle/vehicle_core_mount.gd")

@export var def_id := "vehicle_sedan"
@export var start_heading_degrees := 0.0

var def: Dictionary = {}
## BUG.51 ｜ 油量是服务器权威状态：`fuel` / `fuel_type` 是唯一的一本账，
## 客户端只由 `net_apply_fuel()` 写；`net_fuel_seq` 挡住迟到的旧位姿包。
var fuel := 0.0
var net_fuel_seq := 0
var _fuel_accum := 0.0
var _fuel_mode := "none"
var hp := 0.0
var destroyed := false
## 部件耐久（文档 §5.3）：屠夫不直接摧毁载具，它拆部件；部件归零才失效
var parts: Dictionary = {}
var parts_max: Dictionary = {}
## 已被啃食者掏空（文档 §4.4 状态 3）。只有进了 "wreck" 组的残骸才会被啃食者盯上
var taken := false

var _speed := 0.0
var _heading := 0.0
## 权威物理位移样本；零速度也是有效样本，不能退回顶墙时残留的请求velocity。
var _exit_motion_sampled := false
var _exit_motion_velocity := Vector3.ZERO
var _exit_motion_position := Vector3.ZERO
## 地面驾驶的运行时方向响应与碰撞接触去重，不进入存档/网络协议。
var _drive_steer := 0.0
var _collision_contacts: Dictionary = {}
var _collision_cooldown := 0.0
## 客户端载具的权威目标（net_apply 写入）与相邻两包测出的速度
var _net_target_pos := Vector3.ZERO
var _net_target_yaw := 0.0
var _net_target_speed := 0.0
## BUG.37：权威世界系水平速度 (x,z)，单位 m/s。客户端插值和短暂外推都读它，
## 不再用「机头方向 × 标量速度」猜侧飞 / 倒飞 / 转向中的位移。
var _net_vel := Vector2.ZERO
var _net_stamp_ms := 0
var _net_has_target := false
## BUG.3：客户端 100 ms 快照缓冲。每包只入队，不再按 delta*18 直写位姿；
## 渲染时间 = 本地收到时间 - NET_BUFFER_SEC，和帧率解耦。
const NET_BUFFER_SEC := 0.10
const NET_MAX_EXTRAPOLATE := 0.08
const NET_SNAP_DIST := 25.0
var _net_snaps: Array[Dictionary] = []
## BUG.10：旋翼目标角（主机包）- 本地表现角
var _rotor_angle := 0.0
var _rotor_target := 0.0
var _rotor_spool := 0.0
var _seats: Array = []
var _trunk: Inventory = null
var _hp_ammo := 0
var _hp_mag := 0
var _gripped := false
var _hp_timer := 0.0
var _build: GunBuild = null
var _muzzle: Node3D = null
## 可选炮口提示点：真模型炮塔的枢轴在车顶内，`Muzzle` 不能直接当弹道起点；
## 有 `hardpoint.tip` 的档位在 `Muzzle` 下建这个子节点（局部偏移），
## 子弹 / 枪口特效 / 噪音都从它发出。旧档位没有它，继续用 `Muzzle`。
var _muzzle_tip: Node3D = null
var _body: Node3D = null
## BUG.20 ｜ 视觉节点生命周期取证：只在真正建 / 挂 / 改状态时递增。
var visual_build_count := 0
var visual_tree_attach_count := 0
var collision_build_count := 0
var visibility_change_count := 0
var visual_build_skips := 0
## BUG.23 ｜ 客户端最后应用的权威座位序号与写入次数（门禁 / HUD 观测用）。
## 不进入 `serialize()`：座位是运行期联机状态，不是存档状态。
var net_seat_seq := -1
var net_seat_apply_count := 0
var _noise_timer := 0.0
var _smoke_timer := 0.0
var _wreck_applied := false
## V-16 油箱点燃：烧着了 + 剩余倒计时（状态挂车身，规则在 VehicleDamage）
var _fuel_burning := false
var _fuel_fuse := 0.0
var _fire_fx_timer := 0.0
## V-43 损伤表现：抖动 / 漏油 / 玻璃（状态挂车身，规则在 VehicleFX）
var _fx_timer := 0.0
var _oil_timer := 0.0
var _glass_cracked := false
var _glass: MeshInstance3D = null
## 乙线状态（规则在 VehicleCargo / VehicleFuel）：油料类型、专属弹槽 + 散弹、装卸读条
var fuel_type := "regular"
var _ammo_bay: Inventory = null
var _hp_loose := 0
var _xfer: Dictionary = {}
var _xfer_note := ""
## V-36 软管：连着谁（`{"target": Node, "why": String}`，规则在 VehicleHose）。
## ⚠ 纯运行期状态：一根连着的管子没有跨局意义，**不要进 `serialize()`**。
var _hose: Dictionary = {}

## V-56 ｜ 飞行状态（阶段 / 离地高度 / 升降速度）。地面档位一直是空字典，
## 读它之前先问 `VehicleFlight.is_aircraft()`。同 `_hose`：纯运行期，不进存档。
var _flight: Dictionary = {}

## V-39 ｜ 拖拽状态：`_hitched` = 我在拖谁，`_towed_by` = 谁在拖我。
## 规则全在 `VehicleHitch`，这里只存两端引用。纯运行期，不进存档。
var _hitched: Vehicle = null
var _towed_by: Vehicle = null
## V-55 ｜ 核心搬运读条（空字典 = 没有）。同上：纯运行期，不进存档。
var _core_mount: Dictionary = {}
var _core_note := ""


func _spawn_definition() -> Dictionary:
	return VehicleDefs.get_def(def_id)


func _ready() -> void:
	def = _spawn_definition()
	if def.is_empty():
		push_error("[vehicle] 未知档位 %s" % def_id)
		return
	fuel = float(def.get("fuel_max", 1000.0))
	hp = float(def.get("hp_max", 100.0))
	VehicleDamage.init_parts(self)
	# 进 vehicle 组：屠夫靠这个组找车掀（它不听声音也能贴脸掀）
	add_to_group("vehicle")
	VehicleCrew.init_seats(self)
	VehicleLogistics.init_trunk(self)
	_heading = deg_to_rad(start_heading_degrees)
	rotation.y = _heading
	collision_layer = 1
	collision_mask = 1
	floor_max_angle = deg_to_rad(50.0)
	floor_snap_length = 0.1
	motion_mode = CharacterBody3D.MOTION_MODE_GROUNDED
	# 计数由 VehicleBody 在真正建节点 / 挂树时递增；重复调用只记跳过。
	VehicleBody.build_visual(self)
	var assembly := _body.get_child(0) as Node3D if _body != null and _body.get_child_count() > 0 else null
	if assembly != null and assembly.scene_file_path.begins_with(FleetDefs.FLEET_MODELS):
		rig = FleetMotion.new()
		rig.name = "FleetMotion"
		_body.add_child(rig)
		rig.bind(self, assembly, def_id.trim_prefix("vehicle_"))
	VehicleBody.build_collision(self)
	# V-56：有 `flight` 段的档位换成飞行位移（MOTION_MODE_FLOATING + 手动给 y 速度）。
	# 放在建完碰撞之后：这一步要改 motion_mode，而它是 CharacterBody3D 的物理参数。
	# ⚠ 只对飞行器生效，六档的 motion_mode / floor_snap_length 一个字节都不动。
	# V-65：固定翼优先分流 —— jet 带 `flight` 段同样会被 is_aircraft 认作飞行器，
	# 但它的位移/状态归 VehicleJet 管，绝不能进 VehicleFlight 的旋翼状态机。
	if VehicleJet.is_fixed_wing(self):
		VehicleJet.init(self)
	elif VehicleFlight.is_aircraft(self):
		VehicleFlight.init(self)
	_setup_hardpoint()
	# V-44：有挂点的车自带炮塔 / 枪架视觉（幂等；挂在 Muzzle 下跟着射向转）。
	# 放在车体自己身上，任何场景刷出来的车都有炮，不必依赖 VehicleAutoGun 节点。
	# ⚠ 必须延迟一帧：`Muzzle` 是本次 `_ready` 里刚 add_child 出来的，此刻它
	# "正在装配子节点"，马上往它身上挂会报 `Parent node is busy setting up children`。
	if has_hardpoint():
		call_deferred("_deferred_turret_visual")
	# V-45 ｜ 音频分层：一次性音由车的 signal 同步驱动，连续音（引擎转速 / 漏油 /
	# 爆炸预警）在这个节点的 `_physics_process` 里按状态维护。放在最后是因为
	# `def` 为空时上面已经 return 了 —— 没档位的车不该有声音。
	VehicleAudio.attach(self)


# 延迟挂炮塔视觉：用实例方法而不是 Callable(static).call_deferred(self)，
# 这样测试里"刷出来立刻 free"的车不会在 deferred 队列里留下失效 Object 参数。
func _deferred_turret_visual() -> void:
	if is_inside_tree() and not destroyed:
		VehicleTurretVisual.ensure(self)


# ---------------------------------------------------------------- 档位读数

func def_name() -> String:
	return str(def.get("name", def_id))


## V-03：`def["seats"]` 现在是席位表（角色 + 权限位），座位数 = 表长度。
## 六档的座位数与改造前逐档一致（1 / 3 / 4 / 2 / 2 / 6）。
func seat_count() -> int:
	return maxi((def.get("seats", []) as Array).size(), 1)


## 第 index 席的角色：driver / gunner / engineer / passenger
func seat_role(index: int) -> String:
	return VehicleDefs.seat_role(def_id, index)


func max_speed() -> float:
	# 适配：分层含 V-14 症状分档（warn / dead）、V-34 油料；对方的 S-57 天气 + LOG.4 后勤乘回去
	# V-39：拖着车跑不快（×0.6），和载重惩罚同一层
	return VehicleDrive.max_speed(self) * _weather_grip() * LogiVehicleBridge.speed_mult(self) \
		* VehicleHitch.tow_mult(self)
## S-57：天气对抓地的修正层（转向 / 刹车 / 极速共用）。与 V-33 的载重系数各乘各的，
## 叠加就是相乘。没有天气服务时按晴天 1.0，行为不变。
func _weather_grip() -> float:
	return WeatherService.coeff_global("vehicle_grip", 1.0)


## 加速度。引擎废了就只剩半口气（§5.3）
func accel_rate() -> float:
	# 适配：分层含引擎 warn ×0.75 / 废 ×0.50、V-33 载重、V-34 油料；对方的 LOG.4 后勤乘回去
	return VehicleDrive.accel_rate(self) * LogiVehicleBridge.accel_mult(self)


# ---------------------------------------------------------------- 飞行读数（V-56）

## 是飞行器吗（档位带 `flight` 段）。UI / 交互拿它决定要不要显示高度那几行。
func is_aircraft() -> bool:
	return VehicleFlight.is_aircraft(self)


## 离地高度 m。地面档位恒 0，调用方不必自己分档。
func altitude() -> float:
	return VehicleFlight.altitude(self)


## 升降速度 m/s（正 = 爬升）
func climb_rate() -> float:
	return VehicleFlight.climb_rate_now(self)


## 飞行阶段：grounded / takeoff / climb / cruise / descend / touchdown
func flight_phase() -> String:
	return VehicleFlight.phase_name(self)


## 还浮在空中吗（起降中与空中都算）—— V-57 拿它拒绝 E 离机。
func is_airborne() -> bool:
	return VehicleFlight.airborne(self)


## V-57 ｜ 舱门开没开：地面档位恒 true（一直是"接地"），
## 飞行器只有真正落到 `GROUNDED` 才开门，起降中与空中一律 false。
func flight_grounded() -> bool:
	return not VehicleFlight.is_aircraft(self) or VehicleFlight.is_grounded(self)


## 能不能在这儿落地：`{"ok": bool, "why": String}`。坡度 / 净空 / 四周障碍三项表驱动。
func can_land() -> Dictionary:
	return VehicleFlight.can_land(self)


# ---------------------------------------------------------------- 拖拽（V-39）

## 把 target 挂上绞盘。拒绝原因见 `VehicleHitch.hitch`，成功返回 {"ok": true}。
func hitch(target: Vehicle) -> Dictionary:
	var r: Dictionary = VehicleHitch.hitch(self, target)
	return r


## 解挂（绳断 / 手动松开都走这里）。没挂绳返回 false。
func unhitch() -> bool:
	return VehicleHitch.unhitch(self)


## 我在拖谁（没拖返回 null）
func towing() -> Vehicle:
	return VehicleHitch.towing(self)


## 谁在拖我（没被拖返回 null）
func towed_by() -> Vehicle:
	return VehicleHitch.towed_by(self)


## V-61 ｜ 客户端应用权威飞行读数（位姿由 `net_apply` 摆，这里只同步 HUD 用的量）
func net_apply_flight(alt: float, phase_name: String, rotor_angle := -1.0,
		spool := -1.0) -> void:
	if NetService.simulates(get_tree()):
		return
	if not VehicleFlight.is_aircraft(self):
		return
	if _flight.is_empty():
		VehicleFlight.init(self)
	_flight["altitude"] = alt
	_flight["phase"] = int(VehicleFlight.phase_by_name(phase_name))
	if spool >= 0.0:
		_flight["spool"] = spool
	if rotor_angle >= 0.0:
		_rotor_target = rotor_angle


## BUG.10：客户端旋翼按时间推进，包到了再用主机角校正；不再依赖
## `VehicleFlight.drive()`（那一段只在权威侧跑）。
func net_apply_rotor(angle: float, spool := -1.0) -> void:
	# 新包到了：直接采用主机的相位，再让 `puppet_tick` 在本端按时间推进。
	# 旋翼 12 rad/s，5–20 Hz 的包间隔本来就会跨 0.6–2.4 rad；如果每包只
	# 往目标补一半，校正会一直和本地推进互相拉扯，转速看起来像卡住。
	# 相位是纯视觉量，按包对齐不会影响飞行，也不会产生回跳。
	_rotor_angle = wrapf(angle, -PI, PI)
	_rotor_target = angle
	if spool >= 0.0:
		_rotor_spool = spool


# ---------------------------------------------------------------- 部件（§5.3）
# 适配说明：这几个对外签名保持对方的样子（2 参数调用照旧可用），实现转发到分层模块，
# 这样溢伤流血 / 四轮 tire 聚合镜像这些既有效果不会因为保留对方版本而丢掉。

func is_part_dead(part: String) -> bool:
	return VehicleDamage.is_part_dead(self, part)


func part_hp(part: String) -> float:
	return VehicleDamage.part_hp(self, part)


func part_ratio(part: String) -> float:
	return VehicleDamage.part_ratio(self, part)


## 打某个部件。返回 true = 这一下正好把它打废了
## bleed = 溢伤转流血的比例，可选、默认 0.0 → 对方既有的 2 参数调用行为不变
func damage_part(part: String, amount: float, bleed := 0.0) -> bool:
	return VehicleDamage.damage_part(self, part, amount, bleed)


## 屠夫掀车：随机挑一个还活着的部件打（§5.3），返回被打中的部件名
## 分层版会跳过四轮车 tire 聚合镜像（打真轮才有意义，镜像自己跟上）
func damage_random_part(amount: float) -> String:
	return VehicleDamage.damage_random_part(self, amount)


func repair_part(part: String, amount: float) -> float:
	return VehicleDamage.repair_part(self, part, amount)


## 啃食者拆完：残骸上的东西转手了（§4.4 状态 3）
func consume() -> void:
	if taken:
		return
	taken = true
	var salvage := get_node_or_null("Salvage")
	if salvage != null and salvage.has_method("consume"):
		salvage.call("consume")
	CombatFX.feathers(global_position + Vector3(0.0, 1.0, 0.0), Vector3.UP,
		Color(0.45, 0.28, 0.14), 10)


func heading() -> float:
	return _heading


func speed() -> float:
	return _speed


func speed_kmh() -> float:
	return _speed * 3.6


func has_hardpoint() -> bool:
	return _build != null
## 第 index 席有没有某个权限位（VehicleDefs.CAP_*）
func seat_can(index: int, cap: String) -> bool:
	return VehicleDefs.seat_can(def_id, index, cap)


## 这个档位有没有这个角色的席位（VehicleDefs.ROLE_*）
func has_role(role: String) -> bool:
	return VehicleDefs.has_role(def_id, role)


## 走近 / 骑乘时显示的那句提示（origin 的 promptText 唯一真源范式）
func prompt_text() -> String:
	return str(def.get("prompt", "按 E 驾驶"))


# ---------------------------------------------------------------- 驾驶（→ vehicle_drive.gd）



## 当前车头朝向（弧度）




## 极速（部件 / 导线草 / 核心装车的乘区都在 `VehicleDrive.max_speed()` 里）


## 加速度。引擎废了就只剩半口气（§5.3）


## `accel_rate()` 的短名（外部有按 `accel()` 叫的，语义同一个）
func accel() -> float:
	return VehicleDrive.accel_rate(self)


# ---------------------------------------------------------------- 部件（→ vehicle_damage.gd）







## 打某个部件。`bleed` > 0 = 打穿的溢出按比例灌入 hull（V-13）；默认迁移语义


## V-14 ｜ B2 症状分档：0 健康 / 1 warn / 2 dead（详见 `VehicleDamage.symptom_level`）
func symptom_level(part: String) -> int:
	return VehicleDamage.symptom_level(self, part)


## V-16 ｜ 油箱烧着了没 + 剩余倒计时（UI / 弃车提示用）
func is_burning() -> bool:
	return VehicleDamage.is_burning(self)


func fuse_left() -> float:
	return VehicleDamage.fuse_left(self)


## V-12 ｜ 子弹 / 爆炸的伤害入口（Bullet 走 `hurt(DamageInfo)` 鸭子类型找到这里）：
## 命中点 → 分区映射 → 软目标倍率 → 溢流结算。爆炸类伤害可在漏油时点燃油箱。
## 车没有 HealthComponent，不做护甲 / 暴击结算：金额 = damage_value
## （已含枪的距离衰减）；`final_damage` 只有走过 HealthComponent 的目标才有值，
## 有就优先用。暴击 / 部位倍率对载具暂不生效（原创取舍，差异表会标）。
func hurt(info: DamageInfo) -> bool:
	if destroyed:
		return false
	# BUG.43 复修 ｜ C4：载具伤害只在权威侧结算。旧实现让客户端子弹直接改
	# 本地镜像车的 parts，服务器权威车却毫发无损 —— 两端各算一份、互相打架，
	# 客户端分区条闪一下又被权威值盖回去，服务器也永远不会走到 destroy()，
	# 于是 BUG.43 的销毁终态压根没有机会广播。客户端只保留命中反馈，
	# 真实读数等位姿包 [17]/[18] 或权威快照下发。无服务的工具场景
	# `simulates()` 返回 true，单机 / 内嵌服 / 专用服全部照旧结算。
	if not NetService.simulates(get_tree()):
		return true
	var amount := info.final_damage if info.final_damage > 0.0 else info.damage_value
	var explosive := info.is_explosion
	for ef in info.element_factors:
		if int((ef as Dictionary).get("element", -1)) == int(WeaponDefs.Element.FIRE):
			explosive = true
	VehicleDamage.hit_at(self, info.damage_point, amount, explosive)
	return true


## 屠夫掀车：随机挑一个还活着的部件打（§5.3），返回被打中的部件名




func apply_damage(amount: float) -> void:
	VehicleDamage.apply_damage(self, amount)


func repair(amount: float) -> float:
	return VehicleDamage.repair(self, amount)


## 啃食者拆完：残骸上的东西转手了（§4.4 状态 3）


## 损毁。有测试（`tools/s9_faction_smoke.gd`）直接点这个名字，所以这里保留转发，
## 真正的爆炸 / 弹人 / 转残骸过程见 `VehicleDamage.destroy()`
## V-25 ｜ 车"瘫了"没：引擎废了或轮子全废（详见 `VehicleDamage.is_immobile`）。
## 瘫车放宽换席的速度门（V-24），且全员都能换座后下车，不会被困在开不动的车里。
func is_immobile() -> bool:
	return VehicleDamage.is_immobile(self)




# ---------------------------------------------------------------- 座位（→ vehicle_crew.gd）

## 鸭子类型座位契约（V-04 文档化）：四条必选 + 两条可选，完整说明见
## `VehicleCrew.SEAT_CONTRACT`。表放在那一层，是因为上下车的判定都在那儿。
const SEAT_CONTRACT := VehicleCrew.SEAT_CONTRACT


## V-04 加固：上车前先把必选方法查一遍，少一个就拒绝 + 报错（见 `VehicleCrew`）
static func fulfills_seat_contract(p: Node) -> bool:
	return VehicleCrew.fulfills_seat_contract(p)


func rider_count() -> int:
	return VehicleCrew.rider_count(self)


func is_full() -> bool:
	return VehicleCrew.is_full(self)


func is_seat_free(index: int) -> bool:
	return VehicleCrew.is_seat_free(self, index)


## 自动寻位：司机位优先、余位递补；全满返回 -1
func first_free_seat() -> int:
	return VehicleCrew.first_free_seat(self)


## 第一个"该角色且空着"的席位；没有返回 -1（V-26 自动副驾按这个补位）
func first_free_seat_with_role(role: String) -> int:
	return VehicleCrew.first_free_seat_with_role(self, role)


func seat_of(player: Node) -> int:
	return VehicleCrew.seat_of(self, player)


func has_rider(player: Node) -> bool:
	return VehicleCrew.has_rider(self, player)


func rider_at(index: int) -> Node:
	return VehicleCrew.rider_at(self, index)


## seat < 0 = 自动寻位；成功返回座号，失败返回 -1
## 适配说明：走分层模块（V-04 座位契约校验 / V-23 车长视野都在里面），同时保留对方的 NET-15 联机事件上报
func enter(player: Node, seat := -1) -> int:
	# V-57：起降中与空中不许登机 —— 舱门只在接地后开
	if not flight_grounded():
		return -1
	# VEH.4：车库提的车是队伍资产，别的阵营开不走（GM / 关卡摆的车没有归属，照旧）
	if not VehicleShop.can_board(self, player):
		return -1
	var i := VehicleCrew.enter(self, player, seat)
	if i >= 0:
		_note_event(0, player)
	return i


func exit(player: Node) -> bool:
	# 手动离车允许空中/行驶中执行，危险由乘员专属伤害结算。
	var ok := VehicleCrew.exit(self, player, true)
	if ok:
		_note_event(2, player)
	return ok


## 换座：先下车再上目标座；目标座被占要坐回原座，不能把人丢在车外
func swap_seat(player: Node, target: int) -> bool:
	# 换座仍沿用接地门禁，不能借手动跳车入口触发创伤或丢失原座位。
	if not flight_grounded():
		return false
	var from := seat_of(player)
	if from < 0 or target == from:
		return false
	if target < 0 or target >= seat_count() or not is_seat_free(target):
		return false
	# 直接走乘员层：`enter()` 会多发一条"登车"事件，换座只该有一条换座事件。
	VehicleCrew.exit(self, player)
	if VehicleCrew.enter(self, player, target) < 0:
		VehicleCrew.enter(self, player, from)
		return false
	_note_event(1, player)
	return true


## NET-15：登车 / 换座 / 下车是全服事件（谁上了哪台车，所有人都要知道）。
## 这三个入口只在权威侧跑（客户端座位由 `net_apply_seats` 摆），这里发事件刚好。
func _note_event(verb: int, player: Node) -> void:
	if player is Player and NetService.simulates(get_tree()):
		var ns := NetService.of(get_tree())
		if ns != null:
			# BUG.23：事件立即携带新座位表与座位序号，客户端不等 5 Hz 位姿包。
			ns.note_vehicle_seats(self, verb, (player as Player).net_id)


## 座位锚点（车体局部坐标）：0 = 司机，1 = 副驾，2.. = 后排
func _seat_anchor(index: int) -> Vector3:
	return VehicleDefs.seat_anchor(def, index)
func role_of(player: Node) -> String:
	return VehicleCrew.role_of(self, player)


## 可选契约 `can_fire()`：司机一律禁火，`no_rider_fire` 档位（摩托）全员禁火
func can_fire(player: Node) -> bool:
	return VehicleCrew.can_fire(self, player)


## V-21：按角色查，不再硬编码 `seat == 1` —— 挂点归 gunner 席（见 `VehicleCrew`）
func can_operate_hardpoint(player: Node) -> bool:
	return VehicleCrew.can_operate_hardpoint(self, player)


# ---------------------------------------------------------------- 后勤（→ vehicle_logistics.gd）

func trunk_slots() -> int:
	return VehicleLogistics.trunk_slots(self)


func trunk() -> Inventory:
	return VehicleLogistics.trunk(self)


func has_trunk() -> bool:
	return VehicleLogistics.has_trunk(self)


func refuel(amount: float) -> float:
	return VehicleLogistics.refuel(self, amount)




func hardpoint_mag_size() -> int:
	return VehicleLogistics.hardpoint_mag_size(self)


func hardpoint_ammo() -> int:
	return VehicleLogistics.hardpoint_ammo(self)


func hardpoint_name() -> String:
	return VehicleLogistics.hardpoint_name(self)


func is_gripped() -> bool:
	return VehicleLogistics.is_gripped(self)


func set_gripped(on: bool) -> void:
	VehicleLogistics.set_gripped(self, on)


## 弹药箱补给：弹仓是车的资源，补给量按"还能装多少"夹，不会溢出
func reload_hardpoint(rounds: int) -> int:
	return VehicleLogistics.reload_hardpoint(self, rounds)


## V-31 专属弹槽（只收弹药箱；没有挂点的档位返回 null）与弹仓外的备弹发数
func ammo_bay() -> Inventory:
	return VehicleCargo.bay(self)


func hardpoint_reserve() -> int:
	return VehicleCargo.reserve_rounds(self)


## V-33 载重 load = 已用格 / 总格（0~1；乘区见 VehicleCargo，空载恰好不影响任何数值）
func load_ratio() -> float:
	return VehicleCargo.load_ratio(self)


## V-34/V-35 按油料类型加油（油箱里有别的油返回 0，得先 `siphon()` 抽干）
func refuel_with(amount: float, type: String) -> float:
	return VehicleFuel.refuel_with(self, amount, type)


func siphon() -> float:
	return VehicleFuel.siphon(self)


# ---------------------------------------------------------------- 软管（V-36）

## 这个档位有没有软管（今天只有油罐车有）
func has_hose() -> bool:
	return VehicleHose.has_hose(self)


## 连接距离上限（m），世界坐标中心距
func hose_range() -> float:
	return VehicleHose.hose_range(self)


## 泵油速率（油量/秒）
func hose_rate() -> float:
	return VehicleHose.hose_rate(self)


func hose_connected() -> bool:
	return VehicleHose.is_hose_connected(self)


## 现在连着谁；没连返回 null
func hose_target() -> Node:
	return VehicleHose.target_of(self)


## 插管到目标（车辆或发电机）。成不成都返回 bool，UI 直接拿它说话
func hose_connect(target: Node) -> bool:
	return VehicleHose.connect_to(self, target)


func hose_disconnect() -> void:
	VehicleHose.disconnect_hose(self)


## 上一次断开的原因（连着时是空串）
func hose_note() -> String:
	return VehicleHose.note_of(self)


# ---------------------------------------------------------------- 车载挂点

func _setup_hardpoint() -> void:
	var hpd := def.get("hardpoint", {}) as Dictionary
	if hpd.is_empty():
		return
	var w := WeaponRegistry.weapon_by_id(str(hpd.get("weapon", "")))
	if w == null:
		push_warning("[vehicle] 挂点武器缺失: %s" % str(hpd.get("weapon", "")))
		return
	_build = WeaponRegistry.build_weapon(w)
	_hp_mag = int(hpd.get("mag", 60))
	_hp_ammo = _hp_mag
	if _muzzle == null:
		_muzzle = Node3D.new()
		_muzzle.name = "Muzzle"
		add_child(_muzzle)
		var mount: Variant = hpd.get("muzzle", null)
		if mount is Vector3:
			_muzzle.position = mount
		else:
			_muzzle.position = Vector3(0.0, float(def.get("height", 1.3)) + 0.55,
				float(def.get("length", 3.2)) * 0.22)
	var tip: Variant = hpd.get("tip", null)
	if tip is Vector3 and _muzzle_tip == null:
		_muzzle_tip = Node3D.new()
		_muzzle_tip.name = "MuzzleTip"
		_muzzle.add_child(_muzzle_tip)
		_muzzle_tip.position = tip


## 实际出弹点：整车 GLB 炮塔用枪管顶端的 BarrelTip，
## 真模型炮塔用 `MuzzleTip`，旧车 / 程序化枪架用 `Muzzle`。
func hardpoint_muzzle_position() -> Vector3:
	# V-49：子弹与枪口特效都从炮塔枪管顶端出发，不再用悬在车顶上方的 Muzzle。
	var barrel: Variant = VehicleTurretVisual.barrel_tip_position(self)
	if barrel is Vector3:
		return barrel
	if _muzzle_tip != null and is_instance_valid(_muzzle_tip):
		return _muzzle_tip.global_position
	if _muzzle != null and is_instance_valid(_muzzle):
		return _muzzle.global_position
	return global_position


## V-27 ｜ 这个档位的武器站射界（度），见 `VehicleDefs.hardpoint_arc_deg`。
func hardpoint_arc_deg() -> float:
	return VehicleDefs.hardpoint_arc_deg(def_id)


## V-27 ｜ 把世界方向钳进枪架的实际射界，返回枪架**真正能指向**的方向。
## 车身中轴算 0°，超出 ±arc 的部分被压到边界上 —— 枪架转不过去就是转不过去。
## 全回转（arc ≥ 180）原样返回；固定枪架（arc = 0）永远返回车头方向。
## ⚠ 只做水平面：枪架不俯仰。
func hardpoint_clamp_dir(dir: Vector3) -> Vector3:
	var arc := hardpoint_arc_deg()
	if arc >= 180.0:
		return dir
	var fwd := Vector3(sin(_heading), 0.0, cos(_heading))
	var flat := Vector3(dir.x, 0.0, dir.z)
	if flat.length_squared() < 0.000001:
		return fwd
	var a := fwd.signed_angle_to(flat.normalized(), Vector3.UP)
	a = clampf(a, -deg_to_rad(arc), deg_to_rad(arc))
	return fwd.rotated(Vector3.UP, a)


## 挂点开火：扣车体弹仓（不扣射手背包），枪口 = 车体挂点锚点，
## 散布 = 挂点系数 × 车速因子（1 + 0.5·|v|/vmax）。
##
## `spread_override` > 0 时在挂点自身系数上**再乘一层** —— V-26 自动副驾打 ×2.0
## （无人操持就该更散，这是它为"省一个人"付的代价）。默认 0 = 不覆盖，
## 手动开火的手感一分不变。
func try_fire_hardpoint(dir: Vector3, spread_override := 0.0,
		aim_point := Vector3.INF) -> bool:
	if not has_hardpoint() or destroyed or _hp_timer > 0.0:
		return false
	# V-18 挂点三档症状：dead = 硬点失效（扣不下扳机）；warn = 偶发卡壳
	if VehicleDamage.mount_level(self) == 2:
		Sfx.play_click()
		return false
	if _hp_ammo <= 0:
		# V-31：弹仓空了先从专属弹槽续（续上了这一下也要等续弹耗时）；弹槽也空才是真没弹
		if VehicleCargo.feed_hardpoint(self) <= 0:
			Sfx.play_click()
		return false
	# V-18 warn 档：每发按概率卡壳（卡了这发不算，弹仓不扣）
	if VehicleDamage.mount_level(self) == 1 \
			and randf() < VehicleDamage.mount_jam_chance(self):
		Sfx.play_click()
		return false
	_hp_ammo -= 1
	var stats := _build.resolve()
	_hp_timer = 60.0 / maxf(stats.rpm, 1.0)
	if _hp_ammo <= 0:
		VehicleCargo.feed_hardpoint(self)
	# V-27：先钳进射界 —— 枪架转不过去的方向，就沿钳到边界后的方向打出去。
	# `aim_point` 不是 INF 时（自动副驾）保留俯仰：挂在 2m 高的枪口如果只平射，
	# 会从矮敌人的头顶飞过去。手动开火仍走原来的水平弹道。
	var muzzle_pos := hardpoint_muzzle_position()
	var shot_dir := hardpoint_clamp_dir(dir).normalized()
	if aim_point != Vector3.INF and _muzzle != null:
		var to_target := aim_point - muzzle_pos
		var horiz := Vector3(to_target.x, 0.0, to_target.z)
		if horiz.length_squared() > 0.000001:
			var clamped := hardpoint_clamp_dir(horiz.normalized())
			var pitch := atan2(to_target.y, horiz.length())
			shot_dir = Vector3(clamped.x * cos(pitch), sin(pitch),
				clamped.z * cos(pitch)).normalized()
	var speed_factor := 1.0 + 0.5 * absf(_speed) / maxf(max_speed(), 0.001)
	# V-27 枪架视觉跟随：枪口节点转到实际射向（已钳制过）。
	# V-49：全回转炮塔由 VehicleTurretVisual.step_turret() 按回转上限渐进驱动，
	# 这里不能一把把 Muzzle 拧到射向，否则炮塔瞬间跳转、下一帧又被拉回。
	if _muzzle != null and not VehicleTurretVisual.is_full_turret(self):
		_muzzle.rotation.y = atan2(shot_dir.x, shot_dir.z) - _heading
	var spread_mul := float((def.get("hardpoint", {}) as Dictionary).get("spread_mul", 1.0))
	# V-18 warn 档：散布 ×1.4（损伤层系数，乘法层栈）
	spread_mul *= VehicleDamage.mount_spread_mult(self)
	if spread_override > 0.0:
		spread_mul *= spread_override
	var spread := deg_to_rad(stats.scatter_hip) * spread_mul * speed_factor
	var b := BULLET_SCENE.instantiate() as Bullet
	b.presentation_skin = StringName((def.get("hardpoint", {}) as Dictionary).get("projectile_skin", &""))
	_scene_root().add_child(b)
	b.global_position = muzzle_pos
	b.launch(shot_dir, _build, _hardpoint_shooter(), randf_range(-spread, spread))
	CombatFX.casing(muzzle_pos, global_transform.basis.x, Color(0.85, 0.68, 0.28))
	# V-49：枪口余烟 / 闪光落在枪管顶端，与子弹同一出膛点。
	CombatFX.muzzle_smoke(muzzle_pos, shot_dir, Color(1.0, 0.86, 0.42))
	Sfx.play_shot(stats)
	# 车载重火力噪音放大 1.5 倍（origin VehicleTable.VEHICLE_HARDPOINT_NOISE_MUL）。
	# 强度和半径一起放大：更大的半径意味着更远的锈潮单位拿得到这个 POI。
	var beh := RustDefs.gun_noise(_build.data.weapon_type)
	if beh != "":
		NoiseBus.emit(beh, muzzle_pos, str(get_instance_id()),
			HARDPOINT_NOISE_MUL, HARDPOINT_NOISE_MUL)
	hardpoint_fired.emit(self)
	return true


## 硬点射击的伤害来源：优先炮手，其次其他有阵营的乘员，最后才回落到车体。
## `HealthComponent` 的阵营豁免要求来源有阵营；车体无阵营时会被当成“来源不明”，
## 对带阵营的敌人/建筑直接拦下，表现就是“自动命中但不掉血”。
func _hardpoint_shooter() -> Node:
	for i in seat_count():
		var gunner := rider_at(i) as Node
		if gunner != null and is_instance_valid(gunner) \
				and seat_role(i) == VehicleDefs.ROLE_GUNNER \
				and FactionDefs.faction_of(gunner) != "":
			return gunner
	for i in seat_count():
		var rider := rider_at(i) as Node
		if rider != null and is_instance_valid(rider) and FactionDefs.faction_of(rider) != "":
			return rider
	return self


# ---------------------------------------------------------------- 联机

## 座位表下发：0 = 空着，其余是那一格上的人的 net_id（见 `VehicleCrew`）
func seat_net_ids() -> Array:
	return VehicleCrew.seat_net_ids(self)


## 客户端落权威位姿：不再本地解算一遍驱动 ——
## 本地油门是零（本地玩家的驾驶输入已经发去服务器了），再跑一遍只会把车往回拖。
## 包与包之间由 `_net_puppet_tick` 按测得速度推进并平滑收敛，
## 否则 30 Hz 的车在 60 FPS 下会一格一跳。
func net_apply(pos: Vector3, yaw: float, spd: float, vel_h := Vector2.INF) -> void:
	net_apply_at(pos, yaw, spd, Time.get_ticks_msec() * 0.001, vel_h)


## BUG.20 ｜ 载具显隐的唯一入口：同名请求不重复写 visible，也不做逐帧 alpha 抖动。
## 服务器名册 / tombstone 只在状态真的翻转时调用，日志可直接数出一帧一闪的次数。
func set_vehicle_visible(on: bool) -> void:
	if visible == on:
		return
	visible = on
	visibility_change_count += 1
	print("[veh-visual] name=%s visible=%s count=%d frame=%d" % [name,
		"true" if on else "false", visibility_change_count,
		Engine.get_process_frames()])


## BUG.43 复修 ｜ 客户端表现层落地权威耐久 / 分区表。
## 位姿包 [17]=hp / [18]=parts 由 NetService._cli_vehicles() 写入；HUD 的
## `_process()` 每帧 queue_redraw，直接读 v.hp / v.part_ratio()，写进去即可刷新。
## 只在纯客户端生效：权威侧自己结算，不许被网络包回写覆盖；残骸是终态，
## 也不接受任何「健康」读数把已销毁的车刷回来（BUG.43 终态优先）。
func net_apply_health(hp_value: float, parts_state: Dictionary) -> void:
	if NetService.simulates(get_tree()) or destroyed:
		return
	hp = maxf(hp_value, 0.0)
	for k in parts_state:
		if parts.has(k):
			parts[k] = float(parts_state[k])


## 测试 / 重放用：用显式本地时间喂包，避免依赖真实时钟。
func net_apply_at(pos: Vector3, yaw: float, spd: float, at: float,
		vel_h := Vector2.INF) -> void:
	# BUG.43：已销毁的车是残骸，不再接受位姿插值，否则人下车了车还在飘。
	if destroyed:
		return
	# 旧包 / 工具场景没带向量：按旧 yaw 约定兜底，不影响地面车既有测试。
	var vel := vel_h
	if vel == Vector2.INF or is_nan(vel.x) or is_nan(vel.y):
		vel = Vector2(sin(yaw), cos(yaw)) * spd
	if _net_snaps.is_empty():
		_net_snaps.append({"t": at - 0.001, "pos": global_position,
			"yaw": _heading, "spd": 0.0, "vel": Vector2.ZERO})
	var last := _net_snaps[_net_snaps.size() - 1] as Dictionary
	if (last["pos"] as Vector3).distance_to(pos) > NET_SNAP_DIST:
		# 瞬移 / 重生 / 车店刷车：缓冲整段作废，直接吸附，别让相机追一条
		# 25 m 长的插值线。
		_net_snaps.clear()
		global_position = pos
		_heading = yaw
		rotation.y = yaw
		_net_snaps.append({"t": at, "pos": pos, "yaw": yaw, "spd": spd,
			"vel": vel})
		_net_has_target = true
		_net_vel = vel
		return
	_net_snaps.append({"t": at, "pos": pos, "yaw": yaw, "spd": spd,
		"vel": vel})
	# 只留最近 1 s；100 ms 缓冲不需要更长
	while _net_snaps.size() > 2 and at - float((_net_snaps[0] as Dictionary)["t"]) > 1.0:
		_net_snaps.remove_at(0)
	if _net_snaps.size() > 24:
		_net_snaps.remove_at(0)
	_net_has_target = true
	_net_target_pos = pos
	_net_target_yaw = yaw
	_net_target_speed = spd
	_net_vel = vel
	_net_stamp_ms = int(at * 1000.0)


## 客户端载具表现层插值：先按测得速度推进目标，再快速收敛。
func _net_puppet_tick(delta: float) -> void:
	_net_puppet_tick_at(delta, Time.get_ticks_msec() * 0.001)


## 采样服务器时间线。30 / 60 / 144 FPS 都只是“在同一个 t 上取同一条曲线”，
## 所以视觉速度一致；丢包时最多外推 NET_MAX_EXTRAPOLATE，不会越跑越远。
func _net_puppet_tick_at(delta: float, now: float) -> void:
	if not _net_has_target:
		return
	if _net_snaps.is_empty():
		return
	var rt := now - NET_BUFFER_SEC
	var first := _net_snaps[0] as Dictionary
	var last := _net_snaps[_net_snaps.size() - 1] as Dictionary
	var pos: Vector3 = first["pos"]
	var yaw: float = float(first["yaw"])
	var spd: float = float(first["spd"])
	var vel: Vector2 = first.get("vel", Vector2(sin(yaw), cos(yaw)) * spd)
	if rt <= float(first["t"]):
		pos = first["pos"]
	elif rt >= float(last["t"]):
		pos = last["pos"]
		yaw = float(last["yaw"])
		spd = float(last["spd"])
		vel = last.get("vel", Vector2(sin(yaw), cos(yaw)) * spd)
		var extra := minf(rt - float(last["t"]), NET_MAX_EXTRAPOLATE)
		pos += Vector3(vel.x, 0.0, vel.y) * extra
	else:
		for i in range(_net_snaps.size() - 1):
			var a := _net_snaps[i] as Dictionary
			var b := _net_snaps[i + 1] as Dictionary
			var ta := float(a["t"])
			var tb := float(b["t"])
			if rt < ta or rt > tb:
				continue
			var k := clampf((rt - ta) / maxf(tb - ta, 0.0001), 0.0, 1.0)
			pos = (a["pos"] as Vector3).lerp(b["pos"] as Vector3, k)
			yaw = lerp_angle(float(a["yaw"]), float(b["yaw"]), k)
			spd = lerpf(float(a["spd"]), float(b["spd"]), k)
			var va: Vector2 = a.get("vel", Vector2(sin(float(a["yaw"])),
				cos(float(a["yaw"]))) * float(a["spd"]))
			var vb: Vector2 = b.get("vel", Vector2(sin(float(b["yaw"])),
				cos(float(b["yaw"]))) * float(b["spd"]))
			vel = va.lerp(vb, k)
			break
	global_position = pos
	_heading = yaw
	rotation.y = _heading
	_speed = spd
	_net_vel = vel


## BUG.3 取证：当前表现位姿离最新权威包多远（测试 / netstat 用）。
func net_position_error() -> float:
	if not _net_has_target:
		return 0.0
	return global_position.distance_to(_net_target_pos)


## 客户端按服务器的座位表摆人（见 `VehicleCrew`）。`seq` 由 NetService 仲裁。
func net_apply_seats(ids: Array, seq := -1) -> void:
	VehicleCrew.net_apply_seats(self, ids, seq)


# ---------------------------------------------------------------- 状态序列化（V-07）

## 把这台车的运行期状态打包成一张字典（油量 / 油料类型 / hp / 部件 / 后备箱 /
## 专属弹槽 / 席位 / 硬点余弹）。**只做读写，不做跨局**：不落盘、不接存档系统，
## 只保证 `deserialize(serialize(v))` 逐字段一致。字段表见 `VehicleState`。
func serialize() -> Dictionary:
	return VehicleState.serialize(self)


## 从 `serialize()` 出来的字典还原这台车。缺键的字段保持原样。
## 只有状态被改写，节点 / 外观 / 席位上的 mount 边车效应都不在这里重放。
func deserialize(data: Dictionary) -> void:
	VehicleState.deserialize(self, data)


# ---------------------------------------------------------------- 每帧

func _physics_process(delta: float) -> void:
	if def.is_empty():
		return
	# 跨帧保存位置，也包含被另一台车的拖挂tick移动的那一段。
	var motion_origin := _exit_motion_position if _exit_motion_sampled else global_position
	if _hp_timer > 0.0:
		_hp_timer -= delta
	# V-32 装卸读条：后备箱面板是本地操作，不分权威侧
	VehicleCargo.tick(self, delta)
	# V-55 核心搬运读条：同一条打断逻辑（停车 / 受击 / 距离），不分权威侧
	VehicleCoreMount.tick(self, delta)
	# 驱动 / 油耗 / 噪音是权威侧的事：客户端的座位上坐着 puppet，他们的
	# `get_drive_input()` 是空的，本地再解算一遍只会把车从权威位姿上拖走。
	if NetService.simulates(get_tree()):
		if not destroyed:
			if _towed_by != null and is_instance_valid(_towed_by):
				# V-39：被拖的车不走自己的位移——绳子那头（拖车的 tick）
				# 每帧带它走。这里再 move_and_slide 一次就是两个物理步打架。
				pass
			# V-56：飞行器走飞行层，地面档位路径与以前完全一致
			# V-65：固定翼优先分流，jet 永不进 VehicleFlight.drive() 的旋翼状态机
			elif VehicleJet.is_fixed_wing(self):
				VehicleJet.drive(self, delta)
			elif VehicleFlight.is_aircraft(self):
				VehicleFlight.drive(self, delta)
			else:
				_drive(delta)
		_consume(delta)
		_exit_motion_velocity = (global_position - motion_origin) / maxf(delta, 0.0001)
		# GM/存读档的非物理跳位不应变成跳车冲击；真实运动允许足够余量。
		if Vector2(_exit_motion_velocity.x, _exit_motion_velocity.z).length() > maxf(maxf(max_speed(), float(def.get("speed", 0.0))) * 1.5, 5.0) \
				or absf(_exit_motion_velocity.y) > maxf(absf(velocity.y) * 1.5 + 1.0, 12.0):
			_exit_motion_velocity = Vector3.ZERO
		_exit_motion_position = global_position
		_exit_motion_sampled = true
		_emit_noise(delta)
		# V-39：拖车每帧带一节绳（没挂绳时是空转）
		VehicleHitch.tick(self, delta)
	else:
		# 客户端：位姿由服务器下发，这里只做表现层插值
		_net_puppet_tick(delta)
		# BUG.10：非权威端旋翼也要转 —— 按复制的阶段 / spool 推进，
		# 下一包再对角度做校正。
		# V-65：固定翼（喷气机）由 VehicleJet 管表现，不进直升机旋翼状态机。
		if VehicleFlight.is_aircraft(self) and not VehicleJet.is_fixed_wing(self):
			VehicleFlight.puppet_tick(self, delta)
		# BUG.3：非驾驶端不再本地跑油耗 / 损伤 / 泵油 / 座位结算。
		# 这些状态全部由主机包驱动，客户端再跑一遍就是两个物理世界。
	_update_riders()
	_effects(delta)
	if NetService.simulates(get_tree()):
		# V-36 软管：连着就每帧过一遍断开条件再泵油
		VehicleHose.tick(self, delta)
		# V-16 油箱症状（漏油 / 点燃倒计时）与 V-43 损伤表现都在分层模块里，每帧驱动一次
		VehicleDamage.tick(self, delta)
	VehicleFX.effects(self, delta)
	if rig != null:
		var authority := NetService.simulates(get_tree())
		var steer := _drive_steer
		if authority and (float(def.get("steer_response", 0.0)) <= 0.0 or is_aircraft()):
			var driver := rider_at(0)
			steer = float(driver.get_drive_input().x) if driver != null else 0.0
		rig.advance(delta, steer, authority)


func fleet_visual_pose() -> Vector4:
	if rig == null or _body == null: return Vector4.ZERO
	return Vector4(rig.local_steer, _body.rotation.x, _body.rotation.z,
			_muzzle.rotation.y if _muzzle != null else 0.0)


func net_apply_fleet_visual(pose: Vector4) -> void:
	if rig != null and not NetService.simulates(get_tree()):
		rig.accept_pose(pose)


func _drive(delta: float) -> void:
	VehicleDrive.drive(self, delta)


## 保留原有入口，物理实现只存在于 VehicleDrive。
func _try_wheel_step(before: Vector3, want3: Vector3) -> bool:
	return VehicleDrive.try_wheel_step(self, before, want3)


func _has_support(world: World3D, rise: float) -> bool:
	return VehicleDrive.has_support(self, world, rise)


## 资源代价：油耗 + 行驶磨损。
## BUG.51：油耗改由 `VehicleFuel.settle()` 在权威侧按固定步长结算四档，
## 不再两段重复扣、也不再用 `absf(_speed) < 0.2` 把悬停/爬升/怠速整档跳过。
## 行驶磨损仍只按里程（ratio），静置时 ratio=0，与既有断言一致。
func _consume(delta: float) -> void:
	if destroyed:
		return
	VehicleFuel.settle(self, delta)
	var ratio := clampf(absf(_speed) / maxf(max_speed(), 0.001), 0.0, 1.0)
	var wear := float(def.get("wear", 0.3)) * delta * ratio
	hp = maxf(hp - wear, 0.0)
	if hp <= 0.0:
		_destroy()


## BUG.51 ｜ 油耗乘区单一来源：天气 / 载重 / 油料类型 / 后勤，各乘一次。
## `VehicleFuel.burn_rate()` 只读这里，不在分层模块里再 preload 一圈（避免环）。
func fuel_burn_factors() -> Dictionary:
	return {
		"weather": _weather_fuel(),
		"cargo": VehicleCargo.burn_mult(self),
		"octane": VehicleFuel.burn_mult(self),
		"logi": LogiVehicleBridge.fuel_mult(self),
	}


## BUG.51 ｜ 客户端落地权威油量。纯客户端才吃；序号不递增的包（迟到旧包 /
## 重连回放）直接丢，加油导致油量升高时服务器会带更大的 seq，不会被回退。
func net_apply_fuel(f: float, t: String, seq := 0) -> void:
	if NetService.simulates(get_tree()):
		return
	if not VehicleFuel.accept_fuel_seq(net_fuel_seq, seq):
		return
	if seq > 0:
		net_fuel_seq = seq
	fuel = maxf(f, 0.0)
	if t != "":
		fuel_type = t
	_fuel_mode = VehicleFuel.burn_mode(self)
	fuel_changed.emit(self, float(fuel), str(_fuel_mode), seq)


## S-57：天气对油耗的修正层。同样没有天气服务时按晴天 1.0。
func _weather_fuel() -> float:
	return WeatherService.coeff_global("vehicle_fuel", 1.0)


## 开车引怪的接线点（文档 §2.2 / §5.2）：
## 行驶 = 震动 12 / 热源 10 / 半径 90 m，是屠夫的主要诱因；
## 停车不熄火（怠速）热源仍有 8，照样会被找到。
## 写进 NoiseBus 的是一个会衰减的 POI，不是仇恨：车开走了，那个坐标就过期了。
func _emit_noise(delta: float) -> void:
	if destroyed:
		return
	var src := str(get_instance_id())
	if absf(_speed) > 0.2:
		_noise_timer -= delta
		if _noise_timer <= 0.0:
			_noise_timer = clampf(float(def.get("noise_interval", 3.0)), 0.8, 2.0)
			NoiseBus.emit("vehicle_move", global_position, src)
			noise_emitted.emit(global_position, _noise_radius("vehicle_move"))
		return
	if rider_count() > 0:
		_noise_timer -= delta
		if _noise_timer <= 0.0:
			_noise_timer = 1.5
			NoiseBus.emit("vehicle_idle", global_position, src)
			noise_emitted.emit(global_position, _noise_radius("vehicle_idle"))
		return
	_noise_timer = 0.0


func _noise_radius(behavior: String) -> float:
	return float(RustDefs.noise_of(behavior).get("radius", 0.0))


func _update_riders() -> void:
	for i in _seats.size():
		var p := _seats[i] as Node
		if p == null or not is_instance_valid(p):
			continue
		p.apply_seat(to_global(_seat_anchor(i)), _heading, i == 0)


func _effects(delta: float) -> void:
	if destroyed:
		return
	if hp < float(def.get("hp_max", 100.0)) * 0.3:
		_smoke_timer -= delta
		if _smoke_timer <= 0.0:
			_smoke_timer = 0.7
			CombatFX.flame_puff(global_position + Vector3(0.0, float(def.get("height", 1.3)), 0.0),
				Color(0.32, 0.32, 0.34))


func _destroy() -> void:
	if destroyed:
		return
	# BUG.43 ｜ 旧内联销毁路径是第二条出口（行驶磨损把 hp 磨到 0 时走这里）。
	# 它不解乘员创伤、不上报座位序号，联机下会让客户端永久停在旧座位表上。
	# 统一转发到 VehicleDamage.destroy()，单机与联机从此共用同一条销毁链。
	VehicleDamage.destroy(self)
	# 旧路径独有的后勤掉落语义保留（不属于销毁链本身，别混进分层模块）。
	LogiVehicleBridge.drop_salvage(self)


## BUG.43 ｜ 权威侧销毁后的唯一上报点。由 VehicleDamage.destroy() 在
## 乘员已弹出、残骸已刷完之后调用；纯客户端永远不会走到这里（C4）。
func note_destroyed() -> void:
	if not NetService.simulates(get_tree()):
		return
	var ns := NetService.of(get_tree())
	if ns != null and ns.has_method("note_vehicle_destroyed"):
		ns.call("note_vehicle_destroyed", self)


## BUG.43 ｜ 客户端表现层终态收口：服务器说这车毁了，就一次性把
## 乘员 / 座位表 / 外观 / 组关系全部收敛，且幂等、不发任何世界事件。
## 不触发 vehicle_destroyed（掉核心、噪声、回收点都归权威侧），
## 也不重放伤害 —— 客户端只画结果。
func net_apply_destroyed() -> void:
	# 权威快照的 deserialize() 可能已经先把 destroyed 写成 true，所以
	# 「是否已收口」要按残骸外观是否已刷判断，不能按 destroyed 判断。
	var was_applied := _wreck_applied
	destroyed = true
	_fuel_burning = false
	_speed = 0.0
	_net_has_target = false
	# 走既有座位落地路径：把还挂在座位上的人逐个 dismount，顺带清车长视野与标记。
	var empty: Array = []
	empty.resize(_seats.size())
	empty.fill(0)
	VehicleCrew.net_apply_seats(self, empty, -1)
	if was_applied:
		return
	remove_from_group("vehicle")
	add_to_group("wreck")
	apply_wreck()
	rider_changed.emit(self)


# ---------------------------------------------------------------- 外观（占位几何体）

## 外观的构建 / 残骸刷色在ehicle_body.gd；这里只留对外入口（VehicleDamage.destroy() 调它）
func apply_wreck() -> void:
	VehicleBody.apply_wreck(self)


## BUG.20 ｜ 旧内联外观路径只转发到 VehicleBody：保留调用签名，绝不再建第二套 Body。
func _build_visual() -> void:
	VehicleBody.build_visual(self)


func _build_collision() -> void:
	VehicleBody.build_collision(self)


func _scene_root() -> Node:
	var n := get_tree().current_scene
	return n if n != null else self

# BUG.20 ｜ 旧内联外观和碰撞构建已删除，单入口是 VehicleBody。


func _apply_wreck() -> void:
	VehicleBody.apply_wreck(self)
