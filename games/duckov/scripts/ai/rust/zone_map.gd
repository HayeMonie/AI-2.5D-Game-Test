class_name ZoneMap
extends RefCounted
## 主战场三层分区（设定 §6.2 / 策划案 §7.1，v4 起外围作废）—— 分区的唯一事实来源。
##
## 资源区 → 能源区 → 主城，顺序由"距离 / 收益"给，不由门禁给（§6.2-1）。
## 现在的几何是**同心相似椭圆**：三层共圆心 C(980, -400)、轴对齐，半长轴严格递减
##（资源区 702.09 ⊃ 能源区 495.34 ⊃ 主城 285.98，
##  半短轴 = 半长轴 / 1.73270），三层椭圆环面积 3.03 : 2.00 : 1.00（v2 的外围那
##  10 份整个作废，剩下三份原样保留）。落地成两条可自检的断言：
## **半长轴严格递减 + 里层的 inner = 外一层的半长轴**，再加上
## **出生点与两颗安全区都在三层之外（WILD）**（`tools/rust_test.gd` 里跑，改坏了立刻红）。
##
## 同心椭圆带来一条硬规则：**判定看 center + axes，落点看 anchor + sample**。
## 判定语义一点没变（`zone_at()` 还是取最深的那层，只是把"到圆心距离 <= 半径"换成
## "归一化椭圆距离 <= 1"）；但"圆心 ± 半径 × 系数"这套落点规则在这里会全部塌进主城，
## 所以落点一律走 `sample_point()` / `clamp_into()`。
##
## v4 的另一条硬规则：**三层之外是野外（WILD，`layer_at() == -1`）**。三层不再罩住
## 整张可玩地图，出生点与蓝 / 橙两颗安全区都在野外 —— 这是有意的：敌人只在三层里
## 刷新，不会因为"外围罩住全图"而逛到玩家家门口（v4 §3）。
##
## 为什么是 static 而不是 autoload：项目里 `NoiseBus` / `RustDefs` 都是这一路 ——
## 不需要节点引用，headless 自检能直接调。`project.godot` 现在一个 autoload 都没有，
## 为一个还在调参的系统开第一个 autoload 不值。
##
## S1 之前：每个 `RustUnit` 自己揣一个 `home` + `home_zone_radius`，那不是分区，
## 那是"每只怪各有一个圆"，于是 `RustDefs.threat` 里三个 `zone_*` 预算写好了没人读、
## S4 的"拆资源区 = 全图断供"没有落点可挂。S1 之后：单位只报一个 `zone_id`，
## 圆心半径来这里查表。

enum Layer { RESOURCE = 1, ENERGY = 2, CITY = 3 }

## 不在任何分区里的层号（三层之外 = 野外）。`layer_at()` 的返回值，也是掉落 / 宏区
## 判定的"最浅一档"。v4 之前这一档叫"外围"（一个真实存在的分区），现在外围作废了，
## 它只剩"不在主战场里"这一个意思。
const WILD := -1

const LAYER_NAME := {
	WILD: "野外",
	Layer.RESOURCE: "资源区",
	Layer.ENERGY: "能源区",
	Layer.CITY: "主城",
}

## 默认布局。没人调过 `load_from()` / `clear()` 就第一次查询时自动读它，
## 免得单位拿到一个 (0,0) 的圆心还一声不响。
const DEFAULT_LAYOUT := "res://games/duckov/data/rust_zones_level34.tres"
const LevelData := preload("res://games/duckov/scripts/level/level_data.gd")

static var _zones: Array[Dictionary] = []
static var _spawn := Vector2.ZERO
static var _source := ""
static var _auto_tried := false
## 分区当前密度 0~100（SYS.6b · S-73 / S-74）。以前它写死在
## `RustSpawner.DENSITY` 里，锈潮密度就成了个常量 —— 而 §9.2 要求拆够产出设备
## 密度**永久**下降、§9.3 要求赛季反攻时回升。密度是世界状态，所以搬到这里。
## 没登记过的分区按出厂值算（见 `default_density()`）。
static var _density: Dictionary = {}

## 出厂密度（世界推进的起点）。
const DEFAULT_DENSITY := 100.0


# ---------------------------------------------------------------- 装载

## 读一张布局（.tres）。读不到只是警告 + 注册表清空，不让调用方崩。
static func load_from(path: String) -> void:
	var res := load(path) as RustZoneLayout
	if res == null:
		push_warning("[zone] 读不到分区布局 %s —— 分区查询会全部落空，单位退回自己带圆" % path)
		return
	var bad := res.problems()
	if not bad.is_empty():
		push_warning("[zone] %s 配得有问题：%s" % [path, "；".join(bad)])
	clear()
	_spawn = res.spawn
	for z in res.zones:
		register(str(z.get("id", "")), int(z.get("layer", -1)),
			z.get("center", Vector2.ZERO) as Vector2, float(z.get("radius", 0.0)), z as Dictionary)
	_source = path


## 手注册一个分区（自检里用，也留给将来按局重排）
## `extra` 是布局表里那条记录本身，只取其中的 `inner` / `anchor` / `sample`；
## 不填就是老式的单点圆（内半径 0、落点原点 = 圆心、环带 = 15%~85%）。
static func register(id: String, layer: int, center: Vector2, radius: float,
		extra: Dictionary = {}) -> void:
	if id == "":
		push_warning("[zone] 注册失败：id 是空的")
		return
	var inner := float(extra.get("inner", 0.0))
	# 椭圆：没写 axes 就是正圆。判定用它；`radius` 仍然留着给老调用方当"半长轴"用
	var axes := Vector2(radius, radius)
	if not extra.is_empty():
		var ea := RustZoneLayout.axes_of_zone(extra)
		if ea.x > 0.0 and ea.y > 0.0:
			axes = ea
	var anchor := extra.get("anchor", center) as Vector2
	var sample := extra.get("sample", Vector2(-1.0, -1.0)) as Vector2
	for z in _zones:
		if str(z.get("id", "")) == id:
			z["layer"] = layer
			z["center"] = center
			z["radius"] = radius
			z["axes"] = axes
			z["inner"] = inner
			z["anchor"] = anchor
			z["sample"] = sample
			return
	_zones.append({
		"id": id,
		"layer": layer,
		"center": center,
		"radius": radius,
		# 椭圆的 (半长轴 A, 半短轴 B)；没配就是 (radius, radius)
		"axes": axes,
		# 同心环：本层的内半径（默认 0 = 单点圆）
		"inner": inner,
		# 落点原点。默认 = 圆心；写了 anchor 的层就用它（当前三层都没写）
		"anchor": anchor,
		# 落点到 anchor 的距离区间 (-1,-1) = 按环带派生
		"sample": sample,
		# S4 才写它：拆掉资源区 = 全图断供。本步恒 false（不做持久化）
		"supply_cut": false,
		# §7.3 威胁预算的已用账。S4 补簇 / 断供都挂在这里
		"threat_used": 0.0,
		# S4 只把开关写好：能源区被拆 -> 这里变 true，等防御设备（敌人文档 §6）来消费
		"energy_cut": false,
	})


static func clear() -> void:
	_density.clear()
	_zones.clear()
	_spawn = Vector2.ZERO
	_source = ""
	# 一旦有人显式动过注册表，就不再自动读默认布局（否则自检注册完又被冲掉）
	_auto_tried = true


static func source() -> String:
	return _source


## 出厂密度：世界推进把它压低，赛季反攻把它抬回去（SYS.6b · S-73 / S-74）。
static func default_density() -> float:
	return DEFAULT_DENSITY


## 某个分区现在的密度。没显式设过就是出厂值。
static func density_of(id: String) -> float:
	# 没给过这个分区单独的值时，退回"全图值"（"" 那条），再退才是出厂值。
	return float(_density.get(id, _density.get("", DEFAULT_DENSITY)))


## 单独给一个分区定密度（自检 / GM 用）。世界推进走 `set_all_density()`。
static func set_density(id: String, value: float) -> void:
	_density[id] = clampf(value, 0.0, 100.0)


## 全图定密度（拆够产出设备 / 赛季重置都走这条）。空注册表时只记一个"全图"值，
## 等分区注册进来读的就是它。
static func set_all_density(value: float) -> void:
	var v := clampf(value, 0.0, 100.0)
	if _zones.is_empty():
		_density[""] = v
		return
	for z in _zones:
		_density[str(z.get("id", ""))] = v


## 赛季重置：密度回升到出厂（§9.3）。
static func reset_density(value: float = DEFAULT_DENSITY) -> void:
	_density.clear()
	set_all_density(value)


## 全图最高密度（面板 / 自检读一个数就够了）。
static func density_max() -> float:
	if _density.is_empty():
		return DEFAULT_DENSITY
	var m := 0.0
	for k in _density:
		m = maxf(m, float(_density[k]))
	return m


## 没人装过就自动读默认布局。
static func _ensure() -> void:
	if not _zones.is_empty() or _auto_tried:
		return
	_auto_tried = true
	load_from(LevelData.layout("rust_zones", DEFAULT_LAYOUT))


# ---------------------------------------------------------------- 查询

## 全部分区（深拷贝，改它不影响注册表）。给扫描工具 / 调试用。
static func all() -> Array[Dictionary]:
	_ensure()
	return _zones.duplicate(true)


static func ids() -> Array[String]:
	_ensure()
	var out: Array[String] = []
	for z in _zones:
		out.append(str(z.get("id", "")))
	return out


## 按 id 取。**返回的是注册表里的活字典**（威胁值要就地记账），
## 别拿它改结构；要改就走 `add_threat()` / `sub_threat()`。没有返回 {}。
static func zone_of(id: String) -> Dictionary:
	if id == "":
		return {}
	_ensure()
	for z in _zones:
		if str(z.get("id", "")) == id:
			return z
	return {}


## 归一化椭圆距离：<= 1 在本层椭圆内，= 1 正在边界上。
## 正圆（老布局没配 axes）时自动退化成"到圆心距离 / 半径"，行为一点不变。
static func norm_dist(z: Dictionary, pos: Vector3) -> float:
	var c := z.get("center", Vector2.ZERO) as Vector2
	var a := z.get("axes", Vector2.ZERO) as Vector2
	if a.x <= 0.0 or a.y <= 0.0:
		var rr := float(z.get("radius", 0.0))
		a = Vector2(rr, rr)
	if a.x <= 0.0 or a.y <= 0.0:
		return INF
	var dx := (pos.x - c.x) / a.x
	var dz := (pos.z - c.y) / a.y
	return sqrt(dx * dx + dz * dz)


## 这个点落在哪个分区里。落进多个时**深的赢**（推进链里越深越算数）；
## 一个都不落返回 {}（那片地方不在主战场四层里）。
static func zone_at(pos: Vector3) -> Dictionary:
	_ensure()
	var best: Dictionary = {}
	var best_layer := -1
	for z in _zones:
		if norm_dist(z, pos) > 1.0:
			continue
		var layer := int(z.get("layer", -1))
		if layer > best_layer:
			best_layer = layer
			best = z
	return best


## 不在任何分区返回 -1（v4：这一档 = 野外 WILD，出生点与两颗安全区都在这儿）
static func layer_at(pos: Vector3) -> int:
	return int(zone_at(pos).get("layer", WILD))


## 这个点在三层之外吗（野外）。v4 的语义：不在任何分区 = 野外。
static func is_wild(pos: Vector3) -> bool:
	return zone_at(pos).is_empty()


## 分区中心（y = 0，调用方自己贴地）。没有返回 Vector3.ZERO
static func center_of(id: String) -> Vector3:
	var z := zone_of(id)
	if z.is_empty():
		return Vector3.ZERO
	var c := z.get("center", Vector2.ZERO) as Vector2
	return Vector3(c.x, 0.0, c.y)


## 本层的 (半长轴 A, 半短轴 B)。没配 axes 的老布局给 (radius, radius)
static func axes_of(id: String) -> Vector2:
	var z := zone_of(id)
	if z.is_empty():
		return Vector2.ZERO
	var a := z.get("axes", Vector2.ZERO) as Vector2
	if a.x > 0.0 and a.y > 0.0:
		return a
	var r := float(z.get("radius", 0.0))
	return Vector2(r, r)


## 半长轴 A（椭圆下 = axes.x）。老调用方把它当"半径"用仍然对
static func radius_of(id: String) -> float:
	return float(zone_of(id).get("radius", 0.0))


## 内半径（同心嵌套的"这一圈从多远开始"）。椭圆下记的是**内一圈的半长轴**，单点圆是 0
static func inner_of(id: String) -> float:
	return float(zone_of(id).get("inner", 0.0))


static func layer_of(id: String) -> int:
	return int(zone_of(id).get("layer", -1))


## 层号 / 分区 id → 中文层名（面板上显示）。都不认识给 "-"
static func layer_name(layer_or_id: Variant) -> String:
	if layer_or_id is String:
		var z := zone_of(layer_or_id as String)
		if z.is_empty():
			return "-"
		layer_or_id = int(z.get("layer", -1))
	return str(LAYER_NAME.get(int(layer_or_id), "-"))


## 出生点（布局表里记的那一个）。没装过布局是 (0,0)
static func spawn() -> Vector3:
	_ensure()
	return Vector3(_spawn.x, 0.0, _spawn.y)


## 水平距离（XZ 平面）。分区是俯视的圆，高度不参与 —— 单独收一个函数，
## 免得调用方把 Vector3 的 .y 当 .z 用（这个坑踩过一次）。
static func dist_xz(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


# ---------------------------------------------------------------- 环带采样

## 落点原点（y = 0）。没有 `anchor` 的布局就是判定圆心 —— 同心环下别拿圆心当落点
static func anchor_of(id: String) -> Vector3:
	var z := zone_of(id)
	if z.is_empty():
		return Vector3.ZERO
	var a := z.get("anchor", z.get("center", Vector2.ZERO)) as Vector2
	return Vector3(a.x, 0.0, a.y)


## 落点到 anchor 的**欧氏距离**区间（只对显式写了 `sample` 的层有效，当前三层都没写）。
## 没写 `sample` 就按环带内 15%~85% 派生；椭圆层不走这个，改走 `sample_point()` 里的归一化取点
static func sample_of(id: String) -> Vector2:
	var z := zone_of(id)
	if z.is_empty():
		return Vector2()
	var s := z.get("sample", Vector2(-1.0, -1.0)) as Vector2
	if s.x >= 0.0 and s.y > s.x:
		return s
	var lo := inner_of(id)
	var hi := float(z.get("radius", 0.0))
	var band := maxf(hi - lo, 0.0)
	return Vector2(lo + band * 0.15, hi - band * 0.15)


## 本层环带里的一个随机落点（y = 0，调用方自己贴地）。
##
## 为什么必须有这个函数：同心椭圆下"圆心 ± 半径 × 系数"会把一切塞进主城 ——
## 三层圆心都是主城那一个点。没有 anchor / sample 的层只能按归一化半径 t 在环带里
## 取，才落在自己那圈里（写了 sample 的层才走"到 anchor 的欧氏距离"那一路）。
## 按 (角度, 归一化半径 t) 在本层椭圆上取点：t = 1 落在外边界，t = inner/A 落在内边界。
static func sample_at(id: String, ang: float, t: float) -> Vector3:
	var z := zone_of(id)
	if z.is_empty():
		return Vector3.ZERO
	var c := z.get("center", Vector2.ZERO) as Vector2
	var a := axes_of(id)
	return Vector3(c.x + cos(ang) * t * a.x, 0.0, c.y + sin(ang) * t * a.y)


static func sample_point(id: String) -> Vector3:
	var z := zone_of(id)
	if z.is_empty():
		return Vector3.ZERO
	var ang := randf() * TAU
	var s := z.get("sample", Vector2(-1.0, -1.0)) as Vector2
	if s.x >= 0.0 and s.y > s.x:
		# 显式 sample = 到 anchor 的欧氏距离区间（要把落点压到某一侧时用它）
		var a := z.get("anchor", z.get("center", Vector2.ZERO)) as Vector2
		var r := randf_range(s.x, s.y)
		return Vector3(a.x + cos(ang) * r, 0.0, a.y + sin(ang) * r)
	# 没写 sample：在本层椭圆环带里按归一化半径取（内 15% ~ 85%）
	var ax := axes_of(id)
	if ax.x <= 0.0:
		return Vector3.ZERO
	var lo := inner_of(id) / ax.x
	var tt := randf_range(lerpf(lo, 1.0, 0.15), lerpf(lo, 1.0, 0.85))
	return sample_at(id, ang, tt)


## 听觉圆心 / 半径（给 `NoiseBus.best()` 的分区过滤用）。
##
## 同心环下不能拿 `center_of + radius_of`：最外层（现在是资源区）的椭圆罩住大半张图
## 屠夫的"只听本分区"就退化成"几乎全图都听"。听的是**落点那圈**，所以圆心给
## anchor、半径给 sample 的上界；三层都没写 sample，于是听整层椭圆（半径 = 半长轴）。
static func noise_circle(id: String) -> Dictionary:
	var z := zone_of(id)
	if z.is_empty():
		return {}
	var s := z.get("sample", Vector2(-1.0, -1.0)) as Vector2
	if s.x >= 0.0 and s.y > s.x:
		return {"center": anchor_of(id), "radius": float(s.y)}
	# 椭圆层没写 sample：听的是整层椭圆，半径给半长轴（宁可听大一点也别听漏）
	return {"center": center_of(id), "radius": float(axes_of(id).x)}


## 把这个点夹回本层环带（端点各留 `pad` m 余量）。撒点 / 游走的抖动越界时用；
## 不在任何分区表里就原样返回。
static func clamp_into(id: String, p: Vector3, pad := 6.0) -> Vector3:
	var z := zone_of(id)
	if z.is_empty():
		return p
	var c := z.get("center", Vector2.ZERO) as Vector2
	var a := axes_of(id)
	if a.x <= 0.0 or a.y <= 0.0:
		return p
	# 先归一化到单位圆上夹，再乘回椭圆：这样 pad 是"沿半长轴方向算"的米数余量，正圆时与老行为一致
	var nx := (p.x - c.x) / a.x
	var nz := (p.z - c.y) / a.y
	var d := Vector2(nx, nz)
	var dist := d.length()
	if dist < 0.0001:
		return p
	var lo := inner_of(id) / a.x + pad / a.x
	var hi := 1.0 - pad / a.x
	if hi < lo:
		return p
	var want := clampf(dist, lo, hi)
	if absf(want - dist) * a.x < 0.01:
		return p
	var k := want / dist
	return Vector3(c.x + nx * k * a.x, p.y, c.y + nz * k * a.y)


# ---------------------------------------------------------------- 威胁预算（§7.3）

## 实际预算 = 分区预算 × 密度系数。密度 0~100 → 系数在 density_min~density_max 之间。
## 预算基数去 `RustDefs.threat("zone_" + id)` 读（沿用 threat 组，不另建一份），
## 密度常量现在由调用方传，将来接锈潮密度持久化。
static func budget_of(id: String, density_0_100: float) -> float:
	if zone_of(id).is_empty():
		return 0.0
	var base := RustDefs.threat("zone_" + id)
	var lo := RustDefs.num("threat", "density_min", 0.6)
	var hi := RustDefs.num("threat", "density_max", 1.4)
	var k := clampf(density_0_100, 0.0, 100.0) * 0.01
	return base * lerpf(lo, hi, k)


static func threat_used(id: String) -> float:
	return float(zone_of(id).get("threat_used", 0.0))


static func add_threat(id: String, cost: float) -> void:
	var z := zone_of(id)
	if z.is_empty():
		return
	z["threat_used"] = float(z.get("threat_used", 0.0)) + cost


static func sub_threat(id: String, cost: float) -> void:
	var z := zone_of(id)
	if z.is_empty():
		return
	z["threat_used"] = maxf(float(z.get("threat_used", 0.0)) - cost, 0.0)


# ---------------------------------------------------------------- 断供（S4）

## 这一层断供了吗。S1 恒 false —— 断供是 S4 产线的事，本步不写它
static func supply_cut(id: String) -> bool:
	return bool(zone_of(id).get("supply_cut", false))


## S4 的入口（拆掉资源区 = 全图断供）。本步不做持久化，进程内有效。
static func set_supply_cut(id: String, on: bool) -> void:
	var z := zone_of(id)
	if z.is_empty():
		return
	z["supply_cut"] = on


## 能源区这一层断了吗。S4 **只写开关**：防御设备（炮塔 / 护盾 / 电磁干扰）还没实装，
## 所以今天没有任何消费者 —— 别因为"没人读"就把它删掉，那是阶段 2 的总开关。
static func energy_cut(id: String) -> bool:
	return bool(zone_of(id).get("energy_cut", false))


## 拆掉能源区的设备时打上。与 `set_supply_cut` 一样只在本进程内有效。
static func set_energy_cut(id: String, on: bool) -> void:
	var z := zone_of(id)
	if z.is_empty():
		return
	z["energy_cut"] = on
