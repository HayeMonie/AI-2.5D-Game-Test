class_name BuffManager
extends Node
## buff 管理器。对应 `Duckov\Buffs\CharacterBuffManager.cs`：
##   * 同 id 再来一次 = 刷新时间 + 叠层（不超过 maxLayers）
##   * 有 exclusiveTag 的，同一 tag 只留一个（加之前先按 tag 清掉旧的）
##   * limitedLifeTime 的到点自动移除
##
## buff 挂上去时把 `BuffData.modifiers` 塞进 CharacterStats，撤下来时按 source
## （就是 buff 实例本身）整批撤掉，所以属性值和 buff 永远同步。
##
## 持续伤害（流血 / 骨裂 / 饥饿）本体是 Effect 每隔 `period` 秒打一次
## realDamage，这里让实例自己攒计时，攒够一次发一次 `dot_tick` 信号，
## 由 AttributesComponent 转成 DamageInfo 交给 HealthComponent 结算。

signal changed
## 一次持续伤害；`info` 已经填好伤害值 / 穿甲 / 无视护甲，直接 hurt 即可。
signal dot_tick(info: DamageInfo)

@export var stats: CharacterStats = null

var _buffs: Array[BuffInstance] = []


func _process(delta: float) -> void:
	if _buffs.is_empty():
		return
	var expired: Array[BuffInstance] = []
	for b in _buffs:
		var inst := b as BuffInstance
		inst.tick(delta)
		_emit_dot(inst)
		if inst.is_out_of_time():
			expired.append(inst)
	for b in expired:
		remove(b, false)
	if not expired.is_empty():
		changed.emit()


## 把攒够的持续伤害次数发成 DamageInfo。按层数打：3 层流血就是每跳 3 点。
func _emit_dot(inst: BuffInstance) -> void:
	if inst == null or inst.data == null or not inst.data.has_dot():
		return
	var ticks := inst.take_dot_ticks()
	for _i in ticks:
		var info := DamageInfo.new()
		info.damage_value = inst.data.dot_damage * float(inst.layers)
		info.damage_type = DamageInfo.DamageType.REAL
		info.armor_piercing = inst.data.dot_armor_piercing
		info.ignore_armor = inst.data.dot_ignore_armor
		info.ignore_raid_rules = inst.data.dot_ignore_raid_rules
		info.add_element(WeaponDefs.Element.PHYSICS, 1.0)
		dot_tick.emit(info)


# ---------------------------------------------------------------- 增删

## 挂一个 buff。返回挂上去的实例（可能是叠层后的旧实例）。
func add(data: BuffData) -> BuffInstance:
	if data == null:
		return null
	var exist := get_by_id(data.id)
	if exist != null:
		exist.refresh(data)
		_rescale(exist)
		changed.emit()
		return exist
	# 独占 tag：优先级低的让位
	if data.exclusive_tag != BuffData.ExclusiveTag.NOT_EXCLUSIVE:
		var same := get_by_tag(data.exclusive_tag)
		if same != null:
			var keep := _should_replace(same, data)
			if keep:
				remove(same, false)
			else:
				return same
	var inst := BuffInstance.new(data)
	_buffs.append(inst)
	_apply(inst)
	changed.emit()
	return inst


func remove(inst: BuffInstance, one_layer: bool) -> void:
	if inst == null:
		return
	if one_layer and inst.layers > 1:
		inst.layers -= 1
		_rescale(inst)
		changed.emit()
		return
	# Godot 4 的 Array.erase 返回 void，先 has 再删
	if not _buffs.has(inst):
		return
	_buffs.erase(inst)
	_unapply(inst)
	changed.emit()


func remove_by_id(buff_id: int, one_layer := false) -> void:
	var b := get_by_id(buff_id)
	if b != null:
		remove(b, one_layer)


## 按独占 tag 清掉（负重换档、喝药解流血都走这个）。
func remove_by_tag(tag: BuffData.ExclusiveTag, one_layer := false) -> void:
	var hit: Array[BuffInstance] = []
	for b in _buffs:
		if (b as BuffInstance).data.exclusive_tag == tag:
			hit.append(b as BuffInstance)
	for b in hit:
		remove(b, one_layer)


func clear() -> void:
	for b in _buffs:
		_unapply(b as BuffInstance)
	_buffs.clear()
	changed.emit()


# ---------------------------------------------------------------- 查询

func all() -> Array[BuffInstance]:
	return _buffs.duplicate()


func get_by_id(buff_id: int) -> BuffInstance:
	for b in _buffs:
		if (b as BuffInstance).data.id == buff_id:
			return b as BuffInstance
	return null


func get_by_tag(tag: BuffData.ExclusiveTag) -> BuffInstance:
	if tag == BuffData.ExclusiveTag.NOT_EXCLUSIVE:
		return null
	for b in _buffs:
		if (b as BuffInstance).data.exclusive_tag == tag:
			return b as BuffInstance
	return null


func has(buff_id: int) -> bool:
	return get_by_id(buff_id) != null


# ---------------------------------------------------------------- 内部

func _apply(inst: BuffInstance) -> void:
	if stats == null:
		return
	for m in inst.data.modifiers:
		var mod := m as CharStatMod
		var copy := CharStatMod.new(mod.stat, mod.type, 0.0, inst)
		inst.applied.append(copy)
		stats.add_modifier(copy)
	_rescale(inst)


## 本体 `ModifierAction.OnBuffLayerChanged()`：修饰器的数值 = 定义值 × 层数。
## 所以伤口 2 层就是 MaxHealth -20，不是 -10。
func _rescale(inst: BuffInstance) -> void:
	if stats == null or inst == null or inst.data == null:
		return
	for i in inst.applied.size():
		var src := inst.data.modifiers[i] as CharStatMod
		var copy := inst.applied[i] as CharStatMod
		copy.value = src.value * float(inst.layers)
		stats.mark_dirty(StringName(copy.stat))


func _unapply(inst: BuffInstance) -> void:
	if stats == null:
		return
	for m in inst.applied:
		stats.remove_modifier(m as CharStatMod)
	inst.applied.clear()


## 本体：优先级高的赢；同优先级比剩余时间；都不限时长就后来的赢。
func _should_replace(old: BuffInstance, incoming: BuffData) -> bool:
	if incoming.exclusive_tag_priority != old.data.exclusive_tag_priority:
		return incoming.exclusive_tag_priority > old.data.exclusive_tag_priority
	var old_left := old.remaining()
	var new_left := incoming.total_life_time
	if old.data.limited_life_time and incoming.limited_life_time:
		return new_left >= old_left
	if not old.data.limited_life_time:
		return false
	return true
