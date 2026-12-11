class_name RustFog
extends RefCounted
## 锈雾静态场（docs/02_实现移植/锈潮_S2_锈雾_移植说明.md）。
##
## 上游 §4.1 把锈雾定死成"一团会飘的纯 debuff 云"：它只让人变弱，
## **不召唤单位、不影响任何刷新**。这两条红线由 `rust_test` 的第 10 / 11 项守着 ——
## 一旦将来有人给雾加了产出，那两项会先红。
##
## 写法照 `NoiseBus`：静态类，不占 autoload，headless 自检能直接调。
## 一团雾 = `{center: Vector2, vel: Vector2, radius: float}`（radius < 0 = 用数值表）。
##
## 浓度从圆心到边缘走 smoothstep，**不要硬边**：硬边会把"我在不在雾里"变成
## 一个二值问题，于是玩家只会贴着边走，走廊压缩的效果就没了。

const GROUP := "fog"

static var _blobs: Array = []
static var _bounds := Rect2()
## 客户端是否已经拿到权威雾况。没有权威数据前不推进，
## 否则"进场时本地自己起算"会让每个人看到的雾位置都不一样。
static var _synced := false
## GM：暂停推进 / 速度倍率。暂停时下发的速度是 0，客户端也会跟着停住。
static var _paused := false
static var _speed_mult := 1.0


# ---------------------------------------------------------------- 配置

## 装一份雾进来。`blobs` 每项 `{center: Vector2, vel: Vector2, radius?: float}`。
## radius 不填 = 跟数值表走（改表立刻生效）。
static func configure(bounds: Rect2, blobs: Array) -> void:
	_bounds = bounds
	_blobs.clear()
	for b in blobs:
		var d := b as Dictionary
		_blobs.append({
			"center": Vector2(d.get("center", Vector2.ZERO)),
			"vel": Vector2(d.get("vel", Vector2.ZERO)),
			"radius": float(d.get("radius", -1.0)),
		})


static func clear() -> void:
	_blobs.clear()
	_bounds = Rect2()
	_synced = false


## 客户端：落一份服务器下发的权威雾况（bounds + 每团 center / vel / radius）。
## 落地后本地按同一份速度逐帧推进，下一包到达时再对齐到权威值，
## 所以包与包之间是连续的，长期也不会和服务器走散。
static func apply_state(new_bounds: Rect2, new_blobs: Array) -> void:
	# 网络打包用的是紧凑数组 [center, vel, radius]，本地配置用的是字典；
	# 在这里统一成字典，`configure()` 只认一种形状。
	var norm: Array = []
	for b in new_blobs:
		if b is Array:
			var a := b as Array
			if a.size() < 2:
				continue
			var c: Vector2 = a[0]
			var v: Vector2 = a[1]
			norm.append({
				"center": c,
				"vel": v,
				"radius": float(a[2]) if a.size() >= 3 else -1.0,
			})
		elif b is Dictionary:
			norm.append(b)
	configure(new_bounds, norm)
	_synced = true


static func is_synced() -> bool:
	return _synced


## 权威侧打包当前雾况，供网络下发。
static func export_state() -> Array:
	var out: Array = []
	for b in _blobs:
		var d := b as Dictionary
		var vel: Vector2 = d.get("vel", Vector2.ZERO)
		if _paused:
			vel = Vector2.ZERO
		out.append([
			d.get("center", Vector2.ZERO),
			vel,
			float(d.get("radius", -1.0)),
		])
	return [_bounds, out]


static func bounds() -> Rect2:
	return _bounds


## 给小地图 / 大地图 / 世界雾毯画：[{center: Vector2, radius: float, vel: Vector2}, ...]
## 带上 vel 是为了让雾毯的翻滚跟着雾飘的方向滚 —— 视觉上"这团在往那边走"
## 比"这块地在变色"重要得多。
static func blobs() -> Array:
	var out: Array = []
	for b in _blobs:
		var d := b as Dictionary
		out.append({
			"center": Vector2(d.get("center", Vector2.ZERO)),
			"vel": Vector2(d.get("vel", Vector2.ZERO)),
			"radius": radius_of(d),
		})
	return out


## 单团半径：configure 时给了就用给的，否则读数值表（改表立刻生效）。
static func radius_of(blob: Dictionary) -> float:
	var r := float(blob.get("radius", -1.0))
	return RustDefs.num(GROUP, "radius", 90.0) if r < 0.0 else r


## 结构性：必须慢于玩家步行（约 4.5 m/s）—— 你永远跑得比雾快。
static func drift_speed() -> float:
	return RustDefs.num(GROUP, "drift_speed", 0.8) * _speed_mult


static func set_paused(on: bool) -> void:
	_paused = on


static func is_paused() -> bool:
	return _paused


static func set_speed_mult(mult: float) -> void:
	_speed_mult = clampf(mult, 0.0, 3.0)


static func speed_mult() -> float:
	return _speed_mult


static func reset_gm() -> void:
	_paused = false
	_speed_mult = 1.0


# ---------------------------------------------------------------- 每帧

## 匀速直线，撞到 `_bounds` 边界镜像反射。
## **不重置、不重新随机** —— "可预测但不停止"是上游的原话，随机重来会毁掉可预测性。
static func tick(delta: float) -> void:
	if delta <= 0.0 or _paused:
		return
	var has_x := _bounds.size.x > 0.001
	var has_y := _bounds.size.y > 0.001
	for b in _blobs:
		var d := b as Dictionary
		var c: Vector2 = d.get("center", Vector2.ZERO)
		var v: Vector2 = d.get("vel", Vector2.ZERO)
		var p := c + v * delta
		if has_x:
			if p.x < _bounds.position.x:
				p.x = _bounds.position.x * 2.0 - p.x
				v.x = -v.x
			elif p.x > _bounds.end.x:
				p.x = _bounds.end.x * 2.0 - p.x
				v.x = -v.x
			p.x = clampf(p.x, _bounds.position.x, _bounds.end.x)
		if has_y:
			if p.y < _bounds.position.y:
				p.y = _bounds.position.y * 2.0 - p.y
				v.y = -v.y
			elif p.y > _bounds.end.y:
				p.y = _bounds.end.y * 2.0 - p.y
				v.y = -v.y
			p.y = clampf(p.y, _bounds.position.y, _bounds.end.y)
		d["center"] = p
		d["vel"] = v


# ---------------------------------------------------------------- 查询

## 某个世界坐标的雾浓度 0..1。0 = 完全在外面，1 = 雾心。
## 多团叠加取最大值（不是求和）：浓度得留在 0..1 里，才和经济侧的穿雾系数同单位。
static func density_at(pos: Vector3) -> float:
	if _blobs.is_empty():
		return 0.0
	var p := Vector2(pos.x, pos.z)
	var out := 0.0
	for b in _blobs:
		var d := b as Dictionary
		var r := radius_of(d)
		if r <= 0.001:
			continue
		var c: Vector2 = d.get("center", Vector2.ZERO)
		var dist := p.distance_to(c)
		if dist >= r:
			continue
		var v := 1.0 - smoothstep(0.0, 1.0, clampf(dist / r, 0.0, 1.0))
		if v > out:
			out = v
	return clampf(out, 0.0, 1.0)


## 线段 a→b 的穿雾占比（经济 §7 S4 的穿雾系数）：等距采样取平均。
## 这是"绕远路"和"穿雾抄近路"第一次能放在同一个单位下比价的那个数。
static func path_fog_ratio(a: Vector3, b: Vector3, samples := 16) -> float:
	var n := samples if samples > 0 else RustDefs.int_num(GROUP, "path_samples", 16)
	if n <= 0:
		return 0.0
	var total := 0.0
	for i in n:
		# 取每段的中心点：含端点的话一条"穿心"的路径会被两端的 0 拉低
		total += density_at(a.lerp(b, (float(i) + 0.5) / float(n)))
	return clampf(total / float(n), 0.0, 1.0)


## 通讯失效：浓度超过 comm_cut，小地图上一个 marker 都不画（含敌方）。
static func comm_blocked(at: Vector3) -> bool:
	return density_at(at) > RustDefs.num(GROUP, "comm_cut", 0.35)


## 夜视失效：取值位已留，但项目当前没有夜视系统，**没有调用方**。
## 移植说明 §9 要求如实写"未实装" —— 这条不是做了，是留了位置。
static func night_vision_blocked(at: Vector3) -> bool:
	return density_at(at) > RustDefs.num(GROUP, "night_vision_cut", 0.35)


## 护甲腐蚀：把这一帧的锈蚀灌进属性组件。返回加完之后的值。
## 驱它的是 S3（卡壳 / 噪音），S2 只负责"雾把锈蚀值灌上来"这一段。
static func corrode(attrs: AttributesComponent, at: Vector3, delta: float) -> float:
	if attrs == null or delta <= 0.0:
		return 0.0
	var d := density_at(at)
	if d <= 0.0:
		return 0.0
	return attrs.add_rust(RustDefs.num(GROUP, "rust_per_sec", 0.35) * d * delta)


## 引诱器把某团雾推向别处（§10-10 待定，本步不做）。留接口，当前没有调用方。
static func nudge(blob_index: int, dir: Vector2, strength: float) -> void:
	if blob_index < 0 or blob_index >= _blobs.size() or strength <= 0.0:
		return
	var d := _blobs[blob_index] as Dictionary
	var v: Vector2 = d.get("vel", Vector2.ZERO)
	var want := v + (dir.normalized() if dir.length_squared() > 0.0001 else Vector2.ZERO) * strength
	# 最多把速度方向掰过去，不要把雾推得比漂移速度快
	d["vel"] = want.limit_length(maxf(drift_speed(), v.length()))
