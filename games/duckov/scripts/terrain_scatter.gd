extends Node3D
## 近景地表装饰物：草丛 + 碎石，按玩家周围 32 m 一块动态生成 MultiMesh。
## 地面 shader 再细也只是一张平面，缺的是"有东西戳出地面"的立体感，这一层补的就是它。
##
## 撒点完全由地表掩码驱动：路上、建筑夯实土上、泥里不长草，草多的地方石头少，
## 所以装饰物和脚下那块地的颜色永远是一致的，不会出现"绿草地上长灰石"的错位。

const CHUNK := 32.0
## 半径（区块数）：5x5 块 = 160 m 见方，再远装饰物也看不清了
const RADIUS := 2
const Rules := preload("res://games/duckov/scripts/terrain_scatter_rules.gd")
## 草丛尺寸（米）：比真草大一号，远看才有体积
const BLADE_W := 0.34
const BLADE_H := 0.62
## 导线草（锈潮 S2b / 设定 §4.2）：只长在锈雾走过的地方。
## 密度比草低一档 —— 它是"雾的航迹"这回事要看得出来，但不能糊住地面。
const WIRE_DENSITY := [1.0, 0.5, 0.18]
## 生长量低于这个就不铺：刚被雾蹭了一下的地方不该立刻变成草地
const WIRE_MIN_GROW := 0.06
## 重铺间隔 秒：一次只重铺**一块**。25 块全铺要 50 秒一轮，
## 但导线草是分钟级才看得出来的变化，够用了；一次铺 25 块会出长帧
## （草/石头本来就故意排队每帧一块，就是为了避免这个）。
const WIRE_STAGGER := 2.0
## 生长量签名的容差：变化不到这个就不重铺（一次重铺要撒 1024 个点）
const WIRE_SIG_EPS := 0.01
## 导线草尺寸（米）：比草更高更瘦，中段带一个折角，剪影像铁丝不像叶
const WIRE_W := 0.10
const WIRE_H := 0.85

var _terr = null
var _player: Node3D = null
var _chunks := {}
var _grass_mesh: ArrayMesh = null
var _stone_mesh: Mesh = null
var _grass_mat: ShaderMaterial = null
var _stone_mat: ShaderMaterial = null
var _wire_mesh: ArrayMesh = null
var _wire_mat: ShaderMaterial = null
var _timer := 0.0
var _last := Vector2i(0x7fffffff, 0x7fffffff)
## 导线草单独一份索引：它要按周期重铺，草 / 石头不用跟着一起重建
var _wire_chunks := {}
var _wire_timer := 0.0
var _wire_cursor := 0
## 待生成的区块 + 各自的远近档。一次性把 25 块全建出来会卡出几百毫秒的长帧，
## 逐帧模拟的测试（verify_terrain）会被这个长帧打乱，所以排队、每帧只建一块。
var _pending: Array[Vector2i] = []
var _pending_ring := {}


func _ready() -> void:
	# 诊断用：DUCKOV_NO_SCATTER=1 时完全不撒点。
	# 有一批测试是按帧号断言动画进度的，任何额外的帧耗时都会把它们带偏，
	# 排查这类问题时用它做 A/B。
	if OS.has_environment("DUCKOV_NO_SCATTER"):
		print("[scatter] 环境变量 DUCKOV_NO_SCATTER，跳过装饰物")
		set_process(false)
		return
	_terr = get_parent()
	_grass_mesh = _build_grass_mesh()
	_stone_mesh = _build_stone_mesh()
	_grass_mat = ShaderMaterial.new()
	_grass_mat.shader = preload("res://games/duckov/art/level/scatter_grass.gdshader")
	_stone_mat = ShaderMaterial.new()
	_stone_mat.shader = preload("res://games/duckov/art/level/scatter_prop.gdshader")
	_wire_mesh = _build_wire_mesh()
	_wire_mat = ShaderMaterial.new()
	_wire_mat.shader = preload("res://games/duckov/art/level/scatter_wire.gdshader")


func _process(delta: float) -> void:
	if _pending.size() > 0:
		var key: Vector2i = _pending.pop_front()
		if _pending_ring.has(key):
			_build_chunk(key, _pending_ring[key] as int)
			_pending_ring.erase(key)
	_tick_wire(delta)
	_timer -= delta
	if _timer > 0.0:
		return
	_timer = 0.4
	if _player == null or not is_instance_valid(_player):
		_player = _find_player()
		return
	var p: Vector3 = _player.global_position
	var ci := Vector2i(int(floor(p.x / CHUNK)), int(floor(p.z / CHUNK)))
	if ci != _last:
		_last = ci
		_refresh(ci)


func _find_player() -> Node3D:
	var root := get_tree().current_scene
	if root == null:
		return null
	return root.find_child("Player", true, false) as Node3D


## 玩家换了区块：算出该留的区块，多余的释放、缺的生成。已生成的不重建，
## 所以只有跨区块那一瞬间有一次生成开销，站着不动是零成本。
##
## 排队的区块也算"已经有了"：玩家被瞬移（传送 / GM 传送 / 大地图点传送）时，
## _pending 往往还没排空就又刷了一遍，不查重会把同一个 key 排进去两次，
## 第二次轮到它时 _pending_ring 已经被擦掉，于是报 dictionary key 访问错误。
func _refresh(ci: Vector2i) -> void:
	var want := {}
	for dz in range(-RADIUS, RADIUS + 1):
		for dx in range(-RADIUS, RADIUS + 1):
			want[ci + Vector2i(dx, dz)] = maxi(absi(dx), absi(dz))
	for key in _chunks.keys():
		if not want.has(key):
			_free_chunk(key)
	# 排队中、玩家已经走远的也作废：不然它们会留在队列里，等轮到时才建出来
	for key in _pending_ring.keys():
		if not want.has(key):
			_pending.erase(key)
			_pending_ring.erase(key)
	for key in want.keys():
		if _chunks.has(key):
			continue
		if _pending_ring.has(key):
			# 还在排队，只更新远近档：玩家可能已经走近了
			_pending_ring[key] = want[key] as int
			continue
		_pending.append(key)
		_pending_ring[key] = want[key] as int


func _free_chunk(key: Vector2i) -> void:
	for mmi in _chunks[key]:
		(mmi as Node3D).queue_free()
	_chunks.erase(key)
	_free_wire(key)
	# 还没轮到生成的也一并作废，不然玩家走开后又冒出来
	_pending.erase(key)
	_pending_ring.erase(key)


## 导线草会随时间长，所以这一层不能建一次就放着。
## 但重铺是"每块重新撒一遍点"，有开销，所以只在真的长了草之后才开工 ——
## 开局 / 没有雾的场景 `RustWire.any_growth()` 恒为 false，这里是零成本。
func _tick_wire(delta: float) -> void:
	if _wire_mesh == null or _wire_chunks.is_empty():
		return
	_wire_timer -= delta
	if _wire_timer > 0.0:
		return
	_wire_timer = WIRE_STAGGER
	if not RustWire.any_growth():
		return
	var keys := _wire_chunks.keys()
	var key: Vector2i = keys[_wire_cursor % keys.size()]
	_wire_cursor += 1
	# 这一块的草量没怎么变就别铺了 —— 撒点要 1024 次地表查询，
	# 而大部分块在雾飘过来之前一直是不变的
	if not _wire_changed(key):
		return
	_rebuild_wire(key)


## 这一块的生长量变了吗？取四角 + 中心五个点当签名，比重铺整块便宜两个数量级。
func _wire_changed(key: Vector2i) -> bool:
	var e := _wire_chunks[key] as Dictionary
	var old: Array = e.get("sig", []) as Array
	var now := _wire_sig(key)
	if old.size() != now.size():
		return true
	for i in now.size():
		if absf(float(now[i]) - float(old[i])) > WIRE_SIG_EPS:
			return true
	return false


func _wire_sig(key: Vector2i) -> Array:
	var ox: float = float(key.x) * CHUNK
	var oz: float = float(key.y) * CHUNK
	var out: Array = []
	for p in [Vector2(ox, oz), Vector2(ox + CHUNK, oz), Vector2(ox, oz + CHUNK),
			Vector2(ox + CHUNK, oz + CHUNK), Vector2(ox + CHUNK * 0.5, oz + CHUNK * 0.5)]:
		var c: Vector2 = p as Vector2
		out.append(RustWire.growth_at(Vector3(c.x, 0.0, c.y)))
	return out


func _free_wire(key: Vector2i) -> void:
	if not _wire_chunks.has(key):
		return
	var e := _wire_chunks[key] as Dictionary
	var w := e.get("mmi") as MultiMeshInstance3D
	if w != null and is_instance_valid(w):
		w.queue_free()
	_wire_chunks.erase(key)


func _build_wire(key: Vector2i, ring: int, rnd: RandomNumberGenerator) -> void:
	var ox: float = float(key.x) * CHUNK
	var oz: float = float(key.y) * CHUNK
	var pts := _scatter_wire(rnd, ox, oz, WIRE_DENSITY[ring])
	# 一颗都没长也要登记：雾是会飘过来的，现在没草的块过一会儿可能就有了。
	# 只登记"长出东西的块"的话，雾飘进来时那一块要等玩家跨区块才会补上。
	var mmi: MultiMeshInstance3D = null
	if pts.size() > 0:
		mmi = _make_multimesh(pts, _wire_mesh, _wire_mat, rnd, true, true)
		add_child(mmi)
	_wire_chunks[key] = {"mmi": mmi, "ring": ring, "sig": _wire_sig(key)}


## 重铺用同一个种子：点位和姿态跟上一版完全一致，只有"哪些点过关"随生长量变。
## 否则每 15 秒整片草会跳一次位置，看起来像 bug。
func _rebuild_wire(key: Vector2i) -> void:
	var t0 := Time.get_ticks_usec()
	var e := _wire_chunks[key] as Dictionary
	var ring: int = int(e.get("ring", 0))
	_free_wire(key)
	var rnd := RandomNumberGenerator.new()
	rnd.seed = absi(hash(key))
	_build_wire(key, ring, rnd)
	if OS.has_environment("DUCKOV_PERF"):
		print("[scatter-perf] rebuildWire %.1fms chunk=%s" % [
			float(Time.get_ticks_usec() - t0) / 1000.0, str(key)])


func _build_chunk(key: Vector2i, ring: int) -> void:
	var rnd := RandomNumberGenerator.new()
	rnd.seed = absi(hash(key))
	var ox: float = float(key.x) * CHUNK
	var oz: float = float(key.y) * CHUNK
	var made := []
	var grass := _scatter(rnd, ox, oz, Rules.GRASS_DENSITY[ring], true)
	if grass.size() > 0:
		made.append(_make_multimesh(grass, _grass_mesh, _grass_mat, rnd, true))
	var stone := _scatter(rnd, ox, oz, Rules.STONE_DENSITY[ring], false)
	if stone.size() > 0:
		made.append(_make_multimesh(stone, _stone_mesh, _stone_mat, rnd, false))
	# 导线草排在最后：它借的是同一个 rnd，放前面会把草 / 石头的点位序列挪掉
	_build_wire(key, ring, rnd)
	for mmi in made:
		add_child(mmi)
	_chunks[key] = made


## 导线草只长在雾走过的地方：格子的生长量既当门槛也当概率，
## 所以长出来的边界是"雾飘过的那条带子"，不是整片铺开。
## 路面 / 夯实土 / 泥照旧不长（跟草石同一套掩码，免得路上冒铁丝）。
func _scatter_wire(rnd: RandomNumberGenerator, ox: float, oz: float,
		density: float) -> PackedVector3Array:
	var out := PackedVector3Array()
	if not RustWire.any_growth():
		return out
	var n: int = int(float(CHUNK * CHUNK) * density)
	for _t in range(n):
		var x: float = ox + rnd.randf() * CHUNK
		var z: float = oz + rnd.randf() * CHUNK
		var w: Color = _terr.weight_at(x, z)
		if w.r > Rules.ROAD_BLOCK or w.g > Rules.BUILT_BLOCK or w.a > Rules.MUD_BLOCK:
			continue
		var g := RustWire.growth_at(Vector3(x, 0.0, z))
		if g < WIRE_MIN_GROW or rnd.randf() > g:
			continue
		out.append(Vector3(x, _terr.height_at(x, z), z))
	return out


## 在一块里撒点：按掩码过滤，返回通过的位置。草和石头共用一套采样，
## 所以两者不会互相打架（草密的地方石头自动少）。
##
## 过滤规则另写成下面三个 static：tools/terrain_mask_audit.gd（M-07）直接调它们
## 做"掩码 ↔ 散布"对拍，避免审计抄一份常量、跟运行时各说各话。
func _scatter(rnd: RandomNumberGenerator, ox: float, oz: float, density: float,
		want_grass: bool) -> PackedVector3Array:
	var out := PackedVector3Array()
	var n: int = int(float(CHUNK * CHUNK) * density)
	for _t in range(n):
		var x: float = ox + rnd.randf() * CHUNK
		var z: float = oz + rnd.randf() * CHUNK
		var w: Color = _terr.weight_at(x, z)
		if want_grass:
			if not pass_grass(w):
				continue
		else:
			# 石头挑秃地长：草越密越不容易出现
			if not pass_stone(w, rnd.randf()):
				continue
		out.append(Vector3(x, _terr.height_at(x, z), z))
	return out


## 路面 / 夯实土 / 泥上一律不长东西（草、石、导线草共用）
static func pass_common(w: Color) -> bool:
	return Rules.pass_common(w)


## 草：还得有足够的草权重，光秃秃的裸土不长
static func pass_grass(w: Color) -> bool:
	return Rules.pass_grass(w)


## 碎石：草密的地方 75% 的概率被挤掉，剩下的 25% 仍然可以长
static func pass_stone(w: Color, r: float) -> bool:
	return Rules.pass_stone(w, r)


func _make_multimesh(points: PackedVector3Array, mesh: Mesh, mat: Material,
		rnd: RandomNumberGenerator, is_grass: bool,
		is_wire := false) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = points.size()
	for i in range(points.size()):
		var p: Vector3 = points[i]
		var ang: float = rnd.randf() * TAU
		var b := Basis()
		if is_grass:
			# 草大致竖直，但跟着坡面倾一点，纯竖直在斜坡上会像插在板子上
			var q := Quaternion(Vector3.UP, _normal_at(p.x, p.z, p.y)) * Quaternion(Vector3.UP, ang)
			b = Basis(q)
			b = b.scaled(Vector3(rnd.randf_range(0.75, 1.25),
				rnd.randf_range(0.55, 1.45), rnd.randf_range(0.75, 1.25)))
		else:
			b = Basis(Quaternion(Vector3.RIGHT, rnd.randf_range(-0.5, 0.5))
				* Quaternion(Vector3.UP, ang))
			var s: float = rnd.randf_range(0.45, 1.5)
			b = b.scaled(Vector3(s, s * rnd.randf_range(0.4, 0.7), s))
		var t := Transform3D(b, p + Vector3(0.0, -0.05 if is_grass else -0.02, 0.0))
		mm.set_instance_transform(i, t)
		mm.set_instance_color(i, _wire_tint(rnd) if is_wire else _tint(rnd, is_grass))
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = mat
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mmi


## 每株的色差：黄的、深的、亮的掺着来，整片草才不会是一个绿
func _tint(rnd: RandomNumberGenerator, is_grass: bool) -> Color:
	if is_grass:
		var dry: float = rnd.randf()
		var lum: float = rnd.randf_range(0.78, 1.18)
		return Color(lum * (1.0 + 0.22 * dry), lum * (1.0 + 0.05 * dry), lum * (1.0 - 0.18 * dry))
	var g: float = rnd.randf_range(0.7, 1.25)
	return Color(g, g * 0.97, g * 0.9)


## 导线草的色差：只在一档锈色里抖亮度，别抖出色相 —— 它是同一片雾养出来的
func _wire_tint(rnd: RandomNumberGenerator) -> Color:
	var lum: float = rnd.randf_range(0.82, 1.15)
	return Color(lum, lum * 0.94, lum * 0.88)


## 地表法线：只朝 +X/+Z 各差 1 m，中心高度撒点时已经取过了，省一半查询
func _normal_at(wx: float, wz: float, h0: float) -> Vector3:
	var hr: float = _terr.height_at(wx + 1.0, wz)
	var hu: float = _terr.height_at(wx, wz + 1.0)
	return Vector3(-(hr - h0), 1.0, -(hu - h0)).normalized()


## 一株草 = 两片交叉的叶形多边形（底宽顶尖），6 个三角面，双面渲染。
## 不用透明贴图，省掉排序和 overdraw，形状也更贴低多边形的调子。
func _build_grass_mesh() -> ArrayMesh:
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var norms := PackedVector3Array()
	var idx := PackedInt32Array()
	# 叶片轮廓（x 归一到 -0.5..0.5，y 归一到 0..1）：底平、腰收、顶尖
	var profile := [Vector2(-0.5, 0.0), Vector2(0.5, 0.0), Vector2(0.32, 0.45),
		Vector2(0.0, 1.0), Vector2(-0.32, 0.45)]
	for blade in range(2):
		var yaw: float = float(blade) * 1.25
		var rot := Basis(Vector3.UP, yaw)
		var base: int = verts.size()
		var nrm: Vector3 = (rot * Vector3(0.0, 0.0, 1.0)).normalized()
		# 法线朝外但偏上：纯水平法线会让草在顶光下全黑
		nrm = (nrm * 0.45 + Vector3.UP * 0.9).normalized()
		for pt in profile:
			var p2: Vector2 = pt as Vector2
			var local := Vector3(p2.x * BLADE_W, p2.y * BLADE_H, 0.0)
			verts.append(rot * local)
			uvs.append(Vector2(p2.x + 0.5, p2.y))
			norms.append(nrm)
		for k in range(3):
			idx.append(base)
			idx.append(base + k + 1)
			idx.append(base + k + 2)
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_COLOR] = _white_colors(verts.size())
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


## 一株导线草 = 三片交叉的细长折线（底宽、腰折一下、顶尖），12 个三角面，双面渲染。
## 比草高、比草瘦、多一片交叉：剪影要像一撮竖起来的铁丝，不像草。
func _build_wire_mesh() -> ArrayMesh:
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var norms := PackedVector3Array()
	var idx := PackedInt32Array()
	# 轮廓（x 归一到 -0.5..0.5，y 归一到 0..1）：右腰外折一下，像被踩过的铁丝
	var profile := [Vector2(-0.5, 0.0), Vector2(0.5, 0.0), Vector2(0.30, 0.30),
		Vector2(0.46, 0.58), Vector2(0.08, 1.0), Vector2(-0.22, 0.66)]
	for blade in range(3):
		var yaw: float = float(blade) * 1.05
		var rot := Basis(Vector3.UP, yaw)
		var base: int = verts.size()
		var nrm: Vector3 = (rot * Vector3(0.0, 0.0, 1.0)).normalized()
		nrm = (nrm * 0.45 + Vector3.UP * 0.9).normalized()
		for pt in profile:
			var p2: Vector2 = pt as Vector2
			var local := Vector3(p2.x * WIRE_W, p2.y * WIRE_H, 0.0)
			verts.append(rot * local)
			uvs.append(Vector2(p2.x + 0.5, p2.y))
			norms.append(nrm)
		for k in range(4):
			idx.append(base)
			idx.append(base + k + 1)
			idx.append(base + k + 2)
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_COLOR] = _white_colors(verts.size())
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


## 碎石：低面数球压扁，实例变换里再随机压一次，看起来就是地上散的碎块
func _build_stone_mesh() -> Mesh:
	var sphere := SphereMesh.new()
	sphere.radius = 0.22
	sphere.height = 0.44
	sphere.radial_segments = 5
	sphere.rings = 3
	return _as_colored(sphere)


## 实例色是乘进 COLOR 的：mesh 不带顶点色，shader 里 COLOR 就恒为空，
## 所以任何要用实例色的几何都得先铺一层白顶点色。
func _white_colors(n: int) -> PackedColorArray:
	var cols := PackedColorArray()
	cols.resize(n)
	cols.fill(Color(1.0, 1.0, 1.0, 1.0))
	return cols


func _as_colored(src: Mesh) -> ArrayMesh:
	var arrays: Array = src.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array
	arrays[Mesh.ARRAY_COLOR] = _white_colors(verts.size())
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
