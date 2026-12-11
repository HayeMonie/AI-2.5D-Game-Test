class_name PlayerMedicalState
extends Node
## 玩家医疗救助状态机（S-76 / S-77）。
##
## 自己这一侧负责倒地计时、受伤扣时和最终死亡；队友救助是目标身上的事务：
## 施救者调用 `begin_rescue / tick_rescue`，目标统一判定距离、读条、扣物和
## 复活。这样双人同时按 E 也只有一个事务能成功。
##
## 权威侧推进计时与结算；纯客户端只接收快照并维护表现倒计时。服务器上的
## PROXY（远端替身）同样跑权威逻辑，和现有输入重放模型一致。

signal changed
signal downed_started
signal final_death_requested

enum BodyState { ACTIVE, DOWNED, DEAD }
enum RescueMode { HANDS, AED }

## 状态机的可变字段只由本脚本的事务方法改写。外界读 `body_state` 仍走
## `_get()`，但赋值不再能绕过 `enter_downed / finish_rescue / respawn`。
var _body_state: BodyState = BodyState.ACTIVE
var _downed_remaining := 0.0
var _rescue_progress := 0.0
var _rescue_mode: RescueMode = RescueMode.HANDS
var _stabilized := false
## BUG-118/119：完整救援序号只由 finish_rescue() 递增，并写进快照末尾。
## 客户端权威包只能镜像新序号对应的 ACTIVE，不能自行从 DOWNED 迁过去。
const RESCUE_TOKEN_INDEX := 6
var _complete_rescue_seq := 0
var _last_mirrored_rescue_seq := 0
## BUG.45：权威状态包的单调序号。每次 snapshot() 取号 +1，客户端只接受
## 序号不小于当前已见值的包，挡住重放 / 晚到的旧 DOWNED 快照把 DEAD 拉回去。
## 只在末尾追加，旧客户端忽略多余项，协议版本无需升级。
const STATE_SEQ_INDEX := 7
var _state_seq := 0
## reset_after_respawn 的唯一闸门；UI / 姿态 / 快照 / 重连都拿不到。
var _player_respawn_gate := false
## V-58 ｜ 机载稳定：直升机把倒地队友装上来之后置位。
## **不是第四种 BodyState** —— 倒地仍然是 DOWNED（不能行动 / 不能开火 / 挨打
## 照常扣时），稳定只是把倒计时冻住：落地卸载后按剩余时间继续走。
## 稳定期间拒绝新的救助（`begin_rescue`），得先卸载。
var _player = null
var _rescuer = null
var _rescuer_id := 0
## 刚进入倒地的那次致死命中已经由 HealthComponent 结算，不要拿同一发伤害
## 再扣一次倒地时间。
var _ignore_next_hurt := false
var _last_emit_sec := -1

func _get(property: StringName) -> Variant:
	match property:
		&"body_state":
			return _body_state
		&"downed_remaining":
			return _downed_remaining
		&"rescue_progress":
			return _rescue_progress
		&"rescue_mode":
			return _rescue_mode
		&"stabilized":
			return _stabilized
		&"complete_rescue_seq":
			return _complete_rescue_seq
	return null


func _set(property: StringName, value: Variant) -> bool:
	match property:
		&"downed_remaining":
			# 只给测试夹具 / 调试推进倒计时用；状态迁移仍由 _process 判定。
			_downed_remaining = maxf(float(value), 0.0)
			return true
		&"body_state", &"rescue_progress", &"rescue_mode", &"stabilized", \
				&"complete_rescue_seq":
			# Object.set() 旧调用链同样不能改写事务字段 / 读条 / 稳定标记。
			return true
	return false


func _ready() -> void:
	_player = get_parent() as Player
	RescueTuning.boot()


func _process(delta: float) -> void:
	if _body_state != BodyState.DOWNED:
		return
	if _stabilized:
		# V-58 ｜ 机载稳定：倒计时冻结。受击照旧走 note_damage 扣时，
		# 最终死亡判定也照旧 —— 坠机不额外免伤，也不额外加罚。
		return
	# 客户端也把显示时间往下走，避免 20 Hz 状态包让 HUD 一跳一跳；真正的
	# 死亡结算仍然只在权威侧发。
	_downed_remaining = maxf(_downed_remaining - delta, 0.0)
	var sec := int(ceilf(_downed_remaining))
	if sec != _last_emit_sec:
		_last_emit_sec = sec
		changed.emit()
	if _downed_remaining <= 0.0 and _player != null and _player.simulates():
		_body_state = BodyState.DEAD
		changed.emit()
		final_death_requested.emit()


func is_active() -> bool:
	return _body_state == BodyState.ACTIVE


func is_downed() -> bool:
	return _body_state == BodyState.DOWNED


## BUG.45：DEAD 是权威终态；输入锁、复活裁决与 HUD 都必须认这一个真源。
func is_dead() -> bool:
	return _body_state == BodyState.DEAD


func is_stabilized() -> bool:
	return _stabilized


## V-58 ｜ 由载具侧（`VehicleMedevac`）调用。置位时打断正在进行的救助
## （人都被装上飞机了，读条无从继续）；解除后倒计时按剩余时间继续。
func set_stabilized(on: bool) -> void:
	if _stabilized == on:
		return
	_stabilized = on
	if on and _body_state == BodyState.DOWNED and _rescuer != null:
		cancel_rescue(null, "stabilized")
	changed.emit()


func remaining() -> float:
	return _downed_remaining


func rescuer_id() -> int:
	return _rescuer_id


func has_rescuer() -> bool:
	return _rescuer != null and is_instance_valid(_rescuer)


func enter_downed() -> void:
	if _body_state != BodyState.ACTIVE:
		return
	RescueTuning.boot()
	_body_state = BodyState.DOWNED
	_downed_remaining = RescueTuning.DOWNED_TIME
	_rescue_progress = 0.0
	_rescuer = null
	_rescuer_id = 0
	_ignore_next_hurt = true
	_last_emit_sec = int(ceilf(_downed_remaining))
	if _player != null:
		_player.on_downed_started()
	downed_started.emit()
	changed.emit()


## 倒地后的直接伤害：每 1 点最终伤害扣 0.2 秒；同时打断正在进行的救助。
func note_damage(info: DamageInfo) -> void:
	if _body_state != BodyState.DOWNED or info == null or _player == null:
		return
	if not _player.simulates():
		return
	if _ignore_next_hurt:
		_ignore_next_hurt = false
		return
	var dmg := maxf(info.final_damage, 0.0)
	if dmg <= 0.0:
		return
	cancel_rescue(null, "target_hit")
	_downed_remaining = maxf(
		_downed_remaining - dmg * RescueTuning.DOWNED_DAMAGE_TIME_SCALE, 0.0)
	changed.emit()
	if _downed_remaining <= 0.0:
		_body_state = BodyState.DEAD
		changed.emit()
		final_death_requested.emit()


func begin_rescue(rescuer, mode: RescueMode) -> Dictionary:
	if _player == null or rescuer == null or not is_instance_valid(rescuer):
		return {"ok": false, "why": "施救者无效"}
	if _stabilized:
		return {"ok": false, "why": "目标已机载稳定，需先卸载"}
	if _body_state != BodyState.DOWNED:
		return {"ok": false, "why": "目标没有倒地"}
	if rescuer == _player or rescuer.is_downed() or rescuer.is_dead():
		return {"ok": false, "why": "无法自救"}
	if not _same_team(_player, rescuer):
		return {"ok": false, "why": "只能救助己方队友"}
	if _player.global_position.distance_to(rescuer.global_position) \
			> RescueTuning.REVIVE_RANGE + 0.001:
		return {"ok": false, "why": "距离太远"}
	if _rescuer != null and _rescuer != rescuer:
		return {"ok": false, "why": "已有队友正在救助"}
	if mode == RescueMode.AED and not rescuer.has_aed():
		return {"ok": false, "why": "需要除颤仪"}
	_rescuer = rescuer
	_rescuer_id = maxi(rescuer.net_id, 0)
	_rescue_mode = mode
	_rescue_progress = 0.0
	changed.emit()
	return {"ok": true, "why": ""}


func tick_rescue(rescuer, delta: float) -> void:
	if _player == null or _body_state != BodyState.DOWNED \
			or _rescuer == null or _rescuer != rescuer:
		return
	if rescuer == null or not is_instance_valid(rescuer) \
			or rescuer.is_downed() or rescuer.is_dead():
		cancel_rescue(rescuer, "rescuer_down")
		return
	if _player.global_position.distance_to(rescuer.global_position) \
			> RescueTuning.REVIVE_BREAK_RANGE:
		cancel_rescue(rescuer, "out_of_range")
		return
	var total := RescueTuning.AED_TIME if _rescue_mode == RescueMode.AED \
		else RescueTuning.REVIVE_TIME
	_rescue_progress = clampf(_rescue_progress + delta / maxf(total, 0.001), 0.0, 1.0)
	changed.emit()
	if _rescue_progress >= 1.0:
		finish_rescue()


func cancel_rescue(rescuer = null, reason := "") -> void:
	if _rescuer == null:
		return
	if rescuer != null and rescuer != _rescuer:
		return
	var old_rescuer = _rescuer
	_rescuer = null
	_rescuer_id = 0
	_rescue_progress = 0.0
	changed.emit()
	if old_rescuer != null and is_instance_valid(old_rescuer):
		old_rescuer.on_rescue_cancelled(_player, reason)


## DOWNED→ACTIVE 的唯一业务出口：完成读条后调用 player.revive_from_downed()。
func finish_rescue() -> void:
	if _body_state != BodyState.DOWNED or _rescue_progress < 1.0:
		return
	var rescuer = _rescuer
	if rescuer == null or not is_instance_valid(rescuer) or _player == null:
		cancel_rescue(rescuer, "rescuer_invalid")
		return
	var mode := _rescue_mode
	var ratio := RescueTuning.AED_RATIO if mode == RescueMode.AED \
		else RescueTuning.REVIVE_RATIO
	if mode == RescueMode.AED and not rescuer.consume_aed():
		cancel_rescue(rescuer, "aed_missing")
		return
	_rescuer = null
	_rescuer_id = 0
	_rescue_progress = 0.0
	_body_state = BodyState.ACTIVE
	_downed_remaining = 0.0
	_stabilized = false
	_complete_rescue_seq += 1
	_last_mirrored_rescue_seq = _complete_rescue_seq
	_player_respawn_gate = true
	changed.emit()
	_player.revive_from_downed(ratio, mode, rescuer)
	_player_respawn_gate = false


func reset_after_respawn() -> void:
	if not _player_respawn_gate:
		return
	_player_respawn_gate = false
	_body_state = BodyState.ACTIVE
	_downed_remaining = 0.0
	_rescue_progress = 0.0
	_stabilized = false
	_rescuer = null
	_rescuer_id = 0
	_ignore_next_hurt = false
	_last_emit_sec = -1
	changed.emit()


## BUG.45：外部已裁决最终死亡时把状态机推到 DEAD（GM kill / 权威收口）。
## 不 emit final_death_requested，避免 _finalize_death() 递归。
func converge_to_dead() -> void:
	if _body_state == BodyState.DEAD:
		return
	_body_state = BodyState.DEAD
	_downed_remaining = 0.0
	_rescue_progress = 0.0
	_rescuer = null
	_rescuer_id = 0
	_stabilized = false
	_ignore_next_hurt = false
	changed.emit()


## 供 Player 的完整复活 / respawn 事务打开闸门；本方法不写状态。
func begin_player_respawn() -> void:
	_player_respawn_gate = true


## 供 Player 的完整权威复活事务读取并推进凭证；不写 body_state。
func advance_authoritative_rescue_token(token: int) -> bool:
	if token <= _last_mirrored_rescue_seq:
		return false
	_last_mirrored_rescue_seq = token
	_complete_rescue_seq = token
	return true


func snapshot() -> Array:
	# V-58 第 6 位 = 稳定标记；BUG-118 第 7 位 = 完整救援序号；
	# BUG.45 第 8 位 = 单调状态序号。只在末尾追加，旧客户端忽略多余项。
	_state_seq += 1
	return [
		int(_body_state),
		_downed_remaining,
		_rescuer_id,
		_rescue_progress,
		int(_rescue_mode),
		1 if _stabilized else 0,
		_complete_rescue_seq,
		_state_seq,
	]


## DOWNED→ACTIVE 必须带 finish_rescue() 递增的序号，并由 Player 完成血量、
## 倒地标记与姿态的完整复活事务。其它 ACTIVE 包一律留在 DOWNED。
## BUG.45：DEAD 是权威终态，只有完整复活事务能退出；旧序号包一律丢弃。
func apply_snapshot(snap: Array, authority := false) -> void:
	if snap.size() < 5:
		return
	var old := _body_state
	var incoming: BodyState = clampi(int(snap[0]), BodyState.ACTIVE, BodyState.DEAD)
	var rescue_seq := int(snap[RESCUE_TOKEN_INDEX]) if snap.size() > RESCUE_TOKEN_INDEX else 0
	var incoming_seq := int(snap[STATE_SEQ_INDEX]) if snap.size() > STATE_SEQ_INDEX else -1
	# 重放 / 晚到 / 乱序的旧序号包，不能把已收敛的状态往回拉。
	if incoming_seq >= 0 and incoming_seq < _state_seq:
		changed.emit()
		return
	if old == BodyState.DEAD and incoming != BodyState.DEAD:
		# 合法出口只有两类：net_respawn() 走 reset_after_respawn()；或客户端
		# 错过 _cli_respawn 时凭「新的权威 ACTIVE 包」走完整镜像复活事务。
		if not (authority and incoming == BodyState.ACTIVE \
				and incoming_seq > _state_seq and _player != null \
				and _player.has_method("mirror_authoritative_respawn") \
				and bool(_player.call("mirror_authoritative_respawn", snap))):
			changed.emit()
			return
	if old == BodyState.DOWNED and incoming == BodyState.ACTIVE:
		if not authority or rescue_seq <= _last_mirrored_rescue_seq \
				or _player == null or not _player.has_method("complete_medical_revival") \
				or not bool(_player.call("complete_medical_revival", snap)):
			changed.emit()
			return
	_body_state = incoming
	_downed_remaining = maxf(float(snap[1]), 0.0)
	_rescuer_id = int(snap[2])
	_rescue_progress = clampf(float(snap[3]), 0.0, 1.0)
	var incoming_mode: RescueMode = clampi(int(snap[4]), RescueMode.HANDS, RescueMode.AED)
	_rescue_mode = incoming_mode
	_stabilized = bool(int(snap[5])) if snap.size() >= 6 else false
	if incoming_seq >= 0:
		_state_seq = maxi(_state_seq, incoming_seq)
	if old != _body_state:
		if _body_state == BodyState.DOWNED and _player != null:
			_player.on_downed_started()
			downed_started.emit()
	changed.emit()


## 兼容旧调用：快照本身不再发复活许可。
func consume_authoritative_revive() -> bool:
	return false


func _same_team(a, b) -> bool:
	if a == null or b == null:
		return false
	var fa := FactionDefs.faction_of(a)
	var fb := FactionDefs.faction_of(b)
	if fa == "" or fb == "":
		return true
	return fa == fb
