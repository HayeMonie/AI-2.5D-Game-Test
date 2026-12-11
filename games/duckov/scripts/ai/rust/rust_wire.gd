class_name RustWire
extends RefCounted
## 导线草（docs/02_实现移植/锈潮_S2_锈雾_移植说明.md §8，设定 §4.2）。
##
## 导线草长在**锈雾走过的地方**，于是雾的漂移路线会缓慢改变地形。
## 直接后果是"轮子 ≠ 安全"：导线草减速 + 屠夫追击 = 车队最真实的噩梦。
##
## 实现是一张粗网格（格距 8 m，和 `bake_level.gd` 的 `PRISM_CELL` 同量级）记累积生长量：
##   有雾  grid[i] += wire_grow_rate × density × dt
##   无雾  grid[i] -= wire_decay_rate × dt
## 上限 1.0 = "长满"。
##
## **不做**：不挡子弹、不造成硬碰撞、不产任何东西。它是减速带，不是墙。
## 数值走 RustDefs 的 `fog` 组（wire_grow_rate / wire_decay_rate /
## wire_speed_mult / wire_foot_mult），所以调雾的那张表顺带也调草。
##
## 写法照 `RustFog` / `NoiseBus`：静态类，不占 autoload，headless 自检能直接调。

const GROUP := "fog"
## 格距 m。粗一点无所谓：导线草是"雾走过的一带"，不是精确形状
const CELL := 8.0
## 网格刷新周期 秒。生长率只有 0.02/s，没必要每帧扫全图
const STEP := 1.0

static var _origin := Vector2.ZERO
static var _n := Vector2i.ZERO
static var _grid := PackedFloat32Array()
static var _acc := 0.0
static var _max_growth := 0.0


# ---------------------------------------------------------------- 配置

## 按雾的活动范围铺网格。范围为空（没配雾）时整张表退化成"到处都是 0"，
## 于是 `speed_mult()` / `foot_mult()` 恒为 1.0 —— 没雾的场景不受任何影响。
static func configure(bounds: Rect2) -> void:
	_grid = PackedFloat32Array()
	_acc = 0.0
	_max_growth = 0.0
	if bounds.size.x <= 0.001 or bounds.size.y <= 0.001:
		_n = Vector2i.ZERO
		return
	_origin = bounds.position
	_n = Vector2i(int(ceil(bounds.size.x / CELL)), int(ceil(bounds.size.y / CELL)))
	_grid.resize(_n.x * _n.y)
	_grid.fill(0.0)


static func clear() -> void:
	_grid = PackedFloat32Array()
	_n = Vector2i.ZERO
	_acc = 0.0
	_max_growth = 0.0


static func bounds() -> Rect2:
	if _n.x <= 0 or _n.y <= 0:
		return Rect2()
	return Rect2(_origin, Vector2(float(_n.x) * CELL, float(_n.y) * CELL))


# ---------------------------------------------------------------- 每帧

## 由 `RustFogDriver` 每帧调（雾 tick 之后）。
##
## 整张图 85×113 ≈ 9600 格，每格都要算一次雾浓度 —— 原来攒够 1 秒一口气扫完，
## 实测一次 230 ms，客户端每秒卡一帧、服务端也白扔同样的时间。现在拆成
## `SLICES` 段、每帧只扫一段（整圈仍是 1 秒，每行的生长步长不变），
## 并把雾浓度计算内联、把雾团预取到 Packed 数组，省掉每格的函数调用与字典查找。
const SLICES := 8
static var _row_cursor := 0
static var _step_pending := 0.0


static func tick(delta: float) -> void:
	if _n.x <= 0 or _n.y <= 0 or delta <= 0.0:
		return
	_acc += delta
	if _step_pending <= 0.0:
		if _acc < STEP:
			return
		_step_pending = _acc
		_acc = 0.0
		# 新一轮整圈扫描：最大值重新统计，退干净的块也要能回到"没草"
		_max_growth = 0.0
	var step := _step_pending
	var grow := RustDefs.num(GROUP, "wire_grow_rate", 0.020)
	var decay := RustDefs.num(GROUP, "wire_decay_rate", 0.004)
	# 雾团摊平成两个 Packed 数组：一圈只做一次，格子循环里不再碰 Dictionary
	var blob_xy := PackedVector2Array()
	var blob_r := PackedFloat32Array()
	for b in RustFog.blobs():
		blob_xy.append(b.get("center", Vector2.ZERO))
		blob_r.append(float(b.get("radius", 0.0)))
	var nblob := blob_xy.size()
	var rows := maxi(1, int(ceil(float(_n.y) / float(SLICES))))
	var j0 := _row_cursor
	var j1 := mini(j0 + rows, _n.y)
	var mx := _max_growth
	for j in range(j0, j1):
		var wz := _origin.y + (float(j) + 0.5) * CELL
		for i in _n.x:
			var k := j * _n.x + i
			var wx := _origin.x + (float(i) + 0.5) * CELL
			var dens := 0.0
			for bi in nblob:
				var r := blob_r[bi]
				if r <= 0.001:
					continue
				var dx := wx - blob_xy[bi].x
				var dz := wz - blob_xy[bi].y
				var d2 := dx * dx + dz * dz
				var r2 := r * r
				if d2 >= r2:
					continue
				var t := 1.0 - sqrt(d2) / r
				var v := t * t * (3.0 - 2.0 * t)
				if v > dens:
					dens = v
			var g: float = _grid[k]
			g = clampf(g + (grow * dens if dens > 0.0 else -decay) * step, 0.0, 1.0)
			_grid[k] = g
			if g > mx:
				mx = g
	_row_cursor = j1
	if _row_cursor >= _n.y:
		_row_cursor = 0
		_step_pending = 0.0
	_max_growth = mx


# ---------------------------------------------------------------- 查询

## 某个世界坐标的生长量 0..1（0 = 没长，1 = 长满）。格间双线性插值：
## 8 m 的硬格子会让载具进出草地时速度"跳档"，插值一下是平的。
static func growth_at(pos: Vector3) -> float:
	if _n.x <= 0 or _n.y <= 0:
		return 0.0
	var fx := (pos.x - _origin.x) / CELL - 0.5
	var fz := (pos.z - _origin.y) / CELL - 0.5
	var i0 := int(floor(fx))
	var j0 := int(floor(fz))
	var tx := fx - float(i0)
	var tz := fz - float(j0)
	var v00 := _cell(i0, j0)
	var v10 := _cell(i0 + 1, j0)
	var v01 := _cell(i0, j0 + 1)
	var v11 := _cell(i0 + 1, j0 + 1)
	return clampf(lerpf(lerpf(v00, v10, tx), lerpf(v01, v11, tx), tz), 0.0, 1.0)


static func _cell(i: int, j: int) -> float:
	if i < 0 or j < 0 or i >= _n.x or j >= _n.y:
		return 0.0
	return _grid[j * _n.x + i]


## 载具极速乘区：长满打到 `wire_speed_mult`（0.55）。
## 挂在 `vehicle.max_speed()` 上 —— 轮子被缠住，不是引擎坏了。
static func speed_mult(pos: Vector3) -> float:
	return lerpf(1.0, RustDefs.num(GROUP, "wire_speed_mult", 0.55), growth_at(pos))


## 徒步乘区：比车轻（`wire_foot_mult` 0.75）—— 导线草主要缠轮子，人是能趟过去的。
static func foot_mult(pos: Vector3) -> float:
	return lerpf(1.0, RustDefs.num(GROUP, "wire_foot_mult", 0.75), growth_at(pos))


## 全图有没有长草。地表装饰层拿它当开关：没长草就不必重建导线草那一批 multimesh。
static func any_growth() -> bool:
	return _max_growth > 0.001


static func max_growth() -> float:
	return _max_growth


static func cell_count() -> int:
	return _n.x * _n.y


# ---------------------------------------------------------------- 联机同步

## 权威侧：把累积生长量量化成 0..255 的一字节/格，供下发。
## 一张 85×113 的图约 9.6 KB，按 10 s 一次下发约 1 KB/s，对局内可以忽略。
static func snapshot_bytes() -> PackedByteArray:
	var out := PackedByteArray()
	if _grid.is_empty():
		return out
	out.resize(_grid.size())
	for i in _grid.size():
		out[i] = int(clampf(_grid[i], 0.0, 1.0) * 255.0)
	return out


## 客户端：落地权威网格。尺寸对不上（地图换了）就整包丢弃，
## 下一轮 `configure` 重铺后再等下一份。
static func apply_snapshot_bytes(bytes: PackedByteArray) -> void:
	if _grid.is_empty() or bytes.size() != _grid.size():
		return
	var mx := 0.0
	for i in bytes.size():
		var g := float(bytes[i]) / 255.0
		_grid[i] = g
		if g > mx:
			mx = g
	_max_growth = mx
