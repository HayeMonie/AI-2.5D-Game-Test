class_name AmmoPresentation
extends RefCounted
## BUG.30R ｜ 弹药在背包 / 后备箱 / tooltip 里的唯一展示口径。
##
## ItemData.ammo / CaliberData 是权威数值来源；这里只把口径与弹种翻译成玩家
## 可读文案、稳定的色形标签和按口径区分的程序化图标。图标不依赖 PNG 导入表，
## 避免三种普通弹继续共用同一张白色弹桶类别图。

const CALIBER_CN := {
	"ar": "5.56×45 AR 步枪口径",
	"br": "7.62×51 L 重型步枪口径",
	"smg": "9×19 S 小口径手枪弹",
	"pst": "9×19 PST 手枪口径",
	"mag": "12.7×99 MAG 反器材口径",
	"snp": "7.62×54R SNP 狙击口径",
	"sht": "12 号霰弹",
	"ak545": "5.45×39 苏系步枪口径",
	"ak762": "7.62×39 苏系步枪口径",
	"arr": "ARR 箭矢",
	"rkt": "火箭弹",
	"gl": "40 mm 榴弹",
	"flame": "燃烧剂",
	"thr": "投掷物",
}

const LEGACY_CALIBER_CN := {
	"AR": "5.56×45 AR 步枪口径",
	"L": "7.62×51 L 重型步枪口径",
	"S": "9×19 S 小口径手枪弹",
	"PST": "9×19 PST 手枪口径",
	"MAG": "12.7×99 MAG 反器材口径",
	"SNP": "7.62×54R SNP 狙击口径",
	"霰弹": "12 号霰弹",
	"5.45": "5.45×39 苏系步枪口径",
	"7.62": "7.62×39 苏系步枪口径",
	"箭": "ARR 箭矢",
	"火箭": "火箭弹",
	"榴弹": "40 mm 榴弹",
	"燃料": "燃烧剂",
	"投掷": "投掷物",
}

const COLORS := {
	"ar": Color(0.96, 0.66, 0.22),
	"br": Color(0.88, 0.45, 0.18),
	"smg": Color(0.38, 0.76, 0.96),
	"pst": Color(0.52, 0.86, 0.72),
	"mag": Color(0.80, 0.52, 0.95),
	"snp": Color(0.94, 0.84, 0.32),
	"sht": Color(0.92, 0.34, 0.27),
	"ak545": Color(0.56, 0.78, 0.38),
	"ak762": Color(0.93, 0.54, 0.24),
	"arr": Color(0.86, 0.76, 0.50),
	"rkt": Color(0.94, 0.47, 0.22),
	"gl": Color(0.92, 0.58, 0.25),
	"flame": Color(0.94, 0.38, 0.18),
	"thr": Color(0.52, 0.62, 0.42),
}

const SHAPES := {
	"ar": "rifle", "br": "rifle", "snp": "rifle",
	"ak545": "rifle", "ak762": "rifle", "arr": "rifle",
	"smg": "pistol", "pst": "pistol",
	"mag": "magnum", "sht": "shell",
	"rkt": "rocket", "gl": "grenade", "flame": "canister", "thr": "grenade",
}

const ItemDefsX := preload("res://games/duckov/scripts/item_defs.gd")
static var _icon_cache: Dictionary = {}


static func is_ammo(item: Variant) -> bool:
	return item != null and item.category == ItemDefsX.Category.BULLET


static func caliber_id(item: Variant) -> String:
	if item == null:
		return ""
	if item.ammo != null and item.ammo.caliber != null:
		return item.ammo.caliber.id.strip_edges().to_lower()
	var id: String = str(item.id).trim_prefix("ammo_")
	for key in CALIBER_CN.keys():
		if id.begins_with(str(key) + "_"):
			return str(key)
	return id


static func caliber_label(item: Variant) -> String:
	var key := caliber_id(item)
	if item != null and item.ammo != null and item.ammo.caliber != null:
		if item.ammo.has_method("caliber_detail_name"):
			var detail := str(item.ammo.call("caliber_detail_name")).strip_edges()
			if detail != "" and detail != "?":
				return detail
	if CALIBER_CN.has(key):
		return str(CALIBER_CN[key])
	if item != null and item.ammo != null:
		var short: String = str(item.ammo.caliber_name()).strip_edges()
		if LEGACY_CALIBER_CN.has(short):
			return str(LEGACY_CALIBER_CN[short])
		if short != "" and short != "?":
			return short
	if item != null:
		return item.icon_text.strip_edges() if item.icon_text.strip_edges() != "" else item.id
	return "弹药"


static func tier_label(item: Variant) -> String:
	if item != null and item.ammo != null:
		return item.ammo.tier_name().strip_edges()
	return ""


## 保留 ItemData 名称，再把口径和弹种补全；三种普通弹不再只显示「普通弹」。
static func display_name(item: Variant) -> String:
	if item == null:
		return ""
	if not is_ammo(item):
		return item.display_name
	var name_: String = str(item.display_name).strip_edges()
	if name_ == "":
		name_ = item.id
	var caliber := caliber_label(item)
	var tier := tier_label(item)
	if tier != "" and not name_.contains(tier):
		name_ += " · %s" % tier
	if caliber != "" and not name_.contains(caliber):
		name_ += " [%s]" % caliber
	return name_


## 面板格子的短标签：即使图标加载失败，也能靠 AR / 12G / 9MM 区分。
static func glyph(item: Variant) -> String:
	match caliber_id(item):
		"ar": return "5.56"
		"br": return "7.62"
		"smg", "pst": return "9MM"
		"mag": return "12.7"
		"snp": return "7.62R"
		"sht": return "12G"
		"ak545": return "5.45"
		"ak762": return "7.62"
		"arr": return "箭"
		"rkt": return "RKT"
		"gl": return "40"
		"flame": return "燃"
		"thr": return "投"
	return "弹" if item == null else item.icon_text.substr(0, 4)


static func short_name(item: Variant) -> String:
	return ("%s %s" % [glyph(item), tier_label(item)]).strip_edges()


static func color(item: Variant) -> Color:
	return COLORS.get(caliber_id(item), Color(0.78, 0.80, 0.84)) as Color


static func shape(item: Variant) -> String:
	return str(SHAPES.get(caliber_id(item), "cartridge"))


static func icon_signature(item: Variant) -> String:
	return "%s|%s|%s|%s" % [caliber_id(item), shape(item), color(item).to_html(false),
		tier_label(item)]


## 生成 32×32 的口径专属图标；同口径不同弹种用顶部一条等级色带区分。
static func icon(item: Variant) -> Texture2D:
	if not is_ammo(item):
		return null
	var sig := icon_signature(item)
	if _icon_cache.has(sig):
		return _icon_cache[sig] as Texture2D
	var px := 32
	var img := Image.create(px, px, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var col := color(item)
	var dark := col.darkened(0.58)
	var edge := col.lightened(0.22)
	var rects := PackedVector2Array()
	match shape(item):
		"shell":
			_fill_rect(img, 7, 8, 18, 19, col)
			_fill_rect(img, 7, 5, 18, 4, dark)
			_fill_rect(img, 11, 15, 10, 7, dark)
			_fill_rect(img, 7, 26, 18, 2, edge)
		"pistol":
			_fill_rect(img, 11, 10, 10, 18, dark)
			_fill_ellipse(img, 16, 9, 5, 5, col)
			_fill_rect(img, 11, 26, 10, 2, edge)
		"magnum":
			_fill_rect(img, 9, 8, 14, 20, dark)
			_fill_rect(img, 11, 3, 10, 7, col)
			_fill_rect(img, 9, 26, 14, 2, edge)
		"rocket":
			_fill_rect(img, 12, 10, 8, 20, dark)
			rects = PackedVector2Array([Vector2(16, 1), Vector2(9, 12), Vector2(23, 12)])
			_fill_polygon(img, rects, col)
		"grenade":
			_fill_ellipse(img, 16, 18, 10, 12, dark)
			_fill_rect(img, 13, 4, 6, 5, col)
			_fill_rect(img, 8, 13, 16, 2, edge)
		"canister":
			_fill_rect(img, 8, 8, 16, 20, dark)
			_fill_rect(img, 11, 3, 10, 5, col)
			_fill_rect(img, 10, 15, 12, 3, edge)
		_:
			_fill_rect(img, 11, 9, 10, 19, dark)
			rects = PackedVector2Array([Vector2(16, 1), Vector2(10, 11), Vector2(22, 11)])
			_fill_polygon(img, rects, col)
			_fill_rect(img, 11, 26, 10, 2, edge)
	# 弹种等级带：普通弹一条，穿甲 / 特殊弹两条，颜色来自 AmmoData。
	if item.ammo != null:
		var tier_col: Color = item.ammo.tier_color() as Color
		_fill_rect(img, 2, 2, 4, 4, tier_col)
		if int(item.ammo.tier) > 1:
			_fill_rect(img, 2, 8, 4, 3, tier_col)
	var tex := ImageTexture.create_from_image(img)
	_icon_cache[sig] = tex
	return tex


static func _fill_rect(img: Image, x: int, y: int, w: int, h: int, col: Color) -> void:
	for yy in range(y, mini(y + h, img.get_height())):
		for xx in range(x, mini(x + w, img.get_width())):
			img.set_pixel(xx, yy, col)


static func _fill_ellipse(img: Image, cx: int, cy: int, rx: int, ry: int, col: Color) -> void:
	for yy in range(cy - ry, cy + ry + 1):
		for xx in range(cx - rx, cx + rx + 1):
			var dx := float(xx - cx) / float(maxi(rx, 1))
			var dy := float(yy - cy) / float(maxi(ry, 1))
			if dx * dx + dy * dy <= 1.0:
				img.set_pixel(clampi(xx, 0, img.get_width() - 1),
					clampi(yy, 0, img.get_height() - 1), col)


static func _fill_polygon(img: Image, points: PackedVector2Array, col: Color) -> void:
	var min_y := int(floorf(points[0].y))
	var max_y := int(ceilf(points[0].y))
	for p in points:
		min_y = mini(min_y, int(floorf(p.y)))
		max_y = maxi(max_y, int(ceilf(p.y)))
	for yy in range(min_y, max_y + 1):
		var xs: Array[float] = []
		for i in points.size():
			var a := points[i]
			var b := points[(i + 1) % points.size()]
			if (a.y <= float(yy) and b.y > float(yy)) \
					or (b.y <= float(yy) and a.y > float(yy)):
				xs.append(a.x + (float(yy) - a.y) * (b.x - a.x) / (b.y - a.y))
		if xs.size() < 2:
			continue
		xs.sort()
		for xx in range(int(ceilf(xs[0])), int(floorf(xs[xs.size() - 1])) + 1):
			img.set_pixel(clampi(xx, 0, img.get_width() - 1),
				clampi(yy, 0, img.get_height() - 1), col)
