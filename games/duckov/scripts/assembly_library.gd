class_name AssemblyLibrary
extends RefCounted
## 原型阶段的装配树定义。树拓扑固定在代码里，部件本身仍是 data/attachments
## 下的 AttachmentData 资源；后面要改成 .tres profile 时不用动 GunBuild。

static var _cache: Dictionary = {}


static func profile_for(platform_id: String, gun_id := "") -> AssemblyProfile:
	var key := "%s:%s" % [platform_id, gun_id]
	if _cache.has(key):
		return _cache[key] as AssemblyProfile
	var p: AssemblyProfile
	if platform_id == "ar15":
		p = _ar15(gun_id)
	elif platform_id == "ak":
		p = _ak(gun_id)
	else:
		return null
	_cache[key] = p
	return p


static func clear_cache() -> void:
	_cache.clear()


static func _part(id: String) -> AttachmentData:
	var a := WeaponRegistry.attachment_by_id(id)
	if a == null:
		push_warning("[assembly] 缺少部件资源: %s" % id)
	return a


static func _node(node_id: String, display_name: String, parent_id: String,
		kind: int, socket_pos: Vector3, legacy_slot: int, required: bool,
		required_interfaces: Array[String] = [],
		any_interfaces: Array[String] = [],
		socket_name := "") -> AssemblyNode:
	var n := AssemblyNode.new()
	n.id = node_id
	n.display_name = display_name
	n.parent_id = parent_id
	n.part_kind = kind
	n.socket_transform = Transform3D(Basis.IDENTITY, socket_pos)
	n.socket_name = socket_name
	n.legacy_slot = legacy_slot
	n.required = required
	n.required_interfaces = required_interfaces
	n.any_interfaces = any_interfaces
	return n


static func _ar15(gun_id: String) -> AssemblyProfile:
	var p := AssemblyProfile.new()
	p.platform_id = "ar15"
	# M16A2 自带提把，瞄具坐在提把顶上，比平顶机匣高 18 mm。
	var optic_y := AssemblyDefs.AR_OPTIC_Y + (0.018 if gun_id == "m16" else 0.0)
	p.receiver_interfaces = [
		AssemblyDefs.IF_AR15_BARREL_NUT, AssemblyDefs.IF_AR15_STOCK,
		AssemblyDefs.IF_AR15_GRIP, AssemblyDefs.IF_AR15_MAGWELL,
		AssemblyDefs.IF_PICATINNY_TOP,
	] as Array[String]
	var nodes: Array[AssemblyNode] = []
	nodes.append(_node("barrel", "枪管", "", AssemblyDefs.PartKind.BARREL,
		Vector3(0.0, 0.0, AssemblyDefs.RECV_FRONT), -1, true,
		[AssemblyDefs.IF_AR15_BARREL_NUT] as Array[String]))
	nodes.append(_node("gas", "导气", "barrel", AssemblyDefs.PartKind.GAS,
		Vector3(0.0, 0.0, 0.18), -1, true, [] as Array[String],
		[] as Array[String], "gas_block"))
	nodes.append(_node("handguard", "护木", "barrel", AssemblyDefs.PartKind.HANDGUARD,
		Vector3(0.0, 0.0, 0.0), -1, true, [] as Array[String],
		[] as Array[String], "handguard"))
	nodes.append(_node("tactical_1", "战术 1", "handguard", AssemblyDefs.PartKind.TACTICAL,
		Vector3(0.045, -0.018, 0.10), WeaponDefs.SlotType.TACTICAL, false,
		[] as Array[String],
		[AssemblyDefs.IF_MLOK, AssemblyDefs.IF_PICATINNY_TOP] as Array[String],
		"rail_1"))
	nodes.append(_node("tactical_2", "战术 2", "handguard", AssemblyDefs.PartKind.TACTICAL,
		Vector3(-0.045, -0.018, 0.16), WeaponDefs.SlotType.TACTICAL, false,
		[] as Array[String],
		[AssemblyDefs.IF_MLOK, AssemblyDefs.IF_PICATINNY_TOP] as Array[String],
		"rail_2"))
	nodes.append(_node("muzzle_mount", "枪口接口", "barrel", AssemblyDefs.PartKind.ADAPTER,
		Vector3(0.0, 0.0, 0.20), -1, false, [] as Array[String],
		[] as Array[String], "muzzle"))
	nodes.append(_node("muzzle", "枪口", "muzzle_mount", AssemblyDefs.PartKind.MUZZLE,
		Vector3.ZERO, WeaponDefs.SlotType.MUZZLE, false))
	nodes.append(_node("stock_mount", "枪托接口", "", AssemblyDefs.PartKind.ADAPTER,
		Vector3(0.0, AssemblyDefs.AR_BUFFER_Y, AssemblyDefs.AR_STOCK_Z), -1, false))
	nodes.append(_node("stock", "枪托", "stock_mount", AssemblyDefs.PartKind.STOCK,
		Vector3.ZERO, WeaponDefs.SlotType.STOCK, false,
		[] as Array[String],
		[AssemblyDefs.IF_AR15_STOCK, AssemblyDefs.IF_AK_STOCK] as Array[String]))
	nodes.append(_node("grip", "握把", "", AssemblyDefs.PartKind.GRIP,
		Vector3(0.0, AssemblyDefs.GRIP_Y, AssemblyDefs.GRIP_Z),
		WeaponDefs.SlotType.GRIP, true,
		[AssemblyDefs.IF_AR15_GRIP] as Array[String]))
	nodes.append(_node("magazine", "弹匣", "", AssemblyDefs.PartKind.MAGAZINE,
		Vector3(0.0, AssemblyDefs.MAG_Y, AssemblyDefs.MAG_Z),
		WeaponDefs.SlotType.MAGAZINE, true,
		[AssemblyDefs.IF_AR15_MAGWELL] as Array[String]))
	nodes.append(_node("optic_mount", "瞄具接口", "", AssemblyDefs.PartKind.ADAPTER,
		Vector3(0.0, optic_y, AssemblyDefs.AR_OPTIC_Z), -1, false))
	nodes.append(_node("optic", "瞄具", "optic_mount", AssemblyDefs.PartKind.OPTIC,
		Vector3.ZERO, WeaponDefs.SlotType.SCOPE, false,
		[AssemblyDefs.IF_PICATINNY_TOP] as Array[String]))
	p.nodes = nodes

	var defaults := {
		"barrel": "barrel_ar_145",
		"gas": "gas_ar_mid",
		"handguard": "hg_ar_mlok_13",
		"stock": "stock_ar_carbine",
		"grip": "grip_ar_standard",
		"magazine": "mag_ar_30",
		"muzzle": "muzzle_ar_a2",
		"optic": "optic_ar_reddot",
		"tactical_1": "tactical_laser",
	}
	match gun_id:
		"m16":
			defaults["barrel"] = "barrel_ar_20"
			defaults["gas"] = "gas_ar_rifle"
			defaults["handguard"] = "hg_ar_quad_15"
			defaults["stock"] = "stock_ar_fixed"
			defaults["optic"] = "optic_ar_2x"
		"adar":
			defaults["barrel"] = "barrel_ar_20"
			defaults["gas"] = "gas_ar_rifle"
			defaults["optic"] = "optic_ar_4x"
			defaults["handguard"] = "hg_ar_mlok_15"
		"m4":
			pass
	for node_id in defaults:
		var part := _part(str(defaults[node_id]))
		if part != null:
			p.default_parts[node_id] = part
	return p


static func _ak(gun_id: String) -> AssemblyProfile:
	var p := AssemblyProfile.new()
	p.platform_id = "ak"
	p.receiver_interfaces = [
		AssemblyDefs.IF_AK_BARREL_TRUNNION, AssemblyDefs.IF_AK_STOCK,
		AssemblyDefs.IF_AK_GRIP, AssemblyDefs.IF_AK_MAGWELL,
		AssemblyDefs.IF_AK_SIDE_RAIL, AssemblyDefs.IF_AK_DUST_COVER_RAIL,
	] as Array[String]
	var nodes: Array[AssemblyNode] = []
	nodes.append(_node("barrel", "枪管", "", AssemblyDefs.PartKind.BARREL,
		Vector3(0.0, 0.0, AssemblyDefs.AK_RECV_FRONT), -1, true,
		[AssemblyDefs.IF_AK_BARREL_TRUNNION] as Array[String]))
	nodes.append(_node("gas", "导气", "barrel", AssemblyDefs.PartKind.GAS,
		Vector3(0.0, 0.0, 0.18), -1, true, [] as Array[String],
		[] as Array[String], "gas_block"))
	nodes.append(_node("handguard", "护木", "barrel", AssemblyDefs.PartKind.HANDGUARD,
		Vector3(0.0, 0.0, 0.0), -1, true, [] as Array[String],
		[] as Array[String], "handguard"))
	nodes.append(_node("tactical_1", "战术 1", "handguard", AssemblyDefs.PartKind.TACTICAL,
		Vector3(0.045, -0.022, 0.08), WeaponDefs.SlotType.TACTICAL, false,
		[] as Array[String],
		[AssemblyDefs.IF_MLOK, AssemblyDefs.IF_PICATINNY_TOP] as Array[String],
		"rail_1"))
	nodes.append(_node("tactical_2", "战术 2", "handguard", AssemblyDefs.PartKind.TACTICAL,
		Vector3(-0.045, -0.022, 0.14), WeaponDefs.SlotType.TACTICAL, false,
		[] as Array[String],
		[AssemblyDefs.IF_MLOK, AssemblyDefs.IF_PICATINNY_TOP] as Array[String],
		"rail_2"))
	nodes.append(_node("muzzle_mount", "枪口接口", "barrel", AssemblyDefs.PartKind.ADAPTER,
		Vector3(0.0, 0.0, 0.20), -1, false, [] as Array[String],
		[] as Array[String], "muzzle"))
	nodes.append(_node("muzzle", "枪口", "muzzle_mount", AssemblyDefs.PartKind.MUZZLE,
		Vector3.ZERO, WeaponDefs.SlotType.MUZZLE, false))
	nodes.append(_node("stock_mount", "枪托接口", "", AssemblyDefs.PartKind.ADAPTER,
		Vector3(0.0, 0.0, AssemblyDefs.AK_RECV_REAR), -1, false))
	nodes.append(_node("stock", "枪托", "stock_mount", AssemblyDefs.PartKind.STOCK,
		Vector3.ZERO, WeaponDefs.SlotType.STOCK, false,
		[] as Array[String],
		[AssemblyDefs.IF_AR15_STOCK, AssemblyDefs.IF_AK_STOCK] as Array[String]))
	nodes.append(_node("grip", "握把", "", AssemblyDefs.PartKind.GRIP,
		Vector3(0.0, AssemblyDefs.GRIP_Y, AssemblyDefs.GRIP_Z),
		WeaponDefs.SlotType.GRIP, true,
		[AssemblyDefs.IF_AK_GRIP] as Array[String]))
	nodes.append(_node("magazine", "弹匣", "", AssemblyDefs.PartKind.MAGAZINE,
		Vector3(0.0, AssemblyDefs.MAG_Y, 0.038),
		WeaponDefs.SlotType.MAGAZINE, true,
		[AssemblyDefs.IF_AK_MAGWELL] as Array[String]))
	nodes.append(_node("optic_mount", "瞄具接口", "", AssemblyDefs.PartKind.ADAPTER,
		Vector3(0.0, AssemblyDefs.AK_OPTIC_Y, AssemblyDefs.AK_OPTIC_Z), -1, false))
	nodes.append(_node("optic", "瞄具", "optic_mount", AssemblyDefs.PartKind.OPTIC,
		Vector3.ZERO, WeaponDefs.SlotType.SCOPE, false))
	p.nodes = nodes

	var defaults := {
		"barrel": "barrel_ak_16_762",
		"gas": "gas_ak_std",
		"handguard": "hg_ak_wood",
		"stock": "stock_ak_fixed",
		"grip": "grip_ak_standard",
		"magazine": "mag_ak_30",
		"muzzle": "muzzle_ak_slant",
	}
	match gun_id:
		"ak103":
			defaults["handguard"] = "hg_ak_polymer"
			defaults["stock"] = "stock_ak_folding"
			defaults["muzzle"] = "muzzle_ak_brake"
		"ak74u":
			defaults["barrel"] = "barrel_ak_83_545"
			defaults["gas"] = "gas_ak_short"
			defaults["handguard"] = "hg_ak_short"
			defaults["stock"] = "stock_ak_folding"
			defaults["magazine"] = "mag_ak545_30"
			defaults["muzzle"] = "muzzle_ak_brake"
		"ak47":
			pass
	for node_id in defaults:
		var part := _part(str(defaults[node_id]))
		if part != null:
			p.default_parts[node_id] = part
	return p
