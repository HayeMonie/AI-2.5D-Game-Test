extends StaticBody3D
class_name Terrain
## 地形：碰撞用 HeightMapShape3D（254k 个采样点只占 1 MB，比 trimesh 省得多），
## 渲染用烘焙好的 ArrayMesh。数据由 tools/bake_terrain.gd 生成。
##
## HeightMapShape3D 的坐标语义（4.7 实测）：第 (i, j) 个采样点位于局部
## (i - (width-1)/2, height, j - (depth-1)/2)，顶点间距固定 1。所以要把 X/Z 缩放到
## 格距、Y 保持 1（否则高度会被一起放大），再把原点挪到 world_rect 对应的角上。

## 运行时生成的可平铺噪声（三个频率塞进 RGB），给地形 shader 做像素级斑块。
## 自己算而不用 NoiseTexture2D，是为了拿到真正无缝的平铺，且不依赖 await。
const NOISE_SIZE := 256

@export var data: Resource = null
@export var terrain_mesh: ArrayMesh = null
## 地表掩码（1 m 纹素的分类权重），由 bake_terrain.gd 生成
@export var mask: Resource = null

@onready var _col: CollisionShape3D = $Collision
@onready var _mesh_inst: MeshInstance3D = $Mesh
var _noise_tex: Texture2D = null


func _ready() -> void:
	if data == null:
		push_warning("[terrain] 没有高度场数据，地形不生效")
		return
	var sh := HeightMapShape3D.new()
	sh.map_width = data.width
	sh.map_depth = data.depth
	sh.map_data = data.heights
	_col.shape = sh
	var cell: float = data.cell_size
	_col.scale = Vector3(cell, 1.0, cell)
	_col.position = Vector3(
		data.world_rect.position.x + cell * float(data.width - 1) * 0.5,
		0.0,
		data.world_rect.position.y + cell * float(data.depth - 1) * 0.5)
	if terrain_mesh != null:
		_mesh_inst.mesh = terrain_mesh
		var mat := _mesh_inst.get_surface_override_material(0)
		if mat is ShaderMaterial:
			var sm := mat as ShaderMaterial
			sm.set_shader_parameter("u_noise", _noise())
			_apply_mask(sm)
	print("[terrain] 高度场 %dx%d 格距 %.1f 覆盖 %s" % [
		data.width, data.depth, cell, str(data.world_rect)])


## 把掩码贴图塞给 shader。掩码是世界坐标寻址的，所以顺带把覆盖矩形传进去。
func _apply_mask(sm: ShaderMaterial) -> void:
	if mask == null:
		push_warning("[terrain] 没有地表掩码，地形会退化成纯土色")
		return
	var img = mask.get("image")
	if not (img is Image):
		return
	(img as Image).generate_mipmaps()
	sm.set_shader_parameter("u_mask", ImageTexture.create_from_image(img as Image))
	sm.set_shader_parameter("u_mask_origin", mask.get("origin"))
	sm.set_shader_parameter("u_mask_size", mask.get("size"))


## 给外部（出生点、载具、战利品落点）用的高度查询，越界返回 0。
func height_at(wx: float, wz: float) -> float:
	if data == null:
		return 0.0
	return data.height_at(wx, wz)


## 查某点的地表权重（给装饰物撒点用）：R 路 G 夯实土 B 草 A 泥。
## mask 没有 class_name（避免全局类缓存问题），所以走 call。
func weight_at(wx: float, wz: float) -> Color:
	if mask == null:
		return Color(0.0, 0.0, 1.0, 0.0)
	var c = mask.call("weight_at", wx, wz)
	return c if c is Color else Color(0.0, 0.0, 1.0, 0.0)


## 256x256 的可平铺噪声：R = 低频（大块斑）、G = 高频（颗粒）、B = 中频。
func _noise() -> Texture2D:
	if _noise_tex != null:
		return _noise_tex
	var img := Image.create(NOISE_SIZE, NOISE_SIZE, false, Image.FORMAT_RGBA8)
	var g_low := _lattice(8, 20241019)
	var g_mid := _lattice(16, 76543)
	var g_high := _lattice(32, 918273)
	for y in range(NOISE_SIZE):
		for x in range(NOISE_SIZE):
			var u := float(x) / float(NOISE_SIZE)
			var v := float(y) / float(NOISE_SIZE)
			img.set_pixel(x, y, Color(
				_value_noise(u, v, 8, g_low),
				_value_noise(u, v, 32, g_high),
				_value_noise(u, v, 16, g_mid),
				1.0))
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	_noise_tex = tex
	return _noise_tex


func _lattice(freq: int, seed: int) -> PackedFloat32Array:
	var rnd := RandomNumberGenerator.new()
	rnd.seed = seed
	var g := PackedFloat32Array()
	g.resize(freq * freq)
	for i in range(g.size()):
		g[i] = rnd.randf()
	return g


## 可平铺的 value noise：格点随机值 + smoothstep 插值，坐标对 freq 取模所以左右上下无缝。
func _value_noise(u: float, v: float, freq: int, g: PackedFloat32Array) -> float:
	var x := u * float(freq)
	var z := v * float(freq)
	var xi := int(floor(x))
	var zi := int(floor(z))
	var fx := x - float(xi)
	var fz := z - float(zi)
	var sx := fx * fx * (3.0 - 2.0 * fx)
	var sz := fz * fz * (3.0 - 2.0 * fz)
	var x0 := posmod(xi, freq)
	var z0 := posmod(zi, freq)
	var x1 := posmod(xi + 1, freq)
	var z1 := posmod(zi + 1, freq)
	var a := g[x0 + z0 * freq]
	var b := g[x1 + z0 * freq]
	var c := g[x0 + z1 * freq]
	var d := g[x1 + z1 * freq]
	return lerpf(lerpf(a, b, sx), lerpf(c, d, sx), sz)
