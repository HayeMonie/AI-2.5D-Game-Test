class_name Equipment
extends Resource
## 身上的装备槽：主武器 / 副武器 / 近战 / 头盔 / 护甲 / 面罩 / 耳机 / 背包。
##
## 槽位 key 来自鸭科夫的 SlotCollection：PrimaryWeapon / SecondaryWeapon /
## MeleeWeapon / Helmat / Armor / FaceMask / Headset（背包是 Tag_Backpack）。
## 背包槽上的那件东西决定背包格数和负重上限。

# 注：Resource 自带 changed 信号，不能重复声明

@export var slots: Dictionary = {}


func _init() -> void:
	for s in ItemDefs.SLOT_NAMES:
		slots[int(s)] = null


func get_stack(slot: int) -> ItemStack:
	return slots.get(slot, null) as ItemStack


func get_data(slot: int) -> ItemData:
	var s := self.get_stack(slot)
	return null if s == null else s.data


func is_empty(slot: int) -> bool:
	var s := self.get_stack(slot)
	return s == null or s.is_empty()


func accepts(slot: int, data: ItemData) -> bool:
	if data == null:
		return false
	if not ItemDefs.slot_accepts(slot, data.category):
		return false
	# 主 / 副武器槽通用（鸭科夫里两把枪随便放），近战只能进近战槽；
	# 护甲 / 头盔 / 面罩 / 耳机 / 背包则严格按槽位来。
	if data.category == ItemDefs.Category.WEAPON:
		if data.weapon != null and data.weapon.weapon_type == WeaponDefs.GunType.MELEE:
			return slot == ItemDefs.EquipSlot.MELEE
		if data.weapon != null and (data.weapon.weapon_type == WeaponDefs.GunType.PISTOL \
				or data.weapon.weapon_type == WeaponDefs.GunType.MAGNUM):
			return slot == ItemDefs.EquipSlot.PISTOL
		return slot == ItemDefs.EquipSlot.PRIMARY or slot == ItemDefs.EquipSlot.SECONDARY
	if data.equip_slot >= 0 and data.equip_slot != slot:
		return false
	# 弹挂甲与护甲互斥：弹挂甲走 RIG 槽，穿着时 ARMOR 槽锁死。
	if slot == ItemDefs.EquipSlot.ARMOR and wears_rig_armor():
		return false
	return true


## 是否穿着"弹挂甲"（带 rig_armor 标签的 RIG）。护甲槽靠它决定锁不锁。
func wears_rig_armor() -> bool:
	var s := self.get_stack(ItemDefs.EquipSlot.RIG)
	return s != null and s.data != null and s.data.has_tag("rig_armor")


## 某个槽位此刻是否被别的装备锁住（UI 画"锁"、拖拽给原因都用这一处）。
func slot_locked(slot: int) -> bool:
	return slot == ItemDefs.EquipSlot.ARMOR and wears_rig_armor()


func slot_lock_reason(slot: int) -> String:
	if slot == ItemDefs.EquipSlot.ARMOR and wears_rig_armor():
		return "弹挂甲已占用护甲位"
	return ""


## 装上，返回被换下来的那堆（可能是 null）。
func equip(slot: int, stack: ItemStack) -> ItemStack:
	if stack == null or stack.is_empty() or not accepts(slot, stack.data):
		return null
	var old := self.get_stack(slot)
	slots[slot] = stack
	changed.emit()
	return old


func unequip(slot: int) -> ItemStack:
	var old := self.get_stack(slot)
	if old == null:
		return null
	slots[slot] = null
	changed.emit()
	return old


# ---------------------------------------------------------------- 汇总

func total_weight() -> float:
	var w := 0.0
	for s in slots:
		var stack := slots[s] as ItemStack
		if stack != null and not stack.is_empty():
			w += stack.weight()
	return w


func total_value() -> int:
	var v := 0
	for s in slots:
		var stack := slots[s] as ItemStack
		if stack != null and not stack.is_empty():
			v += stack.value()
	return v


## 背包格数加成。本体里护甲 / 胸挂也带 InventoryCapacity，所以按所有槽位求和，
## 而不是只看背包那件。
func capacity_bonus() -> int:
	var n := 0
	for s in slots:
		var stack := slots[s] as ItemStack
		if stack == null or stack.data == null:
			continue
		n += stack.data.capacity_bonus
	return n


func weight_bonus() -> float:
	var bonus := 0.0
	for s in slots:
		var stack := slots[s] as ItemStack
		if stack == null or stack.data == null:
			continue
		bonus += stack.data.weight_bonus
	return bonus


func armor_value() -> float:
	var a := 0.0
	for s in slots:
		var stack := slots[s] as ItemStack
		if stack == null or stack.data == null:
			continue
		a += stack.data.armor_value
	return a


## 身上所有装备折算出来的属性修饰（护甲 / 背包 / 面罩 / 图腾 … 全算）。
## 和 `AttributesComponent.sync_equipment` 用的是同一份逻辑。
func stat_modifiers(src: Variant = null) -> Array[CharStatMod]:
	var out: Array[CharStatMod] = []
	for s in slots:
		var stack := slots[s] as ItemStack
		if stack == null or stack.data == null:
			continue
		if stack.durability_ratio() <= 0.0:
			continue
		out.append_array(stack.data.stat_modifiers(src))
	return out


func move_speed_bonus() -> float:
	var m := 0.0
	for s in slots:
		var stack := slots[s] as ItemStack
		if stack == null or stack.data == null:
			continue
		m += stack.data.move_speed_bonus
	return m


func equipped_list() -> Array[ItemStack]:
	var out: Array[ItemStack] = []
	for s in slots:
		var stack := slots[s] as ItemStack
		if stack != null and not stack.is_empty():
			out.append(stack)
	return out


## 三个武器槽按顺序给 Weapon 节点用。
func weapon_slots() -> Array[int]:
	return [ItemDefs.EquipSlot.PRIMARY, ItemDefs.EquipSlot.SECONDARY,
		ItemDefs.EquipSlot.MELEE, ItemDefs.EquipSlot.PISTOL] as Array[int]
