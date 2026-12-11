class_name RustHealthBar
extends Node3D
## 怪物血条：头顶两片 quad（暗底 + 填充），材质开 billboard，永远正对相机。
##
## 两条显示规则，按单位体型分开用：
##   * 大单位（屠夫 / 啃食者 / 锈行者）：常亮。一共就那么几只，值得一直看得见血量。
##   * 蜂群个体：只在挨打之后亮 `SHOW_TIME` 秒再淡出。十几只虫各挂一条常亮血条
##     会把画面糊住，而且它们本来就是"一梭子扫过去"的对象，不需要逐只盯着看。

## 挨打后亮多久（含淡出）
const SHOW_TIME := 2.5
## 最后这段时间里淡出
const FADE_TIME := 0.7

const C_FULL := Color(0.36, 0.82, 0.36)
const C_MID := Color(0.94, 0.78, 0.24)
const C_LOW := Color(0.86, 0.24, 0.20)
const C_BG := Color(0.05, 0.05, 0.07)

var _bg: MeshInstance3D = null
var _fill: MeshInstance3D = null
var _bg_mat: StandardMaterial3D = null
var _fill_mat: StandardMaterial3D = null
var _width := 1.0
var _timer := 0.0
var _always := false


## `width` 是血条宽度（米），`always_on` 决定常亮还是"挨打才亮"。
func setup(width: float, always_on: bool) -> void:
	_width = maxf(width, 0.05)
	var h := clampf(_width * 0.16, 0.055, 0.12)
	_bg = _quad(_width, h, C_BG, false)
	_fill = _quad(_width, h, C_FULL, true)
	add_child(_bg)
	add_child(_fill)
	_bg_mat = _bg.material_override as StandardMaterial3D
	_fill_mat = _fill.material_override as StandardMaterial3D
	_always = always_on
	set_ratio(1.0)
	visible = always_on
	set_process(not always_on)


## 一片朝相机的 quad。`is_fill` 的那片关掉深度测试，压在底片上面，
## 免得两片共面 z-fighting 出条纹。
func _quad(w: float, h: float, color: Color, is_fill: bool) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2(w, h)
	mi.mesh = q
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_color = color
	m.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	m.billboard_keep_scale = true
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.cast_shadow = false
	if is_fill:
		m.no_depth_test = true
		m.render_priority = 1
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


## 血量比例。传进来就顺便把"挨打才亮"的那条点亮。
func set_ratio(r: float) -> void:
	var k := clampf(r, 0.0, 1.0)
	if _fill == null:
		return
	_fill.scale.x = maxf(k, 0.0001)
	# 从左端开始缩：quad 以中心为原点，缩完要往左挪半个"缩掉的量"
	_fill.position.x = -_width * 0.5 * (1.0 - k)
	var c := C_LOW if k < 0.34 else (C_MID if k < 0.67 else C_FULL)
	if _fill_mat != null:
		_fill_mat.albedo_color = c
	if not _always:
		_timer = SHOW_TIME
		visible = true
	# 上一次淡出把透明度压低过，重新点亮要把两片的 alpha 拉回来
	if _fill_mat != null:
		_fill_mat.albedo_color = Color(c.r, c.g, c.b, 1.0)
	if _bg_mat != null:
		_bg_mat.albedo_color = Color(C_BG.r, C_BG.g, C_BG.b, 0.85)


func _process(delta: float) -> void:
	if _timer <= 0.0:
		return
	_timer -= delta
	if _timer <= 0.0:
		visible = false
		return
	var a := clampf(_timer / FADE_TIME, 0.0, 1.0)
	if _fill_mat != null:
		var c := _fill_mat.albedo_color
		_fill_mat.albedo_color = Color(c.r, c.g, c.b, a)
	if _bg_mat != null:
		_bg_mat.albedo_color = Color(C_BG.r, C_BG.g, C_BG.b, a * 0.85)
