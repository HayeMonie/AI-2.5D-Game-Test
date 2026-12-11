class_name ItemData
extends Resource

const AmmoPresentationX := preload("res://games/duckov/scripts/ammo_presentation.gd")
## 一种物品的定义。
##
## 对应鸭科夫里 `Item` 这个 MonoBehaviour 的字段：`displayName` / `maxStackCount`
## / `value` / `quality` / `weight` / `tags` / `slots` / `inventory` /
## `usageUtilities`。枪械 / 配件 / 弹药三个系统的数据是已有的资源，这里只挂引用，
## 保证"背包里的东西"和"手里的枪"是同一份数据。

## 医疗物品的使用对象。AED 只能对倒地队友使用，健康目标和自己都不接受。
enum UseTarget { SELF, DOWNED_ALLY }

@export_group("身份")
@export var id := ""
@export var display_name := "物品"
@export var description := ""
@export var category: ItemDefs.Category = ItemDefs.Category.OTHER
## 鸭科夫的 Tag_*：材料 / 钥匙 / 任务 / 不可出售 / 绑定 …
@export var tags: Array[String] = []
@export var quality: ItemDefs.Quality = ItemDefs.Quality.COMMON

@export_group("经济")
## 单个的价值（鸭科夫的 `value`）
@export var value := 1
## 单个体积重量（公斤），鸭科夫的 `weight`
@export var weight := 0.1
## 一格最多堆几个（鸭科夫的 `maxStackCount`，子弹常见 30~100）
@export var max_stack := 1
## Tag_Sticky：受保护，不能卖也不能丢
@export var sticky := false
## Tag_DontDropOnDead：绑定物品，死亡不掉落
@export var bound := false

@export_group("装备")
## 能装到哪个装备槽；-1 = 不能装备
@export var equip_slot: int = -1
## 装到身上以后提供的背包格数（背包 / 胸挂）
@export var capacity_bonus := 0
## 提供的负重上限（公斤）
@export var weight_bonus := 0.0
## 护甲值（Stat_BodyArmor / HeadArmor）
@export var armor_value := 0.0
## 移动速度加成（负数是拖累）
@export var move_speed_bonus := 0.0
## 本体 `Item.modifiers` 里 target = Character 的那几条，原样搬过来：
## [{stat: StringName, type: int, value: float}]，type 就是 `ModifierType`
## （0 加 / 100 百分比加 / 200 百分比乘）。护甲 / 背包 / 面罩 / 图腾的
## 元素抗性、抗寒、视野…全在这张表里，比上面四个快捷字段完整。
## 有这张表时以它为准，四个快捷字段只是给 UI 看的冗余副本。
@export var equip_mods: Array[Dictionary] = []

@export_group("使用")
@export var use_target: UseTarget = UseTarget.SELF
## 使用后恢复多少生命 / 能量 / 水分
@export var use_heal := 0.0
@export var use_energy := 0.0
@export var use_water := 0.0
## 对倒地队友复活后恢复到最大生命的比例；0 = 不是救助物品。
@export var revive_ratio := 0.0
## 成功救助后要清除的 buff id（例如止血绷带 / 除颤仪）。
@export var remove_buff_ids: Array[int] = []
## 使用一次消耗几个
@export var use_cost := 1
## 使用耗时（秒）
@export var use_time := 0.0
## 使用后的效果描述
@export var use_text := ""

@export_group("容器")
## 自身带多少格（Tag_Continer，比如注射器收纳包 6 格）
@export var container_capacity := 0
@export var container_columns := 3
## 容器里只收这些类别；空 = 什么都收
@export var container_categories: Array[int] = []

@export_group("耐久")
@export var max_durability := 0.0
@export var durability := 0.0

@export_group("分解")
## 分解产出：`{item_id: 数量}`。空 = 这件东西不能分解。
## 出处：`DecomposeDatabase.Decompose`（IL 40717）按 `DecomposeFormula` 给产出，
## `CanDecompose`（IL 40776）在没有有效公式时直接返回 false。解包里没导出
## 公式表（`docs/ref/data` 下没有 decompose*.json），所以这里先留空，
## 真值补进来后填表即可，接口不用改。
@export var decompose: Dictionary = {}

@export_group("外观")
@export var icon_color := Color(0.7, 0.72, 0.75)
## 格子里显示的字（一般 1~2 个字）
@export var icon_text := ""
@export var drop_scale := 1.0
## 塔科夫式占格：在格子里占几列 × 几行。0 = 按类别默认（见 grid_size()）。
## 1×1 的物品行为和旧版完全一样，所以存量资源不填也能跑。
@export var grid_w := 0
@export var grid_h := 0

@export_group("关联系统")
## 这把枪 / 这个配件 / 这种弹的原始数据
@export var weapon: WeaponData = null
@export var attachment: AttachmentData = null
@export var ammo: AmmoData = null


# ---------------------------------------------------------------- 派生

func category_name() -> String:
	return ItemDefs.category_name(category)


## BUG.30R ｜ 背包 / 后备箱 / 详情窗共用的可读名称；弹药会带具体口径与弹种。
func display_label() -> String:
	return AmmoPresentationX.display_name(self)


func category_color() -> Color:
	return ItemDefs.category_color(category)


func quality_name() -> String:
	return ItemDefs.quality_name(quality)


func quality_color() -> Color:
	return ItemDefs.quality_color(quality)


func is_stackable() -> bool:
	return max_stack > 1


func is_container() -> bool:
	return container_capacity > 0


func is_equipment() -> bool:
	return equip_slot >= 0


## 占格尺寸 `Vector2i(列, 行)`。显式填了 grid_w / grid_h 就用填的，
## 否则按类别给默认值（塔科夫式：枪长、甲大、子弹一小格）。
## 返回的尺寸保证 ≥1×1，避免存量数据写出 0 格物品。
func grid_size() -> Vector2i:
	var w := grid_w
	var h := grid_h
	if w <= 0 or h <= 0:
		var d := _default_grid_size()
		w = d.x if w <= 0 else w
		h = d.y if h <= 0 else h
	return Vector2i(maxi(w, 1), maxi(h, 1))


func grid_area() -> int:
	var s := grid_size()
	return s.x * s.y


## 类别默认尺寸。武器按枪种细分：手枪 / 马格南小，狙击 / 机枪 / 火箭长。
## 尺寸刻意压在"起始 5×2 = 10 格"能装下的范围：新手包没有扩容时也要能把
## 捡到的枪 / 甲 / 背包塞进去并穿在身上，否则 5×5 的背包物品永远进不了背包。
func _default_grid_size() -> Vector2i:
	match category:
		ItemDefs.Category.WEAPON:
			if weapon == null:
				return Vector2i(3, 1)
			match weapon.weapon_type:
				WeaponDefs.GunType.PISTOL, WeaponDefs.GunType.MAGNUM, WeaponDefs.GunType.THROWABLE:
					return Vector2i(2, 1)
				WeaponDefs.GunType.MELEE:
					return Vector2i(1, 2)
				WeaponDefs.GunType.BOLT_SNIPER, WeaponDefs.GunType.LMG, \
						WeaponDefs.GunType.ROCKET, WeaponDefs.GunType.GRENADE_LAUNCHER, \
						WeaponDefs.GunType.FLAMETHROWER:
					return Vector2i(4, 1)
				_:
					return Vector2i(3, 1)
		ItemDefs.Category.ACCESSORY:
			return Vector2i(2, 1) if attachment != null \
				and attachment.slot == WeaponDefs.SlotType.SCOPE else Vector2i(1, 1)
		ItemDefs.Category.ARMOR:
			return Vector2i(2, 2)
		ItemDefs.Category.HELMET:
			return Vector2i(2, 1)
		ItemDefs.Category.BACKPACK:
			return Vector2i(2, 2)
		ItemDefs.Category.BULLET:
			return Vector2i(1, 1)
		ItemDefs.Category.MEDIC:
			return Vector2i(1, 1)
		ItemDefs.Category.FOOD:
			return Vector2i(1, 1)
		ItemDefs.Category.CONTAINER:
			return Vector2i(2, 2)
		_:
			return Vector2i(1, 1)


func is_usable() -> bool:
	return use_target == UseTarget.SELF \
		and (use_heal > 0.0 or use_energy > 0.0 or use_water > 0.0)


func is_rescue_usable() -> bool:
	return use_target == UseTarget.DOWNED_ALLY and revive_ratio > 0.0


func has_tag(tag: String) -> bool:
	return tags.has(tag)


## 穿在身上时往角色属性表（CharacterStats）里塞的修饰器：
## 护甲 -> BodyArmor / HeadArmor，背包 -> InventoryCapacity，
## 负重 / 移速 -> MaxWeight / Moveability。和 buff / 天赋走同一条路。
func stat_modifiers(src: Variant = null) -> Array[CharStatMod]:
	var out: Array[CharStatMod] = []
	if not equip_mods.is_empty():
		for m in equip_mods:
			var d := m as Dictionary
			out.append(CharStatMod.new(StringName(d.get("stat", &"")),
				int(d.get("type", CharStatMod.ModType.ADD)),
				float(d.get("value", 0.0)), src))
		return out
	# 没有本体那份表（手搓的物品）就退回快捷字段
	if armor_value > 0.0:
		var key := CharacterStats.K_HEAD_ARMOR if category == ItemDefs.Category.HELMET \
			else CharacterStats.K_BODY_ARMOR
		out.append(CharStatMod.add(key, armor_value, src))
	if capacity_bonus > 0:
		out.append(CharStatMod.add(CharacterStats.K_INVENTORY_CAPACITY,
			float(capacity_bonus), src))
	if weight_bonus > 0.0:
		out.append(CharStatMod.add(CharacterStats.K_MAX_WEIGHT, weight_bonus, src))
	if move_speed_bonus != 0.0:
		out.append(CharStatMod.pct_add(CharacterStats.K_MOVEABILITY, move_speed_bonus, src))
	return out


func weight_of(count: int) -> float:
	return weight * float(maxi(count, 1))


func value_of(count: int) -> int:
	return value * maxi(count, 1)


## tooltip 里那句"这个东西是干嘛的"。
func summary_lines() -> Array[String]:
	var out: Array[String] = []
	out.append("[%s] %s" % [category_name(), quality_name()])
	if weight > 0.0:
		out.append("重量 %.2f kg%s" % [weight, "" if max_stack <= 1 else " / 个"])
	if max_stack > 1:
		out.append("堆叠上限 %d" % max_stack)
	if value > 0:
		out.append("单价 %d" % value)
	if weapon != null:
		out.append("%s · %s" % [weapon.type_name(), weapon.caliber_name()])
		var s := weapon.get_base_stats()
		out.append("伤害 %.0f · 射速 %.0f 发/分" % [s.damage, s.rpm])
	if ammo != null:
		out.append("%s · %s" % [ammo.caliber_detail_name(), ammo.tier_name()])
		out.append("穿甲 %d · 伤害 ×%.2f" % [int(ammo.armor_piercing), ammo.damage_multiplier])
		if ammo.element != WeaponDefs.Element.NONE:
			out.append("元素：%s %d%%" % [
				WeaponDefs.element_name(ammo.element), int(round(ammo.element_ratio * 100.0))])
	if attachment != null:
		out.append("%s（%s）" % [attachment.display_name, attachment.slot_name()])
		var parts: Array[String] = []
		for m in attachment.modifiers:
			parts.append((m as StatMod).describe())
		if not parts.is_empty():
			out.append("  ".join(parts))
	if armor_value > 0.0:
		out.append("护甲 %.0f" % armor_value)
	if capacity_bonus > 0:
		out.append("背包格数 +%d" % capacity_bonus)
	if weight_bonus > 0.0:
		out.append("负重上限 +%.0f kg" % weight_bonus)
	# 其余的属性（抗寒 / 抗火 / 视野 / 机动性 …）走本体那份表
	var shown := [CharacterStats.K_BODY_ARMOR, CharacterStats.K_HEAD_ARMOR,
		CharacterStats.K_INVENTORY_CAPACITY, CharacterStats.K_MAX_WEIGHT]
	var extras: Array[String] = []
	for m in equip_mods:
		var d := m as Dictionary
		var key := StringName(d.get("stat", &""))
		if shown.has(key):
			continue
		extras.append(CharStatMod.new(key, int(d.get("type", 0)),
			float(d.get("value", 0.0))).describe())
	if not extras.is_empty():
		out.append("  ".join(extras))
	if is_container():
		out.append("容器 %d 格" % container_capacity)
	if is_usable():
		var parts2: Array[String] = []
		if use_heal > 0.0:
			parts2.append("生命 +%.0f" % use_heal)
		if use_energy > 0.0:
			parts2.append("能量 +%.0f" % use_energy)
		if use_water > 0.0:
			parts2.append("水分 +%.0f" % use_water)
		out.append("使用：%s" % " ".join(parts2))
	if is_rescue_usable():
		out.append("救助倒地队友：生命恢复至 %.0f%%" % (revive_ratio * 100.0))
	if sticky:
		out.append("受保护：无法出售、无法丢弃")
	if bound:
		out.append("绑定物品")
	if description != "":
		out.append(description)
	return out
