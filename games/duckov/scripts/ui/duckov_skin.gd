class_name DuckovSkin
extends RefCounted
## 鸭科夫 UI 皮肤的唯一入口：一份 Theme 资源（art/ui/duckov_ui.tres），
## 七个界面都从这里取，不设成 project.godot 的全局默认主题 —— 免得把
## 编辑器里的调试面板、以后别的界面一起改了。
##
## 除了整份 Theme，还从 Theme 的 "DuckovUI" 类型里暴露几样自绘要用到的东西：
## panel / chip / frame 三种九宫格、on 态按钮底、checkmark，以及主题色。

const THEME: Theme = preload("res://games/duckov/art/ui/duckov_ui.tres")
const AmmoPresentationX := preload("res://games/duckov/scripts/ammo_presentation.gd")

## BUG.32｜三面板零间隙网格的共用常量。可见绘制统一交给
## `scripts/ui/inventory_grid_renderer.gd`；下面保留旧静态 API 给回归对拍，
## 但 `apply()` 不再把可见内容画在会被子 Button 盖住的根 Control 上。
const INVENTORY_GRID_GAP := 1.0
const INVENTORY_CELL_BORDER := 1.0
const INVENTORY_CELL_CORNER := 0.0
const INVENTORY_CELL_ICON_INSET := 3.0
const INVENTORY_CELL_COUNT_MARGIN := 3.0
const INVENTORY_CELL_COUNT_FONT_MIN := 8
const INVENTORY_CELL_COUNT_FONT_MAX := 11

const INVENTORY_EMPTY_BG := Color(0.10, 0.115, 0.135, 0.92)
const INVENTORY_EMPTY_BORDER := Color(0.16, 0.18, 0.21)
const INVENTORY_COVERED_BG := Color(0.13, 0.15, 0.18, 0.94)
const INVENTORY_MERGED_BORDER := Color(0.74, 0.83, 0.94, 0.92)

static var _cursor_done := false


## 把皮肤挂到某个界面根节点上（子节点自动继承）。
static func apply(control: Control) -> void:
	if control != null:
		control.theme = THEME
		# BUG.32：旧版在此连接 control.draw 画整块底色，但 Button 是后绘制的
		# 子节点，会把它盖住。可见层现在由 InventoryGridRenderer 作为后绘制
		# 子节点统一管理，背包 / 后备箱 / 仓库各自 bind。


## 把系统箭头换成素材库里那支（32×32，箭头尖在左上角）。
## 全局只装一次；游戏里鼠标一直是可见的（没有捕获模式），所以常驻不突兀。
static func install_cursor() -> void:
	if _cursor_done:
		return
	var tex := icon(&"cursor")
	if tex == null:
		return
	_cursor_done = true
	Input.set_custom_mouse_cursor(tex, Input.CURSOR_ARROW, Vector2(2.0, 2.0))


## 自绘用的九宫格：panel（面板）/ chip（小胶囊）/ frame（外框）/ on / on_hover。
static func style(name: StringName) -> StyleBox:
	return THEME.get_stylebox(name, &"DuckovUI")


## checkmark / cursor 这类小图。
static func icon(name: StringName) -> Texture2D:
	return THEME.get_icon(name, &"DuckovUI")


## accent / text / text_hover。
static func color(name: StringName) -> Color:
	return THEME.get_color(name, &"DuckovUI")


## 把任意 GridContainer 切成同一套紧凑格距：1 px 细分隔线，横竖一致。
static func configure_inventory_grid(grid: GridContainer) -> void:
	if grid == null:
		return
	grid.add_theme_constant_override("h_separation", int(INVENTORY_GRID_GAP))
	grid.add_theme_constant_override("v_separation", int(INVENTORY_GRID_GAP))


## 从 Inventory 的锚点 / 覆盖关系生成一格的可测视觉状态。
## state 字段：
##   kind      = "empty" | "covered" | "anchor" | "continuation"
##   footprint = Vector2i(占列, 占行)，仅 anchor 有意义
##   merged    = 是否属于多格物品的整块区域
##   bg / border / border_width / corner = 实际底色与描边
##   count_text / count_rect / icon_rect = 右下角数量与图标安全区
##   clip_contents = 图标是否必须裁在格内
static func inventory_cell_state(inv: Inventory, index: int, cell_px: float) -> Dictionary:
	var size := Vector2(maxf(cell_px, 1.0), maxf(cell_px, 1.0))
	var out := {
		"kind": "empty", "footprint": Vector2i(1, 1), "merged": false,
		"bg": INVENTORY_EMPTY_BG, "border": INVENTORY_EMPTY_BORDER,
		"border_width": 1.0, "corner": 2.0,
		"edge_left": true, "edge_right": true,
		"edge_top": true, "edge_bottom": true,
		"text": "",
		"count_text": "", "count_rect": Rect2(),
		"icon_rect": Rect2(Vector2.ZERO, size),
		"clip_contents": true,
	}
	if inv == null or index < 0 or index >= inv.cells.size():
		return out
	var stack := inv.get_stack(index)
	var anchor := inv.anchor_of(index)
	if stack == null or stack.is_empty() or stack.data == null:
		if anchor >= 0 and anchor != index:
			var owner_stack := inv.get_stack(anchor)
			if owner_stack != null and owner_stack.data != null:
				var fp := inv.footprint_size(anchor)
				out["kind"] = "continuation"
				out["footprint"] = fp
				out["merged"] = fp.x > 1 or fp.y > 1
				out["bg"] = _merged_color(owner_stack.data.category_color())
				out["border"] = INVENTORY_MERGED_BORDER
				_set_merged_edges(out, inv, index, anchor, fp)
				out["icon_rect"] = _safe_icon_rect(size, false, "")
		elif not inv.is_empty_cell(index):
			out["kind"] = "covered"
			out["bg"] = INVENTORY_COVERED_BG
			out["border"] = INVENTORY_EMPTY_BORDER
		return out

	var data := stack.data
	var footprint := inv.footprint_size(index)
	var merged := footprint.x > 1 or footprint.y > 1
	var count_text := ""
	if stack.count > 1:
		count_text = "%d" % stack.count
	if inv.is_locked(index):
		count_text = "%s\n[锁]" % count_text if count_text != "" else "[锁]"
	out["kind"] = "anchor"
	out["footprint"] = footprint
	out["merged"] = merged
	out["bg"] = _merged_color(data.category_color()) if merged else data.category_color()
	out["border"] = INVENTORY_MERGED_BORDER if merged else data.quality_color()
	out["border_width"] = INVENTORY_CELL_BORDER
	out["corner"] = INVENTORY_CELL_CORNER
	if merged:
		_set_merged_edges(out, inv, index, index, footprint)
	var head := AmmoPresentationX.glyph(data) if AmmoPresentationX.is_ammo(data) else data.icon_text
	if head == "":
		head = data.display_name.substr(0, mini(2, data.display_name.length()))
	out["text"] = head
	out["count_text"] = count_text
	out["count_rect"] = count_rect(size, count_text)
	out["icon_rect"] = _safe_icon_rect(size, true, count_text)
	return out


## 数量角标的右下角矩形：四边留白，永远缩在边框以内。
## 返回值同时是测试与绘制的唯一坐标来源；留白 = INVENTORY_CELL_COUNT_MARGIN。
static func count_rect(cell_size: Vector2, text: String) -> Rect2:
	if text == "":
		return Rect2()
	var font := THEME.default_font
	var font_size := count_font_size(cell_size.x, text)
	var size := Vector2(maxf(cell_size.x * 0.40, 12.0), float(font_size) + 2.0)
	if font != null:
		var measured := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
		size.x = minf(cell_size.x - INVENTORY_CELL_COUNT_MARGIN * 2.0 - INVENTORY_CELL_BORDER * 2.0,
			measured.x + 2.0)
		size.y = minf(cell_size.y - INVENTORY_CELL_COUNT_MARGIN * 2.0 - INVENTORY_CELL_BORDER * 2.0,
			maxf(measured.y, float(font_size) + 2.0))
	size.x = maxf(size.x, minf(cell_size.x * 0.40, 12.0))
	size.y = maxf(size.y, float(font_size) + 2.0)
	var pos := Vector2(cell_size.x - size.x - INVENTORY_CELL_COUNT_MARGIN - INVENTORY_CELL_BORDER,
		cell_size.y - size.y - INVENTORY_CELL_COUNT_MARGIN - INVENTORY_CELL_BORDER)
	return Rect2(pos, size)


static func count_font_size(cell_px: float, text := "") -> int:
	var size := int(clampf(cell_px * 0.28, float(INVENTORY_CELL_COUNT_FONT_MIN),
		float(INVENTORY_CELL_COUNT_FONT_MAX)))
	var font := THEME.default_font
	if text != "" and font != null:
		var room := maxf(cell_px - 2.0 * (INVENTORY_CELL_COUNT_MARGIN + INVENTORY_CELL_BORDER), 6.0)
		while size > 6 and font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x > room - 2.0:
			size -= 1
	return size


## 图标安全区：紧贴格内，并在有数量文字时从底部让开，避免压住角标 / 边框。
static func _safe_icon_rect(cell_size: Vector2, has_icon: bool, count_text: String) -> Rect2:
	if not has_icon:
		return Rect2(Vector2.ZERO, cell_size)
	# 图标按安全区等比缩放，底部给数量留出一条；不会裁掉图标，也不会顶到边框。
	var inset := INVENTORY_CELL_ICON_INSET + INVENTORY_CELL_BORDER
	var bottom := inset
	if count_text != "":
		var cr := count_rect(cell_size, count_text)
		bottom = maxf(bottom, cell_size.y - cr.position.y + 1.0)
	var left := inset
	var top := inset
	var w := maxf(cell_size.x - left - inset, 2.0)
	var h := maxf(cell_size.y - top - bottom, 2.0)
	return Rect2(Vector2(left, top), Vector2(w, h))


static func _merged_color(base: Color) -> Color:
	return Color(base.r * 0.72 + 0.06, base.g * 0.72 + 0.075,
		base.b * 0.72 + 0.09, maxf(base.a, 0.88))


## 内部格子不画边，只给整块的四条外边设边宽；按钮自己就能拼出合并描边。
static func _set_merged_edges(out: Dictionary, inv: Inventory, index: int,
		anchor: int, fp: Vector2i) -> void:
	var cols := maxi(inv.columns, 1)
	var ap := Vector2i(anchor % cols, int(anchor / cols))
	var p := Vector2i(index % cols, int(index / cols))
	var dx := p.x - ap.x
	var dy := p.y - ap.y
	out["edge_left"] = dx == 0
	out["edge_right"] = dx == fp.x - 1
	out["edge_top"] = dy == 0
	out["edge_bottom"] = dy == fp.y - 1
	out["border_width"] = INVENTORY_CELL_BORDER
	out["corner"] = INVENTORY_CELL_CORNER


## 画一格的静态外观。state 由 `inventory_cell_state()` 生成；
## 多格物品的整块描边由 `inventory_footprint_state()` + `draw_inventory_footprint()`
## 补，覆盖格自己的边框宽度是 0，视觉上不会把整块切断。
static func draw_inventory_cell(button: Button, state: Dictionary) -> void:
	if button == null:
		return
	var sb := StyleBoxFlat.new()
	sb.bg_color = state.get("bg", INVENTORY_EMPTY_BG) as Color
	sb.border_color = state.get("border", INVENTORY_EMPTY_BORDER) as Color
	var width := int(roundf(maxf(float(state.get("border_width", 1.0)), 0.0)))
	var corner := int(roundf(maxf(float(state.get("corner", 2.0)), 0.0)))
	var left := bool(state.get("edge_left", true))
	var right := bool(state.get("edge_right", true))
	var top := bool(state.get("edge_top", true))
	var bottom := bool(state.get("edge_bottom", true))
	sb.border_width_left = width if left else 0
	sb.border_width_right = width if right else 0
	sb.border_width_top = width if top else 0
	sb.border_width_bottom = width if bottom else 0
	sb.corner_radius_top_left = corner if left and top else 0
	sb.corner_radius_top_right = corner if right and top else 0
	sb.corner_radius_bottom_left = corner if left and bottom else 0
	sb.corner_radius_bottom_right = corner if right and bottom else 0
	sb.set_content_margin_all(0.0)
	for style in ["normal", "hover", "pressed", "focus", "disabled"]:
		button.add_theme_stylebox_override(style, sb)
	button.clip_contents = bool(state.get("clip_contents", true))
	button.text = ""
	var count_text := str(state.get("count_text", ""))
	var count_box := state.get("count_rect", Rect2()) as Rect2
	var cell_px := maxf(button.size.x, count_box.end.x + INVENTORY_CELL_COUNT_MARGIN)
	var font_size := count_font_size(cell_px, count_text)
	for child in button.get_children():
		if child is Label:
			button.remove_child(child)
			child.queue_free()
	if count_text != "":
		var lab := Label.new()
		lab.name = "__duckov_count"
		lab.text = count_text
		lab.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		lab.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
		lab.mouse_filter = Control.MOUSE_FILTER_IGNORE
		lab.clip_text = true
		var chip := StyleBoxFlat.new()
		chip.bg_color = Color(0.02, 0.025, 0.035, 0.72)
		chip.set_corner_radius_all(2)
		chip.set_content_margin_all(1.0)
		lab.add_theme_stylebox_override("normal", chip)
		lab.add_theme_font_size_override("font_size", font_size)
		lab.add_theme_color_override("font_color", Color(0.97, 0.97, 0.97))
		lab.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.9))
		lab.add_theme_constant_override("shadow_offset_y", 1)
		lab.set_anchors_preset(Control.PRESET_TOP_LEFT)
		lab.offset_left = count_box.position.x
		lab.offset_top = count_box.position.y
		lab.offset_right = count_box.end.x
		lab.offset_bottom = count_box.end.y
		button.add_child(lab)
	var icon_rect := state.get("icon_rect", Rect2(Vector2.ZERO, button.size)) as Rect2
	var has_icon := false
	for child in button.get_children():
		var icon := child as TextureRect
		if icon == null:
			continue
		has_icon = true
		icon.set_anchors_preset(Control.PRESET_TOP_LEFT)
		icon.offset_left = icon_rect.position.x
		icon.offset_top = icon_rect.position.y
		icon.offset_right = icon_rect.end.x
		icon.offset_bottom = icon_rect.end.y
	if not has_icon and str(state.get("text", "")) != "":
		button.text = str(state.get("text", ""))


## 多格占位在网格里的整块状态：rect 是相对根 Control 的合并矩形。
## 返回空字典 = 这格没有跨格占位；测试可直接断言 merged / footprint / rect。
static func inventory_footprint_state(inv: Inventory, buttons: Array, root: Control,
		index: int, cell_px: float) -> Dictionary:
	if inv == null or root == null or index < 0 or index >= buttons.size() \
			or index >= inv.cells.size():
		return {}
	var stack := inv.get_stack(index)
	if stack == null or stack.is_empty() or stack.data == null:
		return {}
	var fp := inv.footprint_size(index)
	if fp.x <= 1 and fp.y <= 1:
		return {}
	var p := Vector2i(index % maxi(inv.columns, 1), int(index / maxi(inv.columns, 1)))
	var last := (p.y + fp.y - 1) * inv.columns + (p.x + fp.x - 1)
	if p.x + fp.x > inv.columns or last >= buttons.size():
		return {}
	var b0 := buttons[index] as Button
	var b1 := buttons[last] as Button
	if b0 == null or b1 == null:
		return {}
	var r0 := b0.get_global_rect()
	var r1 := b1.get_global_rect()
	var origin := root.get_global_rect().position
	return {
		"merged": true, "footprint": fp,
		"rect": Rect2(r0.position - origin, (r1.position + r1.size) - r0.position),
		"bg": _merged_color(stack.data.category_color()),
		"border": INVENTORY_MERGED_BORDER,
		"border_width": INVENTORY_CELL_BORDER,
		"gap": INVENTORY_GRID_GAP, "cell_px": cell_px,
		"cells": [index, last],
	}


## 在根 Control 的 CanvasItem 上画整块底色 + 外描边；缝隙被底色覆盖，
## 形成 1×3 / 2×2 的一整块视觉。root 通常就是背包 / 后备箱 / 仓库面板。
static func draw_inventory_footprint(root: Control, state: Dictionary) -> void:
	if root == null or state.is_empty() or not bool(state.get("merged", false)):
		return
	var rect := state.get("rect", Rect2()) as Rect2
	if rect.size.x <= 0.0 or rect.size.y <= 0.0:
		return
	root.draw_rect(rect, state.get("bg", INVENTORY_COVERED_BG) as Color)
	root.draw_rect(rect, state.get("border", INVENTORY_MERGED_BORDER) as Color, false,
		float(state.get("border_width", INVENTORY_CELL_BORDER)))


## 现有 InventoryPanel 的统一接线：三个网格都收紧，逐格刷共享状态，
## 再补多格整块底色 / 外描边。按钮带签名，重建 / 改数量才重设样式。
static func _sync_inventory_panel(control: Control) -> void:
	if control == null or not is_instance_valid(control):
		return
	var grids := [
		control.get("_grid"), control.get("_right_grid"), control.get("_rig_grid")]
	for node in grids:
		var grid := node as GridContainer
		if grid != null and not grid.has_meta(&"duckov_grid_gap_v2"):
			configure_inventory_grid(grid)
			grid.set_meta(&"duckov_grid_gap_v2", true)
	var comp := control.get("_comp") as InventoryComponent
	if comp == null:
		return
	var cell_px := float(control.call("_cell_px"))
	_sync_cell_group(control, comp.backpack, control.get("_cell_buttons") as Array, cell_px)
	var rig := control.call("_rig_inv") as Inventory
	_sync_cell_group(control, rig, control.get("_rig_buttons") as Array, cell_px)
	if control.get("_search") == null:
		var right := control.call("_right_inv") as Inventory
		_sync_cell_group(control, right, control.get("_right_buttons") as Array, cell_px)
	_draw_group_footprints(control, comp.backpack, control.get("_cell_buttons") as Array, cell_px)
	_draw_group_footprints(control, rig, control.get("_rig_buttons") as Array, cell_px)
	if control.get("_search") == null:
		var right2 := control.call("_right_inv") as Inventory
		_draw_group_footprints(control, right2, control.get("_right_buttons") as Array, cell_px)


static func _sync_cell_group(control: Control, inv: Inventory, buttons: Array,
		cell_px: float) -> void:
	if inv == null or buttons == null or buttons.size() != inv.cells.size():
		return
	for i in buttons.size():
		var b := buttons[i] as Button
		if b == null or not is_instance_valid(b):
			continue
		var px := b.size.x if b.size.x > 1.0 else cell_px
		var state := inventory_cell_state(inv, i, px)
		var stack := inv.get_stack(i)
		var item_id := ""
		if stack != null and stack.data != null:
			item_id = str(stack.data.id)
		var sig := "%s|%s|%d|%s|%s|%s|%s|%s|%s|%.1f" % [
			str(state.get("kind", "")), item_id,
			int(stack.count) if stack != null else -1,
			str(state.get("count_text", "")),
			str(state.get("footprint", Vector2i(1, 1))),
			str(state.get("edge_left", true)), str(state.get("edge_right", true)),
			str(state.get("edge_top", true)), str(state.get("edge_bottom", true)), px]
		var old_sig := ""
		if b.has_meta(&"duckov_cell_sig"):
			old_sig = str(b.get_meta(&"duckov_cell_sig"))
		if old_sig == sig:
			continue
		draw_inventory_cell(b, state)
		b.set_meta(&"duckov_cell_sig", sig)
		b.queue_redraw()


static func _draw_group_footprints(control: Control, inv: Inventory, buttons: Array,
		cell_px: float) -> void:
	if inv == null or buttons == null:
		return
	for i in inv.cells.size():
		var state := inventory_footprint_state(inv, buttons, control, i, cell_px)
		draw_inventory_footprint(control, state)
