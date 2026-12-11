class_name NoiseBus
extends RefCounted
## 噪音总线 + 兴趣点（POI）。文档 §2。
##
## 与旧的 SoundBus 的根本差别：声音不再直接生成"仇恨"，只写入一个 POI。
## 锈潮是瞎的（约束 C），它没有视野、没有仇恨表，只有一个会衰减的坐标 + 置信度。
## 于是"开一枪 = 一组坐标"：你开枪 → 它拿到位置 → 你移动 → 那个位置过期 → 它扑空。
##
## POI = { 位置, 三通道强度, 峰值, 半径, 衰减时长, 置信度 }
## 置信度随时间线性衰减到 0，POI 随即消失；置信度越低，单位到达后搜索半径越大（§2.3）。
##
## 实现上不 tick：POI 只记出生时刻，置信度在读取时按当前时间算出来，
## 过期项在读取 / 发声时顺手清掉。这样不需要外部记得每帧调 end_frame。

## 多近的两条声音算同一个兴趣点（避免一串脚步刷出一堆 POI）
const MERGE_DIST := 12.0

static var _pois: Array = []
static var _emitted := 0
static var _last_behavior := ""


## 按排放表发一次声。`scale` 缩放三通道强度，`radius_scale` 缩放有效半径
## （比如锈蚀让玩家更吵：只放大强度，不放大传播距离）。
## S-54：天气在这里统一叠一层 —— `noise_scale` 乘强度、`noise_radius` 乘半径，
## 雨衰减远距离传播、风暴反过来把强度抬高一点但半径压得更狠。放总线里而不是
## 十几个调用点：漏一个点就会出现"同一种枪声在不同天气下传播一样远"。
static func emit(behavior: String, at: Vector3, source := "", scale := 1.0,
		radius_scale := 1.0) -> void:
	var d := RustDefs.noise_of(behavior)
	if d.is_empty():
		push_warning("[noise] 未知噪音行为 %s" % behavior)
		return
	_last_behavior = behavior
	var wx_scale := WeatherService.coeff_global("noise_scale", 1.0)
	var wx_radius := WeatherService.coeff_global("noise_radius", 1.0)
	emit_raw(at, float(d.get("shake", 0.0)) * scale * wx_scale,
		float(d.get("heat", 0.0)) * scale * wx_scale,
		float(d.get("radio", 0.0)) * scale * wx_scale,
		float(d.get("radius", 0.0)) * radius_scale * wx_radius,
		float(d.get("decay", 20.0)), source)


static func emit_raw(at: Vector3, shake: float, heat: float, radio: float,
		radius: float, decay: float, source := "") -> void:
	if radius <= 0.0:
		return
	var now := _now()
	# 附近的同类声源合并成一个 POI：取最强的一次，刷新衰减计时
	for p in _pois:
		var poi := p as Dictionary
		if (poi.get("pos", Vector3.ZERO) as Vector3).distance_to(at) > MERGE_DIST:
			continue
		if shake > float(poi.get("shake", 0.0)):
			poi["shake"] = shake
		if heat > float(poi.get("heat", 0.0)):
			poi["heat"] = heat
		if radio > float(poi.get("radio", 0.0)):
			poi["radio"] = radio
		poi["radius"] = maxf(float(poi.get("radius", 0.0)), radius)
		poi["decay"] = maxf(float(poi.get("decay", 20.0)), decay)
		poi["born"] = now
		poi["source"] = source
		# 同一个位置又响了一次。锈行者靠这个数"人形信号是不是持续的"（锈行者 §4.2）：
		# 走过去只刷 1~2 次，蹲着几乎刷不出来，停下来拆东西才会一直刷。
		poi["hits"] = int(poi.get("hits", 1)) + 1
		_emitted += 1
		return
	_pois.append({
		"pos": at, "shake": shake, "heat": heat, "radio": radio,
		"radius": radius, "decay": decay, "born": now, "source": source, "hits": 1,
	})
	_emitted += 1


## 置信度：出生时 1，线性衰减到 0（§2.3）
static func confidence_of(poi: Dictionary, now: float) -> float:
	var age := now - float(poi.get("born", now))
	var decay := maxf(float(poi.get("decay", 20.0)), 0.001)
	return clampf(1.0 - age / decay, 0.0, 1.0)


## 派发给某个听者：能听见的 POI 列表，按加权分 × 置信度排序（高的在前）。
## `weights` = Vector3(震动, 热源, 无线电)；权重全 0 的单位（啃食者）恒返回空。
## `zone_center` / `zone_radius` 用来实现"分区边界"：屠夫只认自己分区里的 POI（§5.4-1）。
static func collect(listener_pos: Vector3, weights: Vector3, max_range := INF,
		zone_center := Vector3.ZERO, zone_radius := INF) -> Array:
	var now := _now()
	var out: Array = []
	var kept: Array = []
	for p in _pois:
		var poi := p as Dictionary
		var conf := confidence_of(poi, now)
		if conf <= 0.0:
			continue
		kept.append(poi)
		var pos := poi.get("pos", Vector3.ZERO) as Vector3
		var d := Vector2(pos.x - listener_pos.x, pos.z - listener_pos.z).length()
		if d > float(poi.get("radius", 0.0)) or d > max_range:
			continue
		if zone_radius < INF and pos.distance_to(zone_center) > zone_radius:
			continue
		var s := RustDefs.score(poi, weights) * conf
		if s <= 0.0:
			continue
		out.append({
			"pos": pos, "score": s, "confidence": conf, "distance": d,
			"shake": float(poi.get("shake", 0.0)),
			"heat": float(poi.get("heat", 0.0)),
			"radio": float(poi.get("radio", 0.0)),
			"radius": float(poi.get("radius", 0.0)),
			"source": str(poi.get("source", "")),
			"hits": int(poi.get("hits", 1)),
		})
	_pois = kept
	out.sort_custom(func(a: Variant, b: Variant) -> bool:
		return float((a as Dictionary).get("score", 0.0)) > float((b as Dictionary).get("score", 0.0)))
	return out


## 最值得去的那一个 POI；没有就返回空字典。
static func best(listener_pos: Vector3, weights: Vector3, max_range := INF,
		zone_center := Vector3.ZERO, zone_radius := INF) -> Dictionary:
	var all := collect(listener_pos, weights, max_range, zone_center, zone_radius)
	return {} if all.is_empty() else (all[0] as Dictionary)


## AID.2 / A-08 听觉（有听力的敌人用，锈潮仍走上面的加权 POI）：
## 传播半径 = 排放表半径 × hearing（原作 hearingAbility，耳机等道具再乘 A-09 的倍率），
## 线性衰减：响度 = 三通道之和 × 置信度 × (1 - 距离 / 有效半径)。
## `ignore` 里的 source（自己那把枪的实例 id）不算。按响度从高到低返回。
static func heard_by(listener_pos: Vector3, hearing := 1.0, ignore: Array = []) -> Array:
	var now := _now()
	var out: Array = []
	# S-54：环境底噪掩盖 —— 雨声 / 风声把枪声盖住，响度整体打折
	# （storm_ii 的 ambient=1.0 留 10% 底，别让听力彻底归零，AI 还能模糊听到一点）
	var mask := 1.0 - clampf(WeatherService.coeff_global("noise_ambient", 0.0), 0.0, 0.9)
	for p in _pois:
		var poi := p as Dictionary
		var conf := confidence_of(poi, now)
		if conf <= 0.0:
			continue
		if not ignore.is_empty() and ignore.has(str(poi.get("source", ""))):
			continue
		var pos := poi.get("pos", Vector3.ZERO) as Vector3
		var reach := float(poi.get("radius", 0.0)) * maxf(hearing, 0.0)
		var d := Vector2(pos.x - listener_pos.x, pos.z - listener_pos.z).length()
		if reach <= 0.0 or d > reach:
			continue
		var raw := float(poi.get("shake", 0.0)) + float(poi.get("heat", 0.0)) + float(poi.get("radio", 0.0))
		out.append({
			"pos": pos, "loudness": raw * conf * (1.0 - d / reach) * mask, "confidence": conf,
			"distance": d, "reach": reach, "source": str(poi.get("source", "")),
			"age": now - float(poi.get("born", now)),
		})
	out.sort_custom(func(a: Variant, b: Variant) -> bool:
		return float((a as Dictionary)["loudness"]) > float((b as Dictionary)["loudness"]))
	return out


## 调试可视化用：当前还活着的 POI 快照（不清理、不排序）
static func snapshot() -> Array:
	var now := _now()
	var out: Array = []
	for p in _pois:
		var poi := p as Dictionary
		var conf := confidence_of(poi, now)
		if conf > 0.0:
			out.append({"pos": poi.get("pos", Vector3.ZERO), "radius": float(poi.get("radius", 0.0)),
				"confidence": conf, "source": str(poi.get("source", ""))})
	return out


static func clear() -> void:
	_pois = []


static func size() -> int:
	return _pois.size()


## 调试用：累计发声次数
static func total_emitted() -> int:
	return _emitted


static func last_behavior() -> String:
	return _last_behavior


static func _now() -> float:
	return Time.get_ticks_msec() * 0.001
