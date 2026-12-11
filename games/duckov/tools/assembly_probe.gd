extends SceneTree
## 模块化枪械装配探针：纯数据层，不开窗口。
## 用法: godot --headless --path . --script res://games/duckov/tools/assembly_probe.gd

var _pass := 0
var _fail := 0
var _lines: Array[String] = []


func _initialize() -> void:
	WeaponRegistry.ensure_loaded()
	_check_part_resources()
	for gun in ["m4", "m16", "adar", "ak47", "ak103", "ak74u"]:
		_check_gun(gun)
	_check_sockets()
	_check_instances()
	_check_rules()
	_check_penalties()
	_check_legacy()
	_check_items()
	_check_acquisition()
	print("\n".join(_lines))
	print("[assembly] pass=%d fail=%d" % [_pass, _fail])
	quit(0 if _fail == 0 else 1)


func _ok(name: String, cond: bool, detail := "") -> void:
	if cond:
		_pass += 1
		_lines.append("PASS  %s %s" % [name, detail])
	else:
		_fail += 1
		_lines.append("FAIL  %s %s" % [name, detail])


func _att(id: String) -> AttachmentData:
	return WeaponRegistry.attachment_by_id(id)


func _check_part_resources() -> void:
	var ids := [
		"barrel_ar_145", "gas_ar_mid", "hg_ar_mlok_13", "stock_ar_carbine",
		"grip_ar_standard", "mag_ar_30", "muzzle_ar_a2",
		"optic_ar_reddot", "tactical_laser", "adapter_ar_stock_to_ak",
		"barrel_ak_16_762", "mag_ak545_30", "muzzle_ak_suppressor",
		"hg_ak_short", "optic_ak_dust", "optic_ak_side",
	]
	var missing: Array[String] = []
	var no_mesh: Array[String] = []
	for id in ids:
		var a := _att(id)
		if a == null:
			missing.append(id)
		elif a.mesh == null:
			no_mesh.append(id)
	_ok("模块件资源齐全", missing.is_empty(), "missing=%s" % str(missing))
	_ok("模块件网格已导入", no_mesh.is_empty(), "no_mesh=%s" % str(no_mesh))
	var tree_count := 0
	for a in WeaponRegistry.all_attachments():
		if a.node_id != "" and a.mesh != null:
			tree_count += 1
	_ok("装配树部件 ≥ 60", tree_count >= 60, "count=%d" % tree_count)


func _check_gun(gun: String) -> void:
	var data := WeaponRegistry.weapon_by_id(gun)
	_ok("%s 存在" % gun, data != null)
	if data == null:
		return
	var profile := data.get_assembly_profile()
	_ok("%s 走模块化平台" % gun, data.is_modular() and profile != null,
		"platform=%s" % data.platform_id)
	var build := GunBuild.new(data)
	var filled := 0
	var missing_nodes: Array[String] = []
	for node in profile.ordered_nodes():
		if build.get_node_part(node.id) != null:
			filled += 1
		elif node.required:
			missing_nodes.append(node.id)
	_ok("%s 出厂件齐全" % gun, missing_nodes.is_empty(),
		"filled=%d/%d missing=%s" % [filled, profile.nodes.size(),
			str(missing_nodes)])
	# 每个已装件都要能通过自己的安装校验（父件、接口、口径）。
	var rejected: Array[String] = []
	for node in profile.ordered_nodes():
		var part := build.get_node_part(node.id)
		if part == null:
			continue
		var fit := build.can_install_node(node.id, part)
		if not bool(fit.get("ok", false)):
			rejected.append("%s:%s" % [node.id, str(fit.get("reason", ""))])
	_ok("%s 出厂件全部通过接口校验" % gun, rejected.is_empty(),
		str(rejected))
	var s := build.resolve()
	_ok("%s 属性可结算" % gun, s != null and s.damage > 0.0,
		"dmg=%.1f ergo=%.0f rel=%.0f" % [s.damage, s.ergonomics,
			s.reliability])
	_ok("%s 有枪口插座" % gun, build.get_node_socket("muzzle").origin.z > 0.2,
		"z=%.3f" % build.get_node_socket("muzzle").origin.z)


func _check_sockets() -> void:
	var m4 := WeaponRegistry.weapon_by_id("m4")
	var b := GunBuild.new(m4)
	var barrel := b.get_node_part("barrel")
	var z0 := b.get_node_socket("muzzle").origin.z
	_ok("M4 枪口插座在枪管末端",
		barrel != null and absf(z0 - (AssemblyDefs.RECV_FRONT
			+ AssemblyDefs.MM * barrel.barrel_length_mm)) < 0.001,
		"z=%.4f len=%.0f" % [z0, barrel.barrel_length_mm if barrel else 0.0])
	var hg_z := b.get_node_socket("handguard").origin.z
	_ok("M4 护木插座在枪管螺母面",
		absf(hg_z - AssemblyDefs.RECV_FRONT) < 0.001, "z=%.4f" % hg_z)
	# 换短枪管，枪口跟着走
	b.install_node("barrel", _att("barrel_ar_105"))
	var z1 := b.get_node_socket("muzzle").origin.z
	_ok("换 10.5 寸枪管后枪口插座前移", z1 < z0 - 0.05,
		"%.4f -> %.4f" % [z0, z1])
	# 换长护木，战术插座跟着走
	b.install_node("handguard", _att("hg_ar_mlok_15"))
	var rail := b.get_node_socket("tactical_1").origin
	_ok("换 15 寸护木后战术插座在护木上",
		absf(rail.y) > 0.015 and rail.z > 0.01,
		"pos=%s" % str(rail))
	var optic := b.get_node_socket("optic").origin
	_ok("瞄具插座在机匣顶轨上方", optic.y > 0.025, "y=%.3f" % optic.y)
	var stock := b.get_node_socket("stock").origin
	_ok("枪托插座在缓冲管末端", stock.z < -0.15,
		"z=%.3f" % stock.z)


func _check_instances() -> void:
	var m4 := WeaponRegistry.weapon_by_id("m4")
	var a := GunBuild.new(m4)
	var b := GunBuild.new(m4)
	a.build_id = "A"
	b.build_id = "B"
	a.install_node("muzzle", _att("muzzle_ar_suppressor"))
	_ok("同型号两把枪部件互相独立",
		a.get_node_part("muzzle").id == "muzzle_ar_suppressor" \
		and b.get_node_part("muzzle").id == "muzzle_ar_a2")
	var parts_a := WeaponBuildStore.serialize_parts(a)
	var c := WeaponBuildStore.build_for(m4, "A", parts_a)
	_ok("构建可序列化并还原",
		c.build_id == "A" and c.get_node_part("muzzle") != null \
		and c.get_node_part("muzzle").id == "muzzle_ar_suppressor",
		"parts=%d" % parts_a.size())
	var weight_a := a.parts_weight()
	_ok("模块件计入总重", weight_a > 2.0, "%.2f kg" % weight_a)


func _check_rules() -> void:
	var m4 := WeaponRegistry.weapon_by_id("m4")
	var ak := WeaponRegistry.weapon_by_id("ak47")
	var b := GunBuild.new(m4)
	# 口径不符的弹匣
	var bad_mag := b.can_install_node("magazine", _att("mag_ak_30"))
	_ok("AR 拒绝 AK 弹匣", not bool(bad_mag.get("ok", true)),
		str(bad_mag.get("reason", "")))
	# 短枪管 + 15 寸护木
	b.install_node("barrel", _att("barrel_ar_105"))
	var long_hg := b.can_install_node("handguard", _att("hg_ar_mlok_15"))
	_ok("护木不能长过枪管", not bool(long_hg.get("ok", true)),
		str(long_hg.get("reason", "")))
	# 导轨上限：10 寸护木两个战术位，装满后第三处就没有位置了；
	# 拆掉护木则战术件失去母接口。
	var b2 := GunBuild.new(m4)
	b2.install_node("handguard", _att("hg_ar_mlok_10"))
	b2.install_node("tactical_1", _att("tactical_laser"))
	var second_rail := b2.can_install_node("tactical_2", _att("tactical_light"))
	_ok("两个战术位都能用", bool(second_rail.get("ok", false)),
		str(second_rail.get("reason", "")))
	b2.remove_node("handguard")
	var orphan := b2.can_install_node("tactical_1", _att("tactical_laser"))
	_ok("拆掉护木后战术件不能装",
		not bool(orphan.get("ok", true)), str(orphan.get("reason", "")))
	# AK 侧轨转接后可装 AR 瞄具
	var ak_build := GunBuild.new(ak)
	var direct := ak_build.can_install_node("optic", _att("optic_ar_reddot"))
	_ok("AK 裸机匣拒绝 AR 皮轨瞄具", not bool(direct.get("ok", true)),
		str(direct.get("reason", "")))
	ak_build.install_node("optic_mount",
		_att("adapter_ak_side_to_picatinny"))
	var via_adapter := ak_build.can_install_node("optic",
		_att("optic_ar_reddot"))
	_ok("AK 侧轨转接后可装 AR 瞄具",
		bool(via_adapter.get("ok", false)), str(via_adapter.get("text", "")))
	# AR 托上 AK
	var ar_stock := ak_build.can_install_node("stock", _att("stock_ar_carbine"))
	_ok("AK 拒绝 AR 枪托", not bool(ar_stock.get("ok", true)),
		str(ar_stock.get("reason", "")))
	ak_build.install_node("stock_mount", _att("adapter_ar_stock_to_ak"))
	var ar_stock2 := ak_build.can_install_node("stock",
		_att("stock_ar_carbine"))
	_ok("AK 装转接座后可上 AR 枪托",
		bool(ar_stock2.get("ok", false)), str(ar_stock2.get("text", "")))
	# 螺纹转接
	var ar_build := GunBuild.new(m4)
	var ak_supp := ar_build.can_install_node("muzzle",
		_att("muzzle_ak_suppressor"))
	_ok("AR 拒绝 AK 螺纹消音器", not bool(ak_supp.get("ok", true)),
		str(ak_supp.get("reason", "")))
	# 缺父件
	var b3 := GunBuild.new(m4)
	b3.remove_node("barrel")
	var no_parent := b3.can_install_node("muzzle", _att("muzzle_ar_a2"))
	_ok("缺枪管时不能装枪口",
		not bool(no_parent.get("ok", true)), str(no_parent.get("reason", "")))


func _check_penalties() -> void:
	var m4 := WeaponRegistry.weapon_by_id("m4")
	var full := GunBuild.new(m4).resolve()
	var b := GunBuild.new(m4)
	b.remove_node("stock")
	var no_stock := b.resolve()
	_ok("缺枪托后坐显著变大",
		no_stock.recoil_v > full.recoil_v * 1.3,
		"%.2f -> %.2f" % [full.recoil_v, no_stock.recoil_v])
	_ok("缺枪托人机下降", no_stock.ergonomics < full.ergonomics,
		"%.0f -> %.0f" % [full.ergonomics, no_stock.ergonomics])
	var b2 := GunBuild.new(m4)
	b2.remove_node("barrel")
	var no_barrel := b2.resolve()
	_ok("缺枪管射程暴跌",
		no_barrel.bullet_distance < full.bullet_distance * 0.3,
		"%.1f -> %.1f" % [full.bullet_distance, no_barrel.bullet_distance])
	var b3 := GunBuild.new(m4)
	b3.remove_node("magazine")
	var no_mag := b3.resolve()
	_ok("缺弹匣容量只剩 1 发", int(no_mag.capacity) == 1,
		"cap=%.0f" % no_mag.capacity)
	# 可靠性与卡壳率联动
	var s := GunBuild.new(m4).resolve()
	_ok("可靠性换算成卡壳率", s.jam_chance >= 0.0 and s.jam_chance < 0.04,
		"rel=%.0f jam=%.3f" % [s.reliability, s.jam_chance])


func _check_legacy() -> void:
	var vector := WeaponRegistry.weapon_by_id("vector9")
	_ok("旧平铺枪仍走旧系统", vector != null and not vector.is_modular())
	if vector != null:
		var b := GunBuild.new(vector)
		_ok("旧枪构建正常", b.assembly == null and b.data != null)
		var core := b.attach(_att("barrel_ar_145"))
		_ok("旧平铺枪拒绝模块核心件", not core)


func _check_items() -> void:
	ItemRegistry.ensure_loaded()
	var item := ItemRegistry.item_by_id("acc_barrel_ar_145")
	_ok("核心件有背包物品", item != null and item.attachment != null,
		"weight=%.2f" % (item.weight if item != null else 0.0))
	var mag := ItemRegistry.item_by_id("acc_mag_ak545_30")
	_ok("AK 5.45 弹匣有物品", mag != null)
	_ok("新口径弹药已注册",
		WeaponRegistry.ammo_by_id("ak762_1") != null \
		and WeaponRegistry.ammo_by_id("ak545_3") != null)
	var ak74u := WeaponRegistry.weapon_by_id("ak74u")
	_ok("AK74U 使用 5.45 口径",
		ak74u != null and ak74u.caliber != null and ak74u.caliber.id == "ak545",
		ak74u.caliber.id if ak74u != null and ak74u.caliber != null else "?")


## 获取循环：武器商人货架上要有基础件；搜刮池里也要能摇到。
func _check_acquisition() -> void:
	var svc := ShopService.new()
	svc._inject_modular_parts()
	var shop_count := 0
	var found_barrel := false
	var found_suppressor := false
	for shop in ShopRegistry.all():
		if shop == null or shop.merchant_id != ShopService.MODULAR_MERCHANT:
			continue
		shop_count += 1
		for e in shop.entries:
			if e == null:
				continue
			if e.item_id == "acc_barrel_ar_145":
				found_barrel = true
			if e.item_id == "acc_muzzle_ar_suppressor":
				found_suppressor = true
	svc.free()
	_ok("武器商人上架基础模块件", shop_count > 0 and found_barrel,
		"shops=%d" % shop_count)
	_ok("稀缺件（消音器）不上架", not found_suppressor)
	var pool := LootService.pool_for(null)
	var in_pool := false
	for d in pool:
		if d != null and d.id == "acc_hg_ar_mlok_13":
			in_pool = true
			break
	_ok("搜刮池包含模块件", in_pool, "pool=%d" % pool.size())
