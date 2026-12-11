extends GPUParticles3D
## 地面溅水（`particles/wx_ground_splash.tscn`，S-59 / S-60）。
##
## draw pass 是 PlaneMesh（默认躺在 XZ 上）且不 billboard，所以水花是**贴地的** ——
## 俯视机位下这才是水花该有的形状；立起来的 billboard 会变成一排竖着的小卡片。
## 逻辑上它是雨的附属：雨量越大，单位时间落地的水花越多，但单颗水花的大小不变。

const TEX_SPLASH := preload(
	"res://games/duckov/art/weather/textures/wx_rain_splash_C.png")
## 溅落瞬间的环状冲击（比 splash 更"炸"），S-60 想做"大雨砸出白圈"时换它
const TEX_IMPACT := preload(
	"res://games/duckov/art/weather/textures/wx_rain_impact_C.png")
const SHD := preload(
	"res://games/duckov/art/weather/shaders/wx_ground_splash.gdshader")

## 和 `wx_rain.gd` 用同一块 44×44 m 的盒子，水花才会落在看得见的那片雨里。
const BOX := Vector3(22.0, 0.05, 22.0)
## 贴地高度：抬 5 cm 借 depth_draw_never 躲开与地面的 z-fighting
const GROUND_Y := 0.05

## [待调] 等 S-62 拿 c20 对拍
const TIER := {
	"sunny":    {"amount": 0.0,   "scale": 0.5, "alpha": 0.4},
	"cloudy":   {"amount": 0.0,   "scale": 0.5, "alpha": 0.4},
	"rainy":    {"amount": 260.0, "scale": 0.6, "alpha": 0.45},
	"storm_i":  {"amount": 620.0, "scale": 0.8, "alpha": 0.55},
	"storm_ii": {"amount": 1100.0, "scale": 1.0, "alpha": 0.65},
	"snow":     {"amount": 0.0,   "scale": 0.5, "alpha": 0.4},
}

var _weather := "rainy"
var _base_amount := 0.0
var _density_mult := 1.0
var _mat: ShaderMaterial
var _pm: ParticleProcessMaterial
var _plane: PlaneMesh
var _growth: CurveTexture


func _ready() -> void:
	_build()
	apply_weather(_weather)


func _build() -> void:
	_pm = ParticleProcessMaterial.new()
	_pm.direction = Vector3(0.0, 1.0, 0.0)
	# 水花几乎不飞起来：只给一点点初速把 quad 推开，免得所有水花叠在一个点上
	_pm.initial_velocity_min = 0.15
	_pm.initial_velocity_max = 0.45
	_pm.spread = 25.0
	_pm.gravity = Vector3(0.0, 0.0, 0.0)
	_pm.lifetime_randomness = 0.5
	_pm.scale_min = 0.6
	_pm.scale_max = 1.4
	_pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	_pm.emission_box_extents = BOX
	process_material = _pm

	# 生命期内从 0.35 长到 1.0：水花是"炸开再摊平"，不是一出现就这么大
	_growth = CurveTexture.new()
	var curve := Curve.new()
	curve.add_point(Vector2(0.0, 0.35))
	curve.add_point(Vector2(1.0, 1.0))
	_growth.curve = curve
	_pm.scale_curve = _growth

	_mat = ShaderMaterial.new()
	_mat.shader = SHD
	_mat.set_shader_parameter("u_albedo", TEX_SPLASH)
	_mat.set_shader_parameter("u_color", Color(0.85, 0.92, 1.0))
	# 这两张溅水图的形状画在 RGB 上（alpha 恒为 1.0），必须取亮度，
	# 否则每颗水花都变成一个实心软圆盘
	_mat.set_shader_parameter("u_rgb_shape", 1.0)

	_plane = PlaneMesh.new()
	_plane.size = Vector2(0.9, 0.9)
	_plane.surface_set_material(0, _mat)
	draw_pass_1 = _plane

	# BUG.60：水花也必须留在落地的世界位置。溅点层跟着相机换"下一片地面"，
	# 但已生成的水花不随节点平移；否则车开走时一圈圈水花会拖着人跑。
	local_coords = false
	lifetime = 0.35
	visibility_aabb = AABB(Vector3(-BOX.x - 1.0, -1.0, -BOX.z - 1.0),
		Vector3(BOX.x * 2.0 + 2.0, 2.0, BOX.z * 2.0 + 2.0))
	position.y = GROUND_Y


func apply_weather(which: String) -> void:
	var t: Dictionary = TIER.get(which, TIER["sunny"])
	_weather = which
	var amount := float(t["amount"])
	var scale := float(t["scale"])

	_plane.size = Vector2(0.9 * scale, 0.9 * scale)
	_mat.set_shader_parameter("u_alpha", float(t["alpha"]))

	# 同 wx_rain.gd：amount 最小为 1，靠 emitting / visible 表达"没有水花"
	_base_amount = amount
	self.amount = maxi(1, int(amount * _density_mult))
	emitting = amount > 0.0 and _density_mult > 0.01
	visible = amount > 0.0


func set_density_mult(m: float) -> void:
	_density_mult = clampf(m, 0.0, 1.5)
	self.amount = maxi(1, int(_base_amount * _density_mult))
	emitting = _base_amount > 0.0 and _density_mult > 0.01


func current_weather() -> String:
	return _weather
