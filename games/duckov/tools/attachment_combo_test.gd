extends Node
## NUM N-07：配件「先加后乘再夹区间」组合对拍的真机侧。
##
## 这一侧只做一件事：把「某把枪 + 某个弹种 + 某套配件」经 GunBuild.resolve()
## 算出来的最终属性原样打成 JSON，交给 tools/num/attachment_combo_check.py
## 和一份独立实现的 Python 参照模型逐字段比对。
##
## 组合生成规则（Python 侧照抄同一套规则读同样的 .tres，两边不互通信息）：
##   1. 空配件：清空所有槽位，只留默认弹
##   2. 单配件：每个「装得上」的配件单独装一次
##   3. 满配：每个槽位取 id 序最小的那个可装配件一起装
##
## 用法：
##   godot --headless --path D:\GodotProject\warducks \
##         res://games/duckov/tools/attachment_combo_test.tscn

const TAG := "[acc-combo]"

var _combos := 0


func _ready() -> void:
	WeaponRegistry.reload()
	var accs := WeaponRegistry.all_attachments()
	accs = accs.duplicate()
	accs.sort_custom(func(x: AttachmentData, y: AttachmentData) -> bool:
		return x.id < y.id)
	for w in WeaponRegistry.weapons():
		_dump_weapon(w as WeaponData, accs)
	print("[acc-combo-test] 武器=%d 配件=%d 组合=%d" % [
		WeaponRegistry.weapons().size(), accs.size(), _combos])
	get_tree().quit(0)


func _dump_weapon(w: WeaponData, accs: Array) -> void:
	if w == null:
		return
	# ① 空配件
	_emit(w, _build(w, []))
	# ② 单配件
	for a in accs:
		var att := a as AttachmentData
		if att == null or not _can_fit(w, att):
			continue
		_emit(w, _build(w, [att]))
	# ③ 满配：每个槽位取 id 序最小的一件
	var stack: Array[AttachmentData] = []
	for slot in w.get_slots():
		for a in accs:
			var att := a as AttachmentData
			if att == null or int(att.slot) != int(slot) or not _can_fit(w, att):
				continue
			stack.append(att)
			break
	if not stack.is_empty():
		_emit(w, _build(w, stack))


func _can_fit(w: WeaponData, a: AttachmentData) -> bool:
	return a.fits(w.weapon_type, w.get_slots(), w.gun_tag)


func _build(w: WeaponData, accs: Array) -> GunBuild:
	var b := GunBuild.new(w)
	for slot in w.get_slots():
		b.detach(int(slot))
	for a in accs:
		b.attach(a as AttachmentData)
	return b


func _emit(w: WeaponData, b: GunBuild) -> void:
	var s := b.resolve()
	# 顺序就是装配顺序（GunBuild 内部按槽位插入），参照模型按同一顺序结算
	var ids: Array[String] = []
	for slot in b.attachments:
		var a := b.attachments[slot] as AttachmentData
		if a != null:
			ids.append(a.id)
	print("%s %s" % [TAG, JSON.stringify({
		"w": w.id,
		"ammo": "" if b.ammo == null else b.ammo.id,
		"accs": ids,
		"stats": _stats(s),
	})])
	_combos += 1


## 全部数值字段（含没进 FIELDS 的），Python 侧按同一份属性表比对。
func _stats(s: WeaponStats) -> Dictionary:
	var out := {}
	var seen := {}
	for p in s.get_property_list():
		var name := p["name"] as StringName
		if seen.has(name):
			continue
		if name in [&"script", &"resource_name", &"resource_local_to_scene", &"resource_path"]:
			continue
		var t := p["type"] as int
		if t != TYPE_FLOAT and t != TYPE_INT and t != TYPE_BOOL:
			continue
		seen[name] = true
		out[String(name)] = float(s.get(name))
	return out
