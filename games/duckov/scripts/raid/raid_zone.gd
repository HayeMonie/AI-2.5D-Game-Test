class_name RaidZone
extends RefCounted
## 三宏区划分（SYS.1b · S-36）：**安全区 > 主战场 > 野外**。
##
## 判定优先级就是这个顺序：先问"在谁的安全区里"，不在再问"在不在主战场
## 三层分区里"（`ZoneMap`），都不在就是野外。所以安全区是压在主战场之上的一块
## 圆 —— 主战场三层是"距离 / 收益"给的推进链，安全区是"回家了"。
##
## 为什么安全区几何不在 `ZoneMap` 里：分区表是**主战场**的推进链（`rust_zones_level34
## .tres` / 扩张后的 `rust_zones_world.tres`），安全区是母基地，跟推进链无关，
## 硬塞进去会污染"半径严格递减 + 环带首尾相接"那条自检。所以几何写在
## `RaidDefs` 的 safe 分组 / `faction.tres`，这里只做判定。
##
## 三宏区在**扩张后的地图**上的实际含义（v4）：外围作废后资源区成了最外层
##（半长轴 702 m），它**不罩全图** —— 出生点与两颗安全区都在它外面（归一化距离 1.211）。
## 于是"野外"重新变成一块真地方：家门口到资源区边界之间那一段。优先级顺序不变，
## MAIN 现在等于"三层的椭圆里"，WILD 则是两颗安全区与资源区之间的缓冲带。
##
## S-37 起追加一条**敌方 AI 硬禁区**：锈潮与 AID 人形敌人不能进入任何安全区。
## `is_clear()` / `keep_out()` 用圆心半径 + 单位碰撞半径 + `SAFE_PAD` 做 XZ 钳制；
## 宏区判定仍用 `safe_owner_at()` 的原始圆心，两者不要混用。

const SAFE := "safe"
const MAIN := "main"
const WILD := "wild"

const MACRO_NAME := {
	SAFE: "安全区",
	MAIN: "主战场",
	WILD: "野外",
}
## 区域提示的尾巴：安全区里明确告诉玩家"区内不能打、卸货要去设施交互点"，
## 免得他站在母基地里按 E 对着空气卸货（S-02 / S-37）
## BUG.68 体验澄清（非缺陷修复）：S-37「区内不可造成伤害」是设计口径。旧文案
## 「区内不可攻击」偏抽象，玩家在区内开火看到命中特效却不掉血会误判成伤害缺陷。
## 这里点明「命中也不掉血」并给「交战请到野外」的正向指引；保留「卸货…」子串，
## 不破坏 BUG.62 的卸货口径关联。s9_faction_smoke.gd:176 用本常量做 contains
## 断言，改值随之同步，不会跑红。
const HINT_SAFE := "区内不可造成伤害（命中不掉血）· 交战请到野外 · 卸货请到设施交互点（5 m 内按 E）"
const HINT_WILD := "采集点 / 容器 / 信号源都在这儿"
## 敌人安全区硬边界：圆心离安全区圆至少 `r + 自身碰撞半径 + SAFE_PAD`。
## 1 m 是留给模型肩宽 / 扑击动作的视觉余量，也避免贴边抖动。
const SAFE_PAD := 1.0


# ---------------------------------------------------------------- 宏区

## 这个点在哪个宏区。只认 XZ 平面（y 不参与）。
static func macro_at(pos: Vector3) -> String:
	if safe_owner_at(pos) != "":
		return SAFE
	if ZoneMap.layer_at(pos) >= 0:
		return MAIN
	return WILD


## 落在谁的安全区里（"" = 不在任何安全区）。多个圆重叠时**先注册的那个赢**
## —— 己方在前，所以母基地重叠区算己方，不会出现"站在自家门口被判成敌人地盘"。
static func safe_owner_at(pos: Vector3) -> String:
	for f in FactionDefs.factions():
		var c := FactionDefs.safe_circle(f)
		if c.is_empty():
			continue
		var dx := pos.x - float(c.get("x", 0.0))
		var dz := pos.z - float(c.get("z", 0.0))
		if dx * dx + dz * dz <= float(c.get("r", 0.0)) ** 2.0:
			return f
	return ""


## 在某个阵营的安全区里吗（faction 为空 = 任意阵营的安全区）
static func in_safe(pos: Vector3, faction := "") -> bool:
	var owner := safe_owner_at(pos)
	if owner == "":
		return false
	return faction == "" or owner == faction


## 敌方 AI 能不能站在这里。`radius` 是单位的碰撞半径，`pad` 再留一圈余量。
## 只认 XZ；两颗安全区重叠时任意一颗都算不能站。
static func is_clear(pos: Vector3, radius := 0.0, pad := SAFE_PAD) -> bool:
	for f in FactionDefs.factions():
		var c := FactionDefs.safe_circle(f)
		if c.is_empty():
			continue
		var reach := float(c.get("r", 0.0)) + maxf(radius, 0.0) + maxf(pad, 0.0)
		var dx := pos.x - float(c.get("x", 0.0))
		var dz := pos.z - float(c.get("z", 0.0))
		if dx * dx + dz * dz < reach * reach:
			return false
	return true


## 把敌方 AI 的位置推回安全区外。返回的 y 不变。
##
## `toward` 只在"位置正好落在安全区圆心、没有径向可推"时用作方向；
## 没给就朝资源区中心（主战场）推，保证两侧基地都能定向推出。
static func keep_out(pos: Vector3, radius := 0.0, pad := SAFE_PAD,
		toward := Vector3.ZERO) -> Vector3:
	var p := pos
	# 两颗圆可能重叠，最多解四次；正常地图一次就出去。
	for _pass in 4:
		var moved := false
		for f in FactionDefs.factions():
			var c := FactionDefs.safe_circle(f)
			if c.is_empty():
				continue
			var cx := float(c.get("x", 0.0))
			var cz := float(c.get("z", 0.0))
			var reach := float(c.get("r", 0.0)) + maxf(radius, 0.0) + maxf(pad, 0.0)
			var d := Vector2(p.x - cx, p.z - cz)
			if d.length_squared() >= reach * reach:
				continue
			var dir := d.normalized() if d.length_squared() > 0.000001 \
				else _fallback_dir(cx, cz, toward)
			# 1 cm 余量：单位在边界上时浮点误差不该让 `is_clear()` 继续判 false。
			var out := reach + 0.01
			p.x = cx + dir.x * out
			p.z = cz + dir.y * out
			moved = true
		if not moved:
			break
	return p


static func _fallback_dir(cx: float, cz: float, toward: Vector3) -> Vector2:
	var d := Vector2.ZERO
	# `Vector3.ZERO` 是默认参数，表示“没指定方向”，不能当成世界原点。
	if toward != Vector3.ZERO:
		d = Vector2(toward.x - cx, toward.z - cz)
	if d.length_squared() <= 0.000001:
		var c := ZoneMap.center_of("resource")
		d = Vector2(c.x - cx, c.z - cz)
	if d.length_squared() <= 0.000001:
		return Vector2.RIGHT
	return d.normalized()


## 到己方安全区圆心的水平距离（HUD / 结算用）。没有安全区返回 -1。
static func distance_to_safe(pos: Vector3, faction: String) -> float:
	var c := FactionDefs.safe_circle(faction)
	if c.is_empty():
		return -1.0
	return Vector2(pos.x - float(c.get("x", 0.0)), pos.z - float(c.get("z", 0.0))).length()


# ---------------------------------------------------------------- 主战场四层

## 主战场层号（-1 = 不在主战场）。给"推进到哪一层了"这类判定用。
static func layer_at(pos: Vector3) -> int:
	return ZoneMap.layer_at(pos)


static func layer_name_at(pos: Vector3) -> String:
	var z := ZoneMap.zone_at(pos)
	if z.is_empty():
		return ""
	return str(ZoneMap.LAYER_NAME.get(int(z.get("layer", -1)), ""))


# ---------------------------------------------------------------- HUD 提示

## 一条给人看的区域提示（`hud.set_zone_hint()` 顶上那条，S-36）
static func hint_at(pos: Vector3) -> String:
	var m := macro_at(pos)
	if m == SAFE:
		var owner := safe_owner_at(pos)
		return "%s（%s）｜%s" % [MACRO_NAME[SAFE], FactionDefs.display_name(owner), HINT_SAFE]
	if m == MAIN:
		var ln := layer_name_at(pos)
		return "%s｜%s" % [MACRO_NAME[MAIN], ln if ln != "" else "推进中"]
	return "%s｜%s" % [MACRO_NAME[WILD], HINT_WILD]


static func macro_name(macro: String) -> String:
	return str(MACRO_NAME.get(macro, macro))


## 自检用：三宏区都对得上吗（给一个点，返回它的宏区 + 层号 + 提示）
static func probe(pos: Vector3) -> Dictionary:
	return {
		"macro": macro_at(pos),
		"safe_owner": safe_owner_at(pos),
		"layer": layer_at(pos),
		"layer_name": layer_name_at(pos),
		"hint": hint_at(pos),
	}
