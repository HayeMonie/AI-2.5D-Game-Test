extends Node3D
## 天气表现的对拍预览（`scenes/weather_preview.tscn`）。
##
## 存在的唯一目的：把 `art/weather/` 下的雨/溅水**摆成能看的样子**，
## 好拿去和 `tools/ref/_replay/c20_weather_rain` 的雨帧对拍；
## `c21_weather_fog` 仅保留为历史参考。
## 不是玩法场景 —— 没有玩家、没有敌人、没有 HUD，只有灰盒地块 + 一盏平行光。
##
## 用法：直接跑这个场景，按 1/2/3/4/5 切 Sunny / Cloudy / Rainy / Storm_I / Storm_II。
## 相机参数抄 `top_down_camera.gd` 的出厂值（俯角 62°、距离 19 m、FOV 35、yaw 30），
## 所以在这里看到的比例就是局内看到的比例。

const SHD_WET := preload(
	"res://games/duckov/art/weather/shaders/wx_wet_ground.gdshader")
const TEX_WET := preload(
	"res://games/duckov/art/weather/textures/wx_wet_noise_C.png")

## 键盘 1～5 对应的五档。`weather_defs.gd` 的 `PLAYABLE` 就是这五个（Snow 不进）。
const KEYS: Array[String] = ["sunny", "cloudy", "rainy", "storm_i", "storm_ii"]
const LABELS: Array[String] = [
	"Sunny（晴）", "Cloudy（阴）", "Rainy（雨）", "Storm I（风暴一阶）", "Storm II（风暴二阶）",
]
## 地面湿度：和 `wx_wet_ground.gdshader` 的注释一致（Rainy 0.5 / Storm_I 0.8 / Storm_II 1.0）
const WETNESS := {
	"sunny": 0.0, "cloudy": 0.0, "rainy": 0.5, "storm_i": 0.8, "storm_ii": 1.0,
}
## 平行光能量：用亮度补一手天气的"压抑感"，比只改雾浓度更容易读出来
const SUN_ENERGY := {
	"sunny": 1.15, "cloudy": 0.62, "rainy": 0.38, "storm_i": 0.24, "storm_ii": 0.14,
}

@export var start_weather := "rainy"

var _weather := "rainy"
## 故意不写 `Array[Node]`：四个节点是四个不同的类型，而 GDScript 对**静态类型**
## 的变量调用未声明的方法会直接报错。留成 Variant 数组才是 duck typing，
## 少挂一层表现节点也不会连带整个场景报错。
var _fx: Array = []
var _wet: ShaderMaterial
var _sun: DirectionalLight3D
var _hud: Label


func _ready() -> void:
	_build_ground()
	_build_sun()
	_build_camera()
	_build_hud()
	_cache_fx()
	apply_weather(start_weather)


func _build_ground() -> void:
	var plane := PlaneMesh.new()
	plane.size = Vector2(300.0, 300.0)
	_wet = ShaderMaterial.new()
	_wet.shader = SHD_WET
	_wet.set_shader_parameter("u_wet_noise", TEX_WET)
	_wet.set_shader_parameter("u_albedo", Color(0.36, 0.34, 0.30))
	_wet.set_shader_parameter("u_noise_scale", 0.05)
	_wet.set_shader_parameter("u_wetness", 0.0)
	plane.surface_set_material(0, _wet)

	var ground := MeshInstance3D.new()
	ground.name = "Ground"
	ground.mesh = plane
	ground.cast_shadow = 0
	add_child(ground)


func _build_sun() -> void:
	_sun = DirectionalLight3D.new()
	_sun.name = "Sun"
	# Godot 4 里叫 light_energy（不是 3.x 的 energy）
	_sun.light_energy = 1.15
	add_child(_sun)
	_sun.position = Vector3(0.0, 30.0, 0.0)
	# 斜着照，湿地的高光才拉得出来；正下方打光的话俯视机位下什么也看不见
	_sun.look_at(Vector3(-18.0, 0.0, -12.0), Vector3.UP)


func _build_camera() -> void:
	var cam := Camera3D.new()
	cam.name = "PreviewCamera"
	add_child(cam)
	# 与 top_down_camera.gd 出厂值一致：俯角 62°、距离 19 m、FOV 35、yaw 30
	var pitch := deg_to_rad(-62.0)
	var yaw := deg_to_rad(30.0)
	var d := 19.0
	var off := Vector3(0.0, -d * sin(pitch), d * cos(pitch))
	off = Vector3(off.x * cos(yaw) + off.z * sin(yaw), off.y,
		-off.x * sin(yaw) + off.z * cos(yaw))
	cam.fov = 35.0
	cam.near = 0.1
	cam.far = 800.0
	cam.position = off
	cam.look_at(Vector3.ZERO, Vector3.UP)


func _build_hud() -> void:
	var layer := CanvasLayer.new()
	layer.name = "PreviewHud"
	add_child(layer)
	_hud = Label.new()
	_hud.position = Vector2(16.0, 16.0)
	_hud.text = ""
	layer.add_child(_hud)


## 两个表现节点按名字抓，缺哪个都不要紧（少一层也能跑）
func _cache_fx() -> void:
	_fx.clear()
	for n in ["Rain", "Splash"]:
		var node := get_node_or_null(NodePath(n))
		if node != null:
			_fx.append(node)


func _input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var k := event as InputEventKey
	if not k.pressed or k.echo:
		return
	if k.keycode >= KEY_1 and k.keycode <= KEY_5:
		apply_weather(KEYS[k.keycode - KEY_1])


func apply_weather(which: String) -> void:
	if not KEYS.has(which):
		push_warning("[weather_preview] 未知天气：%s" % which)
		return
	_weather = which
	for fx in _fx:
		fx.apply_weather(which)
	_wet.set_shader_parameter("u_wetness", float(WETNESS[which]))
	# 和主场景同一张 light 表，预览不会再拿旧的"风暴 0.14"暗基线。
	var light := WeatherDefs.effective("light")
	_sun.light_energy = float(light.get(which + "_sun",
		SUN_ENERGY.get(which, 1.0)))
	if _hud != null:
		var idx := KEYS.find(which)
		_hud.text = "天气 %s    （1/2/3/4/5 切换）" % LABELS[idx]
	print("[weather_preview] 天气 -> %s" % which)


func current_weather() -> String:
	return _weather
