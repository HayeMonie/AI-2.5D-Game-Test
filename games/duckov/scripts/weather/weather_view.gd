class_name WeatherView
extends Node3D
## 天气 / 昼夜的**画面**驱动（SYS.9 · S-59 / S-60 / S-61）。
##
## 分工：`WeatherService` 只管数值与状态（它不知道场景里有什么），这一层反过来
## 只订阅它、不许改它。GM 面板按下"强制这个天气"之后，画面走的是同一条路：
## force_weather() -> weather_changed -> _apply()，不存在"数字变了画面没动"。
##
## BUG.59/60：雨 / 溅点两层粒子都在**世界空间**下落（local_coords=false），
## 节点仍跟着镜头焦点平移，负责把新粒子补到相机周围；已经落下的粒子
## 留在世界坐标，不随玩家 / 载具 / 直升机滑动。
##
## BUG.49：线上只保留白天。光照 / 天空固定使用 day 基准；天气仍然通过
## SUN_ENERGY 与阴天加权改变亮度，不再出现黄昏或夜间配色。

const RAIN_SCENE := preload(
	"res://games/duckov/art/weather/particles/wx_rain.tscn")
const SPLASH_SCENE := preload(
	"res://games/duckov/art/weather/particles/wx_ground_splash.tscn")

## 表现层两个节点的名字：weather_preview / tools/weather_view 认同一套
const FX_NAMES := ["Rain", "Splash"]
## BUG.9：雨区的垂直半高 / 云层 / 风。相机在 60 m 时仍被 ±24 m 的雨包住；
## 越过云底开始连续衰减，不在某个阈值上突然消失。
const RAIN_HALF_HEIGHT := 24.0
const CLOUD_BASE_Y := 55.0
const CLOUD_FADE_END_Y := 78.0
const WIND := Vector3(1.6, 0.0, -0.8)
## BUG.65：设置面板的画面亮度 / 伽马映射到 Environment 后处理。放在这里而不是
## 另起一个全屏 CanvasLayer：WeatherView 本来就每帧拿到同一个 WorldEnvironment，
## 只改 3D 曝光，HUD / 准星不会被一起洗白。
const BASE_EXPOSURE := 1.08
## BUG.4：画质档的粒子密度。低档仍保留雨/风暴，只是减少同屏粒子数。
const QUALITY_DENSITY := {"low": 0.55, "medium": 0.78, "high": 1.0, "ultra": 1.18}
## 平行光能量的代码兜底。正式值在 `WeatherDefs.LIGHT` 的 light 分组，
## 由 `data/tuning/weather.tres` 覆盖；这里只防表缺失。
const SUN_ENERGY := {
	"sunny": 1.15, "cloudy": 0.62, "rainy": 0.38, "storm_i": 0.24, "storm_ii": 0.14,
	"snow": 0.50,
}
## 再暗也留一点，否则夜里叠风暴整屏纯黑，调试时连自己在哪都看不见
const MIN_SUN := 0.06
## 固定白天：灯光 / 天空 / 环境光只有这一套。
const DAY_SUN := {"energy": 1.0, "color": Color(1.00, 0.97, 0.90)}
const DAY_SKY := {
	"top": Color(0.36, 0.52, 0.72), "horizon": Color(0.62, 0.72, 0.82),
	"ambient": 1.0,
}
## 越阴越往这两个灰里拉（按 SUN_ENERGY 归一后的补）
const OVERCAST_TOP := Color(0.28, 0.30, 0.33)
const OVERCAST_HORIZON := Color(0.42, 0.44, 0.46)

## S-59：每图天气 profile（LevelConfig.weather_profile）。只调表现基线的乘区，
## 不碰数值层 —— 数值层在 WeatherDefs，谁也不许从这里改回去。
const PROFILES := {
	"default": {"sun": 1.0, "ambient": 1.0},
	"bright": {"sun": 1.15, "ambient": 1.1},
	"dim": {"sun": 0.9, "ambient": 0.92},
}

## S-60：天气环境音（走 P-22 的 Ambience 总线）。流与总线都从 AudioConfig 的
## 表里读（evt:Amb.amb_rain / amb_storm），表里没有对应流就整层静默。
const AMB_EVENTS := {
	"rainy": "amb_rain", "storm_i": "amb_storm", "storm_ii": "amb_storm",
}
const AMB_GAIN := {"amb_rain": 0.7, "amb_storm": 0.9}
const AMB_FADE := 1.2

@export var follow_camera := true

var _svc: WeatherService = null
var _bound := false
var _fx: Array = []
var _applied := false
## S-59：本图 profile 的乘区（set_profile 换；没调过就是 default）
var _profile := {"sun": 1.0, "ambient": 1.0}
## S-59：平滑过渡的当前值 / 目标值（_apply 只写目标，_smooth 每帧往目标靠）
var _cur_sun_e := -1.0
var _cur_sun_c := Color.BLACK
var _cur_top := Color.BLACK
var _cur_horizon := Color.BLACK
var _cur_amb := -1.0
var _tgt_sun_e := -1.0
var _tgt_sun_c := Color.BLACK
var _tgt_top := Color.BLACK
var _tgt_horizon := Color.BLACK
var _tgt_amb := -1.0
## S-60：两个环境音层（雨 / 风暴），没有对应表项或流缺失时保持空
var _amb: Dictionary = {}
var _quality := "high"
var _density := 1.0
var _target_density := 1.0
var _occluded := false
var _ground_y := 0.0
var _quality_t := 0.0


func _ready() -> void:
	_ensure_fx()
	_bind()


func _process(_delta: float) -> void:
	if _svc == null:
		_bind()
		return
	# 平行光与天空挂在 Main 上，而 Main 的 _ready 比子节点晚，
	# 所以真正的第一次上色放在第一帧，不放在 _ready 里
	if not _applied:
		_apply(_svc.current_weather())
		_applied = true
	_smooth()
	_quality_t += _delta
	if _quality_t >= 0.5:
		_quality_t = 0.0
		var er := get_node_or_null("/root/EngRuntime")
		if er != null and er.get("quality") != null:
			set_quality_tier(str((er.get("quality") as Node).get("current_tier")))
	if follow_camera:
		_follow()
	_tick_density(_delta)
	_tick_amb(_delta)


## S-59：换图时由 main 调（LevelConfig.weather_profile）。未知值按 default。
func set_profile(name: String) -> void:
	_profile = (PROFILES.get(name, PROFILES["default"]) as Dictionary).duplicate()


func profile() -> String:
	for k in PROFILES:
		var d := PROFILES[k] as Dictionary
		if float(d["sun"]) == float(_profile["sun"]) \
				and float(d["ambient"]) == float(_profile["ambient"]):
			return str(k)
	return "custom"


## 两个表现节点按名字抓，缺哪层都不要紧（duck typing，少一层也能跑）
func _ensure_fx() -> void:
	_fx.clear()
	for n in FX_NAMES:
		var node := get_node_or_null(NodePath(n))
		if node != null:
			_fx.append(node)


func _bind() -> void:
	_svc = WeatherService.of(get_tree())
	if _svc == null or _bound:
		return
	_svc.weather_changed.connect(_on_weather)
	_bound = true
	print("[weather_view] 已订阅天气服务")


func _on_weather(key: String) -> void:
	_apply(key)


## 对外入口：别的场景（预览 / 自检）想直接切档就走这里。
func apply(weather: String) -> void:
	_apply(weather)
	_applied = true


func _apply(weather: String) -> void:
	for fx in _fx:
		fx.apply_weather(weather)
		if fx.has_method("set_span_half"):
			fx.call("set_span_half", RAIN_HALF_HEIGHT)
		if fx.has_method("set_density_mult"):
			fx.call("set_density_mult", _density)
	_set_light(weather)


## 平行光 + 天空 + 环境光。灯 / 环境不在（别的场景复用这一层）就整段跳过。
## S-59：只算**目标值**，真正的赋值在 _smooth() 里逐帧靠过去 ——
## Sunny→Storm_II 走一秒多的渐变，不走"上档 = 咣当一下"的跳变。
func _set_light(weather: String) -> void:
	var sun := _sun()
	var light := WeatherDefs.effective("light")
	var sun_base := float(light.get(weather + "_sun",
		SUN_ENERGY.get(weather, 1.0)))
	var w_e := sun_base * float(_profile["sun"])
	var sd: Dictionary = DAY_SUN
	var env_node := _env()
	var env: Environment = null
	if env_node != null:
		env = env_node.environment
	if sun == null and env == null:
		return
	var kd: Dictionary = DAY_SKY
	# BUG.64：阴天混合与太阳能量解耦。雨 / 风暴可以很灰，但太阳与环境光
	# 只允许小幅下降，不能靠"把整张图压黑"表达暴雨。
	var overcast := clampf(float(light.get(weather + "_overcast",
		1.0 - w_e / maxf(float(SUN_ENERGY["sunny"]), 0.01))), 0.0, 1.0)
	var min_sun := float(light.get("min_sun", MIN_SUN))
	_tgt_sun_e = maxf(float(sd["energy"]) * w_e, min_sun)
	_tgt_sun_c = sd["color"] as Color
	_tgt_top = (kd["top"] as Color).lerp(OVERCAST_TOP, overcast * 0.85)
	_tgt_horizon = (kd["horizon"] as Color).lerp(OVERCAST_HORIZON, overcast * 0.85)
	var amb_base := float(light.get(weather + "_ambient",
		lerpf(1.0, 0.55, overcast)))
	_tgt_amb = float(kd["ambient"]) * amb_base * float(_profile["ambient"])
	if _cur_sun_e < 0.0:
		# 第一次上色直接到位，别从纯黑淡入一秒
		_cur_sun_e = _tgt_sun_e
		_cur_sun_c = _tgt_sun_c
		_cur_top = _tgt_top
		_cur_horizon = _tgt_horizon
		_cur_amb = _tgt_amb


func _smooth() -> void:
	if _tgt_sun_e < 0.0:
		return
	var sun := _sun()
	var env_node := _env()
	var env: Environment = null
	if env_node != null:
		env = env_node.environment
	# BUG.4：天气切换 1.2 s 指数过渡；原来 delta*5 只有约 0.2 s，
	# 观感上仍是“一帧变天”。
	var k := 1.0 - exp(-get_process_delta_time() / 1.2)
	_cur_sun_e = lerpf(_cur_sun_e, _tgt_sun_e, k)
	_cur_sun_c = _cur_sun_c.lerp(_tgt_sun_c, k)
	_cur_top = _cur_top.lerp(_tgt_top, k)
	_cur_horizon = _cur_horizon.lerp(_tgt_horizon, k)
	_cur_amb = lerpf(_cur_amb, _tgt_amb, k)
	if sun != null:
		sun.light_energy = _cur_sun_e
		sun.light_color = _cur_sun_c
	if env == null:
		return
	var b := clampf(SettingsStore.brightness, 0.75, 1.4)
	var g := clampf(SettingsStore.gamma, 0.8, 1.4)
	env.tonemap_exposure = BASE_EXPOSURE * b
	env.adjustment_enabled = true
	env.adjustment_brightness = clampf(1.0 + (b - 1.0) * 0.55
		+ (g - 1.0) * 0.42, 0.5, 2.0)
	env.adjustment_contrast = clampf(1.0 - (g - 1.0) * 0.45, 0.5, 1.5)
	env.adjustment_saturation = 1.04
	var sky := env.sky
	if sky != null and sky.sky_material is ProceduralSkyMaterial:
		var sm := sky.sky_material as ProceduralSkyMaterial
		sm.sky_top_color = _cur_top
		sm.sky_horizon_color = _cur_horizon
	env.ambient_light_energy = _cur_amb


# ---------------------------------------------------------------- S-60 环境音

func _ensure_amb() -> void:
	if not _amb.is_empty():
		return
	for key in ["amb_rain", "amb_storm"]:
		# 走 AudioConfig 的包装（AudioEventTable 上方法名是 get_event）
		var row: Dictionary = AudioConfig.event(StringName("evt:Amb." + key))
		if row.is_empty():
			continue
		var path := str(row.get("godot_stream", ""))
		var stream := load(path) as AudioStream
		if stream == null:
			push_warning("[weather_view] 读不到环境音流 %s" % path)
			continue
		if stream is AudioStreamOggVorbis:
			(stream as AudioStreamOggVorbis).loop = true
		var p := AudioStreamPlayer.new()
		p.name = "Amb_" + key
		p.stream = stream
		p.bus = String(row.get("bus", "Ambience"))
		p.volume_db = -60.0
		add_child(p)
		_amb[key] = {"player": p, "gain": float(AMB_GAIN.get(key, 0.8))}


func _tick_amb(delta: float) -> void:
	_ensure_amb()
	if _amb.is_empty() or _svc == null:
		return
	var want := str(AMB_EVENTS.get(_svc.current_weather(), ""))
	for key in _amb:
		var e := _amb[key] as Dictionary
		var p := e["player"] as AudioStreamPlayer
		var target := float(e["gain"]) if key == want else 0.0
		var db := linear_to_db(maxf(target, 0.0001))
		p.volume_db = move_toward(p.volume_db, db if target > 0.0 else -60.0,
			(60.0 / AMB_FADE) * delta)
		if target > 0.0 and not p.playing:
			p.play()
		elif target <= 0.0 and p.volume_db <= -59.5 and p.playing:
			p.stop()


## BUG.9：整层跟着镜头焦点走；雨层以相机高度为中心，溅点单独贴地。
## BUG.38：相机被屋顶/舱顶遮住时雨量淡出；越过云底连续衰减。
func _follow() -> void:
	var vp := get_viewport()
	if vp == null:
		return
	var cam := vp.get_camera_3d()
	if cam == null:
		return
	var p := cam.global_position
	_ground_y = _ground_below(p)
	global_position = Vector3(p.x, p.y, p.z)
	var rain := get_node_or_null("Rain") as Node3D
	if rain != null:
		rain.global_position = Vector3(p.x, p.y, p.z)
	var splash := get_node_or_null("Splash") as Node3D
	if splash != null:
		splash.global_position = Vector3(p.x, _ground_y + 0.05, p.z)
	_occluded = _roof_above(p)
	var height_k := 1.0 - smoothstep(CLOUD_BASE_Y, CLOUD_FADE_END_Y, p.y)
	var weather := _svc.current_weather() if _svc != null else "sunny"
	var wet := weather == "rainy" or weather == "storm_i" or weather == "storm_ii"
	var roof_k := 0.12 if _occluded else 1.0
	_target_density = float(QUALITY_DENSITY.get(_quality, 1.0)) \
		* clampf(height_k, 0.0, 1.0) * roof_k if wet else 0.0


func _tick_density(delta: float) -> void:
	# 1.2 s 淡入淡出：切天气 / 进出屋檐不会一帧爆量或消失。
	var k := clampf(delta / 1.2, 0.0, 1.0)
	var next := move_toward(_density, _target_density,
		absf(_target_density - _density) * k + 0.001)
	if absf(next - _density) < 0.0001:
		return
	_density = next
	for fx in _fx:
		if fx.has_method("set_density_mult"):
			fx.call("set_density_mult", _density)


func set_quality_tier(tier: String) -> void:
	_quality = tier if QUALITY_DENSITY.has(tier) else "high"
	_target_density = float(QUALITY_DENSITY[_quality])


func quality_tier() -> String:
	return _quality


## 相机正下方最近的地面高度（物理层 1）。没有命中时退回 0。
func _ground_below(p: Vector3) -> float:
	var world := get_world_3d()
	if world == null:
		return 0.0
	var q := PhysicsRayQueryParameters3D.create(
		Vector3(p.x, p.y + 2.0, p.z), Vector3(p.x, p.y - 300.0, p.z))
	q.collision_mask = 1
	var hit := world.direct_space_state.intersect_ray(q)
	return float((hit.get("position") as Vector3).y) if not hit.is_empty() else 0.0


## 相机上方 120 m 内有没有屋顶 / 舱顶；有就把雨量压到 12%。
func _roof_above(p: Vector3) -> bool:
	var world := get_world_3d()
	if world == null:
		return false
	var q := PhysicsRayQueryParameters3D.create(
		Vector3(p.x, p.y + 0.4, p.z), Vector3(p.x, p.y + 120.0, p.z))
	q.collision_mask = 1
	var hit := world.direct_space_state.intersect_ray(q)
	return not hit.is_empty()


func _sun() -> DirectionalLight3D:
	var p := get_parent()
	return (p.get_node_or_null("Sun") as DirectionalLight3D) if p != null else null


func _env() -> WorldEnvironment:
	var p := get_parent()
	return (p.get_node_or_null("WorldEnvironment") as WorldEnvironment) if p != null else null


## GM 打印天气用：光有多亮 + 哪几层粒子在场
func dump() -> String:
	var on: Array[String] = []
	for i in _fx.size():
		var fx := _fx[i] as Node
		if fx != null and fx.is_visible():
			on.append(str(FX_NAMES[i]))
	var sun := _sun()
	var e := "%.2f" % sun.light_energy if sun != null else "-"
	return "表现层 %s｜光 %s" % ["、".join(on) if not on.is_empty() else "（都关着）", e]


## 回归探针用：两层的世界空间标志 + 节点位置。只读，不触发重设。
func world_space_snapshot() -> Dictionary:
	var rain := get_node_or_null("Rain") as Node3D
	var splash := get_node_or_null("Splash") as Node3D
	var rain_world := rain != null and not bool(rain.get("local_coords"))
	var splash_world := splash != null and not bool(splash.get("local_coords"))
	var rain_pos := rain.global_position if rain != null else Vector3.ZERO
	var splash_pos := splash.global_position if splash != null else Vector3.ZERO
	return {
		"rain_world": rain_world,
		"splash_world": splash_world,
		"rain_pos": rain_pos,
		"splash_pos": splash_pos,
		"ground_y": _ground_y,
		"occluded": _occluded,
		"density": _density,
		"target_density": _target_density,
	}
