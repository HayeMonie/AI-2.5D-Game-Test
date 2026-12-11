class_name RustFogView
extends Node3D
## 锈雾的世界空间表现（docs/02_实现移植/锈潮_S2_锈雾_移植说明.md §3.4，设定 §4.1 的 hot cue）。
##
## `RustFog` 只负责数值，地图上的橙圈是 `map_ui` 画的；这里补的是**地面上的那片雾**。
## 没有它，玩家不按 M 就完全看不见雾 —— 上游"它在动"那半句在体感上不存在。
##
## 做法是一张覆盖全图的贴地网格（格距 5 m），顶点在 shader 里被地形高度顶起来：
## 网格本身不跟着雾走（建一次就躺在那儿），每帧只把雾心 / 速度 / 时间塞进 uniform。
## 于是"雾在移动"这件事的运行时成本是几个 uniform，不是几何重建。
##
## 雾毯的形状公式必须和 `RustFog.density_at()` 一致，见 `visual_density()`。

const FOG_SHADER := preload("res://games/duckov/art/level/rust_fog.gdshader")
## BUG-245｜落地核心的四态读数（只读，不裁决、不生成 ItemStack，C4）。
## core_locator.gd 不反向引用本文件，preload 无环。
const CoreLocatorX := preload("res://games/duckov/scripts/core_locator.gd")
## shader 里 uniform 数组的固定长度，超出只取前 8 团
const MAX_BLOBS := 8
## 雾毯格距 m。越小越贴地形，顶点越多；5 m 配 1.5 m 抬高在俯视角下够用
const CELL := 5.0
const LIFT := 1.5
## BUG-245｜落地核心周围给雾毯让出的半径（米），核心顶部不被半透明雾盖住。
const CORE_MASK_RADIUS := 1.8
## 雾边界外再铺多少：雾心贴着边界时，雾盘另一半也得有地方画
const MARGIN := 20.0
## 没有地形时（headless 自检）用这个假高度场，雾毯退化成一张平面
const FLAT_CELL := 64.0
## 能见度曲线：浓度 → 画出来有多实。见 shader 里 u_vis_lo / u_vis_hi 的注释。
const VIS_LO := 0.03
const VIS_HI := 0.32

@export var enabled := true
@export var opacity := 0.52

var _mi: MeshInstance3D = null
var _mat: ShaderMaterial = null
var _xy := PackedVector2Array()
var _vel := PackedVector2Array()
var _count := 0
var _time := 0.0
var _built := false
var _no_fog_view := false


func _ready() -> void:
	_no_fog_view = OS.has_environment("DUCKOV_NO_FOG_VIEW")
	_xy.resize(MAX_BLOBS)
	_vel.resize(MAX_BLOBS)


func _process(delta: float) -> void:
	if not enabled or _no_fog_view:
		return
	if not _built:
		# 惰性建：main.tscn 里 RustFogDriver 排在本节点之后，_ready 时雾还没配好
		_built = _build()
		if not _built:
			return
	_time += delta
	_sync()


# ---------------------------------------------------------------- 建网格

func _build() -> bool:
	var bounds := RustFog.bounds()
	if bounds.size.x <= 0.001 or bounds.size.y <= 0.001:
		return false
	var rect := bounds.grow(RustDefs.num("fog", "radius", 90.0) + MARGIN)
	var mesh := _carpet(rect, CELL)
	_mat = ShaderMaterial.new()
	_mat.shader = FOG_SHADER
	_mat.set_shader_parameter("u_height", _height_texture())
	_mat.set_shader_parameter("u_h_origin", _h_origin)
	_mat.set_shader_parameter("u_h_size", _h_size)
	_mat.set_shader_parameter("u_h_cell", _h_cell)
	_mat.set_shader_parameter("u_noise", _noise_texture())
	_mat.set_shader_parameter("u_lift", LIFT)
	_mat.set_shader_parameter("u_opacity", opacity)
	_mat.set_shader_parameter("u_vis_lo", VIS_LO)
	_mat.set_shader_parameter("u_vis_hi", VIS_HI)
	# BUG-245｜核心挖洞 uniform 初值（WORLD 态由 _sync 每帧刷新）。
	_mat.set_shader_parameter("u_core_mask", 0.0)
	_mat.set_shader_parameter("u_core_radius", CORE_MASK_RADIUS)
	_mat.set_shader_parameter("u_core_pos", Vector3.ZERO)
	_mat.set_shader_parameter("u_blob_xy", _xy)
	_mat.set_shader_parameter("u_blob_vel", _vel)
	_mat.set_shader_parameter("u_blob_count", 0)
	_mi = MeshInstance3D.new()
	_mi.mesh = mesh
	_mi.material_override = _mat
	_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_mi)
	return true


## 一张躺平的网格：顶点直接写成世界坐标（节点在原点、不旋转），
## 这样 shader 里局部 == 世界，抬高度不用再倒腾一次矩阵。
func _carpet(rect: Rect2, cell: float) -> ArrayMesh:
	var nx := maxi(int(ceil(rect.size.x / cell)), 1)
	var nz := maxi(int(ceil(rect.size.y / cell)), 1)
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var norms := PackedVector3Array()
	var idx := PackedInt32Array()
	for j in range(nz + 1):
		for i in range(nx + 1):
			verts.append(Vector3(rect.position.x + float(i) * cell, 0.0,
				rect.position.y + float(j) * cell))
			uvs.append(Vector2(float(i) / float(nx), float(j) / float(nz)))
			norms.append(Vector3.UP)
	for j in range(nz):
		for i in range(nx):
			var a := j * (nx + 1) + i
			var b := a + 1
			var c := a + (nx + 1)
			var d := c + 1
			idx.append(a)
			idx.append(c)
			idx.append(b)
			idx.append(b)
			idx.append(c)
			idx.append(d)
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


var _h_origin := Vector2.ZERO
var _h_size := Vector2.ONE
var _h_cell := 1.0


## 把 Terrain 的高度场做成一张 R32F 贴图，供 shader 顶点抬高度。
## `data` 是 public export，走 `.get()` 取值，和 terrain.gd 读 mask 一个写法，
## 所以**不用改 terrain.gd**。
func _height_texture() -> Texture2D:
	var terr := _find_terrain()
	var data: Variant = null if terr == null else terr.get("data")
	var heights: Variant = null if data == null else (data as Object).get("heights")
	if not (heights is PackedFloat32Array):
		print("[rust-fog-view] 拿不到地形高度场，雾毯退化成平面")
		_h_origin = Vector2.ZERO
		_h_size = Vector2.ONE
		_h_cell = FLAT_CELL
		return _flat_texture()
	var h := heights as PackedFloat32Array
	var w: int = int((data as Object).get("width"))
	var d: int = int((data as Object).get("depth"))
	_h_cell = float((data as Object).get("cell_size"))
	_h_origin = ((data as Object).get("world_rect") as Rect2).position
	_h_size = Vector2(float(maxi(w - 1, 1)), float(maxi(d - 1, 1)))
	var img := Image.create_from_data(w, d, false, Image.FORMAT_RF, h.to_byte_array())
	return ImageTexture.create_from_image(img)


func _flat_texture() -> Texture2D:
	var img := Image.create(2, 2, false, Image.FORMAT_RF)
	img.fill(Color(0.0, 0.0, 0.0, 1.0))
	return ImageTexture.create_from_image(img)


## 翻滚用的可平铺噪声：直接借地形那张（terrain.gd 生成好塞进材质 uniform 的），
## 拿不到就退化成一张中灰，雾会变成一块死色但功能不受影响。
func _noise_texture() -> Texture2D:
	var terr := _find_terrain()
	if terr != null:
		var mi := terr.find_child("Mesh", true, false) as MeshInstance3D
		if mi != null:
			var sm := mi.get_surface_override_material(0) as ShaderMaterial
			if sm != null:
				var tex := sm.get_shader_parameter("u_noise") as Texture2D
				if tex != null:
					return tex
	print("[rust-fog-view] 借不到地形噪声图，雾的翻滚退化成静态")
	var img := Image.create(2, 2, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.5, 0.5, 0.5, 1.0))
	return ImageTexture.create_from_image(img)


func _find_terrain() -> Node:
	var p := get_parent()
	var t := null if p == null else p.find_child("Terrain", true, false)
	if t == null:
		t = get_tree().root.find_child("Terrain", true, false)
	return t


# ---------------------------------------------------------------- 每帧

func _sync() -> void:
	var all := RustFog.blobs()
	var n := mini(all.size(), MAX_BLOBS)
	var radius := RustDefs.num("fog", "radius", 90.0)
	for i in n:
		var b := all[i] as Dictionary
		_xy[i] = b.get("center", Vector2.ZERO)
		_vel[i] = b.get("vel", Vector2.ZERO)
		radius = float(b.get("radius", radius))
	_count = n
	_mat.set_shader_parameter("u_blob_xy", _xy)
	_mat.set_shader_parameter("u_blob_vel", _vel)
	_mat.set_shader_parameter("u_blob_count", n)
	_mat.set_shader_parameter("u_radius", radius)
	_mat.set_shader_parameter("u_time", _time)
	# BUG-245｜落地核心周围把雾毯渐隐，避免半透明雾盖住核心顶部（残缺 / 忽隐忽现）。
	# 纯表现：只读权威四态，不生成 / 删除任何 ItemStack（C4）。
	var s := CoreLocatorX.scan(get_tree())
	var world_core := str(s["state"]) == CoreLocatorX.STATE_WORLD and int(s["count"]) == 1
	_mat.set_shader_parameter("u_core_mask", 1.0 if world_core else 0.0)
	if world_core:
		_mat.set_shader_parameter("u_core_pos", s["pos"] as Vector3)


# ---------------------------------------------------------------- 查询（自检用）

## 当前塞给 shader 的雾心。自检拿它跟 `RustFog.blobs()` 对，
## 这就是"雾毯跟着雾在移动"的机器可验形式。
func blob_xy() -> PackedVector2Array:
	return _xy


func blob_count_uniform() -> int:
	return _count


func has_mesh() -> bool:
	return _mi != null and is_instance_valid(_mi)


## 某个世界坐标在**世界里画出来**的浓度 0..1。
## 必须和 `RustFog.density_at()` 同一条公式：画到哪就得痛到哪。
## `rust_test` 拿这两者在若干采样点上对拍，一旦有人改了一边，测试会先红。
static func visual_density(pos: Vector3) -> float:
	var out := 0.0
	for b in RustFog.blobs():
		var c: Vector2 = b.get("center", Vector2.ZERO)
		var r := float(b.get("radius", 0.0))
		if r <= 0.001:
			continue
		out = maxf(out, shape(Vector2(pos.x, pos.z).distance_to(c), r))
	return clampf(out, 0.0, 1.0)


## shader 里那行 smoothstep 的 GDScript 版本。改一处要改两处，测试会盯着。
static func shape(dist: float, radius: float) -> float:
	if radius <= 0.001:
		return 0.0
	return clampf(1.0 - smoothstep(0.0, 1.0, clampf(dist / radius, 0.0, 1.0)), 0.0, 1.0)


## 浓度 d 画出来有多实 0..1。这是**能见度**不是浓度：外半圈浓度衰减很快，
## 直接拿浓度当 alpha 会出现"有痛感的地方看不见"。
## `rust_test` 拿它守"一旦开始吃 debuff（comm_cut），就一定看得见雾"。
static func visibility(d: float) -> float:
	return clampf(smoothstep(VIS_LO, VIS_HI, clampf(d, 0.0, 1.0)), 0.0, 1.0)
