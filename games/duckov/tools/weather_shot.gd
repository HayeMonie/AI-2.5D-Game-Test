extends Node3D
## 天气表现的对拍出图（`S-59` / `S-62`）。
##
## 把 `scenes/weather_preview.tscn` 塞进 SubViewport，五档天气各渲一张存成 png，
## 用来做天气档位的视觉回归；`tools/ref/_replay/c20_weather_rain` 是雨帧参考。
## headless 跑不出来（用的是 RendererDummy，不出画面），必须带渲染驱动跑：
##   godot --path <proj> --rendering-driver d3d12 res://games/duckov/tools/weather_shot.tscn
##
## 出图落在 `tools/_wx_<tier>.png`，文件名带下划线前缀 = 一次性产物，不进版本库的审美范围。

const PREVIEW := "res://games/duckov/scenes/weather_preview.tscn"
const KEYS: Array[String] = ["sunny", "cloudy", "rainy", "storm_i", "storm_ii"]
const SIZE := Vector2i(960, 640)
## 每档要等多少帧才出图：粒子要落满屏幕、雾的噪声要翻起来，
## 30 帧以下雾还是第一帧的样子
const SETTLE := 50

var _vp: SubViewport = null
var _game: Node = null
var _done := false


func _ready() -> void:
	_vp = SubViewport.new()
	_vp.size = SIZE
	_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_vp)
	_game = (load(PREVIEW) as PackedScene).instantiate()
	_vp.add_child(_game)


func _process(_delta: float) -> void:
	if _done:
		return
	_done = true
	for which in KEYS:
		_game.apply_weather(which)
		await _frames(SETTLE)
		_save("res://games/duckov/tools/_wx_%s.png" % which)
	get_tree().quit(0)


func _frames(n: int) -> void:
	for _i in n:
		await RenderingServer.frame_post_draw


func _save(path: String) -> void:
	var img := _vp.get_texture().get_image()
	prints("[wx] saved", path, img.save_png(path))
