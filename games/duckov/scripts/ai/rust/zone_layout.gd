class_name RustZoneLayout
extends Resource
## 一张分区布局表（当前图 `data/rust_zones_world.tres`，老图 `rust_zones_level34.tres`）。
## 设定 §6.2 / 策划案 §7.1；同心**椭圆**的几何口径见
## docs/《锈潮_四层分区重划与阵营安全区_设计文档_v2.md》，
## v4 起外围作废、只留三层（资源区 / 能源区 / 主城），三层之外是野外 WILD，
## 见 docs/《锈潮_三分区与敌人分区归属_设计文档_v4.md》。
##
## 为什么布局要落在 .tres 而不是写死在代码里：理由和 `LevelMap.world_rect` 一样 ——
## 这三个点是会反复挪的东西（中心落在楼顶或水里就得换点，见 `tools/rust_zone_scan.gd`），
## 挪一次不该改一次代码。
##
## `zones` 里每条是一个 Dictionary：`{id, layer, center(Vector2), radius, axes(Vector2)}`。
## `center` 用 Vector2（x, z）：高度不归布局管，`ZoneMap.center_of()` 给的是 y=0 的点，
## 调用方自己贴地（走 `enemy_test._ground_height()` 那套）。
## `layer` 用 `ZoneMap.Layer` 的值：1 资源区 / 2 能源区 / 3 主城（v4 删了外围 0）。
##     落在三层之外的地方统一叫**野外 WILD**，`ZoneMap.WILD == -1`，不占 layer 号。
## `axes`(Vector2，可空) 椭圆的 (半长轴 A, 半短轴 B)，轴对齐：A 沿 x，B 沿 z。
##     三层是**同心相似椭圆** —— 共圆心、长短轴比恒定 1.7327、`axes.x == radius`。
##     不填就是正圆 `(radius, radius)`：老布局（level34）走这条兼容线，行为一点不变。
##
## 除了这五个键，同心椭圆布局还要填四个（都可不填，见默认值）：
##   `axes`(Vector2，默认 `(radius, radius)`) 要填；三层同心时必须填，且 `axes.x == radius`。
##   `inner`(float，默认 0) 本层的内半径（椭圆下记的是**内一圈的半长轴**）。
##       **同心嵌套必须填**：三层共圆心、半长轴递减，
##       光有 `radius` 分不出"外圈那一层"和"里圈那一层"，落点会全塌进主城。
##   `anchor`(Vector2，默认 = center) 本层的落点原点。`center` 是判定用的圆心，
## 椭圆下**判定语义不变**：`ZoneMap.zone_at()` 按归一化椭圆距离
## sqrt(((x-Cx)/A)^2 + ((z-Cz)/B)^2) <= 1 判，深的赢
##（里层半轴更小，"深的赢"就是"最里那圈赢"）。变的是落点 —— 一律走
## `ZoneMap.sample_point()`，别再写"圆心 ± 半径 × 系数"。
##       不填就按 `inner + 15% 环宽 ~ radius - 15% 环宽` 派生。
##
## 同心环下**判定语义不变**：`ZoneMap.zone_at()` 只看 center + radius，深的赢
## （里层半径更小，"深的赢"就是"最里那圈赢"）。变的是落点 —— 一律走
## `ZoneMap.sample_point()`，别再写"圆心 ± 半径 × 系数"。

## 显示名（给编辑器看是哪张图的布局）
@export var display_name := ""
## 三个分区（资源区 / 能源区 / 主城）。顺序无所谓，查询按 layer 走
@export var zones: Array[Dictionary] = []
## 玩家出生点（x, z）。v4 起三层**不罩全图**，出生点通常落在野外 WILD，
## 自检要拿它验 `ZoneMap.is_wild()` 与推进链
@export var spawn := Vector2()
## 备注：这版布局是谁量的、验没验过通行性
@export var note := ""


## 按 id 取一条；没有返回空字典
func zone_of(id: String) -> Dictionary:
	for z in zones:
		if str(z.get("id", "")) == id:
			return z as Dictionary
	return {}


func ids() -> Array[String]:
	var out: Array[String] = []
	for z in zones:
		out.append(str(z.get("id", "")))
	return out


## 本层的内半径（同心嵌套才有意义，单点圆是 0）。
## 椭圆下记的是**内一圈的半长轴**；判定时除以本层半长轴就是归一化内半径。
func inner_of(id: String) -> float:
	return float(zone_of(id).get("inner", 0.0))


## 本层的 (半长轴 A, 半短轴 B)。没写 `axes` 就是正圆 (radius, radius)。
## 写成 static 是给 `ZoneMap.register()` 用的 —— 那边手里只有字典，没有布局对象。
static func axes_of_zone(z: Dictionary) -> Vector2:
	var r := float(z.get("radius", 0.0))
	var a := z.get("axes", Vector2.ZERO) as Vector2
	if a.x > 0.0 and a.y > 0.0:
		return a
	return Vector2(r, r)


func axes_of(id: String) -> Vector2:
	return axes_of_zone(zone_of(id))


## 本层的落点原点。没写 `anchor` 就退回 `center`（老布局都是这样）
func anchor_of(id: String) -> Vector2:
	var z := zone_of(id)
	return z.get("anchor", z.get("center", Vector2.ZERO)) as Vector2


## 落点到 anchor 的距离区间。没写 `sample` 就按环带内 15%~85% 派生
func sample_of(id: String) -> Vector2:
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


## 结构自检：返回问题列表（空 = 没问题）。给 `tools/rust_zone_scan.gd` 和自检用。
## 只验"配错了没"，不验"站不站得住" —— 后者得进关卡打射线。
func problems() -> Array[String]:
	var out: Array[String] = []
	if zones.is_empty():
		out.append("没有分区")
		return out
	var seen: Dictionary = {}
	for z in zones:
		var id := str(z.get("id", ""))
		if id == "":
			out.append("有分区没填 id")
			continue
		if seen.has(id):
			out.append("id 重复：%s" % id)
		seen[id] = true
		var layer := int(z.get("layer", -1))
		if layer < int(ZoneMap.Layer.RESOURCE) or layer > int(ZoneMap.Layer.CITY):
			out.append("%s 的 layer 越界：%d" % [id, layer])
		if seen.has("layer%d" % layer):
			out.append("layer 重复：%d（%s）" % [layer, id])
		seen["layer%d" % layer] = true
		var r := float(z.get("radius", 0.0))
		if r <= 0.0:
			out.append("%s 的半径不是正数：%.1f" % [id, r])
		var inner := float(z.get("inner", 0.0))
		if inner < 0.0:
			out.append("%s 的内半径是负数：%.1f" % [id, inner])
		elif inner >= r:
			out.append("%s 的内半径 %.1f 不小于外半径 %.1f（环带是空的）" % [id, inner, r])
		var ax := axes_of_zone(z)
		if ax.y <= 0.0:
			out.append("%s 的半短轴不是正数：%.2f" % [id, ax.y])
		elif ax.y > ax.x + 0.01:
			out.append("%s 的半短轴 %.2f 比半长轴 %.2f 还长" % [id, ax.y, ax.x])
		if absf(ax.x - r) > 0.01:
			out.append("%s 的半长轴 %.2f 与 radius %.2f 不一致（radius 就是半长轴）" % [id, ax.x, r])
		if not z.is_empty():
			var s := sample_of(id)
			if s.y <= s.x:
				out.append("%s 的 sample 区间是空的 (%.1f, %.1f)" % [id, s.x, s.y])
	# 同心相似椭圆：各层长短轴比必须一致，不然"一张图等比缩放"的观感就没了
	var ratio := -1.0
	for z2 in zones:
		var a2 := axes_of_zone(z2 as Dictionary)
		if a2.x <= 0.0 or a2.y <= 0.0:
			continue
		var k := a2.x / a2.y
		if ratio < 0.0:
			ratio = k
		elif absf(k - ratio) > 1e-3:
			out.append("各层长短轴比不一致：%.5f vs %.5f（%s）" % [ratio, k, str(z2.get("id", ""))])
	return out
