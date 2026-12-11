class_name WeaponBuildStore
extends RefCounted
## 缓存运行时弹匣状态。ItemStack 的实例 ID、配件与弹种是可持久化的装配真源。
const Registry := preload("res://games/duckov/scripts/weapon_registry.gd")

static var _builds: Dictionary = {}
## BUG-243：每把枪（含同型号）都要有独立 build_id，靠自增序号 + 微秒时间戳
## 保证唯一，避免资源路径相同就命中同一份 GunBuild。
static var _next_id := 0


static func _new_build_id(data: WeaponData) -> String:
	_next_id += 1
	return "%s#%d#%d" % [_key(data), Time.get_ticks_usec(), _next_id]


static func build_for(data: WeaponData, build_id := "", part_ids: Variant = null) -> GunBuild:
	if data == null:
		return null
	# BUG-243：原实现在 build_id == "" 时回退到 _key(data)（= resource_path）
	# 作共享键，同型号多把枪会命中同一个 GunBuild，装配件互相串台。
	# 改为：空 build_id 一律分配唯一 id 并新建独立构建；键只用 build_id。
	# 这样 weapon.gd setup_from_equipment 遍历每把枪都能拿到独立 build_id。
	if build_id == "":
		build_id = _new_build_id(data)
	var key := build_id
	var b := _builds.get(key, null) as GunBuild
	if b != null and b.data != null and b.data.resource_path == data.resource_path:
		if part_ids is Dictionary:
			apply_part_ids(b, part_ids)
		# BUG-243：删掉原 :20 的 `b.build_id = build_id` —— 传入空 id 时它会把
		# 已有实例的 id 清成 ""，进而让下一把同型号枪复用同一份 build。
		return b
	b = Registry.build_weapon(data)
	b.build_id = build_id
	if part_ids is Dictionary:
		apply_part_ids(b, part_ids)
	_builds[key] = b
	return b


static func save(build: GunBuild) -> void:
	if build == null or build.data == null:
		return
	# BUG-243：只用 build.build_id 作键，不再回退 _key(data) 共享键；空 id
	# 先补唯一 id，避免把另一把同型号枪的构建覆盖掉（save 语义不变，
	# apply_part_ids / serialize_parts / 弹匣备弹继承 / 预设读写都不受影响）。
	if build.build_id == "":
		build.build_id = _new_build_id(build.data)
	_builds[build.build_id] = build


static func clear() -> void:
	_builds.clear()


static func _key(data: WeaponData) -> String:
	return data.resource_path if data.resource_path != "" else "id:" + data.id


## 两种装配表都是完整快照；空表代表已卸空。裸枪第一次入库才使用出厂件。
static func from_stack(stack: ItemStack) -> GunBuild:
	if stack == null or stack.data == null or stack.data.weapon == null:
		return null
	var fresh := stack.weapon_build_id.is_empty()
	var build := build_for(stack.data.weapon, stack.weapon_build_id,
		null if fresh and stack.weapon_part_ids.is_empty() else stack.weapon_part_ids)
	if not stack.weapon_ammo_id.is_empty():
		var ammo := Registry.ammo_by_id(stack.weapon_ammo_id)
		if ammo != null:
			build.set_ammo(ammo)
	if fresh:
		write_stack(stack, build)
	return build


static func write_stack(stack: ItemStack, build: GunBuild) -> void:
	save(build)
	stack.weapon_build_id = build.build_id
	stack.weapon_part_ids = serialize_parts(build)
	stack.weapon_parts_weight = build.parts_weight()
	stack.weapon_ammo_id = build.ammo.id if build.ammo != null else ""


static func apply_part_ids(build: GunBuild, part_ids: Dictionary) -> void:
	if build == null or serialize_parts(build) == part_ids:
		return
	var next: Dictionary = {}
	for key in part_ids:
		var att := _attachment_by_path(str(part_ids[key]))
		if att == null:
			continue
		var name := str(key)
		if build.assembly != null:
			if build.assembly.node(name) != null:
				next[name] = att
		elif name == "slot:%d" % int(att.slot):
			next[int(att.slot)] = att
	if build.assembly != null:
		build.node_parts = next
	else:
		build.attachments = next
	build._cached = null


static func serialize_parts(build: GunBuild) -> Dictionary:
	var out: Dictionary = {}
	if build == null:
		return out
	if build.assembly != null:
		for node_id in build.node_parts:
			var att := build.node_parts[node_id] as AttachmentData
			if att != null and att.resource_path != "":
				out[str(node_id)] = att.resource_path
	else:
		for slot in build.attachments:
			var att := build.attachments[slot] as AttachmentData
			if att != null and att.resource_path != "":
				out["slot:%d" % int(slot)] = att.resource_path
	return out


static func _attachment_by_path(path: String) -> AttachmentData:
	# 仅从注册表恢复配件；导出包中的资源路径可能是被 remap 的 .res。
	for a in Registry.all_attachments():
		if a.resource_path == path:
			return a
	return null
