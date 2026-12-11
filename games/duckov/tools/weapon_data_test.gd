extends Node3D
## 枪械 / 配件 / 弹种 / 属性系统的纯数据自检（不跑主场景，headless 秒过）。
##
## 用法: godot --headless --path <proj> res://games/duckov/tools/weapon_data_test.tscn

var _results: Array = []


func _ready() -> void:
	WeaponRegistry.reload()
	_test_registry()
	_test_categories()
	_test_slots()
	_test_ammo()
	_test_resolve()
	_test_attachment_mounts()
	_test_extensibility()
	var passed := 0
	for r in _results:
		if r as bool:
			passed += 1
	print("[data] result: %d/%d passed" % [passed, _results.size()])
	get_tree().quit(0 if passed == _results.size() else 1)


func _test_registry() -> void:
	var c := WeaponRegistry.calibers()
	var a := WeaponRegistry.all_ammo()
	var att := WeaponRegistry.all_attachments()
	var w := WeaponRegistry.weapons()
	_check("注册表扫到口径", c.size() >= 10, "calibers=%d" % c.size())
	_check("注册表扫到弹种", a.size() >= 60, "ammo=%d" % a.size())
	_check("注册表扫到配件", att.size() >= 40, "attachments=%d" % att.size())
	_check("注册表扫到武器", w.size() >= 40, "weapons=%d" % w.size())
	var bad := 0
	for x in w:
		var wd := x as WeaponData
		if wd.base_stats == null or wd.display_name == "" or wd.id == "":
			bad += 1
	_check("每把枪都有 id / 名字 / 属性", bad == 0, "bad=%d" % bad)


## 用户点名的武器种类必须都在。
func _test_categories() -> void:
	var want := {
		WeaponDefs.GunType.SMG: "冲锋枪",
		WeaponDefs.GunType.SHOTGUN: "霰弹枪",
		WeaponDefs.GunType.AR: "步枪",
		WeaponDefs.GunType.BOLT_SNIPER: "栓动狙击枪",
		WeaponDefs.GunType.PISTOL: "手枪",
		WeaponDefs.GunType.DMR: "射手步枪",
		WeaponDefs.GunType.ROCKET: "RPG",
		WeaponDefs.GunType.GRENADE_LAUNCHER: "榴弹发射器",
		WeaponDefs.GunType.FLAMETHROWER: "喷火器",
		WeaponDefs.GunType.THROWABLE: "投掷物（手雷/烟雾弹）",
		WeaponDefs.GunType.MELEE: "近战武器",
	}
	for t in want:
		var got := 0
		for x in WeaponRegistry.weapons():
			if (x as WeaponData).weapon_type == t:
				got += 1
		_check("武器种类 %s 至少有一把" % want[t], got >= 1, "count=%d" % got)


func _test_slots() -> void:
	for slot in [WeaponDefs.SlotType.MUZZLE, WeaponDefs.SlotType.GRIP, WeaponDefs.SlotType.SCOPE,
			WeaponDefs.SlotType.STOCK, WeaponDefs.SlotType.MAGAZINE, WeaponDefs.SlotType.TACTICAL]:
		var n := 0
		for a in WeaponRegistry.all_attachments():
			if (a as AttachmentData).slot == slot:
				n += 1
		_check("槽位 %s 有配件" % WeaponDefs.slot_name(slot), n >= 3, "count=%d" % n)
	var m4 := WeaponRegistry.weapon_by_id("m4")
	_check("步枪有枪口/握把/瞄具/枪托/弹匣槽",
		m4.has_slot(WeaponDefs.SlotType.MUZZLE) and m4.has_slot(WeaponDefs.SlotType.GRIP)
		and m4.has_slot(WeaponDefs.SlotType.SCOPE) and m4.has_slot(WeaponDefs.SlotType.STOCK)
		and m4.has_slot(WeaponDefs.SlotType.MAGAZINE), str(m4.get_slots()))
	var knife := WeaponRegistry.weapon_by_id("butcher_knife")
	_check("近战武器没有配件槽", knife.get_slots().is_empty(), str(knife.get_slots()))


func _test_ammo() -> void:
	var ar := WeaponRegistry.caliber_by_id("ar")
	var list := WeaponRegistry.ammo_for_caliber(ar)
	_check("AR 口径有多个弹种", list.size() >= 10, "count=%d" % list.size())
	var normal := WeaponRegistry.ammo_by_id("ar_1")
	var ap6 := WeaponRegistry.ammo_by_id("ar_6")
	_check("弹种穿甲等级递增", ap6.armor_piercing > normal.armor_piercing,
		"normal=%.0f ap6=%.0f" % [normal.armor_piercing, ap6.armor_piercing])
	## 原作 AR 特种穿甲弹（Item_Bullet_AR_Piercing6）：damageMultiplier=1.1 /
	## ArmorPiercingGain=6 / ArmorBreakGain=0.53 —— 穿甲越高伤害倍率也越高，
	## 代价是碎甲变低。早期按 tarkov 直觉写的"穿甲越高伤害越低"已被原作否定。
	_check("穿甲弹伤害倍率按原作递增（AP6=1.10 > 普通=1.00）",
		is_equal_approx(ap6.damage_multiplier, 1.1)
		and ap6.damage_multiplier > normal.damage_multiplier,
		"normal=%.2f ap6=%.2f" % [normal.damage_multiplier, ap6.damage_multiplier])
	var ar_ammo := WeaponRegistry.ammo_for_caliber(ar)
	var found: AmmoData = null
	for a in ar_ammo:
		if (a as AmmoData).tier == WeaponDefs.AmmoTier.DUMDUM:
			found = a
	## 原作 AR 肉伤弹（Item_Bullet_AR_Dumdums）：damageMultiplier=1.25 /
	## ArmorPiercingGain=-1（负数，不是 0）。health_component 里走
	## clampf(armor - armor_piercing, 0, 999)，负值等于"更打不穿"，与原作同义。
	_check("肉伤弹伤害高且穿甲为负（原作 1.25 / -1）",
		found != null and is_equal_approx(found.damage_multiplier, 1.25)
		and is_equal_approx(found.armor_piercing, -1.0),
		"%s dmg=%.2f ap=%.1f" % [str(found),
			found.damage_multiplier if found else -1.0,
			found.armor_piercing if found else -999.0])
	var he := WeaponRegistry.ammo_by_id("thr_he")
	_check("手雷带爆炸伤害与引信", he != null and he.modifiers.size() >= 3, str(he.display_name if he != null else "null"))
	var w := WeaponRegistry.weapon_by_id("m4")
	var wrong := WeaponRegistry.ammo_by_id("sht_1")
	_check("口径不对的弹装不进去", not w.accepts_ammo(wrong), "")


func _test_resolve() -> void:
	var m4 := WeaponRegistry.weapon_by_id("m4")
	var build := WeaponRegistry.build_weapon(m4)
	## 模块枪的"裸枪"必然缺枪管/枪托并触发缺件惩罚，拿它当基线没有意义；
	## 对比基准改成当前完整构建。
	var bare := build.resolve() if build.assembly != null \
		else build.resolve_without_attachments()
	var with_scope := build.resolve_with(WeaponRegistry.attachment_by_id("scope_4x"))
	## 原作 Item_Scope_AR_4X_1 只挂 ADSAimDistanceFactor +1.36 / RecoilScaleV +70% /
	## RecoilScaleH +30% / MaxScatter +15% / ADSTime +0.3，没有 DefaultScatterADS
	## 这一项 —— 倍镜给的是"看得远"，不是"打得准"。
	_check("4 倍镜拉远瞄准距离（原作 ADSAimDistanceFactor +1.36）",
		with_scope.ads_aim_distance > bare.ads_aim_distance,
		"%.2f -> %.2f" % [bare.ads_aim_distance, with_scope.ads_aim_distance])
	_check("4 倍镜换来更多垂直后坐（原作 RecoilScaleV +70%）",
		with_scope.recoil_v > bare.recoil_v,
		"%.2f -> %.2f" % [bare.recoil_v, with_scope.recoil_v])
	_check("4 倍镜让举枪变慢", with_scope.ads_time > bare.ads_time,
		"%.2f -> %.2f" % [bare.ads_time, with_scope.ads_time])

	var braked := build.resolve_with(WeaponRegistry.attachment_by_id("muzzle_ar_rec_3"))
	_check("垂直制退器压垂直后坐", braked.recoil_v < bare.recoil_v,
		"%.2f -> %.2f" % [bare.recoil_v, braked.recoil_v])
	## 原作 Item_Muzzle_AR_REC_3 只有一条 RecoilScaleV -43%，没有 RecoilScaleH，
	## 所以它是纯收益件，"垂直换水平"是早期手写原型自己加的设定。
	_check("垂直制退器不动水平后坐（原作只挂 RecoilScaleV -43%）",
		is_equal_approx(braked.recoil_h, bare.recoil_h),
		"%.2f -> %.2f" % [bare.recoil_h, braked.recoil_h])

	var mag := build.resolve_with(WeaponRegistry.attachment_by_id("magazine_ar_cap_2"))
	_check("扩容弹匣增加容量", mag.capacity > bare.capacity,
		"%.0f -> %.0f" % [bare.capacity, mag.capacity])

	# 弹种维度：换弹不该改容量，改的是伤害 / 穿甲
	var with_ap := build.clone_build()
	with_ap.set_ammo(WeaponRegistry.ammo_by_id("ar_6"))
	var ap_stats := with_ap.resolve()
	## 换穿甲弹：伤害与穿甲同时变高（原作 damageMultiplier 1.1 / ArmorPiercingGain 6）。
	_check("换穿甲弹伤害与穿甲都变高（原作 ×1.10 / +6）",
		ap_stats.damage > bare.damage and ap_stats.armor_piercing > bare.armor_piercing,
		"dmg %.1f->%.1f ap %.0f->%.0f" % [bare.damage, ap_stats.damage,
			bare.armor_piercing, ap_stats.armor_piercing])

	# 属性一定被夹在合理区间里
	var stacked := build.clone_build()
	for id in ["muzzle_ar_dam_1", "scope_8x", "stock_all_rec_2", "grip_all_sca_3",
			"magazine_ar_cap_2", "tec_laser_cit_1"]:
		stacked.attach(WeaponRegistry.attachment_by_id(id))
	var s := stacked.resolve()
	var sane := true
	for key in WeaponStats.CLAMPS:
		var range_v := WeaponStats.CLAMPS[key] as Vector2
		if s.value_of(key) < range_v.x - 0.001 or s.value_of(key) > range_v.y + 0.001:
			sane = false
	_check("堆满配件后属性仍在合理区间", sane,
		"dmg=%.1f rpm=%.0f crit=%.2f" % [s.damage, s.rpm, s.crit_rate])
	_check("配件确实改了最终伤害", not is_equal_approx(s.damage, bare.damage),
		"%.1f -> %.1f" % [bare.damage, s.damage])


## 加新配件不需要改代码：现场造一个塞进注册表，看它能不能被结算。
func _test_extensibility() -> void:
	var made := AttachmentData.new()
	made.id = "_test_new_part"
	made.display_name = "测试·未来新配件"
	made.slot = WeaponDefs.SlotType.GRIP
	made.modifiers = [StatMod.new(&"damage", WeaponDefs.ModMode.MUL, 3.0),
		StatMod.new(&"crit_rate", WeaponDefs.ModMode.ADD, 0.10)]
	var m4 := WeaponRegistry.weapon_by_id("m4")
	_check("新配件能装进已有槽位", made.fits(m4.weapon_type, m4.get_slots(), m4.gun_tag), "")
	var build := WeaponRegistry.build_weapon(m4)
	var before := build.resolve().damage
	build.attach(made)
	var after := build.resolve().damage
	_check("新配件立刻生效，不用改任何代码", after > before * 2.5,
		"%.1f -> %.1f" % [before, after])

	# 专属模组只能装在同 tag 的枪上
	var m14 := WeaponRegistry.weapon_by_id("m14")
	var mod := WeaponRegistry.attachment_by_id("special_m14_auto")
	_check("专属模组只认自己的枪", mod != null and mod.fits(m14.weapon_type, m14.get_slots(), m14.gun_tag)
		and not mod.fits(m4.weapon_type, m4.get_slots(), m4.gun_tag), str(mod.display_name if mod != null else "null"))
	var m14_build := WeaponRegistry.build_weapon(m14)
	var modes_before := m14.get_fire_modes().size()
	m14_build.attach(mod)
	_check("专属模组可以解锁新开火模式", mod.grants_fire_mode == WeaponDefs.FireMode.AUTO
		and modes_before >= 1, "grants=%d" % mod.grants_fire_mode)


## B 键改枪台装上步枪消音器后，预览和玩家持枪都得把配件后端
## 贴在 M4 枪口圆环上（WPN_M4.obj 前端 Z=0.40085、圆心 Y=0.0973）。
## 以前所有枪共用 (0, 0, 0.42)，消音器低了约 9.7 cm，画面里明显悬空。
func _test_attachment_mounts() -> void:
	var m4 := WeaponRegistry.weapon_by_id("m4")
	var sil := WeaponRegistry.attachment_by_id("muzzle_ar_sil_1")
	var m4_build := GunBuild.new(m4)
	# 模块枪：枪口挂点由枪管长度决定，而不是整枪网格最前端。
	var muzzle_xf := m4_build.get_node_socket("muzzle") if m4_build.assembly != null \
		else m4.get_socket(WeaponDefs.SlotType.MUZZLE)
	var socket := muzzle_xf.origin
	var mount := sil.mount_transform(muzzle_xf).origin
	var aligned := absf(socket.x) < 0.001 and absf(socket.y) < 0.003 \
		and socket.z > 0.25 and mount.is_equal_approx(socket)
	_check("M4 消音器贴住枪口圆环", aligned,
		"socket=(%.4f, %.4f, %.4f) mount=(%.4f, %.4f, %.4f)" % [
			socket.x, socket.y, socket.z, mount.x, mount.y, mount.z])

	var base_box := m4.weapon_mesh.get_aabb() if m4.weapon_mesh != null else AABB()
	if m4_build.assembly != null:
		var stock_z := m4_build.get_node_socket("stock").origin.z
		_check("M4 空枪带缓冲管并从机匣后方伸出",
			base_box.position.z <= stock_z + 0.005,
			"base_z=[%.4f, %.4f] stock_z=%.4f" % [
				base_box.position.z, base_box.end.z, stock_z])
	else:
		var buffer := m4.base_detail_mesh
		var buffer_box := buffer.get_aabb() if buffer != null else AABB()
		_check("M4 空枪带缓冲管并从机匣后方伸出",
			buffer != null and buffer_box.position.z < base_box.position.z - 0.05,
			"base_z=%.4f buffer_z=[%.4f, %.4f]" % [
				base_box.position.z, buffer_box.position.z, buffer_box.end.z])

	var mp5 := WeaponRegistry.weapon_by_id("mp5")
	var mp5_socket := mp5.get_socket(WeaponDefs.SlotType.MUZZLE).origin
	_check("不同枪按各自网格定位枪口",
		absf(mp5_socket.y - 0.10275) < 0.003
		and absf(mp5_socket.z - 0.34121) < 0.003,
		"mp5=(%.4f, %.4f, %.4f)" % [mp5_socket.x, mp5_socket.y, mp5_socket.z])

	var custom := AttachmentData.new()
	custom.mount_offset = Vector3(0.0, 0.0, 0.02)
	var shifted := custom.mount_transform(muzzle_xf).origin
	_check("自定义配件偏移叠加在枪口挂点上",
		shifted.is_equal_approx(socket + Vector3(0.0, 0.0, 0.02)),
		"socket_z=%.4f shifted_z=%.4f" % [socket.z, shifted.z])

	var override := WeaponData.new()
	override.socket_muzzle = Vector3(0.1, 0.2, 0.3)
	override.auto_muzzle_socket = false
	_check("逐枪指定的挂点优先于自动定位",
		override.get_socket(WeaponDefs.SlotType.MUZZLE).origin.is_equal_approx(
			Vector3(0.1, 0.2, 0.3)), "")

	var bad := 0
	var bad_names: Array[String] = []
	for item in WeaponRegistry.weapons():
		var wd := item as WeaponData
		if wd == null or wd.weapon_mesh == null \
				or not (WeaponDefs.SlotType.MUZZLE in wd.get_slots()):
			continue
		if not wd.mesh_position.is_equal_approx(Vector3.ZERO) \
				or not wd.mesh_rotation_degrees.is_equal_approx(Vector3.ZERO) \
				or not is_equal_approx(wd.mesh_scale, 1.0):
			continue
		var p := wd.get_socket(WeaponDefs.SlotType.MUZZLE).origin
		var box := wd.weapon_mesh.get_aabb()
		var eps := 0.005
		if not p.is_finite() \
				or p.x < box.position.x - eps or p.x > box.end.x + eps \
				or p.y < box.position.y - eps or p.y > box.end.y + eps \
				or absf(p.z - box.end.z) > 0.02:
			bad += 1
			bad_names.append(wd.id)
	_check("所有枪口挂点都落在各自网格前端", bad == 0,
		"bad=%d %s" % [bad, ", ".join(bad_names)])


func _check(name: String, ok: bool, detail: String) -> void:
	_results.append(ok)
	print("[data] %-30s %s  %s" % [name, "PASS" if ok else "FAIL", detail])
