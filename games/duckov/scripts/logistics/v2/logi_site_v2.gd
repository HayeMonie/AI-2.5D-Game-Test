class_name LogiSiteV2
extends Node3D
## 后勤 v2 的站点实体（六个角色共用一个脚本）。
##
## 和 v1 一样分两半：**数量在账本里**（`LogiServiceV2`），这里只管读条、
## 贴地几何、提示文案。三个设施面板属 L-43（LOG.8），本轮只做到"看得见、
## 走得到、按 E 能挖"，下单走 GM 面板 / 自检 API。
##
## 角色决定外观与交互：
##   field    料堆 + 牌子，站着读条采集（要工具的没工具会被拒并提示）
##   refinery 烟囱 + 罐体
##   factory  厂房 + 装箱台
##   depot    货架 + 箱子（安全区蓝灰 / 缓存区土黄）
##   base     掩体 + 旗杆，显示兵员补给与按次复活状态
##   trader   棚子

const REACH := 5.0
const LogiVisual := preload("res://games/duckov/scripts/logistics/logi_visual_catalog.gd")

@export var site_id := ""

var _svc: LogiServiceV2 = null
var _body: Node3D = null
var _actor: Node = null
var _timer := 0.0
var _spent := false
var _last_reason := ""


func _ready() -> void:
	_svc = LogiServiceV2.of(get_tree())
	add_to_group("logi_v2_site")
	add_to_group("map_marker")
	_build_mesh()


func reach() -> float:
	return REACH


func role() -> String:
	return "" if _svc == null else _svc.role_of(site_id)


func kind() -> String:
	return "" if _svc == null else _svc.field_kind(site_id)


func _process(delta: float) -> void:
	_refresh_spent()
	if _actor == null:
		return
	if not is_instance_valid(_actor) or _far():
		stop()
		return
	_timer += delta
	if _timer < LogiMats.node_time(kind(), _tool_of(_actor)):
		return
	_timer = 0.0
	_finish()


# ---------------------------------------------------------------- 采集交互

## 开始读条。没工具 / 采空 / 背包塞不下 / 已经在读 都会失败。
func start(player: Node) -> bool:
	if _svc == null or player == null:
		return false
	if role() != LogiSitesV2.ROLE_FIELD:
		return false
	if _actor != null and is_instance_valid(_actor):
		return false
	var pack := LogiItemsV2.pack_of(player)
	_last_reason = _svc.harvest_block_reason(site_id, pack)
	if _last_reason != "":
		return false
	if _svc.remaining(site_id) <= 0.0:
		return false
	if LogiItemsV2.room_for(pack, kind()) <= 0:
		return false
	_actor = player
	_timer = 0.0
	return true


func stop() -> void:
	_actor = null
	_timer = 0.0


func harvesting(who: Node) -> bool:
	return _actor != null and _actor == who


func progress() -> float:
	if _actor == null:
		return 0.0
	return clampf(_timer / maxf(LogiMats.node_time(kind(), _tool_of(_actor)), 0.001), 0.0, 1.0)


## 无帧循环 / 自检用：直接挖一次，返回进背包的个数
func harvest_once(player: Node) -> int:
	if _svc == null or player == null:
		return 0
	var pack := LogiItemsV2.pack_of(player)
	_last_reason = _svc.harvest_block_reason(site_id, pack)
	if _last_reason != "":
		return 0
	var tool := _tool_of(player)
	var got := _svc.harvest_units(site_id, LogiItemsV2.room_for(pack, kind()), tool, str(player.name))
	if got <= 0:
		return 0
	return got - LogiItemsV2.add_to(pack, kind(), got)


func _tool_of(player: Node) -> String:
	return LogiItemsV2.has_tool(LogiItemsV2.pack_of(player), kind())


func _finish() -> void:
	var n := harvest_once(_actor)
	if n <= 0:
		stop()
		return
	if LogiItemsV2.room_for(LogiItemsV2.pack_of(_actor), kind()) <= 0:
		stop()


func _far() -> bool:
	return global_position.distance_to(_actor.global_position) > REACH


# ---------------------------------------------------------------- 读数 / 提示

func depleted() -> bool:
	return _svc != null and _svc.remaining(site_id) <= 0.0


func label() -> String:
	if _svc == null:
		return site_id
	match role():
		LogiSitesV2.ROLE_FIELD:
			return "%s %s %.0f/%.0f" % [site_id, LogiMats.kind_name(kind()),
				_svc.remaining(site_id), _svc.field_capacity(site_id)]
		LogiSitesV2.ROLE_BASE:
			return "%s %s · 兵员补给 %.0f" % [site_id,
				"安全区免费" if _svc.zone_of(site_id) == LogiSitesV2.ZONE_SAFE
					else _svc.tier_name(_svc.base_tier(site_id)),
				_svc.stock_of(site_id, "shirt")]
	return site_id


func logi_prompt() -> String:
	if _svc == null:
		return ""
	match role():
		LogiSitesV2.ROLE_FIELD:
			if _last_reason != "":
				return _last_reason
			var kn := LogiMats.kind_name(kind())
			if depleted():
				var cd := _svc.field_cooldown_left(site_id)
				if cd > 0.0:
					return "%s 已采空 · 回料还要 %.0f 秒" % [kn, cd]
				return "%s 已采空 · 正在回料" % kn
			var tool := LogiMats.tool_of(kind())
			if tool != "":
				return "按 E 采集 %s（需要%s · %.0f/%.0f）" % [
					kn, LogiMats.tool_name(tool), _svc.remaining(site_id), _svc.field_capacity(site_id)]
			return "按 E 采集 %s（%.0f/%.0f）" % [
				kn, _svc.remaining(site_id), _svc.field_capacity(site_id)]
		LogiSitesV2.ROLE_BASE:
			var team := FactionDefs.display_name(FactionDefs.faction_of(_actor))
			if team == "无阵营":
				team = FactionDefs.display_name(FactionDefs.ALLY)
			return "按 E 打开前线基地 · %s每次复活消耗 %.0f 份兵员补给（剩余 %.0f）· 不随时间消耗" % [
				team, LogiMats.respawn_cost(), _svc.stock_of(site_id, "shirt")]
		LogiSitesV2.ROLE_REFINERY:
			return "按 E 打开精炼厂（%.0fs 一批，多出口可选）" % 25.0
		LogiSitesV2.ROLE_FACTORY:
			return "按 E 打开兵工厂（出厂即箱，5 单位/箱）"
		LogiSitesV2.ROLE_DEPOT:
			return "按 E 打开仓库（按类别分账存取）"
	# trader 只是给 v1 商人 / 回收口摆的棚子（不进 v2 账本，E 归 `LogiTrader`）
	return "回收口 %s" % site_id


# ---------------------------------------------------------------- 外观（全是代码拼的）

func _build_mesh() -> void:
	_body = Node3D.new()
	_body.name = "Body"
	add_child(_body)
	var role_name := "" if _svc == null else _svc.role_of(site_id)
	var zone_name := "" if _svc == null else _svc.zone_of(site_id)
	var kind_name := "" if _svc == null else _svc.field_kind(site_id)
	if role_name != "" and LogiVisual.attach(_body, role_name, zone_name, kind_name):
		return
	match role_name:
		LogiSitesV2.ROLE_FIELD:
			_build_field()
		LogiSitesV2.ROLE_REFINERY:
			_build_refinery()
		LogiSitesV2.ROLE_FACTORY:
			_build_factory()
		LogiSitesV2.ROLE_DEPOT:
			_build_depot()
		LogiSitesV2.ROLE_BASE:
			_build_base()
		_:
			_build_trader()


func _refresh_spent() -> void:
	var now := depleted()
	if now == _spent or _body == null:
		return
	_spent = now
	_body.scale = Vector3(1.0, 0.25, 1.0) if now else Vector3.ONE


func _build_field() -> void:
	var k := "" if _svc == null else _svc.field_kind(site_id)
	var ore := Color(0.52, 0.34, 0.18)
	match k:
		"coal":
			ore = Color(0.18, 0.18, 0.20)
		"ore":
			ore = Color(0.40, 0.41, 0.45)
		"cell":
			ore = Color(0.30, 0.55, 0.62)
	var frame := Color(0.25, 0.26, 0.28)
	_body.add_child(_box(Vector3(3.4, 0.22, 3.4), _mat(frame), Vector3.ZERO))
	_body.add_child(_box(Vector3(1.5, 0.9, 1.4), _mat(ore), Vector3(-0.6, 0.66, 0.3)))
	_body.add_child(_box(Vector3(1.2, 1.25, 1.2), _mat(ore), Vector3(0.7, 0.84, -0.4)))
	_body.add_child(_box(Vector3(0.9, 0.65, 0.9), _mat(ore), Vector3(0.2, 0.55, 0.9)))
	_body.add_child(_box(Vector3(0.16, 2.0, 0.16), _mat(frame), Vector3(1.3, 1.2, 1.0)))
	_body.add_child(_box(Vector3(1.1, 0.7, 0.08), _mat(ore), Vector3(1.3, 2.4, 1.0)))


func _build_refinery() -> void:
	var steel := Color(0.52, 0.55, 0.60)
	var pipe := Color(0.34, 0.34, 0.36)
	_body.add_child(_box(Vector3(6.0, 0.24, 5.0), _mat(Color(0.28, 0.28, 0.30)), Vector3.ZERO))
	_body.add_child(_box(Vector3(1.6, 3.2, 1.6), _mat(pipe), Vector3(-1.6, 1.7, -1.2)))
	_body.add_child(_box(Vector3(1.2, 4.0, 1.2), _mat(pipe), Vector3(1.4, 2.1, -0.6)))
	_body.add_child(_box(Vector3(3.2, 1.8, 2.4), _mat(steel), Vector3(0.4, 1.0, 1.0)))
	_body.add_child(_box(Vector3(0.5, 0.5, 0.5), _mat(Color(0.85, 0.42, 0.20)), Vector3(1.4, 4.3, -0.6)))


func _build_factory() -> void:
	var wall := Color(0.58, 0.57, 0.50)
	var roof := Color(0.36, 0.38, 0.42)
	_body.add_child(_box(Vector3(7.0, 0.24, 5.5), _mat(Color(0.30, 0.30, 0.32)), Vector3.ZERO))
	_body.add_child(_box(Vector3(6.4, 3.0, 5.0), _mat(wall), Vector3(0.0, 1.6, 0.0)))
	_body.add_child(_box(Vector3(6.8, 0.3, 5.4), _mat(roof), Vector3(0.0, 3.2, 0.0)))
	# 装箱台：出厂即箱，这堆就是"箱"
	for i in 3:
		_body.add_child(_box(Vector3(1.0, 0.8, 1.0), _mat(Color(0.72, 0.63, 0.38)),
			Vector3(-2.0 + float(i) * 1.3, 3.7, 1.4)))


func _build_depot() -> void:
	var safe := false if _svc == null else _svc.zone_of(site_id) == LogiSitesV2.ZONE_SAFE
	var frame := _mat(Color(0.26, 0.30, 0.36) if safe else Color(0.42, 0.38, 0.24))
	var crate := _mat(Color(0.36, 0.44, 0.52) if safe else Color(0.55, 0.48, 0.28))
	_body.add_child(_box(Vector3(4.4, 0.24, 3.6), _mat(Color(0.20, 0.20, 0.21)), Vector3.ZERO))
	for i in 3:
		var y := 0.9 + float(i) * 1.0
		_body.add_child(_box(Vector3(4.0, 0.14, 3.0), frame, Vector3(0.0, y, 0.0)))
		_body.add_child(_box(Vector3(1.1, 0.8, 1.1), crate, Vector3(-1.2, y + 0.47, 0.0)))
		_body.add_child(_box(Vector3(1.1, 0.8, 1.1), crate, Vector3(0.2, y + 0.47, 0.6)))


func _build_base() -> void:
	var sand := Color(0.62, 0.56, 0.40)
	var frame := Color(0.30, 0.32, 0.28)
	_body.add_child(_box(Vector3(5.0, 0.24, 4.0), _mat(Color(0.34, 0.32, 0.26)), Vector3.ZERO))
	_body.add_child(_box(Vector3(4.4, 1.4, 3.4), _mat(sand), Vector3(0.0, 0.9, 0.0)))
	_body.add_child(_box(Vector3(0.16, 3.0, 0.16), _mat(frame), Vector3(-1.8, 1.6, -1.4)))
	_body.add_child(_box(Vector3(1.4, 0.9, 0.08), _mat(Color(0.45, 0.62, 0.38)),
		Vector3(-1.1, 2.8, -1.4)))


func _build_trader() -> void:
	_body.add_child(_box(Vector3(3.6, 0.24, 3.0), _mat(Color(0.32, 0.30, 0.26)), Vector3.ZERO))
	_body.add_child(_box(Vector3(3.2, 0.2, 2.6), _mat(Color(0.48, 0.44, 0.34)), Vector3(0.0, 1.4, 0.0)))
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			_body.add_child(_box(Vector3(0.14, 1.4, 0.14), _mat(Color(0.38, 0.36, 0.30)),
				Vector3(sx * 1.4, 0.7, sz * 1.1)))


func _mat(color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.9
	m.metallic = 0.15
	return m


func _box(size: Vector3, mat: StandardMaterial3D, pos: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mi.mesh = box
	mi.material_override = mat
	mi.position = pos
	return mi
