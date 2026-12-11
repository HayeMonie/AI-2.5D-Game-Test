extends Node3D
## BUG.38 单机回归：装备槽重建只留一份当前武器，FBX 自带枪永久隐藏，
## 清空装备后不保留默认三件套，重复重建也不累积 Weapon 节点。

const PLAYER_SCENE := preload("res://games/duckov/scenes/player.tscn")
const STARTING_KIT := preload("res://games/duckov/scripts/starting_kit.gd")

var _asserts := 0
var _fails := 0


func _ready() -> void:
	ItemDefs.boot()
	ItemRegistry.reload()
	RescueTuning.boot()
	var p := PLAYER_SCENE.instantiate() as Player
	p.name = "Bug38SinglePlayer"
	add_child(p)
	p.set_process(false)
	p.set_physics_process(false)
	var inv := p.get_inventory()
	STARTING_KIT.seed(inv)
	var w := p.get_weapon()
	w.setup_from_equipment(inv.equipment, ItemDefs.EquipSlot.PRIMARY)
	_check("开局三槽建出三份构建", w.get_builds().size() == 3, str(w.get_builds().size()))
	_check("开局生效主武器", w.current_slot() == ItemDefs.EquipSlot.PRIMARY,
		"active=%d" % w.current_slot())
	_check("玩家只有一个 Weapon 节点", _nodes(p) == 1, str(_nodes(p)))
	_check("FBX 自带枪已隐藏，只显示当前装备枪", _visible_guns(p) == 1,
		str(_visible_guns(p)))
	_check("按副武器槽切换", w.select_slot(ItemDefs.EquipSlot.SECONDARY)
		and w.current_slot() == ItemDefs.EquipSlot.SECONDARY, w.get_weapon_name())
	_check("按近战槽切换", w.select_slot(ItemDefs.EquipSlot.MELEE)
		and w.current_slot() == ItemDefs.EquipSlot.MELEE, w.get_weapon_name())
	for key in inv.equipment.slots.keys():
		inv.equipment.slots[key] = null
	inv.equipment.changed.emit()
	_check("清空装备后默认三件套同时清空", w.get_builds().is_empty()
		and w.current_slot() == -1, "builds=%d active=%d" % [
			w.get_builds().size(), w.current_slot()])
	_check("清空装备后枪身隐藏", _visible_guns(p) == 0, str(_visible_guns(p)))
	STARTING_KIT.seed(inv)
	for _i in 5:
		w.setup_from_equipment(inv.equipment, ItemDefs.EquipSlot.PRIMARY)
		_visible_guns(p)
	_check("重复重建仍是三槽 / 一个 Weapon 节点", w.get_builds().size() == 3
		and _nodes(p) == 1 and _visible_guns(p) == 1, "builds=%d nodes=%d visible=%d" % [
			w.get_builds().size(), _nodes(p), _visible_guns(p)])
	_check("有牙：三把可见 / 三个节点必须判 FAIL",
		not _accept(3, 3, 3, 3))
	print("[bug38-unit] 断言=%d 失败=%d" % [_asserts, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _nodes(p: Player) -> int:
	return p.find_children("Weapon", "Node3D", true, false).size()


func _visible_guns(p: Player) -> int:
	var n := 0
	var w := p.get_weapon()
	var gun := w.get_node_or_null("Model/Gun") as MeshInstance3D
	if gun != null and gun.is_visible_in_tree() and gun.mesh != null:
		n += 1
	for node in p.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi != null and str(mi.name).begins_with("MachineGun") \
				and mi.is_visible_in_tree() and mi.mesh != null:
			n += 1
	return n


func _accept(visible: int, nodes: int, active: int, builds: int) -> bool:
	return visible <= 1 and nodes == 1 and active <= 1 and builds <= 3


func _check(title: String, ok: bool, detail := "") -> void:
	_asserts += 1
	if not ok:
		_fails += 1
	print("[bug38-unit] %-46s %s %s" % [title, "PASS" if ok else "FAIL", detail])
