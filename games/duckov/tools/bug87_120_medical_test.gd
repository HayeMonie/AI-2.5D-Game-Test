extends Node3D
## BUG-87/88/89 + BUG-118/119/120：药品权威回执与倒地救援出口的同源自检。
## 两个 InventoryComponent 分别扮演权威侧与客户端侧，避免依赖真网络进程。

const PLAYER_SCENE := preload("res://games/duckov/scenes/player.tscn")
const STARTING_KIT := preload("res://games/duckov/scripts/starting_kit.gd")

var _results: Array[bool] = []
var _failed: Array[String] = []
var _target: Player = null
var _rescuer: Player = null


func _ready() -> void:
	ItemDefs.boot()
	ItemRegistry.reload()
	RescueTuning.boot()
	_test_offline_medicine()
	_test_dual_endpoint_medicine()
	_test_starting_kit_authority()
	_build_world()
	_target = _spawn_player(Vector3.ZERO, 87)
	_rescuer = _spawn_player(Vector3(1.0, 0.0, 0.0), 88)
	_test_downed_authority_escape()
	_test_finish_rescue()
	_test_dead_respawn()
	_finish()


func _check(name: String, ok: bool, detail := "") -> void:
	_results.append(ok)
	if not ok:
		_failed.append(name)
	print("[bug87-120] %s %s %s" % [name, "PASS" if ok else "FAIL", detail])


func _finish() -> void:
	var total := _results.size()
	var failed := 0
	for ok in _results:
		if not ok:
			failed += 1
	print("[bug87-120] 断言=%d 失败=%d" % [total, failed])
	if not _failed.is_empty():
		print("[bug87-120] 失败项: %s" % "、".join(_failed))
	get_tree().quit(0 if failed == 0 else 1)


func _new_holder(with_health := false) -> Node:
	var holder := Node.new()
	add_child(holder)
	if with_health:
		var hp := HealthComponent.new()
		hp.name = "Health"
		hp.base_max_health = 100.0
		holder.add_child(hp)
		hp.current_health = 35.0
	var inv := InventoryComponent.new()
	inv.name = "InventoryComponent"
	holder.add_child(inv)
	return holder


func _inv(holder: Node) -> InventoryComponent:
	return holder.get_node("InventoryComponent") as InventoryComponent


func _health(holder: Node) -> HealthComponent:
	return holder.get_node_or_null("Health") as HealthComponent


func _stock(inv: InventoryComponent, id: String, count: int) -> int:
	var data := ItemRegistry.item_by_id(id)
	inv.pickup(data, count)
	return inv.backpack.first_index_of(data)


func _watch(inv: InventoryComponent) -> Array:
	var out := []
	inv.notice.connect(func(text: String) -> void: out.append({"type": "notice", "text": text}))
	inv.use_settled.connect(func(effects: Dictionary) -> void:
		out.append({"type": "settled", "effects": effects}))
	return out


func _test_offline_medicine() -> void:
	var holder := _new_holder(true)
	var inv := _inv(holder)
	var hp := _health(holder)
	var events := _watch(inv)
	var kit := ItemRegistry.item_by_id("med_medkit")
	var idx := _stock(inv, "med_medkit", 2)
	var hp0 := hp.current_health
	var ok := inv.use_cell(idx)
	var settled: Dictionary = {}
	for e in events:
		var row := e as Dictionary
		if str(row.get("type", "")) == "settled":
			settled = row.get("effects", {}) as Dictionary
	var notice := ""
	for e in events:
		var row2 := e as Dictionary
		if str(row2.get("type", "")) == "notice":
			notice = str(row2.get("text", ""))
	var healed := hp.current_health - hp0
	_check("单机药品立即结算且物品只扣一次",
		ok and is_equal_approx(healed, kit.use_heal) and inv.backpack.count_of(kit) == 1,
		"hp=%.1f→%.1f n=%d" % [hp0, hp.current_health, inv.backpack.count_of(kit)])
	_check("单机 notice 数值等于真实回血量",
		notice.contains("生命 +%.0f" % healed) and is_equal_approx(float(settled.get("healed", -1.0)), healed),
		notice)
	_check("单机 use_settled 含权威血量/物品/飘字",
		bool(settled.get("ok", false)) and str(settled.get("item_id", "")) == "med_medkit" \
			and is_equal_approx(float(settled.get("hp_ratio", -1.0)), hp.health_ratio()) \
			and int(settled.get("pack_count", -1)) == 1 \
			and str(settled.get("notice", "")) == notice,
		"hp_ratio=%.2f pack=%d" % [float(settled.get("hp_ratio", -1.0)), int(settled.get("pack_count", -1))])
	var bandage_idx := _stock(inv, "med_bandage", 2)
	var began := inv.begin_use(bandage_idx)
	var hp_before := hp.current_health
	var done := inv.tick_use(ItemRegistry.item_by_id("med_bandage").use_time)
	var timed_events := 0
	for e in events:
		var row3 := e as Dictionary
		if str(row3.get("type", "")) == "settled" and str((row3.get("effects", {}) as Dictionary).get("item_id", "")) == "med_bandage":
			timed_events += 1
	_check("单机读条成功同样只结算一次并发回执",
		began and done and timed_events == 1 and hp.current_health > hp_before,
		"done=%s events=%d hp=%.1f→%.1f" % [str(done), timed_events, hp_before, hp.current_health])
	holder.queue_free()
	kit = null


func _test_dual_endpoint_medicine() -> void:
	var server_holder := _new_holder(true)
	var client_holder := _new_holder(true)
	var server := _inv(server_holder)
	var client := _inv(client_holder)
	var server_hp := _health(server_holder)
	var client_hp := _health(client_holder)
	var events := _watch(server)
	var client_events := _watch(client)
	var kit := ItemRegistry.item_by_id("med_medkit")
	var server_idx := _stock(server, "med_medkit", 2)
	var client_idx := _stock(client, "med_medkit", 2)
	var server_hp0 := server_hp.current_health
	var client_hp0 := client_hp.current_health
	var kit_heal := kit.use_heal
	var requested: Dictionary = {}
	_check("权威侧 use_cell 成功", server.use_cell(server_idx),
		"hp=%.1f" % server_hp.current_health)
	for e in events:
		var row := e as Dictionary
		if str(row.get("type", "")) == "settled":
			requested = (row.get("effects", {}) as Dictionary).duplicate(true)
	requested["req"] = 87120
	var used := client.apply_authoritative_use(client_idx, requested)
	var notice_count := 0
	var settled_count := 0
	for e in client_events:
		var row2 := e as Dictionary
		if str(row2.get("type", "")) == "notice":
			notice_count += 1
		if str(row2.get("type", "")) == "settled":
			settled_count += 1
	_check("客户端真实 Health 与权威侧一致",
		is_equal_approx(server_hp.current_health, client_hp.current_health) \
			and is_equal_approx(server_hp0 + kit_heal, client_hp.current_health),
		"server=%.1f client=%.1f" % [server_hp.current_health, client_hp.current_health])
	_check("客户端物品数量与权威侧一致且单扣一次",
		client.backpack.count_of(kit) == server.backpack.count_of(kit) \
			and client.backpack.count_of(kit) == 1 and int(used.get("cost", -1)) == 1,
		"server=%d client=%d cost=%d" % [server.backpack.count_of(kit), client.backpack.count_of(kit), int(used.get("cost", -1))])
	_check("客户端飘字文本同源且只由 NetService 发一次",
		notice_count == 0 and settled_count == 0 \
			and str(used.get("notice", "")) == str(requested.get("notice", "")),
		"notice=%s local_notice=%d local_settled=%d" % [str(used.get("notice", "")), notice_count, settled_count])
	var replay := client.apply_authoritative_use(client_idx, requested)
	var pack_rows: Array = []
	for i in client.backpack.cells.size():
		var s := client.backpack.get_stack(i)
		pack_rows.append(null if s == null or s.is_empty() else [s.data.id, s.count, s.durability, s.generation])
	_check("重复回执 + 权威 pack_rows 覆盖不再产生差异",
		bool(replay.get("ok", false)) and bool(replay.get("duplicate", false)) \
			and int(replay.get("cost", -1)) == 0 \
			and client.backpack.count_of(kit) == 1 \
			and is_equal_approx(client_hp.current_health, server_hp.current_health) \
			and str(pack_rows).contains("med_medkit"),
		"cost=%d n=%d" % [int(replay.get("cost", -1)), client.backpack.count_of(kit)])
	_check("双端飘字数值等于两端真实回血量",
		is_equal_approx(float(requested.get("healed", -1.0)), server_hp.current_health - server_hp0) \
			and is_equal_approx(float(used.get("healed", -1.0)), client_hp.current_health - client_hp0) \
			and str(requested.get("notice", "")).contains("生命 +%.0f" % float(requested.get("healed", 0.0))),
		"server=%.1f client=%.1f" % [server_hp.current_health - server_hp0, client_hp.current_health - client_hp0])
	server_holder.queue_free()
	client_holder.queue_free()


func _build_world() -> void:
	var floor := StaticBody3D.new()
	floor.collision_layer = 1
	floor.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(30.0, 0.5, 30.0)
	shape.shape = box
	shape.position = Vector3(0.0, -0.25, 0.0)
	floor.add_child(shape)
	add_child(floor)


func _test_starting_kit_authority() -> void:
	var holder := _new_holder(true)
	var inv := _inv(holder)
	STARTING_KIT.seed(inv)
	var bandage := ItemRegistry.item_by_id("med_bandage")
	var ids := STARTING_KIT.quick_ids(inv)
	_check("权威开局套件播种药品且四个快捷栏按 item_id 绑定",
		inv.backpack.count_of(bandage) >= 3 and ids.size() == ItemDefs.QUICK_SLOTS \
			and ids[0] == "med_bandage" and ids[1] == "med_medkit" \
			and ids[2] == "food_apple" and ids[3] == "drink_water",
		"pack=%d quick=%s" % [inv.backpack.count_of(bandage), str(ids)])
	# 模拟 _cli_pack 按格覆盖：所有 ItemStack 已经换实例，快捷栏必须按 id 重绑。
	var rows: Array = []
	for i in inv.backpack.cells.size():
		var old := inv.backpack.get_stack(i)
		rows.append(null if old == null or old.is_empty() else [
			old.data.id, old.count, old.durability, old.generation])
	for i in inv.backpack.cells.size():
		var old2 := inv.backpack.get_stack(i)
		if old2 == null or old2.is_empty():
			inv.backpack.cells[i] = null
			continue
		inv.backpack.cells[i] = ItemStack.new(old2.data, old2.count)
	STARTING_KIT.apply_quick_ids(inv, ids)
	var rebound := inv.quick_stack(0)
	_check("权威 pack_rows 覆盖后快捷栏重新绑定本进程 ItemStack",
		rebound != null and rebound.data.id == "med_bandage" \
			and inv.backpack.first_index_of(rebound.data) >= 0 \
			and str(STARTING_KIT.quick_ids(inv)) == str(ids),
		"rows=%d quick=%s" % [rows.size(), str(STARTING_KIT.quick_ids(inv))])
	var fake := {"notice": "使用 止血绷带：生命 +12", "healed": 12.0}
	var server_delta := 0.0
	_check("有牙：假 +12 回执而服务器零回血不能判 PASS",
		not _acceptance(fake, server_delta))
	holder.queue_free()


func _acceptance(effects: Dictionary, server_delta: float) -> bool:
	return float(effects.get("healed", 0.0)) > 0.0 and server_delta > 0.0 \
		and is_equal_approx(float(effects.get("healed", 0.0)), server_delta) \
		and str(effects.get("notice", "")).contains("生命 +12")


func _spawn_player(pos: Vector3, id: int) -> Player:
	var p := PLAYER_SCENE.instantiate() as Player
	p.stock_vehicle_supplies = false
	p.keep_equipment_on_death = false
	p.net_id = id
	p.position = pos
	add_child(p)
	p.add_to_group(NetDefs.GROUP_LOCAL)
	p.set_process(false)
	p.set_physics_process(false)
	var med := p.get_medical_state()
	if med != null:
		med.set_process(false)
	return p


func _reset_down(p: Player, pos: Vector3) -> void:
	p.net_respawn(pos)
	p.get_attributes().hit(9999.0)


func _test_downed_authority_escape() -> void:
	_reset_down(_target, Vector3.ZERO)
	var med := _target.get_medical_state()
	var fake := _target.get_medical_snapshot()
	fake[0] = PlayerMedicalState.BodyState.ACTIVE
	fake[1] = 0.0
	_target.net_apply_medical(fake, true)
	_check("旧 apply_snapshot 越权注回时权威 ACTIVE 仍被拒",
		med.is_downed() and _target.is_downed() and not med.consume_authoritative_revive())
	_target.on_revived_pose()
	med.reset_after_respawn()
	_check("姿态恢复与单独 reset_after_respawn 均无法变成可行动",
		med.is_downed() and _target.is_downed() \
			and is_zero_approx(_target._move_vec().length()) \
			and not _target._pressed("fire"))
	_target.net_respawn(Vector3.ZERO)


func _test_finish_rescue() -> void:
	var aed := ItemRegistry.item_by_id("med_aed")
	_rescuer.get_inventory().pickup(aed, 1)
	_reset_down(_target, Vector3.ZERO)
	var med := _target.get_medical_state()
	var ok := _rescuer.try_rescue(_target, PlayerMedicalState.RescueMode.AED)
	for _i in range(int(ceil(RescueTuning.AED_TIME * 60.0)) + 4):
		if not med.is_downed():
			break
		med.tick_rescue(_rescuer, 1.0 / 60.0)
	_check("finish_rescue 是 DOWNED→ACTIVE 唯一出口并恢复 50%",
		ok and med.is_active() and is_equal_approx(_target.health_ratio(), 0.50) \
			and int(med.get("complete_rescue_seq")) >= 1,
		"state=%d hp=%.2f seq=%d" % [int(med.body_state), _target.health_ratio(), int(med.get("complete_rescue_seq"))])
	_check("AED 成功只扣一台且拉起后无免伤窗",
		not _rescuer.has_aed() and not _target.get_attributes().health.invincible)
	var hp_before := _target.health_ratio()
	_target.get_attributes().hit(7.0)
	_check("AED 拉起后立即可再次受伤",
		_target.health_ratio() < hp_before,
		"hp=%.3f→%.3f" % [hp_before, _target.health_ratio()])
	_reset_down(_target, Vector3.ZERO)
	var ok2 := _rescuer.try_rescue(_target, PlayerMedicalState.RescueMode.HANDS)
	for _j in range(int(ceil(RescueTuning.REVIVE_TIME * 60.0)) + 4):
		if not _target.get_medical_state().is_downed():
			break
		_target.get_medical_state().tick_rescue(_rescuer, 1.0 / 60.0)
	_check("空手扶起恢复 30% 且立即可再次受伤",
		ok2 and is_equal_approx(_target.health_ratio(), 0.30) \
			and not _target.get_attributes().health.invincible,
		"hp=%.2f" % _target.health_ratio())
	var hp2 := _target.health_ratio()
	_target.get_attributes().hit(6.0)
	_check("空手扶起后再次受伤生效", _target.health_ratio() < hp2,
		"hp=%.3f→%.3f" % [hp2, _target.health_ratio()])


func _test_dead_respawn() -> void:
	_reset_down(_target, Vector3.ZERO)
	var med := _target.get_medical_state()
	var corpse_before := get_tree().get_nodes_in_group("wreck").size()
	med.downed_remaining = 0.01
	med._process(0.02)
	_check("倒计时归零走完整 DEAD/respawn 并落尸",
		med.is_active() and is_equal_approx(_target.health_ratio(), 1.0) \
			and get_tree().get_nodes_in_group("wreck").size() > corpse_before,
		"state=%d hp=%.2f corpse=%d" % [int(med.body_state), _target.health_ratio(),
			get_tree().get_nodes_in_group("wreck").size() - corpse_before])
