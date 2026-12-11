extends GPUParticles3D
## 雨丝粒子（`particles/wx_rain.tscn`，S-59 / S-60）。
##
## 为什么整个系统的资源都在脚本里 `preload` 现搭、而不是在 .tscn 里写死
## sub_resource：雨有 Rainy / Storm_I / Storm_II 三档，每档要改的是
## amount / 速度 / 拉丝长度 / alpha 四组数，写成常量表在代码里一档一行最直观，
## 也免得手写 uid 和 sub_resource 引用出错。S-60 接真值时把这些数挪进
## `data/tuning/weather.tres` 就行，本脚本不用改结构。
##
## 形态约束（来自 `top_down_camera.gd` 的俯角 62° / 距离 19 m 锁视角机位）：
## 雨丝只绕 Y 轴 billboard，见 `wx_rain_streak.gdshader`。

const TEX_STREAK := preload(
	"res://games/duckov/art/weather/textures/wx_rain_streak_C.png")
## 雨幕（远景整片的下落感），S-60 想加"雨帘"层时用它
const TEX_SHEET := preload(
	"res://games/duckov/art/weather/textures/wx_rain_sheet_C.png")
const SHD := preload(
	"res://games/duckov/art/weather/shaders/wx_rain_streak.gdshader")

## 发射盒：跟着镜头走的一块 44×44 m 见方、高 2×span_half 的雨区。
## 19 m 机距、35° FOV 的俯视机位屏幕里大约装得下 30 m 见方，44 m 留了余量，
## 玩家跑到边缘也不会看见雨突然消失。
const BOX_XZ := 22.0
## BUG.9：雨区垂直半高由 WeatherView 按相机高度设置；粒子在 ±half 的盒里生成，
## 不再固定从 y=16 落到 y=0。地面溅点另由 splash 层贴地。
var span_half := 24.0
var _base_amount := 0.0
var _density_mult := 1.0
var _fall_speed := 26.0

## 三档雨量。amount / speed / spread / alpha 保持 BUG.4 基线；
## width / length 在 BUG.44 压细后再缩到 1/4（当前 rainy 约 2 cm × 0.3 m），
## 实际值可被 `data/tuning/weather.tres` 的 `rain_fx` 覆盖。
## Sunny / Cloudy 不下雨：给 0 并把 emitting 关掉，不占粒子预算。
const TIER := {
	"sunny":    {"amount": 0.0,    "speed": 24.0, "spread": 4.0,  "alpha": 0.45, "width": 0.0198, "length": 0.30},
	"cloudy":   {"amount": 0.0,    "speed": 24.0, "spread": 4.0,  "alpha": 0.45, "width": 0.0198, "length": 0.30},
	"rainy":    {"amount": 1200.0, "speed": 26.0, "spread": 6.0,  "alpha": 0.50, "width": 0.0198, "length": 0.30},
	"storm_i":  {"amount": 3000.0, "speed": 34.0, "spread": 13.0, "alpha": 0.62, "width": 0.02475, "length": 0.35625},
	"storm_ii": {"amount": 5200.0, "speed": 44.0, "spread": 22.0, "alpha": 0.75, "width": 0.0297, "length": 0.4125},
	"snow":     {"amount": 0.0,    "speed": 24.0, "spread": 4.0,  "alpha": 0.45, "width": 0.0198, "length": 0.30},
}

var _weather := "rainy"
var _mat: ShaderMaterial
var _pm: ParticleProcessMaterial
var _quad: QuadMesh


func _ready() -> void:
	_build()
	apply_weather(_weather)


func _build() -> void:
	_pm = ParticleProcessMaterial.new()
	_pm.direction = Vector3(0.0, -1.0, 0.0)
	# 重力给小一点：真实雨滴早就到终端速度了，"匀速下落"比"加速砸下来"像雨
	_pm.gravity = Vector3(0.0, -6.0, 0.0)
	_pm.lifetime_randomness = 0.35
	_pm.scale_min = 0.75
	_pm.scale_max = 1.25
	_pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	_pm.emission_box_extents = Vector3(BOX_XZ, span_half, BOX_XZ)
	process_material = _pm

	_mat = ShaderMaterial.new()
	_mat.shader = SHD
	_mat.set_shader_parameter("u_albedo", TEX_STREAK)
	_mat.set_shader_parameter("u_color", Color(0.72, 0.82, 0.95))
	# -90°：贴图里的拉丝是**水平**的（实测主轴 0.1°），要转到竖直才是下落的雨。
	# 换成 TEX_SHEET 那张（主轴 86°）就得改回 0，别照抄这个值。
	_mat.set_shader_parameter("u_angle", -1.5708)
	_mat.set_shader_parameter("u_rgb_shape", 0.0)

	_quad = QuadMesh.new()
	# 0.22 m 宽 × 1.8 m 长。贴图的拉丝经 -90° 旋转后长边落到 1.8 m 这头上；
	# 宽度再窄的话在 960 px 宽的预览里不到 2 px，雨就变成一层噪点了。
	_quad.size = Vector2(0.22, 1.8)
	_quad.surface_set_material(0, _mat)
	draw_pass_1 = _quad

	# BUG.59/60：雨点必须落在地图上的**世界坐标**。发射盒仍随相机平移，
	# 但已经生成的粒子不跟着节点走；否则车速一快，整片雨像贴在镜头前
	# 一起滑动。关闭 local_coords 后，行走 / 载具 / 直升机看到的都是
	# "新雨点补进来，旧雨点留在原位"。
	local_coords = false
	# 可见性盒必须给，否则 Godot 会按默认 1 m 的 AABB 把整场雨裁掉
	visibility_aabb = AABB(Vector3(-BOX_XZ - 2.0, -span_half - 4.0, -BOX_XZ - 2.0),
		Vector3(BOX_XZ * 2.0 + 4.0, span_half * 2.0 + 8.0, BOX_XZ * 2.0 + 4.0))
	position.y = 0.0


## 切天气档。传 `WeatherDefs.WEATHER_KEYS` 里的键名；不认识的键按 Sunny 处理。
func apply_weather(which: String) -> void:
	var t: Dictionary = TIER.get(which, TIER["sunny"])
	_weather = which
	var amount := float(t["amount"])
	var speed := float(t["speed"])
	var width := float(t["width"])
	var length := float(t["length"])
	_fall_speed = speed

	_pm.spread = float(t["spread"])
	_pm.initial_velocity_min = speed * 0.85
	_pm.initial_velocity_max = speed * 1.15
	# 生命期 = 从 16 m 落到地面的时间，多给 8% 让它扎进地面被深度测试吃掉，
	# 而不是在半空中凭空消失
	lifetime = (span_half * 2.0 / maxf(speed, 1.0)) * 1.08

	# BUG.44：数值表可覆盖每档实际宽 / 长；缺表时用上面的新基线。
	var fx := WeatherDefs.effective("rain_fx")
	width = float(fx.get(which + "_width_m", width))
	length = float(fx.get(which + "_length_m", length))
	_quad.size = Vector2(maxf(width, 0.001), maxf(length, 0.001))
	_mat.set_shader_parameter("u_alpha", float(t["alpha"]))

	# Godot 不允许 amount < 1（赋值 0 会报错并被忽略，粒子数会停在上一次的值），
	# 所以"不下雨"只能靠关 emitting + visible，amount 压到最小值 1
	_base_amount = amount
	self.amount = maxi(1, int(amount * _density_mult))
	emitting = amount > 0.0 and _density_mult > 0.01
	visible = amount > 0.0


## BUG.9：垂直半高。相机升到 60 m 时雨区仍包住相机；改参数会同步发射盒与寿命。
func set_span_half(h: float) -> void:
	span_half = clampf(h, 4.0, 120.0)
	if _pm == null:
		return
	_pm.emission_box_extents = Vector3(BOX_XZ, span_half, BOX_XZ)
	lifetime = (span_half * 2.0 / maxf(_fall_speed, 1.0)) * 1.08
	visibility_aabb = AABB(Vector3(-BOX_XZ - 2.0, -span_half - 4.0, -BOX_XZ - 2.0),
		Vector3(BOX_XZ * 2.0 + 4.0, span_half * 2.0 + 8.0, BOX_XZ * 2.0 + 4.0))


## 0..1.2 的密度倍率：低画质降粒子数，但不把雨/风暴变成晴天。
func set_density_mult(m: float) -> void:
	_density_mult = clampf(m, 0.0, 1.5)
	self.amount = maxi(1, int(_base_amount * _density_mult))
	emitting = _base_amount > 0.0 and _density_mult > 0.01


func current_weather() -> String:
	return _weather


## 当前雨丝的宽 / 长（米），截图与回归用它核实参数表确实落到 QuadMesh。
func streak_size() -> Vector2:
	return _quad.size if _quad != null else Vector2.ZERO
