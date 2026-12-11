class_name VehicleDamage
extends RefCounted
## 载具损伤层（V-05 分层）：部件耐久、车体耐久、损毁转残骸。
##
## 全是静态函数，第一个参数 `v` 是那台 `Vehicle`。部件表 `v.parts` /
## `v.parts_max` 和 `v.hp` / `v.destroyed` 仍然挂在车身上（外部 UI 直接读），
## 这里只放"怎么扣、怎么修、什么时候炸"。
##
## 文档 §5.3：屠夫不直接摧毁载具，它拆部件；部件归零才失效。
## 文档 §4.4 状态 3：残骸被啃食者掏空后 `taken = true`。
##
## V-11~V-18 分区损伤（甲线）：
##   * 部件集按档位给 `VehicleParts.part_set(tier)`（摩托走 tire 分支，不套四轮）；
##   * 四轮车的 "tire" 是四轮的**只读聚合镜像**（取最低），挂在 parts 里只为
##     保住迁移契约（rust_test / GM 面板 / 老断言原样能跑）；
##   * `hit_at()` 是子弹的入口：命中点 → 局部坐标 → 分区 → 部件（V-12），
##     结算 = 软目标倍率 → 吸收 → 溢出按 bleed 灌 hull（V-13/V-17）；
##   * 症状分档（V-14 B2）：ratio < warn_ratio 触发 warn，= 0 触发 dead，
##     全部数值表驱动（vehicle_parts.tres），健康车（ratio = 1）零症状。

# 同 `vehicle.gd`：用 preload 引同层模块，不依赖 `.godot` 的全局类缓存
const VehicleCrew := preload("res://games/duckov/scripts/vehicle/vehicle_crew.gd")
const VehiclePartsX := preload("res://games/duckov/scripts/vehicle/vehicle_parts.gd")
## V-38 残骸回收：损毁时挂一个可搜的回收点（复用 S5 尸体转手 / SearchState 协议）
const VehicleSalvage := preload("res://games/duckov/scripts/vehicle/vehicle_salvage.gd")

## V-12 ｜ 轮区顶：局部 y 低于此高度且 |x| 够宽算打轮子（参数由 def 的
## length/width/height 推，不建真实几何分区；0.55 m ≈ 轮半径 0.34 + 悬挂）
const WHEEL_ZONE_TOP := 0.55
## V-12 ｜ 挂点锚点的命中半径：靠近车顶武器站算打挂点
const MOUNT_ANCHOR_RADIUS := 0.8
## V-16 ｜ 点燃预警的特效间隔（秒）
const FIRE_WARN_INTERVAL := 0.4

## 地面碰撞首轮标定：低于 3 m/s 的法向接近不扣血；9 m/s 正撞约扣部件28.8、整体21.6。
## 只按法向冲击计，不拿沿墙切向车速处罚擦墙。结构伤害封顶60，整体基础为结构的75%。
const COLLISION_SAFE_SPEED := 3.0
const COLLISION_DAMAGE_SCALE := 0.8
const COLLISION_DAMAGE_CAP := 60.0
const COLLISION_HP_RATIO := 0.75
const COLLISION_COOLDOWN := 0.5
## 接触偶尔会在相邻物理帧丢失；连续脱离0.2秒才重置同一障碍物的首次接触。
const COLLISION_SEPARATION_TIME := 0.2


## 飞行器撞击共用入口。incoming是move前世界速度，不能用触地/失速收口后已归零的垂速。
## 阈值为本项目街机标定，不是参考游戏公开的物理常数。
static func air_collision(v, incoming: Vector3, delta: float) -> void:
	if v == null or v.destroyed or not v.is_aircraft() or not NetService.simulates(v.get_tree()):
		return
	var config := v.def.get("air_crash", {}) as Dictionary
	var state: Dictionary = v._flight
	var cooldown := maxf(float(state.get("air_cooldown", 0.0)) - delta, 0.0)
	var contacts: Dictionary = state.get("air_contacts", {})
	var separation := float(config.get("separation", 0.2))
	for id in contacts.keys():
		var age := float(contacts[id]) + delta
		if age > separation:
			contacts.erase(id)
		else:
			contacts[id] = age
	var seen: Dictionary = {}
	var worst_damage := 0.0
	var fatal := false
	var impact_point := Vector3.ZERO
	for i in v.get_slide_collision_count():
		var collision: KinematicCollision3D = v.get_slide_collision(i)
		var id := collision.get_collider_id()
		seen[id] = true
		if contacts.has(id):
			continue
		var normal := collision.get_normal()
		var relative := incoming - collision.get_collider_velocity()
		var normal_speed := maxf(-relative.dot(normal), 0.0)
		var landing := normal.y >= 0.65
		var safe := float(config.get("landing_safe" if landing else "obstacle_safe", 3.0 if landing else 2.0))
		var lethal := float(config.get("landing_fatal" if landing else "obstacle_fatal", 8.0 if landing else 12.0))
		var scale := float(config.get("landing_damage" if landing else "obstacle_damage", 8.0 if landing else 3.0))
		var damage := scale * pow(maxf(normal_speed - safe, 0.0), 2.0)
		var lethal_hit := normal_speed >= lethal
		# 直升机高速横移落地也危险；固定翼不配置这项，正常水平滑跑不被当坠机。
		var horizontal_fatal := float(config.get("land_horizontal_fatal", 0.0))
		if landing and relative.y < -0.05 and horizontal_fatal > 0.0:
			var horizontal := Vector2(relative.x, relative.z).length()
			var over := maxf(horizontal - float(config.get("land_horizontal_safe", 4.0)), 0.0)
			damage = maxf(damage, float(config.get("land_horizontal_damage", 2.0)) * over * over)
			lethal_hit = lethal_hit or horizontal >= horizontal_fatal
		# 非致命冷却不能成为撞向另一栋楼的短暂无敌；同一接触仍由contacts去重。
		if cooldown > 0.0 and not lethal_hit:
			continue
		if lethal_hit or (not fatal and damage > worst_damage):
			fatal = lethal_hit
			worst_damage = damage
			impact_point = collision.get_position()
	for id in seen:
		contacts[id] = 0.0
	state["air_contacts"] = contacts
	state["air_cooldown"] = cooldown
	if not fatal and worst_damage <= 0.0:
		return
	state["air_cooldown"] = float(config.get("cooldown", 0.5))
	if fatal:
		destroy(v)
	else:
		var part := zone_at(v, impact_point)
		apply_damage(v, worst_damage)
		if not v.destroyed:
			damage_part(v, part, worst_damage * 0.6, VehiclePartsX.bleed_ratio(v.def_id, part))
	# BUG.43：乘员创伤已统一收进 destroy()，这里不再单独施加，
	# 否则坠机（fatal）会走两遍同一笔伤害。


## 唯一地面位移出口在完成 move_and_slide / 爬阶后调用。
## incoming_velocity 必须是碰撞前真实速度，不能用碰撞急停后回写的标量_speed。
## floor/坡面支撑、成功爬阶不伤；同帧只结算最强的新障碍接触，持续顶墙不重复扣。
static func drive_collision(v, incoming_velocity: Vector3, delta: float, stepped := false) -> void:
	if v == null or v.destroyed or v.is_aircraft():
		return
	v._collision_cooldown = maxf(float(v._collision_cooldown) - delta, 0.0)
	for collider_id in v._collision_contacts.keys():
		var age := float(v._collision_contacts[collider_id]) + delta
		if age > COLLISION_SEPARATION_TIME:
			v._collision_contacts.erase(collider_id)
		else:
			v._collision_contacts[collider_id] = age
	var strongest := COLLISION_SAFE_SPEED
	var impact_point := Vector3.ZERO
	var contacts_this_frame: Dictionary = {}
	for i in v.get_slide_collision_count():
		var contact: KinematicCollision3D = v.get_slide_collision(i)
		var normal := contact.get_normal()
		# 只处理墙/障碍立面；地板、可行驶斜坡和落地支撑不是车体冲撞。
		if absf(normal.y) > 0.65:
			continue
		var collider_id := contact.get_collider_id()
		var fresh: bool = not v._collision_contacts.has(collider_id)
		# 同一障碍可能提供多条slide；按帧开始时的接触集判新旧，不能让第一条
		# 轻擦抢先登记，从而漏掉同障碍后续更强的正面撞击。
		contacts_this_frame[collider_id] = true
		if not fresh or stepped or float(v._collision_cooldown) > 0.0:
			continue
		var relative := incoming_velocity - contact.get_collider_velocity()
		relative.y = 0.0
		var normal_speed := maxf(-relative.dot(normal), 0.0)
		if normal_speed > strongest:
			strongest = normal_speed
			impact_point = contact.get_position()
	for collider_id in contacts_this_frame:
		v._collision_contacts[collider_id] = 0.0
	if strongest <= COLLISION_SAFE_SPEED:
		return
	var excess := strongest - COLLISION_SAFE_SPEED
	var amount := minf(COLLISION_DAMAGE_SCALE * excess * excess, COLLISION_DAMAGE_CAP)
	var part := zone_at(v, impact_point)
	# 碰撞不是枪弹，不套油箱软目标倍率、不点燃；整体hp明确走已有损伤入口，
	# 避免地面damage_hp_mult默认0把HUD耐久屏蔽掉。bleed只入parts.hull，不再扣hp。
	v._collision_cooldown = COLLISION_COOLDOWN
	apply_damage(v, amount * COLLISION_HP_RATIO)
	# apply_damage可能已摧毁低耐久车辆，damage_part自身也有destroyed守卫。
	if not v.destroyed:
		damage_part(v, part, amount, VehiclePartsX.bleed_ratio(v.def_id, part))

## V-67 ｜ 受击来源 → 车体耐久的权重。正常使用（行驶磨损）不在这里，
## 它走 `vehicle.gd::_consume()` 的 `wear × Δt × ratio`（0.2 HP/s 的慢性损耗）。
## 两条路都写同一个 `v.hp`，但量级天然不同：磨损按秒、受击按发。
##   bullet    枪弹          1.00
##   explosion 爆炸 / 火箭   1.15（比枪弹更"伤整体"）
##   flip      屠夫掀车      0.45（拆部件为主，只顺带磨一点车体）
##   gm        GM 面板       1.00
const HP_SOURCE_MULT := {
	"bullet": 1.0, "explosion": 1.15, "flip": 0.45, "gm": 1.0,
}


## V-67 ｜ 受击同时扣车体耐久。三个乘区：档位总系数 × 来源权重 × 部位权重。
## 总系数读 `VehicleParts.num("damage_hp_mult", def_id)`（表驱动，默认 0 = 关闭）：
##   * 地面六档默认 0 → 完全保持迁移现状，V-49 六档 0 偏差不受影响；
##   * 飞行器在 `vehicle_parts.tres` 的 by_id 里开启 → 打哪都会动 HUD 那行「耐久」。
## `amount` 传**原始伤害**（不叠 soft_mult，避免油箱倍率二次放大）。
## 返回实际扣掉的耐久；hp 归零走 `destroy()`，与部件 hull 归零同一个爆炸出口。
static func apply_hp_damage(v, amount: float, source: String, part := "") -> float:
	if v == null or v.destroyed or amount <= 0.0:
		return 0.0
	var k := VehiclePartsX.num("damage_hp_mult", v.def_id, 0.0)
	if k <= 0.0:
		return 0.0
	var src := float(HP_SOURCE_MULT.get(source, 1.0))
	var zone := VehiclePartsX.hp_zone_weight(v.def_id, part)
	var dmg := amount * k * src * zone
	v.hp = maxf(float(v.hp) - dmg, 0.0)
	if float(v.hp) <= 0.0:
		destroy(v)
	return dmg


## `_ready()` 里按载具自己的部件表铺开耐久。
## V-01：数值改读 `data/tuning/vehicle_parts.tres`，不再借道锈潮的 RustDefs。
## V-11：部件集按档位扩展；四轮车额外挂 "tire" 聚合镜像（见类头注释）。
static func init_parts(v) -> void:
	v.parts.clear()
	v.parts_max.clear()
	for k in VehiclePartsX.part_set(v.def_id):
		v.parts[k] = VehiclePartsX.part_hp(v.def_id, k)
		v.parts_max[k] = VehiclePartsX.part_hp(v.def_id, k)
	_sync_tire_alias(v)


## 四轮车：把 "tire" 镜像同步成四轮里的最低值（只读聚合，别直接打它）。
## 摩托的 "tire" 是真部件，不动。
static func _sync_tire_alias(v) -> void:
	if not v.parts.has("wheel_fl"):
		return
	var mn := 1.0e18
	var mx := 0.0
	for w in VehiclePartsX.WHEELS:
		if not v.parts.has(str(w)):
			continue
		mn = minf(mn, float(v.parts[str(w)]))
		mx = maxf(mx, float(v.parts_max[str(w)]))
	v.parts["tire"] = mn
	v.parts_max["tire"] = maxf(mx, 0.001)


static func is_part_dead(v, part: String) -> bool:
	return float(v.parts.get(part, 1.0)) <= 0.0


static func part_hp(v, part: String) -> float:
	return float(v.parts.get(part, 0.0))


static func part_ratio(v, part: String) -> float:
	return clampf(part_hp(v, part) / maxf(float(v.parts_max.get(part, 1.0)), 0.001), 0.0, 1.0)


## V-14 ｜ B2 症状分档：0 = 健康 / 1 = warn（ratio < warn_ratio）/ 2 = dead（= 0）。
## 健康车所有部件 ratio = 1 → 全 0，零症状（回归底线）。
static func symptom_level(v, part: String) -> int:
	if not v.parts.has(part):
		return 0
	var r := part_ratio(v, part)
	if r <= 0.0:
		return 2
	if r < VehiclePartsX.num("warn_ratio", v.def_id):
		return 1
	return 0


## 全车症状快照（调试面板 / UI 用）：{part: level}
static func symptoms(v) -> Dictionary:
	var out: Dictionary = {}
	for k in v.parts:
		out[str(k)] = symptom_level(v, str(k))
	return out


## V-12 ｜ 命中分区映射：世界坐标 → 车体局部坐标 → 部件。
## 不建真实几何分区，参数全部由 def 的 length/width/height 推（V-47 换模型不用改）。
## 规则（方案文档 §3.1）：
##   1. 轮区：y 低且 |x| 宽 → 对应角的轮子（摩托 → tire）；
##   2. 挂点锚点半径内 → weapon_mount；
##   3. 车头（z > 0.25·L）→ engine；
##   4. 中轴低位（|z| < 0.2·L 且 y 低）→ fuel_tank；
##   5. 侧上装甲板（|x| 宽且 y 中高，原创细化：方案未定装甲分区）→ armor；
##   6. 其余 → hull。
static func zone_at(v, world_pos: Vector3) -> String:
	var local: Vector3 = v.to_local(world_pos)
	var l := float(v.def.get("length", 3.2))
	var w := float(v.def.get("width", 1.8))
	var h := float(v.def.get("height", 1.3))
	# V-67：飞行器走自己的分区（没有轮子 / 没有炮塔挂点）。地面档一行不改。
	if not (v.def.get("flight", {}) as Dictionary).is_empty():
		return _air_zone_at(v, local, l, w, h)
	# 1) 轮区（先判，最矮）
	if local.y < WHEEL_ZONE_TOP and absf(local.x) > w * 0.3:
		if v.parts.has("wheel_fl"):
			var front := local.z > 0.0
			# 左右按**驾驶员视角**：车头朝局部 +Z、Y 朝上时，驾驶员的左手是局部 +X。
			# （D 键右打 = heading 减小 = 车头往 -X 偏，见 vehicle_drive.gd，两边同一套约定）
			var left := local.x > 0.0
			if front:
				return "wheel_fl" if left else "wheel_fr"
			return "wheel_rl" if left else "wheel_rr"
		if v.parts.has("tire"):
			return "tire"  # 摩托：单 tire 分支
	# 2) 挂点锚点（有硬点的档位才有 weapon_mount 部件）
	if v.parts.has("weapon_mount"):
		var anchor := Vector3(0.0, h + 0.55, l * 0.22)
		# 真模型炮塔的枢轴不一定在车顶中轴；用实际 Muzzle 锚点，
		# 否则打炮塔会静默判成 hull / engine。旧车的默认 Muzzle 正好是上面这个点。
		if v._muzzle != null:
			anchor = v._muzzle.position
		if local.distance_to(anchor) < MOUNT_ANCHOR_RADIUS:
			return "weapon_mount"
	# 3) 车头 → 引擎
	if local.z > l * 0.25:
		return "engine"
	# 4) 中轴低位 → 油箱
	if absf(local.z) < l * 0.2 and local.y < h * 0.55 and v.parts.has("fuel_tank"):
		return "fuel_tank"
	# 5) 侧上装甲板
	if absf(local.x) > w * 0.35 and local.y > h * 0.45 and v.parts.has("armor"):
		return "armor"
	# 6) 其余 → hull
	return "hull"


## V-67 ｜ 飞行器命中分区：同样不建真实几何分区，参数全由 def 的长 / 宽 / 高推。
##   · 机顶中轴 → 主旋翼（只有旋翼机有 rotor 部件）
##   · 机尾 → 尾桨 / 尾翼
##   · 两侧中段 → 机翼（只有固定翼有 wing 部件）
##   · 机头 → 发动机；中轴低位 → 油箱；侧上 → 装甲；其余 → 机身（hull）
## ⚠ 爆炸的 damage_point 是车体中心 (0,0,0)，仍落到油箱 —— 保留既有玩法。
static func _air_zone_at(v, local: Vector3, l: float, w: float, h: float) -> String:
	if v.parts.has("rotor") and local.y > h * 0.55 and absf(local.z) < l * 0.25:
		return "rotor"
	if local.z < -l * 0.35:
		if v.parts.has("tail_rotor"):
			return "tail_rotor"
		if v.parts.has("tail"):
			return "tail"
		return "hull"
	if v.parts.has("wing") and absf(local.x) > w * 0.3 and local.y < h * 0.6:
		return "wing"
	if local.z > l * 0.25:
		return "engine"
	if absf(local.z) < l * 0.2 and local.y < h * 0.55 and v.parts.has("fuel_tank"):
		return "fuel_tank"
	if absf(local.x) > w * 0.35 and local.y > h * 0.45 and v.parts.has("armor"):
		return "armor"
	return "hull"


## V-12 入口 ｜ 一次真实命中：映射分区 → 软目标倍率 → 结算（含溢流）。
## explosive = 爆炸类伤害（油箱漏油时可点燃，V-16）。返回被打中的部件名。
static func hit_at(v, world_pos: Vector3, amount: float, explosive := false) -> String:
	if v == null or v.destroyed:
		return ""
	var part := zone_at(v, world_pos)
	var raw := maxf(amount, 0.0) * VehiclePartsX.soft_mult(v.def_id, part)
	var bleed := VehiclePartsX.bleed_ratio(v.def_id, part)
	damage_part(v, part, raw, bleed)
	# V-67：子弹 / 爆炸同时磨车体耐久。传原始 amount，不叠 soft_mult
	# （油箱倍率已经作用在部件上，再乘一次会双倍放大）。
	apply_hp_damage(v, amount, "explosion" if explosive else "bullet", part)
	# V-16 ｜ 油箱在漏（warn 及以上）时被爆炸点着 → 倒计时开始
	if explosive and symptom_level(v, "fuel_tank") >= 1 and float(v.fuel) > 0.0:
		try_ignite(v)
	return part


## 打某个部件。`bleed` > 0 时，打穿的溢出量 × bleed 灌入 hull（V-13）；
## 默认 0 = 迁移语义（打穿即止），屠夫 / GM / 老测试全部原样。
## 返回 true = 这一下正好把它打废了。
##
## ⚠ 四轮车的 "tire" 是聚合镜像：打它会均摊给四个真轮（各按各的 bleed 溢流）。
static func damage_part(v, part: String, amount: float, bleed := 0.0) -> bool:
	if v == null or v.destroyed or not v.parts.has(part):
		return false
	# 四轮车的 tire 聚合镜像 → 均摊到四个轮
	if part == "tire" and v.parts.has("wheel_fl"):
		var any := false
		for w in VehiclePartsX.WHEELS:
			if damage_part(v, str(w), amount, bleed):
				any = true
		return any
	var left := float(v.parts[part])
	if left <= 0.0:
		return false
	var raw := maxf(amount, 0.0)
	var absorbed := minf(raw, left)
	v.parts[part] = left - absorbed
	var spill := (raw - absorbed) * bleed
	_sync_tire_alias(v)
	v.part_hit.emit(v, part, raw, spill)
	if bleed > 0.0 and spill > 0.0 and part != "hull":
		# 溢流入 hull：下一发基于剩余状态结算（hull 自己 bleed = 0，不会递归）
		damage_part(v, "hull", spill, 0.0)
	if _hull_dead(v):
		destroy(v)
		return true
	if float(v.parts[part]) <= 0.0:
		CombatFX.flame_puff(v.global_position + Vector3(0.0, float(v.def.get("height", 1.3)), 0.0),
			Color(0.8, 0.45, 0.15))
		Sfx.play_impact()
		v.part_broken.emit(v, part)
		return true
	return false


static func _hull_dead(v) -> bool:
	return v.parts.has("hull") and is_part_dead(v, "hull")


## 屠夫掀车：随机挑一个还活着的部件打（§5.3），返回被打中的部件名。
## 聚合镜像 "tire"（四轮车）不参与随机 —— 打真轮才有意义，镜像会自己跟上。
static func damage_random_part(v, amount: float) -> String:
	var live: Array[String] = []
	var has_wheels: bool = v.parts.has("wheel_fl")
	for k in v.parts:
		if has_wheels and str(k) == "tire":
			continue
		if float(v.parts[k]) > 0.0:
			live.append(str(k))
	if live.is_empty():
		return ""
	var pick: String = live[randi() % live.size()]
	# GM 面板 / 啃食者会传 1e9 这种"打废"哨兵值，不能拿它当真实伤害去扣车体耐久，
	# 否则飞行器点一下「随机打坏一部件」就整架炸掉。只按部件实际吃到的量记账。
	var absorbed := minf(amount, float(v.parts[pick]))
	damage_part(v, pick, amount)
	# V-67：掀车以拆部件为主，只顺带磨一点车体耐久（权重 0.45）
	apply_hp_damage(v, absorbed, "flip", pick)
	return pick


static func repair_part(v, part: String, amount: float) -> float:
	if not v.parts.has(part):
		return 0.0
	# 四轮车的 tire 聚合镜像 → 修四个轮，返回修好的总量
	if part == "tire" and v.parts.has("wheel_fl"):
		var total := 0.0
		for w in VehiclePartsX.WHEELS:
			total += repair_part(v, str(w), amount)
		return total
	var mx := float(v.parts_max.get(part, 1.0))
	var before := float(v.parts[part])
	v.parts[part] = minf(before + amount, mx)
	_sync_tire_alias(v)
	return float(v.parts[part]) - before


## 车体耐久：装甲中间态也扛伤（V-14）——
## warn（ratio < 0.5）×1.3；dead（= 0）×1.8（迁移键，数值不变）。
## 健康车 ratio = 1 → ×1.0，与迁移前完全一致。
static func apply_damage(v, amount: float) -> void:
	if v.destroyed:
		return
	var mul := 1.0
	if v.parts.has("armor"):
		var lvl := symptom_level(v, "armor")
		if lvl == 2:
			mul = VehiclePartsX.num("armor_damage_mult", v.def_id)
		elif lvl == 1:
			mul = VehiclePartsX.num("armor_warn_mult", v.def_id)
	v.hp = maxf(v.hp - amount * mul, 0.0)
	if v.hp <= 0.0:
		destroy(v)


static func repair(v, amount: float) -> float:
	var mx := float(v.def.get("hp_max", 100.0))
	if v.destroyed:
		return 0.0
	var before: float = v.hp
	v.hp = minf(v.hp + amount, mx)
	return v.hp - before


## 啃食者拆完：残骸上的东西转手了（§4.4 状态 3）
static func consume(v) -> void:
	if v.taken:
		return
	v.taken = true
	# V-38：回收点里的东西随残骸一起被拆走
	VehicleSalvage.clear(v)
	CombatFX.feathers(v.global_position + Vector3(0.0, 1.0, 0.0), Vector3.UP,
		Color(0.45, 0.28, 0.14), 10)


## 损毁：爆炸、弹出乘员、退出 vehicle 组进 wreck 组（残骸是啃食者的食物，§4.3）
##
## BUG.43 ｜ 全项目唯一的权威销毁出口：单机 / 内嵌服务器 / 专用服务器都走这里。
## 销毁必须一次性完成四件事，缺一件就会在联机下表现为「车炸了人还站着」：
##   ① 清空 occupant 映射并逐人 dismount（VehicleCrew.eject_all）；
##   ② 逐人走受伤 / 击倒 / 死亡规则（apply_vehicle_trauma → HealthComponent）；
##   ③ 广播同一终态（note_destroyed → NetService 座位事件 + 权威快照）；
##   ④ 刷残骸外观 / 碰撞并切组。
## 客户端不重放 ②，只按 ③ 做表现层收口（vehicle.gd:net_apply_destroyed）。
static func destroy(v) -> void:
	if v.destroyed:
		return
	v.destroyed = true
	v._fuel_burning = false
	v._speed = 0.0
	# V-67：开启统一耐久的档位（飞行器），部件 hull 崩了也让 HUD 那行耐久归零，
	# 否则会出现"车已经炸了、耐久还剩半管"。地面六档保持迁移语义，hp 一个字不动。
	if VehiclePartsX.num("damage_hp_mult", v.def_id, 0.0) > 0.0:
		v.hp = 0.0
	NoiseBus.emit("explosion", v.global_position, str(v.get_instance_id()))
	CombatFX.explosion(v.global_position + Vector3(0.0, float(v.def.get("height", 1.3)) * 0.5, 0.0),
		6.0, Color(1.0, 0.55, 0.22))
	v.remove_from_group("vehicle")
	v.add_to_group("wreck")
	# V-58 ｜ 机上的"机载稳定"随弹射一起解除：倒计时按剩余时间继续走。
	# 坠机不额外免伤（没加血），也不额外加罚（没直接判死）——"死亡按 S-76/S-03 收口"
	# 指的是倒计时自然走完或继续挨打，见 player_medical_state 的冻结注释。
	var riders: Array = []
	for s in v._seats:
		if s != null and is_instance_valid(s):
			riders.append(s)
	VehicleCrew.eject_all(v)
	for r in riders:
		var p := r as Node
		if p != null and p.has_method("get_medical_state"):
			var ms = p.call("get_medical_state")
			if ms != null and ms.has_method("set_stabilized"):
				ms.call("set_stabilized", false)
	# BUG.43 ② ｜ 销毁对全体乘员结算创伤。原先只有「直升机致命坠机」在
	# air_collision() 里对 driver/乘客补这一笔，子弹打爆 / hull 归零 / 油箱引燃
	# 全都不掉血；现在统一到唯一销毁出口，飞行器数值仍读 air_crash.crew_damage。
	# 安全区等豁免由 HealthComponent 的权威链自行裁决，不在这里绕过。
	var crew_damage := float((v.def.get("air_crash", {}) as Dictionary).get(
		"crew_damage", 200.0))
	for r in riders:
		VehicleCrew.apply_vehicle_trauma(r, crew_damage)
	# V-39：拖车毁了松绳（旧 _destroy() 的内联路径也做这一步，转发后不能丢）。
	if v.has_method("unhitch"):
		v.call("unhitch")
	v.apply_wreck()
	# V-38：残骸可拆解回收（零件 / 残油 / 剩余弹药，掉落表驱动，懒摇）
	VehicleSalvage.attach(v)
	v.rider_changed.emit(v)
	v.vehicle_destroyed.emit(v)
	# BUG.43 ③ ｜ 权威侧立即递增座位序号、广播空座位表与 destroyed 终态。
	# 用 has_method 兼容未同步 net_service 的旧客户端包，且不影响工具场景（无服务）。
	if v.has_method("note_destroyed"):
		v.call("note_destroyed")


## V-25 ｜ 车"瘫了"没：引擎废了，或（摩托）tire 废了，或（四轮）四轮全爆。
##
## 瘫车的两条豁免：换席不受速度门限制（`V-24`），且全员都能换座后下车 ——
## 一辆开不动也修不起的车不该把人活活困死在里面。
static func is_immobile(v) -> bool:
	if v == null or v.destroyed:
		return false
	if is_part_dead(v, "engine"):
		return true
	if v.parts.has("wheel_fl"):
		for w in VehiclePartsX.WHEELS:
			if not is_part_dead(v, str(w)):
				return false
		return true
	return is_part_dead(v, "tire")


# ---------------------------------------- V-14/V-15 损伤层乘区（驾驶层消费）

## 极速乘区（损伤层）。健康车 = 1.0：
##   engine warn ×0.85 / dead ×engine_speed_mult(0.70，迁移键)；
##   任一轮爆胎 ×0.45（= tire_speed_mult，与迁移断言逐键一致）；
##   warn 轮每只 ×0.92（拖滞）；摩托 tire 走单轮分支（dead 用迁移键本体）。
static func speed_mult(v) -> float:
	var m := 1.0
	if v.parts.has("engine"):
		var eng := symptom_level(v, "engine")
		if eng == 2:
			m *= VehiclePartsX.num("engine_speed_mult", v.def_id)
		elif eng == 1:
			m *= VehiclePartsX.num("engine_warn_speed", v.def_id)
	if v.parts.has("wheel_fl"):
		var dead := 0
		var warn := 0
		for w in VehiclePartsX.WHEELS:
			var lvl := symptom_level(v, str(w))
			if lvl == 2:
				dead += 1
			elif lvl == 1:
				warn += 1
		if dead > 0:
			m *= VehiclePartsX.num("wheel_dead_speed", v.def_id)
		for i in warn:
			m *= VehiclePartsX.num("wheel_warn_speed", v.def_id)
	elif v.parts.has("tire"):
		var tlvl := symptom_level(v, "tire")
		if tlvl == 2:
			m *= VehiclePartsX.num("tire_speed_mult", v.def_id)
		elif tlvl == 1:
			m *= VehiclePartsX.num("wheel_warn_speed", v.def_id)
	# V-67：飞行器部件症状 → 极速。飞行层 `VehicleFlight.drive()` / `VehicleJet`
	# 都读 v.max_speed()，所以这里一改，旋翼 / 机翼 / 尾翼废了就会真的飞不快。
	# 地面六档没有这些部件，整段跳过，V-49 零偏差。
	for ps in ["rotor", "tail_rotor", "wing", "tail"]:
		var p := str(ps)
		if not v.parts.has(p):
			continue
		var lvl := symptom_level(v, p)
		if lvl == 2:
			m *= VehiclePartsX.num(p + "_dead_speed", v.def_id)
		elif lvl == 1:
			m *= VehiclePartsX.num(p + "_warn_speed", v.def_id)
	return m


## 加速度乘区（损伤层）：engine warn ×0.75 / dead ×0.50；warn 轮每只 ×0.95（拖滞）。
static func accel_mult(v) -> float:
	var m := 1.0
	if v.parts.has("engine"):
		var eng := symptom_level(v, "engine")
		if eng == 2:
			m *= VehiclePartsX.num("engine_accel_mult", v.def_id)
		elif eng == 1:
			m *= VehiclePartsX.num("engine_warn_accel", v.def_id)
	if v.parts.has("wheel_fl"):
		for w in VehiclePartsX.WHEELS:
			if symptom_level(v, str(w)) == 1:
				m *= VehiclePartsX.num("wheel_warn_accel", v.def_id)
	elif v.parts.has("tire") and symptom_level(v, "tire") == 1:
		m *= VehiclePartsX.num("wheel_warn_accel", v.def_id)
	return m


## V-15 ｜ 爆胎偏航拉扯（rad/s，正 = heading 增大 = 车头向局部 +x 侧偏 = 向驾驶员左侧偏）。
## 朝爆胎轮那一侧拉：前轮强（转向轮）、后轮弱；warn 轮给轻微值。
## 驾驶员左侧（局部 +x）= wheel_fl / wheel_rl，右侧（局部 -x）= wheel_fr / wheel_rr
## （与 zone_at 同一套左右约定）。所以右侧轮爆 → 负拉扯 → 车头往右偏。
static func wheel_pull(v) -> float:
	var pull := 0.0
	for w in VehiclePartsX.WHEELS:
		var key := str(w)
		if not v.parts.has(key):
			continue
		var lvl := symptom_level(v, key)
		if lvl == 0:
			continue
		var front: bool = key.ends_with("fl") or key.ends_with("fr")
		var right: bool = key.ends_with("fr") or key.ends_with("rr")
		var mag := 0.0
		if lvl == 2:
			mag = VehiclePartsX.num("wheel_pull_front", v.def_id) if front \
				else VehiclePartsX.num("wheel_pull_rear", v.def_id)
		else:
			mag = VehiclePartsX.num("wheel_warn_pull", v.def_id)
		pull += -mag if right else mag
	return pull


# ---------------------------------------- V-16 油箱：漏油 / 点燃 / 倒计时

## 油箱症状的每帧结算（`vehicle.gd` 的 `_physics_process` 权威侧调用）：
## warn → 行驶油耗 ×1.3（在 `VehicleLogistics.burn()` 里乘）；
## dead → 停着也持续漏油；点燃中 → 倒计时 + 声光预警（声 = 信号给 AUD，光 = 特效）。
static func tick(v, delta: float) -> void:
	if v == null or v.destroyed:
		return
	# 漏油（dead）：停着也漏
	if v.parts.has("fuel_tank") and symptom_level(v, "fuel_tank") == 2 and float(v.fuel) > 0.0:
		v.fuel = maxf(float(v.fuel) - VehiclePartsX.num("fuel_leak_dead", v.def_id) * delta, 0.0)
	# 点燃倒计时
	if v._fuel_burning:
		v._fuel_fuse = maxf(float(v._fuel_fuse) - delta, 0.0)
		v._fire_fx_timer -= delta
		if v._fire_fx_timer <= 0.0:
			v._fire_fx_timer = FIRE_WARN_INTERVAL
			CombatFX.flame_puff(
				v.global_position + Vector3(0.0, float(v.def.get("height", 1.3)) * 0.5, 0.0),
				Color(1.0, 0.45, 0.12))
		if v._fuel_fuse <= 0.0:
			destroy(v)


## V-16 ｜ 点燃：油箱在漏（warn 及以上）且车里还有油才会烧。
## 倒计时长 = `fuel_fire_fuse`（默认 8 s，表驱动可配）。
## 声光预警：光 = 上面的火焰特效；声 = 只发信号，音频分层是 V-45（AUD）的事。
static func try_ignite(v) -> bool:
	if v == null or v.destroyed or v._fuel_burning:
		return false
	if not v.parts.has("fuel_tank") or symptom_level(v, "fuel_tank") < 1:
		return false
	if float(v.fuel) <= 0.0:
		return false
	v._fuel_burning = true
	v._fuel_fuse = VehiclePartsX.num("fuel_fire_fuse", v.def_id)
	v._fire_fx_timer = 0.0
	v.fuel_ignited.emit(v, float(v._fuel_fuse))
	return true


static func is_burning(v) -> bool:
	return v != null and v._fuel_burning


static func fuse_left(v) -> float:
	if v == null or not v._fuel_burning:
		return 0.0
	return float(v._fuel_fuse)


# ---------------------------------------- V-18 武器挂点三档症状

## 挂点症状档位：0 = 正常 / 1 = warn（散布 ×1.4 + 偶发卡壳）/ 2 = dead（硬点失效）。
## 没有挂点部件的档位恒 0。
static func mount_level(v) -> int:
	if not v.parts.has("weapon_mount"):
		return 0
	return symptom_level(v, "weapon_mount")


## 挂点散布乘区：warn ×1.4（叠在挂点自身系数上，走乘法层栈不写分支叠加）。
static func mount_spread_mult(v) -> float:
	if mount_level(v) == 1:
		return VehiclePartsX.num("weapon_mount_warn_spread", v.def_id)
	return 1.0


## 挂点偶发卡壳概率（warn 档每发判定）。
static func mount_jam_chance(v) -> float:
	if mount_level(v) == 1:
		return VehiclePartsX.num("weapon_mount_jam_chance", v.def_id)
	return 0.0
