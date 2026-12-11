extends RefCounted
## 改枪台与背包共用。先在独立构建与背包副本试算，再一次提交；RPC 只传注册 ID。
const Store := preload("res://games/duckov/scripts/weapon_build_store.gd")
const Registry := preload("res://games/duckov/scripts/weapon_registry.gd")
const Items := preload("res://games/duckov/scripts/item_registry.gd")
const Build := preload("res://games/duckov/scripts/gun_build.gd")
const Pack := preload("res://games/duckov/scripts/inventory.gd")
const ReferenceRule := preload("res://games/duckov/scripts/gunsmith_reference_rule.gd")
const MountFit := preload("res://games/duckov/scripts/gunsmith_fit_catalog.gd")


static func find_stack(inv: InventoryComponent, build_id: String) -> ItemStack:
	if build_id.is_empty():
		return null
	for s in inv.equipment.slots.values():
		if s is ItemStack and s.weapon_build_id == build_id:
			return s
	for s in inv.backpack.cells:
		if s != null and s.weapon_build_id == build_id:
			return s
	return null


static func fail(message: String) -> Dictionary:
	return {"ok": false, "message": message}


static func run(inv: InventoryComponent, stack: ItemStack, cmd: Dictionary,
		standalone: GunBuild = null) -> Dictionary:
	var b := Store.from_stack(stack) if stack != null else standalone
	if b == null or inv == null or inv.backpack == null:
		return fail("找不到这把枪，请重新选择")
	if cmd.get("before", null) != Store.serialize_parts(b) or str(cmd.get("previous_ammo", "")) != (b.ammo.id if b.ammo != null else ""):
		return fail("配装已更新，请重试")
	var scratch := Build.new(b.data)
	scratch.restore_snapshot(b.snapshot())
	var op := str(cmd.get("op", ""))
	var src := -1
	match op:
		"mount", "drag":
			var a := Registry.attachment_by_id(str(cmd.get("part", "")))
			if a == null:
				return fail("找不到指定配件")
			if op == "drag":
				src = int(cmd.get("source", -1))
				var cell := inv.backpack.get_stack(src)
				if cell == null or cell.data == null or cell.data.attachment != a:
					return fail("原格配件已变化")
				if scratch.attachment_occupied(a):
					return fail("该槽位已有配件，无法装配")
			var node := str(cmd.get("node", ""))
			if scratch.assembly != null and scratch.assembly.validate_dependencies:
				var edit := scratch.plan_node_edit(node, a)
				if not edit.ok:
					return fail(edit.text)
				if not edit.lost.is_empty() and cmd.get("allow_cascade", false) != true:
					return fail("请确认卸下不再兼容的配件")
				scratch = edit.build
			elif scratch.assembly == null and node.is_empty() and not scratch.flat_attachment_fit(a).ok:
				return fail(str(scratch.flat_attachment_fit(a).text))
			elif not (scratch.attach(a) if node.is_empty() else scratch.install_node(node, a)):
				return fail("这件配件与当前配置不兼容")
		"remove":
			var node := str(cmd.get("node", ""))
			if scratch.assembly != null and scratch.assembly.validate_dependencies:
				var edit := scratch.plan_node_edit(node)
				if not edit.ok:
					return fail(edit.text)
				if not edit.lost.is_empty() and cmd.get("allow_cascade", false) != true:
					return fail("请确认卸下不再兼容的配件")
				scratch = edit.build
			else:
				var old := scratch.detach(int(cmd.get("slot", -1))) if node.is_empty() else scratch.remove_node(node)
				if old == null:
					return fail("这个位置没有配件")
		"preset":
			var result := _preset(scratch, cmd)
			if not result.is_empty():
				return fail(result)
		"ammo":
			if str(cmd.get("ammo_id", "")).is_empty():
				return fail("没有选择弹种")
		_:
			return fail("未知改装操作")
	var ammo_id := str(cmd.get("ammo_id", ""))
	if not ammo_id.is_empty():
		var ammo := Registry.ammo_by_id(ammo_id)
		if ammo == null or not scratch.set_ammo(ammo):
			return fail("弹种与口径不匹配")
	var pack := inv.backpack
	var reference := ReferenceRule.validate(scratch)
	if not reference.is_empty() and not reference.ok:
		return {"ok":false,"message":reference.message,"reference":reference}
	var lost_mount := MountFit.changed_dependency_failure(b, scratch)
	if not lost_mount.is_empty():
		return fail(str(lost_mount.text) + "；请先卸下依赖它的配件")
	var trial := Pack.new(pack.capacity, pack.columns)
	trial.only_categories = pack.only_categories.duplicate()
	trial.rotated = pack.rotated.duplicate()
	trial.locked = pack.locked.duplicate()
	for i in pack.cells.size():
		var s := pack.cells[i]
		trial.cells[i] = s.clone_stack() if s != null and s.data != null and s.data.attachment != null else s
	var delta: Dictionary = {}
	for a in b.mounted_list():
		delta[a] = int(delta.get(a, 0)) + 1
	for a in scratch.mounted_list():
		delta[a] = int(delta.get(a, 0)) - 1
	# 先取新件腾出空间，再按真实格子形状退旧件。试算失败不会改任何线上引用。
	for a in delta:
		var count := -int(delta[a])
		if count <= 0:
			continue
		if src >= 0:
			if count != 1 or trial.take_from(src, 1) == null:
				return fail("原格配件已变化")
		else:
			var item := Items.item_for_attachment(a)
			if item == null or trial.consume(item, count) != count:
				return fail("背包缺少 %s" % a.display_name)
	for a in delta:
		if int(delta[a]) <= 0:
			continue
		var item := Items.item_for_attachment(a)
		if item == null or trial.add(item, int(delta[a])) != 0:
			return fail("卸下的 %s 放不回背包" % a.display_name)
	for i in trial.cells.size():
		var previous := pack.cells[i]
		var next := trial.cells[i]
		if previous != null and next != null and previous.data == next.data:
			previous.count = next.count
		else:
			pack.cells[i] = next
	pack.rotated = trial.rotated
	b.restore_snapshot(scratch.snapshot())
	if stack != null:
		Store.write_stack(stack, b)
	else:
		Store.save(b)
	var w := inv.weapon_node()
	if w != null:
		var idx := w.get_builds().find(b)
		if idx >= 0:
			w.notify_build_changed(idx)
	pack.changed.emit()
	var result := {"ok": true, "message": "配装已更新"}
	if not reference.is_empty():
		result["reference"] = reference
	return result


static func _preset(b: GunBuild, cmd: Dictionary) -> String:
	if b.assembly != null:
		var raw: Variant = cmd.get("node_parts")
		if not raw is Dictionary or raw.size() > b.assembly.nodes.size():
			return "预设节点不正确"
		b.node_parts.clear()
		for key in raw:
			if not key is String or b.assembly.node(key) == null:
				return "预设节点已移除"
		for node in b.assembly.ordered_nodes():
			if not raw.has(node.id):
				continue
			var a := Registry.attachment_by_id(str(raw[node.id]))
			if a == null or not b.install_node(node.id, a):
				return "预设部件与 %s 不兼容" % node.display_name
		if b.assembly.validate_dependencies:
			for node in b.assembly.ordered_nodes():
				var part := b.get_node_part(node.id)
				if part == null and node.required:
					return "预设缺少 %s" % node.display_name
				if part != null and not b.can_install_node(node.id, part).ok:
					return "预设部件与 %s 不兼容" % node.display_name
	else:
		var ids: Variant = cmd.get("attachment_ids")
		if not ids is Array or ids.size() > b.data.get_slots().size():
			return "预设槽位不正确"
		b.attachments.clear()
		if MountFit.managed(b):
			# Presets describe the final build, so a support may appear after its
			# child in the saved array. Build the dependency chain on the copy.
			var todo: Array[AttachmentData] = []
			var slots := {}
			for id in ids:
				var a := Registry.attachment_by_id(str(id))
				if a == null or slots.has(a.slot):
					return "预设槽位重复或配件不存在"
				slots[a.slot] = true
				todo.append(a)
			while not todo.is_empty():
				var moved := false
				for a in todo.duplicate():
					if b.attach(a):
						todo.erase(a)
						moved = true
				if not moved:
					return str(b.flat_attachment_fit(todo[0]).text)
			return ""
		for id in ids:
			var a := Registry.attachment_by_id(str(id))
			if a == null or b.attachment_occupied(a) or not b.attach(a):
				return "预设配件与当前武器不兼容"
	return ""
