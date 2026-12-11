extends Node3D
## 战斗测试场诊断探针（F-23 · 临时工具）：
##   1) 无敌保护下按住 move_forward 1 s，量实际位移（验证"刚出生不能动"）；
##   2) 强制死亡一次，检查尸体是否落地、装备槽 / 背包是否剥离。
## 用法：godot --headless --path <proj> res://games/duckov/tools/bt_probe.tscn

const BT := preload("res://games/duckov/scenes/battle_test.tscn")

var bt: Node3D
var _player: Player = null
var _phase := 0
var _t := 0.0
var _start_pos := Vector3.ZERO


func _ready() -> void:
	bt = BT.instantiate()
	add_child(bt)


func _physics_process(delta: float) -> void:
	_t += delta
	match _phase:
		0:
			if _t > 0.5:
				_player = bt.get_node("Player") as Player
				_player.get_attributes().health.invincible = true
				_start_pos = _player.global_position
				print("[bt-probe] pre-move: pos=%s walk_speed=%.2f run_speed=%.2f weight=%.1f stun=%.2f search_lock=%s dead=%s" % [
					_player.global_position, _player.get_attributes().walk_speed(),
					_player.get_attributes().run_speed(),
					_player.get_inventory().total_weight(),
					float(_player.get("_stun_time")), str(_player.get("_search_lock")),
					str(_player.is_dead())])
				Input.action_press("move_forward")
				_phase = 1
				_t = 0.0
		1:
			if _t > 1.0:
				Input.action_release("move_forward")
				print("[bt-probe] after 1.0s move: dist=%.2f pos=%s" % [
					_player.global_position.distance_to(_start_pos), _player.global_position])
				_player.get_attributes().health.invincible = false
				_phase = 2
				_t = 0.0
		2:
			_player.debug_suicide()
			_phase = 3
			_t = 0.0
		3:
			if _t > 0.6:
				print("[bt-probe] --- keep mode (default) ---")
				_report()
				# 再切回主游戏口径死一次：应当落尸体 + 剥装备
				_player.keep_equipment_on_death = false
				_phase = 4
				_t = 0.0
		4:
			_player.debug_suicide()
			_phase = 5
			_t = 0.0
		5:
			if _t > 0.6:
				print("[bt-probe] --- drop mode (toggle on) ---")
				_report()
				_phase = 6
				_t = 0.0
		6:
			# GM 冒烟：把移植过来的战斗相关回调全部跑一遍，抛错就进 stderr
			var gm := bt.get_node_or_null("BattleTestGm")
			if gm == null:
				print("[bt-probe] no GM node")
			else:
				gm.call("_cycle_difficulty")
				gm.call("_ai_stats")
				gm.call("_force_light", 0.15)
				gm.call("_force_light", -1.0)
				gm.call("_spawn_target")
				gm.call("_reset_targets")
				gm.call("_kill_targets")
				gm.call("_spawn_loot")
				gm.call("_clear_drops")
				gm.call("_fill_current_ammo")
				gm.call("_repair_all")
				gm.call("_noise_emit")
				gm.call("_noise_clear")
				gm.call("_teleport_aim")
			_phase = 7
			_t = 0.0
		7:
			if _t > 0.3:
				var sp: Vector3 = _player.get_spawn()
				BattleTestGm.teleport_to(_player, Vector2(sp.x, sp.z))
				print("[bt-probe] gm smoke done: pos=%s markers=%d" % [
					str(_player.global_position),
					get_tree().get_nodes_in_group("map_marker").size()])
				_aim0 = _player.get_aim_point()
				_yaw0 = float(_player.get("_facing_yaw"))
				_phase = 8
				_t = 0.0
		8:
			if _t > 0.5:
				var aim1: Vector3 = _player.get_aim_point()
				# headless 鼠标钉在屏幕 (0,0)：瞄准点应实时跟随（不再钉死原点），
				# 朝向也应转离初始 0 弧度
				print("[bt-probe] aim: t0=%s t1=%s tracking=%s yaw0=%.2f yaw1=%.2f" % [
					str(_aim0), str(aim1), str(aim0_differs(aim1)), _yaw0,
					float(_player.get("_facing_yaw"))])
				get_tree().quit()


var _aim0 := Vector3.ZERO
var _yaw0 := 0.0


func aim0_differs(now: Vector3) -> bool:
	return _aim0.distance_to(now) > 0.001 or _aim0 != Vector3.ZERO


func _report() -> void:
	var inv := _player.get_inventory()
	var eq := inv.equipment
	var parts: Array[String] = []
	for key in eq.slots:
		var st := eq.get_stack(int(key))
		if st != null and st.data != null:
			parts.append("%d=%s" % [int(key), st.data.display_name])
		else:
			parts.append("%d=-" % int(key))
	print("[bt-probe] equipment after death: ", " ".join(parts))
	var backpack_n := 0
	for i in inv.backpack.cells.size():
		if inv.backpack.get_stack(i) != null:
			backpack_n += 1
	print("[bt-probe] backpack stacks after death: %d" % backpack_n)
	print("[bt-probe] corpses in wreck group: %d" % get_tree().get_nodes_in_group("wreck").size())
	print("[bt-probe] hp=%.0f dead=%s pos=%s" % [
		_player.get_attributes().health.current_health, str(_player.is_dead()),
		str(_player.global_position)])
