class_name FxLib
extends RefCounted
## 枪械特效公共库：占位贴图 / 材质 / 画质档位 / 生成预算 / 独立随机源。
##
## 六张贴图都是灰阶遮罩（见 `art/fx/PLACEHOLDER_SOURCE.md`），靠 `albedo_color`
## 染色复用，一套图覆盖全部弹种颜色。替换美术只换同名 PNG，不动代码。
##
## 两条硬约束：
## 1. 特效随机数**不走全局 `randf()`**。暴击、散布、后坐都在用全局流，特效多摇一次
##    整局的随机序列就会错位，`replay` 确定性门禁与联机对拍都会红。
## 2. 所有生成都要过 `spend()` 令牌桶。20 人混战时按画质档限流，宁可少几颗粒子。

const TEX_STAR: Texture2D = preload("res://games/duckov/art/fx/fx_star_flare.png")
const TEX_GLOW: Texture2D = preload("res://games/duckov/art/fx/fx_glow.png")
const TEX_SPARK: Texture2D = preload("res://games/duckov/art/fx/fx_spark.png")
const TEX_RING: Texture2D = preload("res://games/duckov/art/fx/fx_ring.png")
const TEX_SMOKE: Texture2D = preload("res://games/duckov/art/fx/fx_smoke.png")
const TEX_HOLE: Texture2D = preload("res://games/duckov/art/fx/fx_bullet_hole.png")

## 每档都保留曳光与枪口焰（那是"打得出去"的可读性），砍的是烟 / 弹孔 / 火花数 / 点光。
const TIER_PARAMS := {
	"low": {
		"sparks": 2, "smoke": false, "decal_max": 0, "light": false,
		"ring": false, "casing_smoke": false, "fx_per_sec": 60.0,
	},
	"medium": {
		"sparks": 4, "smoke": false, "decal_max": 24, "light": true,
		"ring": false, "casing_smoke": false, "fx_per_sec": 90.0,
	},
	"high": {
		"sparks": 6, "smoke": true, "decal_max": 48, "light": true,
		"ring": false, "casing_smoke": true, "fx_per_sec": 120.0,
	},
	"ultra": {
		"sparks": 8, "smoke": true, "decal_max": 64, "light": true,
		"ring": true, "casing_smoke": true, "fx_per_sec": 150.0,
	},
}

## 测试与截图工具用它强制某档，不影响真实玩家的设置。
static var quality_override := ""

static var _rng := RandomNumberGenerator.new()
static var _rng_ready := false
static var _cached_tier := ""
static var _cached_params: Dictionary = {}
static var _tokens := 0.0
static var _token_time := 0.0
static var _decals: Array[Node] = []
static var _trail_mesh_cache: ArrayMesh = null
static var _trail_tex_cache: Texture2D = null
static var _trail_mats: Dictionary = {}


# ---------------------------------------------------------------- 随机源


## 专供特效的随机源。固定种子 + 独立实例，保证它怎么摇都不影响玩法。
static func rng() -> RandomNumberGenerator:
	if not _rng_ready:
		_rng.seed = 0x5EE0F00D
		_rng.state = 0x5EE0F00D
		_rng_ready = true
	return _rng


static func randf() -> float:
	return rng().randf()


static func randf_range(from: float, to: float) -> float:
	return rng().randf_range(from, to)


static func randi_range(from: int, to: int) -> int:
	return rng().randi_range(from, to)


# ---------------------------------------------------------------- 画质档位


## 当前画质档（low / medium / high / ultra），读不到时按 high 处理。
static func quality() -> String:
	if quality_override != "":
		return quality_override
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null:
		return "high"
	var eng := tree.root.get_node_or_null(NodePath("EngRuntime"))
	if eng == null:
		return "high"
	var q := eng.get("quality") as Node
	if q == null:
		return "high"
	return str(q.get("current_tier"))


static func tier_params() -> Dictionary:
	var tier := quality()
	if tier == _cached_tier and not _cached_params.is_empty():
		return _cached_params
	_cached_tier = tier
	_cached_params = (TIER_PARAMS.get(tier, TIER_PARAMS["high"]) as Dictionary).duplicate()
	return _cached_params


static func param(key: String, fallback: Variant = 0) -> Variant:
	var p := tier_params()
	var v: Variant = p.get(key, fallback)
	# 手感表只能"再收紧"，不能突破画质档的上限：
	# 低配机器上把烟 / 火星关掉是允许的，反过来偷偷加量不允许。
	if key == "smoke" and not FeelTuning.FX_SMOKE_ON:
		return false
	if key == "casing_smoke" and not FeelTuning.FX_SMOKE_ON:
		return false
	if key == "sparks" and FeelTuning.FX_SPARK_COUNT > 0.0:
		return int(FeelTuning.FX_SPARK_COUNT)
	if key == "decal_max":
		return mini(int(v), int(FeelTuning.FX_DECAL_MAX))
	return v


# ---------------------------------------------------------------- 生成预算


## 令牌桶：返回 true 才允许生成下一个特效。
static func spend(cost := 1.0) -> bool:
	var rate := float(param("fx_per_sec", 120.0))
	var now := float(Time.get_ticks_msec()) / 1000.0
	if _token_time <= 0.0:
		_token_time = now
		_tokens = rate
	_tokens = minf(_tokens + (now - _token_time) * rate, rate)
	_token_time = now
	if _tokens < cost:
		return false
	_tokens -= cost
	return true


static func reset_budget() -> void:
	_tokens = 0.0
	_token_time = 0.0


# ---------------------------------------------------------------- 材质


## 加色精灵材质（枪口焰 / 火花 / 弹头辉光）。每次返回新实例，方便各自淡出。
static func sprite_material(tex: Texture2D, color: Color, energy := 1.8,
		billboard := true) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.albedo_texture = tex
	m.albedo_color = color
	m.emission_enabled = true
	m.emission = color
	m.emission_energy_multiplier = energy
	if billboard:
		m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	return m


## 弹孔：普通 alpha 混合（加色会让它在亮地面上"发光"），不写深度避免 z-fighting。
static func decal_material(tex: Texture2D, color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_MIX
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.albedo_texture = tex
	m.albedo_color = color
	return m


## 烟尘：普通混合 + 面向相机，不开自发光（否则烟会自己"发光"糊成一片）。
static func smoke_material(tex: Texture2D, color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_MIX
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.albedo_texture = tex
	m.albedo_color = color
	m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	return m


## 曳光材质按颜色缓存：同一种弹药的子弹共用一份，省掉每发子弹的材质分配。
static func trail_material(color: Color) -> StandardMaterial3D:
	var key := color.to_html()
	var cached := _trail_mats.get(key) as StandardMaterial3D
	if cached != null:
		return cached
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.albedo_texture = _trail_texture()
	m.albedo_color = color
	m.emission_enabled = true
	m.emission = color
	m.emission_energy_multiplier = 3.0
	_trail_mats[key] = m
	return m


static func _trail_texture() -> Texture2D:
	if _trail_tex_cache != null:
		return _trail_tex_cache
	# 沿长度 pow 淡出 + 横向 sin 软边：只做 1D 渐变的话，拖尾就是一根硬边棍子。
	var w := 64
	var h := 16
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	for x in w:
		var u := float(x) / float(w - 1)
		# 枪弹长光带要铺到整个射程：尾部保留 10% 基础亮度，
		# 否则 45m 光带的枪口端会被 pow 曲线压到几乎看不见。
		var along := 0.10 + 0.90 * pow(u, 1.35)
		for y in h:
			var v := float(y) / float(h - 1)
			var edge := pow(sin(v * PI), 0.7)
			img.set_pixel(x, y, Color(1.0, 1.0, 1.0, along * edge))
	_trail_tex_cache = ImageTexture.create_from_image(img)
	return _trail_tex_cache


## 单位长度曳光网格：沿 -Z 前进，X/Y 各半宽 0.5，缩放成 (宽, 宽, 长) 即可。
## 十字双面，俯视角下不会因为与视线平行而"隐身"。
static func trail_mesh() -> ArrayMesh:
	if _trail_mesh_cache != null:
		return _trail_mesh_cache
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_quad(st, Vector3(-0.5, 0.0, -0.5), Vector3(0.5, 0.0, -0.5),
		Vector3(0.5, 0.0, 0.5), Vector3(-0.5, 0.0, 0.5))
	_add_quad(st, Vector3(0.0, -0.5, -0.5), Vector3(0.0, 0.5, -0.5),
		Vector3(0.0, 0.5, 0.5), Vector3(0.0, -0.5, 0.5))
	st.generate_normals()
	_trail_mesh_cache = st.commit() as ArrayMesh
	return _trail_mesh_cache


## 四角顺序：a b 在头部（u=1，亮），c d 在尾部（u=0，透明）。
## v 跨宽度 0→1，配合贴图的 sin 软边把两侧磨圆。
static func _add_quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3,
		d: Vector3) -> void:
	_tri(st, a, b, c, Vector2(1.0, 0.0), Vector2(1.0, 1.0), Vector2(0.0, 1.0))
	_tri(st, a, c, d, Vector2(1.0, 0.0), Vector2(0.0, 1.0), Vector2(0.0, 0.0))


static func _tri(st: SurfaceTool, p0: Vector3, p1: Vector3, p2: Vector3,
		uv0: Vector2, uv1: Vector2, uv2: Vector2) -> void:
	st.set_uv(uv0)
	st.add_vertex(p0)
	st.set_uv(uv1)
	st.add_vertex(p1)
	st.set_uv(uv2)
	st.add_vertex(p2)


## 让本地 -Z 对准 `dir` 的正交基（`Basis.looking_at` 的退化情况在这里兜住）。
static func basis_toward(dir: Vector3) -> Basis:
	var z := -dir.normalized() if dir.length_squared() > 0.000001 else Vector3(0.0, 0.0, -1.0)
	var up := Vector3.UP if absf(z.dot(Vector3.UP)) < 0.98 else Vector3.FORWARD
	var x := up.cross(z).normalized()
	var y := z.cross(x).normalized()
	return Basis(x, y, z)


## 让本地 +Y 顺着 `dir`、正面法线尽量朝上的基。给"沿速度拉长的火花条"用：
## 条状物不能用 billboard，否则永远竖着，看不出飞行方向。
static func basis_along(dir: Vector3) -> Basis:
	var y := dir.normalized() if dir.length_squared() > 0.000001 else Vector3.UP
	var ref := Vector3.UP if absf(y.dot(Vector3.UP)) < 0.95 else Vector3.FORWARD
	var z := (ref - y * ref.dot(y)).normalized()
	var x := y.cross(z).normalized()
	return Basis(x, y, z)
# ---------------------------------------------------------------- 弹孔登记


## 弹孔按画质档限数，超出按 FIFO 回收最老的一个。
static func register_decal(node: Node) -> bool:
	var cap := int(param("decal_max", 0))
	if cap <= 0:
		node.queue_free()
		return false
	_decals.append(node)
	var weak: WeakRef = weakref(node)
	node.tree_exited.connect(func() -> void:
		var n: Object = weak.get_ref()
		if n != null:
			_decals.erase(n)
	)
	while _decals.size() > cap:
		var old: Node = _decals.pop_front()
		if is_instance_valid(old):
			old.queue_free()
	return true


static func decal_stats() -> Dictionary:
	var live := 0
	for n in _decals:
		if is_instance_valid(n):
			live += 1
	return {"count": live, "tracked": _decals.size(), "cap": int(param("decal_max", 0))}


static func clear_decals() -> void:
	for n in _decals:
		if is_instance_valid(n):
			n.queue_free()
	_decals.clear()


## 测试用：连同预算、随机源一起复位。
static func reset_all() -> void:
	clear_decals()
	reset_budget()
	_rng.seed = 0x5EE0F00D
	_rng.state = 0x5EE0F00D
	_rng_ready = true
