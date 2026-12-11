#!/usr/bin/env godot --headless --script
extends SceneTree
## 把素材库（GodotAssetPreview/duckov）里的 Unity 九宫格控件图放大 3 倍后烤进
## 本项目的 art/ui/controls/，再复制一款中文字体到 art/ui/fonts/。
##
## 用法（在 warducks 根目录）：
##   godot --headless --path . --script res://games/duckov/tools/ui/bake_ui_skin.gd [--dry]
##
## 素材库是只读来源：这里只读 + 另存，绝不改动它。

const SRC_ROOT := "D:/GodotProject/GodotAssetPreview/duckov"
const OUT_CONTROLS := "res://games/duckov/art/ui/controls"
const OUT_FONTS := "res://games/duckov/art/ui/fonts"
const SCALE := 3

## Unity 这套控件图是「灰度 + alpha」的蒙版：RGB 只是明暗（中心接近纯黑），
## alpha 才是覆盖范围。直接拿去用会得到一块灰黑玻璃，而且 modulate 乘上去
## 也还是黑的（0 乘任何颜色都是 0）。所以这里把灰度重映射成一条暖色渐变：
## 灰度 0 -> TINT_SHADOW，灰度 255 -> TINT_HIGH，明暗结构（顶亮底暗的斜面）
## 原样保留，只是换了个色系。
##
## 更要紧的一点：这套图原本是"在 Unity 浅灰底上压暗"画出来的（边缘 alpha 高、
## 颜色却接近纯黑），直接铺到本作深色底上会整个隐形。所以这里重新解释这两个
## 通道 —— alpha 当形状与覆盖度，灰度当状态明暗（normal / hover / pressed 之间
## 的差别全在灰度里），颜色则重映射到暖色系的"填充 -> 高光"渐变。
const TINT_FILL := Color8(58, 46, 30)
const TINT_HIGH := Color8(232, 217, 180)

## 面板 / 文本域 / 滚动条这些"容器"原来的 alpha 只有 0.4 左右，压不住 3D 背景，
## 单独提高一档不透明度；按钮本来就是半透明叠在面板上的，保持原样。
const ALPHA_GAIN := {
	"panel": 1.5,
	"textfield": 1.3, "textfield_focus": 1.3, "textfield_hover": 1.3,
	"hslider": 1.4, "vslider": 1.4, "hscroll": 1.4, "vscroll": 1.4,
	"window": 1.15, "window_on": 1.15,
}

## 目标名 -> 素材库里的相对路径（Unity 默认皮肤那套 12x12 / 17x27 小图）
const CONTROLS := {
	"panel": "textures/box @11001.png",
	"button": "textures/button @11006.png",
	"button_hover": "textures/button hover @11003.png",
	"button_pressed": "textures/button active @11002.png",
	"button_on": "textures/button on @11005.png",
	"button_on_hover": "textures/button on hover @11004.png",
	"toggle": "textures/toggle @11018.png",
	"toggle_hover": "textures/toggle hover @11014.png",
	"toggle_pressed": "textures/toggle active @11013.png",
	"toggle_on": "textures/toggle on @11016.png",
	"toggle_on_hover": "textures/toggle on hover @11015.png",
	"toggle_on_pressed": "textures/toggle on active @11017.png",
	"window": "textures/window @11023.png",
	"window_on": "textures/window on @11022.png",
	"hscroll": "textures/horizontal scrollbar @11008.png",
	"hscroll_thumb": "textures/horizontal scrollbar thumb @11007.png",
	"vscroll": "textures/vertical scrollbar @11020.png",
	"vscroll_thumb": "textures/vertical scrollbar thumb @11019.png",
	"hslider": "textures/horizontalslider @11009.png",
	"vslider": "textures/verticalslider @11021.png",
	"slider_thumb": "textures/slider thumb @11011.png",
	"slider_thumb_hover": "textures/slidert humb hover @11012.png",
	"slider_thumb_pressed": "textures/slider thumb active @11010.png",
	"textfield": "textures/textfield @11024.png",
	"textfield_focus": "textures/textfield on @11025.png",
	"textfield_hover": "textures/textfield hover @11026.png",
}

## 通用小块：图标底板、对勾、光标
const MISC := {
	"checkmark": "textures/UICheckMark @2858.png",
	"block": "textures/UISprite @100.png",
	"block_round": "textures/Rect16 @107.png",
	"frame_rect": "textures/Frame_Basic_Rectangle @2346.png",
	"mask": "textures/UIMask @102.png",
}

## 光标与字体用原尺寸 / 原文件，不做插值缩放
const CURSOR := "textures/cursor @1362.png"
const FONT := "fonts/ResourceHanRoundedCN-Medium @95.ttf"


func _init() -> void:
	var dry := OS.get_cmdline_args().has("--dry") or OS.get_cmdline_user_args().has("--dry")
	var ok := 0
	var failed := 0

	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_CONTROLS))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_FONTS))

	for key in CONTROLS:
		if _bake(CONTROLS[key], OUT_CONTROLS.path_join(key + ".png"), dry):
			ok += 1
		else:
			failed += 1
	for key in MISC:
		if _bake(MISC[key], OUT_CONTROLS.path_join(key + ".png"), dry, 1):
			ok += 1
		else:
			failed += 1

	if _copy(CURSOR, OUT_CONTROLS.path_join("cursor.png"), dry):
		ok += 1
	else:
		failed += 1
	if _copy(FONT, OUT_FONTS.path_join("duckov_ui.ttf"), dry):
		ok += 1
	else:
		failed += 1

	print("[bake_ui_skin] ok=%d failed=%d dry=%s" % [ok, failed, str(dry)])
	quit()


## 读素材库 -> 放大 3 倍（平滑）-> 存进 art/ui
func _bake(rel: String, out_res: String, dry: bool, scale: int = SCALE) -> bool:
	var src := SRC_ROOT.path_join(rel)
	if not FileAccess.file_exists(src):
		push_warning("[bake_ui_skin] 素材缺失: %s" % src)
		return false
	var img := Image.new()
	if img.load(src) != OK:
		push_warning("[bake_ui_skin] 读不出图片: %s" % src)
		return false
	img.convert(Image.FORMAT_RGBA8)
	if scale != 1:
		img.resize(img.get_width() * scale, img.get_height() * scale, Image.INTERPOLATE_CUBIC)
	var key := out_res.get_file().get_basename()
	var gain := float(ALPHA_GAIN.get(key, 1.0))
	_tint(img, gain)
	if dry:
		print("[bake_ui_skin] dry %s -> %s (%dx%d)" % [rel, out_res, img.get_width(), img.get_height()])
		return true
	var err := img.save_png(ProjectSettings.globalize_path(out_res))
	if err != OK:
		push_warning("[bake_ui_skin] 写盘失败: %s" % out_res)
		return false
	print("[bake_ui_skin] %s -> %s (%dx%d)" % [rel, out_res, img.get_width(), img.get_height()])
	return true


## 灰度蒙版 -> 暖色。透明像素的 RGB 也写成填充色，免得缩放后边缘拉出一圈黑边。
func _tint(img: Image, gain: float) -> void:
	var w := img.get_width()
	var h := img.get_height()
	for y in h:
		for x in w:
			var c := img.get_pixel(x, y)
			var g := maxf(c.r, maxf(c.g, c.b))
			var tinted := TINT_FILL.lerp(TINT_HIGH, clampf(g, 0.0, 1.0))
			c.r = tinted.r
			c.g = tinted.g
			c.b = tinted.b
			c.a = clampf(c.a * gain, 0.0, 1.0)
			img.set_pixel(x, y, c)


func _copy(rel: String, out_res: String, dry: bool) -> bool:
	var src := SRC_ROOT.path_join(rel)
	if not FileAccess.file_exists(src):
		push_warning("[bake_ui_skin] 素材缺失: %s" % src)
		return false
	if dry:
		print("[bake_ui_skin] dry %s -> %s" % [src, out_res])
		return true
	var err := DirAccess.copy_absolute(src, ProjectSettings.globalize_path(out_res))
	if err != OK:
		push_warning("[bake_ui_skin] 复制失败: %s" % src)
		return false
	print("[bake_ui_skin] %s -> %s" % [rel, out_res])
	return true
