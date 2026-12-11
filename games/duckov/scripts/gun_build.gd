class_name GunBuild
extends RefCounted
const MountFit := preload("res://games/duckov/scripts/gunsmith_fit_catalog.gd")
## 一次"改枪"的结果：某把枪 + 装了哪些配件 + 压了什么弹 -> 最终属性。
##
## 结算顺序（和鸭科夫的 constant + multiplier 两层加成一致）：
##   1. 枪械基础属性（WeaponData.base_stats，缺的弹道项用口径基准补）
##   2. 弹种：口径基准 -> 弹种倍率（伤害 / 弹速 / 射程 / 散布）-> 穿甲与异常
##   3. 配件：先应用所有 ADD，再应用所有 MUL
##   4. 夹一遍合理区间
##
## 想加新配件 / 新弹种都不用改这里 —— 它们只是"一串 StatMod"。

var data: WeaponData = null
var ammo: AmmoData = null
## 槽位 -> AttachmentData
var attachments: Dictionary = {}
## 模块枪：节点 ID -> AttachmentData。为空表示旧平铺枪。
var node_parts: Dictionary = {}
## 模块化装配树；旧平铺枪为 null。
var assembly: AssemblyProfile = null
## 单把枪实例 ID；由 ItemStack.weapon_build_id 带入，用于区分同型号的多把枪。
var build_id := ""
## 运行时弹药状态按每把枪保存，切枪不会重新生成一匣子弹。
var magazine := -1
var reserve_pools: Dictionary = {}

var _cached: WeaponStats = null
var _cache_key := ""


func _init(weapon: WeaponData = null) -> void:
	data = weapon
	if data != null:
		ammo = data.default_ammo
		assembly = data.get_assembly_profile()
		if assembly != null:
			_init_assembly()
		else:
			_reset_to_stock()


func _init_assembly() -> void:
	node_parts.clear()
	for node in assembly.ordered_nodes():
		var part := assembly.default_part(node.id)
		if part != null:
			node_parts[node.id] = part
	# 旧 stock_attachments 若带 node_id，也作为出厂件接进来。
	for a in data.stock_attachments:
		var att := a as AttachmentData
		if att == null:
			continue
		if att.node_id != "":
			node_parts[att.node_id] = att
			continue
		var node := _node_for_legacy_slot(int(att.slot))
		if node != null:
			node_parts[node.id] = att


# ---------------------------------------------------------------- 装配

func _reset_to_stock() -> void:
	attachments.clear()
	for a in data.stock_attachments:
		var att := a as AttachmentData
		if att == null or not att.fits(data.weapon_type, data.get_slots(),
				data.gun_tag, data.platform_id):
			continue
		attachments[int(att.slot)] = att


func _node_for_legacy_slot(slot: int) -> AssemblyNode:
	if assembly == null:
		return null
	for n in assembly.nodes:
		if n != null and n.legacy_slot == slot:
			return n
	return null


func get_attachment(slot: int) -> AttachmentData:
	if assembly != null:
		var node := _node_for_legacy_slot(slot)
		return null if node == null else get_node_part(node.id)
	return attachments.get(slot, null) as AttachmentData


## BUG.65：这件配件将要落到的槽 / 节点当前是否已经装了配件（只读）。
## 落点与 attach() 完全一致：模块化按 node_id / legacy_slot，平铺按 int(slot)。
## 供 inventory_component.attach_to_weapon 做「先校验后装配」，拒绝重复拖入。
func attachment_occupied(att: AttachmentData) -> bool:
	if att == null:
		return false
	if assembly != null:
		if att.node_id != "":
			return get_node_part(att.node_id) != null
		var node := _node_for_legacy_slot(int(att.slot))
		return node != null and get_node_part(node.id) != null
	return get_attachment(int(att.slot)) != null


## 装配件，返回有没有真的装上。槽位上原有的会被顶下来（和鸭科夫一致：一格一个）。
func attach(att: AttachmentData) -> bool:
	if att == null or data == null:
		return false

	if assembly != null:
		# 新模块件带 node_id；旧的 50 件平铺配件按 legacy_slot 映射到对应节点，
		# 这样背包右键"装到主武器"对两套数据都成立。
		if att.node_id != "":
			return install_node(att.node_id, att)
		var node := _node_for_legacy_slot(int(att.slot))
		if node == null:
			return false
		return install_node(node.id, att)

	if not flat_attachment_fit(att).ok:
		return false
	attachments[int(att.slot)] = att
	_cached = null
	return true


func flat_attachment_fit(att: AttachmentData) -> Dictionary:
	return MountFit.candidate(self, att)


func detach(slot: int) -> AttachmentData:
	if assembly != null:
		var node := _node_for_legacy_slot(slot)
		if node == null:
			return null
		return remove_node(node.id)
	if not attachments.has(slot):
		return null
	var old := attachments[slot] as AttachmentData
	attachments.erase(slot)
	_cached = null
	return old


func set_ammo(next: AmmoData) -> bool:
	if data == null or not data.accepts_ammo(next):
		return false
	ammo = next
	_cached = null
	return true


func mounted_list() -> Array[AttachmentData]:
	var out: Array[AttachmentData] = []
	if assembly != null:
		for node in assembly.ordered_nodes():
			var part := get_node_part(node.id)
			if part != null:
				out.append(part)
		return out
	for slot in attachments:
		out.append(attachments[slot] as AttachmentData)
	return out


# ---------------------------------------------------------------- 模块化节点

func get_node_part(node_id: String) -> AttachmentData:
	return node_parts.get(node_id, null) as AttachmentData


func part_count() -> int:
	if assembly != null:
		var n := 0
		for v in node_parts.values():
			if v is AttachmentData:
				n += 1
		return n
	return attachments.size()


## 某节点当前可用的接口：机匣接口 + 所有已装祖先部件的 provided_interfaces。
func available_interfaces(node_id: String) -> Array[String]:
	var out: Array[String] = []
	if assembly == null:
		return out
	for i in assembly.receiver_interfaces:
		if i not in out:
			out.append(i)
	var node := assembly.node(node_id)
	if node != null and not node.socket_provider_id.is_empty():
		var provider := get_node_part(node.socket_provider_id)
		if provider != null:
			for i in provider.provided_interfaces:
				if i not in out:
					out.append(i)
	while node != null and node.parent_id != "":
		var parent_part := get_node_part(node.parent_id)
		if parent_part != null:
			for i in parent_part.provided_interfaces:
				if i not in out:
					out.append(i)
		node = assembly.node(node.parent_id)
	return out


## 子节点沿父链合成安装变换。部件模型以自身接口为原点，因此节点变换
## 只由父节点变换 × 本节点 socket_transform 得到。
func get_node_socket(node_id: String) -> Transform3D:
	if assembly == null:
		return Transform3D.IDENTITY
	var node := assembly.node(node_id)
	if node == null:
		return Transform3D.IDENTITY
	if node.parent_id == "":
		return node.socket_transform
	var parent := get_node_socket(node.parent_id)
	var local := node.socket_transform
	if not node.socket_provider_id.is_empty():
		var provider := get_node_part(node.socket_provider_id)
		if provider != null and provider.child_sockets.has(node.socket_name):
			return get_node_socket(node.socket_provider_id) * (provider.child_sockets[node.socket_name] as Transform3D)
	# 父部件可以提供动态插座（枪管末端、护木导轨）。没有就退回节点静态变换。
	if node.socket_name != "":
		var parent_part := get_node_part(node.parent_id)
		if parent_part != null and parent_part.child_sockets.has(node.socket_name):
			local = parent_part.child_sockets[node.socket_name] as Transform3D
	return parent * local


## 父链是否已经装齐（缺父件时 UI 不应该把子节点算作可用）。
func node_chain_ready(node_id: String) -> bool:
	if assembly == null:
		return false
	var node := assembly.node(node_id)
	while node != null and node.parent_id != "":
		if get_node_part(node.parent_id) == null:
			return false
		node = assembly.node(node.parent_id)
	return node != null


## 节点自身的安装变换（含部件自定义 offset/rotation/scale）。
func get_part_transform(node_id: String) -> Transform3D:
	var socket := get_node_socket(node_id)
	var part := get_node_part(node_id)
	if part == null:
		return socket
	return part.mount_transform(socket)


func can_install_node(node_id: String, att: AttachmentData) -> Dictionary:
	if assembly == null:
		return {"ok": false, "reason": "NO_ASSEMBLY", "text": "不是模块化枪械"}
	var node := assembly.node(node_id)
	if node == null:
		return {"ok": false, "reason": "NO_NODE", "text": "未知装配节点"}
	if att == null:
		return {"ok": false, "reason": "NO_PART", "text": "没有选择部件"}
	if assembly.validate_dependencies:
		if not node_chain_ready(node_id):
			return {"ok": false, "reason": "PARENT_MISSING", "text": node.empty_hint}
		if att.node_id.is_empty() and (node.legacy_slot < 0 or att.slot != node.legacy_slot \
				or not att.fits(data.weapon_type, data.get_slots(), data.gun_tag, data.platform_id)):
			return {"ok": false, "reason": "SLOT_MISMATCH", "text": "与当前枪型或挂点不兼容"}
	# 战术件两个挂点共用同一批物品；其余节点必须严格对应。
	if att.node_id != "" and att.node_id != node_id \
			and not (att.part_kind == AssemblyDefs.PartKind.TACTICAL
				and node.part_kind == AssemblyDefs.PartKind.TACTICAL):
		return {"ok": false, "reason": "NODE_MISMATCH",
			"text": "部件属于 %s 节点" % att.node_id}
	if att.part_kind >= 0 and node.part_kind >= 0 and att.part_kind != node.part_kind:
		return {"ok": false, "reason": "KIND_MISMATCH",
			"text": "部件类型不匹配：需要%s" % node.kind_name()}
	if not att.platform_ids.is_empty() and data.platform_id not in att.platform_ids:
		return {"ok": false, "reason": "PLATFORM_MISMATCH",
			"text": "平台不匹配：需要 %s" % ", ".join(att.platform_ids)}
	if node.parent_id != "" and get_node_part(node.parent_id) == null \
			and node.required:
		return {"ok": false, "reason": "PARENT_MISSING",
			"text": "先装父部件：%s" % node.parent_id}
	# 护木长度不能超过枪管，否则前端会悬空。真实枪械同理。
	if node.part_kind == AssemblyDefs.PartKind.HANDGUARD and att.min_barrel_mm > 0.0:
		var barrel := get_node_part("barrel")
		if barrel != null and barrel.barrel_length_mm > 0.0 \
				and barrel.barrel_length_mm + 0.1 < att.min_barrel_mm:
			return {"ok": false, "reason": "BARREL_TOO_SHORT",
				"text": "枪管太短：护木需要 ≥ %d mm" % int(att.min_barrel_mm)}
	var available := available_interfaces(node_id)
	for need in node.required_interfaces:
		if need not in available:
			return {"ok": false, "reason": "INTERFACE_MISSING",
				"text": node.empty_hint if assembly.validate_dependencies and not node.empty_hint.is_empty() else "缺少接口：%s" % need}
	if not node.any_interfaces.is_empty():
		var any_ok := false
		for need in node.any_interfaces:
			if need in available:
				any_ok = true
				break
		if not any_ok:
			return {"ok": false, "reason": "INTERFACE_MISSING",
				"text": "缺少枪托接口：%s" % ", ".join(node.any_interfaces)}
	for need in att.required_interfaces:
		if need not in available:
			return {"ok": false, "reason": "INTERFACE_MISSING",
				"text": "部件需要接口：%s" % need}
	if att.caliber_id != "" and data.caliber != null \
			and att.caliber_id != data.caliber.id:
		return {"ok": false, "reason": "CALIBER_MISMATCH",
			"text": "口径不匹配：%s" % att.caliber_id}
	if att.part_kind == AssemblyDefs.PartKind.TACTICAL and not assembly.validate_dependencies:
		var handguard := get_node_part("handguard")
		var slots := 0 if handguard == null else handguard.rail_slots
		var used := 0
		for n in assembly.nodes:
			if n != null and n.id != node_id \
					and n.part_kind == AssemblyDefs.PartKind.TACTICAL \
					and get_node_part(n.id) != null:
				used += 1
		if used >= slots:
			return {"ok": false, "reason": "RAIL_FULL",
				"text": "护木导轨已满（%d/%d）" % [used, slots]}
	return {"ok": true, "reason": "OK", "text": "可安装"}


func install_node(node_id: String, att: AttachmentData) -> bool:
	var fit := can_install_node(node_id, att)
	if not bool(fit.get("ok", false)):
		return false
	node_parts[node_id] = att
	_cached = null
	return true


func remove_node(node_id: String) -> AttachmentData:
	var old := get_node_part(node_id)
	if old == null:
		return null
	node_parts.erase(node_id)
	_cached = null
	return old


## 节点当前是否具备前置部件和接口。
func node_ready(node_id: String) -> bool:
	if assembly == null:
		return false
	var node := assembly.node(node_id)
	if node == null:
		return false
	if assembly.validate_dependencies:
		if not node_chain_ready(node_id):
			return false
		var interfaces := available_interfaces(node_id)
		for need in node.required_interfaces:
			if need not in interfaces:
				return false
		for option in node.any_interfaces:
			if option in interfaces:
				return true
		return node.any_interfaces.is_empty()
	if node.parent_id != "" and get_node_part(node.parent_id) == null:
		return false
	return true


## Plan a node edit on a copy. Required parts stay installed; optional parts without
## their provider are returned in tree order so the UI and authority agree.
func plan_node_edit(node_id: String, part: AttachmentData = null) -> Dictionary:
	var node := assembly.node(node_id) if assembly != null else null
	if node == null:
		return {"ok": false, "text": "找不到这个挂点"}
	var draft := duplicate_for_edit()
	if part != null:
		var fit := draft.can_install_node(node_id, part)
		if not fit.ok:
			return fit
		draft.install_node(node_id, part)
	elif node.required:
		return {"ok": false, "text": "这是必装部件，请换上兼容件"}
	elif draft.remove_node(node_id) == null:
		return {"ok": false, "text": "这个位置没有配件"}
	var returned: Array[String] = []
	var lost: Array[String] = []
	for entry in assembly.ordered_nodes():
		var old := get_node_part(entry.id)
		var next := draft.get_node_part(entry.id)
		if next != null:
			var valid := draft.can_install_node(entry.id, next)
			if not valid.ok:
				if entry.required:
					return {"ok": false, "text": "%s：%s" % [entry.display_name, valid.text]}
				draft.remove_node(entry.id)
				lost.append(entry.id)
				next = null
		if old != null and old != next:
			returned.append(old.display_name)
	return {"ok": true, "text": "", "build": draft, "returned": returned, "lost": lost}


func duplicate_for_edit() -> GunBuild:
	var result := GunBuild.new(data)
	result.restore_snapshot(snapshot())
	return result


# ---------------------------------------------------------------- 结算

func resolve() -> WeaponStats:
	var key := _key()
	if _cached != null and key == _cache_key:
		return _cached
	var s := data.get_base_stats().clone_stats()
	_apply_caliber(s)
	_apply_ammo(s)
	_apply_attachments(s)
	# 表里存的是原作原值，出口统一换算成运行时单位再夹区间
	s.to_runtime_units()
	s.clamp_sane()
	_cached = s
	_cache_key = key
	return s


## 装了某个配件之后的最终属性（改枪面板用它算 +N / -N）。
func resolve_with(candidate: AttachmentData) -> WeaponStats:
	if assembly != null and candidate != null:
		var node_id := candidate.node_id
		if node_id == "":
			var legacy_node := _node_for_legacy_slot(int(candidate.slot))
			node_id = "" if legacy_node == null else legacy_node.id
		if node_id != "":
			var saved_nodes := node_parts.duplicate()
			node_parts[node_id] = candidate
			var sn := _resolve_uncached()
			node_parts = saved_nodes
			_cached = null
			return sn
	if assembly != null:
		return _resolve_uncached()
	var saved := attachments.duplicate()
	if candidate != null:
		attachments[int(candidate.slot)] = candidate
	var s := _resolve_uncached()
	attachments = saved
	_cached = null
	return s


## 临时替换弹种计算预览，不修改当前构建和缓存。
func resolve_with_ammo(candidate: AmmoData) -> WeaponStats:
	var saved := ammo
	ammo = candidate
	var s := _resolve_uncached()
	ammo = saved
	return s


## 临时应用一组配件与弹种，用于预设应用前的属性预览。
func resolve_with_parts(candidates: Array, candidate_ammo: AmmoData = null) -> WeaponStats:
	var saved_parts := attachments.duplicate()
	var saved_nodes := node_parts.duplicate()
	var saved_ammo := ammo
	var saved_cache := _cached
	var saved_key := _cache_key
	if candidate_ammo != null:
		ammo = candidate_ammo
	for a in candidates:
		var att := a as AttachmentData
		if att != null:
			if assembly != null:
				var target_node := att.node_id
				if target_node == "":
					var legacy_node := _node_for_legacy_slot(int(att.slot))
					target_node = "" if legacy_node == null else legacy_node.id
				if target_node != "":
					node_parts[target_node] = att
			else:
				attachments[int(att.slot)] = att
	var s := _resolve_uncached()
	attachments = saved_parts
	node_parts = saved_nodes
	ammo = saved_ammo
	_cached = saved_cache
	_cache_key = saved_key
	return s


## 快照当前弹种、配件与运行时弹匣状态，供预设事务回滚。
func snapshot() -> Dictionary:
	return {
		"ammo": ammo,
		"attachments": attachments.duplicate(),
		"node_parts": node_parts.duplicate(),
		"build_id": build_id,
		"magazine": magazine,
		"reserve_pools": reserve_pools.duplicate(),
	}


## 只恢复 snapshot() 记录的状态；不会凭空创建配件或弹药资源。
func restore_snapshot(snap: Dictionary) -> void:
	if snap.is_empty():
		return
	ammo = snap.get("ammo", null) as AmmoData
	attachments = (snap.get("attachments", {}) as Dictionary).duplicate()
	node_parts = (snap.get("node_parts", {}) as Dictionary).duplicate()
	build_id = str(snap.get("build_id", build_id))
	magazine = int(snap.get("magazine", -1))
	reserve_pools = (snap.get("reserve_pools", {}) as Dictionary).duplicate()
	_cached = null
	_cache_key = ""


## 拆掉全部配件、只留弹种的属性（改枪面板用它算配件带来了多少变化）。
func resolve_without_attachments() -> WeaponStats:
	if assembly != null:
		var saved_nodes := node_parts.duplicate()
		node_parts.clear()
		var sn := _resolve_uncached()
		node_parts = saved_nodes
		_cached = null
		return sn
	var saved := attachments.duplicate()
	attachments.clear()
	var s := _resolve_uncached()
	attachments = saved
	_cached = null
	return s


func _resolve_uncached() -> WeaponStats:
	var s := data.get_base_stats().clone_stats()
	_apply_caliber(s)
	_apply_ammo(s)
	_apply_attachments(s)
	s.to_runtime_units()
	s.clamp_sane()
	return s


func _key() -> String:
	var parts: Array[String] = [str(data.get_instance_id()) if data != null else "null"]
	parts.append(str(ammo.resource_path) if ammo != null else "none")
	if assembly != null:
		for node_id in node_parts:
			var a := node_parts[node_id] as AttachmentData
			parts.append("%s:%s" % [node_id, a.resource_path if a != null else "none"])
		parts.sort()
		return "|".join(parts)
	for slot in attachments:
		var a := attachments[slot] as AttachmentData
		parts.append("%d:%s" % [slot, a.resource_path])
	parts.sort()
	return "|".join(parts)


## 枪械基础属性里留空的弹道项用口径基准补上。
func _apply_caliber(s: WeaponStats) -> void:
	if data.caliber == null:
		return
	var c := data.caliber
	if s.bullet_speed <= 0.0:
		s.bullet_speed = c.base_bullet_speed
	if s.bullet_distance <= 0.0:
		s.bullet_distance = c.base_range
	if s.dmg_over_distance <= 0.0:
		s.dmg_over_distance = c.base_dmg_over_distance
	if s.bullet_life <= 0.0:
		s.bullet_life = c.base_bullet_life


func _apply_ammo(s: WeaponStats) -> void:
	if ammo == null:
		return
	if ammo.element != WeaponDefs.Element.NONE:
		s.element = ammo.element
	s.damage *= ammo.damage_multiplier
	s.bullet_speed *= ammo.bullet_speed_multiplier
	s.bullet_distance *= ammo.range_multiplier
	s.scatter_hip *= ammo.scatter_multiplier
	s.scatter_ads *= ammo.scatter_multiplier
	s.armor_piercing += ammo.armor_piercing
	s.armor_break += ammo.armor_break
	s.penetrate += ammo.penetrate
	s.element_ratio += ammo.element_ratio
	s.element_power += ammo.element_power
	s.bleed_chance += ammo.bleed_chance
	s.buff_chance += ammo.buff_chance
	s.crit_rate += ammo.crit_rate_gain
	s.crit_damage_factor += ammo.crit_damage_factor_gain
	s.explosion_damage += ammo.explosion_damage
	s.explosion_range += ammo.explosion_range
	# 原作每发掉多少耐久写在弹种上（Bullet.DurabilityCost），不是枪上
	if ammo.durability_cost > 0.0:
		s.durability_cost = ammo.durability_cost
	for m in ammo.modifiers:
		s.apply_mod(m)


## 先 ADD 后 MUL：加法项线性叠加，乘法项再整体缩放，和鸭科夫的两层加成一致。
func _apply_attachments(s: WeaponStats) -> void:
	var mods: Array[StatMod] = []
	if assembly != null:
		for node in assembly.ordered_nodes():
			var a := get_node_part(node.id)
			if a == null:
				continue
			mods.append_array(a.modifiers)
	else:
		for slot in attachments:
			var a := attachments[slot] as AttachmentData
			if a == null:
				continue
			mods.append_array(a.modifiers)
	for m in mods:
		if m != null and m.mode == WeaponDefs.ModMode.ADD:
			s.apply_mod(m)
	for m in mods:
		if m != null and m.mode == WeaponDefs.ModMode.MUL:
			s.apply_mod(m)
	if assembly != null and assembly.apply_missing_part_penalties:
		_apply_missing_penalties(s)
	_apply_ergonomics(s)


## 模块枪缺件惩罚。用户选择“允许射击但重罚”，所以这里不直接禁止开火。
func _apply_missing_penalties(s: WeaponStats) -> void:
	if get_node_part("barrel") == null:
		s.scatter_hip *= 4.0
		s.bullet_distance *= 0.15
		s.bullet_speed *= 0.4
		s.reliability -= 60.0
		s.recoil_v *= 1.3
	if get_node_part("gas") == null:
		s.reliability -= 50.0
		s.rpm *= 0.5
	if get_node_part("stock") == null:
		s.recoil_v *= 1.6
		s.recoil_h *= 1.6
		s.ergonomics -= 25.0
	if get_node_part("handguard") == null:
		s.ergonomics -= 15.0
	if get_node_part("grip") == null:
		s.ergonomics -= 30.0
		s.scatter_hip *= 1.5
	if get_node_part("magazine") == null:
		s.capacity = 1.0
		s.reload_time += 1.5
	if get_node_part("muzzle") == null:
		s.muzzle_flash_scale *= 1.5
		s.sound_range *= 1.2
		s.recoil_v *= 1.1


## 人机工效 / 可靠性的派生效果。部件表只给 ergonomics/reliability 基础值，
## 这里统一换算成 ADS、转向、腰射、移速和轻故障率，避免每件重复写 MUL。
func _apply_ergonomics(s: WeaponStats) -> void:
	var ergo := clampf(s.ergonomics, 0.0, 100.0)
	var f := ergo / 100.0
	s.ads_time *= lerpf(1.35, 0.80, f)
	s.aim_turn_speed *= lerpf(0.75, 1.15, f)
	s.scatter_hip *= lerpf(1.25, 0.85, f)
	s.move_speed_multiplier *= lerpf(0.92, 1.05, f)
	s.reliability = clampf(s.reliability, 0.0, 100.0)
	s.jam_chance = clampf((100.0 - s.reliability) / 100.0 * 0.04, 0.0, 0.04)


# ---------------------------------------------------------------- 展示

## "M4 突击步枪 · AR-穿甲弹 · 3 配件"
func title() -> String:
	if data == null:
		return "空"
	var t := data.display_name
	if ammo != null:
		t += " · %s" % ammo.full_name()
	if part_count() > 0:
		t += " · %d 配件" % part_count()
	return t


func clone_build() -> GunBuild:
	var b := GunBuild.new(data)
	b.ammo = ammo
	b.attachments = attachments.duplicate()
	b.node_parts = node_parts.duplicate()
	b.build_id = build_id
	b.assembly = assembly
	b._cached = null
	return b


## 枪身 + 已装部件总重。旧枪没有模块件时就是 0，由 ItemData 负责枪身重量。
func parts_weight() -> float:
	var w := 0.0
	if assembly != null:
		for part in node_parts.values():
			var a := part as AttachmentData
			if a != null:
				w += a.weight
	else:
		for part in attachments.values():
			var a := part as AttachmentData
			if a != null:
				w += a.weight
	return w


## 当前元素（没有弹药时看枪自己带什么，比如电棍 / 喷火器）。
func current_element() -> int:
	if ammo != null and ammo.element != WeaponDefs.Element.NONE:
		return int(ammo.element)
	return int(data.get_base_stats().element) if data != null else int(WeaponDefs.Element.NONE)
