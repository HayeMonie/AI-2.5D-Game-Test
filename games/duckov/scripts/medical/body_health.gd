extends RefCounted
## 七个部位分摊现有生命池。部位归零、溢出伤害及治疗不改变总血量规则。
const Damage := preload("res://games/duckov/scripts/damage_info.gd")

enum Part { HEAD, CHEST, ABDOMEN, LEFT_ARM, RIGHT_ARM, LEFT_LEG, RIGHT_LEG }
const SHARES := [0.15, 0.15, 0.15, 0.125, 0.125, 0.15, 0.15]
const COUNT := Part.RIGHT_LEG + 1
const LOWER_BODY_Y := 0.22

var _maximum := 0.0
var _hp := PackedFloat32Array()


static func hit_region(part: int, contact: Vector3 = Vector3.INF) -> int:
	match part:
		Damage.HitPart.HEAD: return Part.HEAD
		Damage.HitPart.CHEST: return Part.CHEST
		Damage.HitPart.ABDOMEN:
			# 腹部碰撞体覆盖下半身。在它内部按接触高度与左右区分双腿。
			if contact.is_finite() and contact.length_squared() > 0.0001 and contact.y <= LOWER_BODY_Y:
				return Part.LEFT_LEG if contact.x < 0.0 else Part.RIGHT_LEG
			return Part.ABDOMEN
		Damage.HitPart.WING:
			if contact.is_finite() and absf(contact.x) > 0.02:
				return Part.LEFT_ARM if contact.x < 0.0 else Part.RIGHT_ARM
	return -1


func capacity(part: int) -> float:
	return _maximum * SHARES[part]


func current(part: int) -> float:
	return _hp[part]


func reset(total: float, maximum: float) -> void:
	_maximum = maxf(maximum, 0.0)
	_hp.resize(COUNT)
	var clamped := clampf(total, 0.0, _maximum)
	for i in COUNT:
		_hp[i] = clamped * SHARES[i]


func update(total: float, maximum: float, part := -1) -> void:
	if _hp.size() != COUNT:
		reset(total, maximum)
		return
	var cap := maxf(maximum, 0.0)
	if cap <= 0.0 or total <= 0.0 or total >= cap:
		reset(total, cap)
		return
	if not is_equal_approx(cap, _maximum):
		var scale := cap / _maximum if _maximum > 0.0 else 0.0
		for i in COUNT:
			_hp[i] *= scale
		_maximum = cap
	var sum := 0.0
	for value in _hp:
		sum += value
	var delta := total - sum
	if absf(delta) < 0.00004:
		return
	if delta < 0.0:
		var loss := -delta
		if part >= 0 and part < COUNT:
			var local_loss := minf(loss, _hp[part])
			_hp[part] -= local_loss
			loss -= local_loss
			sum -= local_loss
		# 伤害无明确部位或超出该部位剩余量时，按其它存量分摊。
		if loss > 0.0 and sum > 0.0:
			var keep := clampf(1.0 - loss / sum, 0.0, 1.0)
			for i in COUNT:
				_hp[i] *= keep
	else:
		# 普通药品恢复总血量；回血量按各部位缺额分配，不设新治疗规则。
		var gain := clampf(delta / maxf(_maximum - sum, 0.001), 0.0, 1.0)
		for i in COUNT:
			_hp[i] = lerpf(_hp[i], capacity(i), gain)


func snapshot() -> PackedFloat32Array:
	var values := PackedFloat32Array([_maximum])
	values.append_array(_hp)
	return values


func apply_snapshot(values: PackedFloat32Array) -> void:
	if values.size() != COUNT + 1 or not is_finite(values[0]) or values[0] <= 0.0:
		return
	for i in COUNT:
		if not is_finite(values[i + 1]):
			return
	_maximum = values[0]
	_hp.resize(COUNT)
	for i in COUNT:
		_hp[i] = clampf(values[i + 1], 0.0, capacity(i))
