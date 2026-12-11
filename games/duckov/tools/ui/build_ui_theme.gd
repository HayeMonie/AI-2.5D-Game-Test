#!/usr/bin/env godot --headless --script
extends SceneTree
## 把 art/ui/controls 里烤好的九宫格控件图拼成一个 Theme 资源，供 7 个 UI 挂载。
##
## 用法（在 warducks 根目录）：
##   godot --headless --path . --script res://games/duckov/tools/ui/build_ui_theme.gd
##
## 九宫格边距不写死：每张贴图的圆角弧长由 alpha 轮廓自动量出来
## （从边缘往里扫，第一行"左右两端都不透明"的行就是圆角结束的位置），
## 所以以后换素材、改放大倍数都不用回来改数字。

const OUT_THEME := "res://games/duckov/art/ui/duckov_ui.tres"
const CTRL := "res://games/duckov/art/ui/controls/%s.png"
const FONT_PATH := "res://games/duckov/art/ui/fonts/duckov_ui.ttf"

const TEXT := Color8(242, 228, 200)
const TEXT_HOVER := Color8(255, 215, 154)
const TEXT_PRESS := Color8(255, 194, 102)
const TEXT_OFF := Color8(138, 126, 107)
const ACCENT := Color8(219, 139, 31)

## 按钮 / 滑块把手要比面板亮一档，不然整块糊在一起
const LIFT := Color(1.3, 1.26, 1.18, 1.0)
const LIFT_ON := Color(1.45, 1.38, 1.22, 1.0)
const DIM := Color(0.62, 0.60, 0.58, 1.0)

## 需要按 state 上色的文字控件
const TEXT_TYPES := [
	"Button", "LinkButton", "MenuButton", "OptionButton", "CheckBox", "CheckButton",
	"Label", "LineEdit", "TextEdit", "ProgressBar", "PopupMenu", "ItemList", "Tree",
	"TabContainer", "SpinBox", "RichTextLabel",
]


func _init() -> void:
	_build()
	quit()


func _build() -> void:
	var th := Theme.new()
	var font := load(FONT_PATH) as Font
	if font == null:
		push_error("[build_ui_theme] 字体没加载到: %s" % FONT_PATH)
	th.default_font = font
	th.default_font_size = 16

	for t in TEXT_TYPES:
		th.set_color("font_color", t, TEXT)
		th.set_color("font_hover_color", t, TEXT_HOVER)
		th.set_color("font_pressed_color", t, TEXT_PRESS)
		th.set_color("font_focus_color", t, TEXT_HOVER)
		th.set_color("font_disabled_color", t, TEXT_OFF)
		th.set_color("font_selected_color", t, TEXT)
		th.set_color("font_unselected_color", t, TEXT_OFF)
		th.set_color("caret_color", t, TEXT)
		th.set_color("selection_color", t, Color(ACCENT.r, ACCENT.g, ACCENT.b, 0.45))
	th.set_color("default_color", "RichTextLabel", TEXT)

	# ---- 面板 / 容器
	var panel := _slice("panel")
	for t in ["Panel", "PanelContainer", "ScrollContainer", "Tree", "ItemList", "TabContainer"]:
		th.set_stylebox("panel", t, panel)
	var win := _slice("window")
	th.set_stylebox("panel", "PopupPanel", win)
	th.set_stylebox("panel", "PopupMenu", panel)
	th.set_stylebox("panel", "TooltipPanel", win)
	th.set_color("font_color", "TooltipLabel", TEXT)

	# ---- 按钮
	var b_normal := _slice("button", LIFT)
	var b_hover := _slice("button_hover", LIFT)
	var b_press := _slice("button_pressed", LIFT)
	var b_on := _slice("button_on", LIFT_ON)
	var b_on_hover := _slice("button_on_hover", LIFT_ON)
	var b_off := _slice("button", DIM)
	for t in ["Button", "MenuButton", "OptionButton", "LinkButton"]:
		th.set_stylebox("normal", t, b_normal)
		th.set_stylebox("hover", t, b_hover)
		th.set_stylebox("pressed", t, b_press)
		th.set_stylebox("focus", t, b_hover)
		th.set_stylebox("disabled", t, b_off)
		th.set_stylebox("normal_mirrored", t, b_normal)
		th.set_stylebox("hover_mirrored", t, b_hover)
		th.set_stylebox("pressed_mirrored", t, b_press)
		th.set_stylebox("disabled_mirrored", t, b_off)
	th.set_stylebox("hover_pressed", "Button", b_on_hover)

	# ---- 开关（CheckBox / CheckButton）
	th.set_stylebox("normal", "CheckBox", _slice("toggle", LIFT))
	th.set_stylebox("hover", "CheckBox", _slice("toggle_hover", LIFT))
	th.set_stylebox("pressed", "CheckBox", _slice("toggle_pressed", LIFT))
	th.set_stylebox("disabled", "CheckBox", _slice("toggle", DIM))
	th.set_stylebox("normal", "CheckButton", _slice("toggle", LIFT))
	th.set_stylebox("hover", "CheckButton", _slice("toggle_hover", LIFT))
	th.set_stylebox("pressed", "CheckButton", _slice("toggle_pressed", LIFT))
	th.set_stylebox("disabled", "CheckButton", _slice("toggle", DIM))
	var check := load(CTRL % "checkmark") as Texture2D
	for t in ["CheckBox", "CheckButton"]:
		th.set_icon("checked", t, check)
		th.set_icon("checked_disabled", t, check)

	# ---- 输入框
	th.set_stylebox("normal", "LineEdit", _slice("textfield"))
	th.set_stylebox("focus", "LineEdit", _slice("textfield_focus"))
	th.set_stylebox("read_only", "LineEdit", _slice("textfield_hover"))
	th.set_stylebox("normal", "TextEdit", _slice("textfield"))
	th.set_stylebox("focus", "TextEdit", _slice("textfield_focus"))
	th.set_stylebox("read_only", "TextEdit", _slice("textfield_hover"))
	th.set_constant("minimum_character_width", "LineEdit", 4)

	# ---- 滚动条
	th.set_stylebox("scroll", "HScrollBar", _slice("hscroll"))
	th.set_stylebox("grabber", "HScrollBar", _slice("hscroll_thumb", LIFT))
	th.set_stylebox("grabber_highlight", "HScrollBar", _slice("hscroll_thumb", LIFT_ON))
	th.set_stylebox("grabber_pressed", "HScrollBar", _slice("hscroll_thumb", LIFT_ON))
	th.set_stylebox("scroll", "VScrollBar", _slice("vscroll"))
	th.set_stylebox("grabber", "VScrollBar", _slice("vscroll_thumb", LIFT))
	th.set_stylebox("grabber_highlight", "VScrollBar", _slice("vscroll_thumb", LIFT_ON))
	th.set_stylebox("grabber_pressed", "VScrollBar", _slice("vscroll_thumb", LIFT_ON))

	# ---- 滑块（grabber 在 Godot 4 里是图标，stylebox 也一起给，两种都对得上）
	th.set_stylebox("slider", "HSlider", _slice("hslider"))
	th.set_stylebox("grabber_area", "HSlider", _slice("hslider"))
	th.set_stylebox("grabber_area_highlight", "HSlider", _slice("hslider"))
	th.set_stylebox("slider", "VSlider", _slice("vslider"))
	th.set_stylebox("grabber_area", "VSlider", _slice("vslider"))
	th.set_stylebox("grabber_area_highlight", "VSlider", _slice("vslider"))
	var st := _slice("slider_thumb", LIFT)
	var st_h := _slice("slider_thumb_hover", LIFT_ON)
	var st_p := _slice("slider_thumb_pressed", LIFT_ON)
	for t in ["HSlider", "VSlider"]:
		th.set_stylebox("grabber", t, st)
		th.set_stylebox("grabber_highlight", t, st_h)
		th.set_stylebox("grabber_pressed", t, st_p)
		th.set_icon("grabber", t, st.texture)
		th.set_icon("grabber_highlight", t, st_h.texture)
		th.set_icon("grabber_pressed", t, st_p.texture)

	# ---- 进度条：底用九宫格，填充用暖橙实色
	var pb_bg := _slice("hslider")
	th.set_stylebox("background", "ProgressBar", pb_bg)
	var pb_fill := StyleBoxFlat.new()
	pb_fill.bg_color = ACCENT
	pb_fill.set_corner_radius_all(3)
	pb_fill.set_content_margin_all(2)
	th.set_stylebox("fill", "ProgressBar", pb_fill)

	# ---- 选中 / 悬停高亮（Tree、ItemList、PopupMenu）
	var sel := _slice("button_hover", LIFT)
	for t in ["PopupMenu", "ItemList", "Tree"]:
		th.set_stylebox("hover", t, sel)
		th.set_stylebox("selected", t, sel)
		th.set_stylebox("selected_focus", t, sel)
		th.set_stylebox("cursor", t, sel)
		th.set_stylebox("cursor_unfocused", t, sel)
	th.set_stylebox("tab_selected", "TabContainer", _slice("button_pressed", LIFT))
	th.set_stylebox("tab_unselected", "TabContainer", _slice("button", LIFT))
	th.set_stylebox("tab_disabled", "TabContainer", _slice("button", DIM))

	var sep := StyleBoxLine.new()
	sep.color = Color(ACCENT.r, ACCENT.g, ACCENT.b, 0.55)
	sep.thickness = 2
	th.set_stylebox("separator", "PopupMenu", sep)
	th.set_stylebox("separator", "HSeparator", sep)
	th.set_stylebox("separator", "VSeparator", sep)

	# ---- DuckovUI：给代码自绘部分（HUD 面板、buff 胶囊、开关的"开"态）留的取用口
	th.set_stylebox("on", "DuckovUI", b_on)
	th.set_stylebox("on_hover", "DuckovUI", b_on_hover)
	th.set_stylebox("panel", "DuckovUI", panel)
	th.set_stylebox("chip", "DuckovUI", _slice("toggle", LIFT))
	th.set_stylebox("frame", "DuckovUI", _slice("frame_rect", LIFT))
	th.set_stylebox("plate", "DuckovUI", _slice("block_round", LIFT))
	# 细长条（血 / 耐力 / 锈蚀进度）：用滑块的槽，边距小，压到 8~16 像素高也不变形
	th.set_stylebox("bar", "DuckovUI", _slice("hslider"))
	th.set_icon("checkmark", "DuckovUI", check)
	th.set_icon("cursor", "DuckovUI", load(CTRL % "cursor") as Texture2D)
	th.set_color("accent", "DuckovUI", ACCENT)
	th.set_color("text", "DuckovUI", TEXT)
	th.set_color("text_hover", "DuckovUI", TEXT_HOVER)

	var err := ResourceSaver.save(th, OUT_THEME)
	if err != OK:
		push_error("[build_ui_theme] 保存失败: %s" % OUT_THEME)
		return
	print("[build_ui_theme] 已写出 %s" % OUT_THEME)


## 造一个九宫格：边距按 alpha 轮廓量出来，lift 用来整体提亮 / 压暗。
func _slice(name: String, lift: Color = Color(1, 1, 1, 1)) -> StyleBoxTexture:
	var tex := load(CTRL % name) as Texture2D
	if tex == null:
		push_error("[build_ui_theme] 控件图缺失: %s" % (CTRL % name))
		return StyleBoxTexture.new()
	var sb := StyleBoxTexture.new()
	sb.texture = tex
	if lift != Color(1, 1, 1, 1):
		sb.modulate_color = lift
	var img := tex.get_image()
	var m := _margins(img)
	sb.texture_margin_left = m.x
	sb.texture_margin_top = m.y
	sb.texture_margin_right = m.z
	sb.texture_margin_bottom = m.w
	return sb


## 返回 (left, top, right, bottom) 四边边距：从外向内扫，遇到"两端都不透明"
## 的那一行 / 列就说明圆角结束了。
func _margins(img: Image) -> Vector4i:
	var w := img.get_width()
	var h := img.get_height()
	var top := 0
	while top < h and not _row_full(img, w, top):
		top += 1
	var bottom := 0
	while bottom < h and not _row_full(img, w, h - 1 - bottom):
		bottom += 1
	var left := 0
	while left < w and not _col_full(img, h, left):
		left += 1
	var right := 0
	while right < w and not _col_full(img, h, w - 1 - right):
		right += 1
	top = _fit(top, bottom, h)
	bottom = _fit(bottom, top, h)
	left = _fit(left, right, w)
	right = _fit(right, left, w)
	return Vector4i(left, top, right, bottom)


## 单条边最多占一半，且四条边不能把中间挤没。
func _fit(a: int, other: int, size: int) -> int:
	return clampi(a, 1, maxi(1, (size - 1) / 2))


func _row_full(img: Image, w: int, y: int) -> bool:
	return img.get_pixel(0, y).a > 0.15 and img.get_pixel(w - 1, y).a > 0.15


func _col_full(img: Image, h: int, x: int) -> bool:
	return img.get_pixel(x, 0).a > 0.15 and img.get_pixel(x, h - 1).a > 0.15
