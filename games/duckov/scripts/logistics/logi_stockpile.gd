class_name LogiStockpile
extends Node3D
## 仓库（第 3 环）：**阵营公共库存**。
##
## 安全区总库（safe=true）和前线据点库用同一个脚本，只是容量差一个 `safe_mult`。
## 规则（设计决定，不是偷懒）：
##   · 所有人**可存可取**，没有归属、没有私人格；
##   · 单笔有上限（`stockpile.per_tx_max`），防止一个人一趟搬空；
##   · 全程记日志（谁、什么时候、存取多少），GM 面板可查；
##   · **禁止玩家之间直接交易**（经济文档 §4.4）—— 要给别人东西就存进公共库，
##     让他自己去取。这条同时把"线下交易 / 代练"这条缝堵上。
##
## 库里的数量记在 `LogiService`，这里只做"背包 <-> 库"的搬运和外观。

## 站着能操作它的距离
const REACH := 5.0
const LogiVisual := preload("res://games/duckov/scripts/logistics/logi_visual_catalog.gd")

@export var site_id := ""
## true = 安全区总库（更大）
@export var safe := false

var _body: Node3D = null
var _svc: LogiService = null


func _ready() -> void:
	_svc = LogiService.of(get_tree())
	if _svc != null:
		_svc.register_site(site_id, LogiService.ROLE_PILE, {"safe": safe})
	add_to_group("logi_site")
	add_to_group("map_marker")
	_build_mesh()


func reach() -> float:
	return REACH


# ---------------------------------------------------------------- 存取

## 把背包里的东西存进公共库。返回实际存进去的个数。
## 三道夹（单笔上限 / 库容 / 手里有没有）统一在 `LogiHaul.store` 里。
func submit_from(player: Node, kind: String, amount: int) -> int:
	return LogiHaul.store(_svc, site_id, LogiItems.pack_of(player), kind, amount,
		_who(player))


## 从公共库取到背包。返回实际拿到手的个数（背包塞不下就少拿）。
## 还要过徒步上限：一趟搬多少是第 4 环的规则，见 `LogiHaul.fetch`。
func withdraw_to(player: Node, kind: String, amount: int) -> int:
	return LogiHaul.fetch(_svc, site_id, LogiItems.pack_of(player), kind, amount,
		_who(player))


func stock_of(kind: String) -> float:
	return 0.0 if _svc == null else _svc.stock_of(site_id, kind)


func capacity_of(kind: String) -> float:
	return 0.0 if _svc == null else _svc.capacity_of(site_id, kind)


func label() -> String:
	if _svc == null:
		return site_id
	var parts := PackedStringArray()
	for k in LogiDefs.KINDS:
		var v := stock_of(k)
		if v > 0.0:
			parts.append("%s%.0f" % [LogiDefs.kind_name(k), v])
	return "%s %s：%s" % [site_id, "总库" if safe else "前线库",
		" ".join(parts) if not parts.is_empty() else "空"]


func logi_prompt() -> String:
	return "按 E 打开 %s" % ("安全区总库" if safe else "前线库")


## 这个库的存取流水（新的在前）
func log_lines(n := 20) -> Array[Dictionary]:
	return [] if _svc == null else _svc.log_lines(n)


# ---------------------------------------------------------------- 内部

func _who(player: Node) -> String:
	return "" if player == null else str(player.name)


## 一排货架 + 一只箱子。安全区总库刷成蓝灰，前线库是土黄。
func _build_mesh() -> void:
	_body = Node3D.new()
	_body.name = "Body"
	add_child(_body)
	if LogiVisual.attach(_body, "depot", "safe" if safe else "front"):
		return
	var frame := _mat(Color(0.26, 0.30, 0.36) if safe else Color(0.42, 0.38, 0.24))
	var crate := _mat(Color(0.36, 0.44, 0.52) if safe else Color(0.55, 0.48, 0.28))
	var dark := _mat(Color(0.20, 0.20, 0.21))
	_body.add_child(_box(Vector3(4.4, 0.24, 3.6), dark, Vector3(0.0, 0.12, 0.0)))
	# 三层货架
	for i in 3:
		var y := 0.9 + float(i) * 1.0
		_body.add_child(_box(Vector3(4.0, 0.14, 3.0), frame, Vector3(0.0, y, 0.0)))
		_body.add_child(_box(Vector3(1.1, 0.8, 1.1), crate, Vector3(-1.2, y + 0.47, 0.0)))
		_body.add_child(_box(Vector3(1.1, 0.8, 1.1), crate, Vector3(0.2, y + 0.47, 0.6)))
	# 立柱
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			_body.add_child(_box(Vector3(0.18, 3.4, 0.18), frame,
				Vector3(sx * 1.9, 1.7, sz * 1.4)))


func _mat(color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.88
	m.metallic = 0.25
	return m


func _box(size: Vector3, mat: StandardMaterial3D, pos: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mi.mesh = box
	mi.material_override = mat
	mi.position = pos
	return mi
