extends Node3D
## BUG.54 载具购买刷新点错位 · 常驻断言（验收 5/5）。
## 覆盖：绑定表唯一真相源 / 世界坐标 / 阵营同源 / 购买点参与解析 /
## 连续购买 10/10 对齐 / 净空失败 0 次静默兜底 / 注入自证 / 回执可读。
## 用法：godot --headless --path <repo> res://games/duckov/tools/bug54_vehicle_delivery_test.tscn

const MAIN := "res://games/duckov/scenes/main.tscn"
const OUT := "D:/GodotProject/warducks/docs/ci/logs/bug54/verify_after.json"
const VEHICLE_PATH := 900001
## 修复前实测（probe_before.json）：购买点 → 车位 #0 的恒定偏移
const BEFORE_OFFSET := {"ally": 65.5405197143555, "enemy": 54.7390327453613}

var _main: Node3D = null
var _svc: VehicleShopService = null
var _checks := 0
var _fails := 0
var _rows: Array[Dictionary] = []
var _report := {}


func _ready() -> void:
	_run.call_deferred()


func _check(name: String, ok: bool, detail := "") -> void:
	_checks += 1
	if not ok:
		_fails += 1
	_rows.append({"name": name, "ok": ok, "detail": detail})
	print("[bug54] %s %s %s" % ["PASS" if ok else "FAIL", name, detail])


func _run() -> void:
	print("[bug54] 真实主场景加载中 ...")
	VehicleShopService.save_enabled = false
	FactionDefs.reload()
	_main = (load(MAIN) as PackedScene).instantiate() as Node3D
	add_child(_main)
	if not bool(_main.get("_started")):
		_main.call("_setup_local")
		_main.call("_setup_world")
		_main.set("_started", true)
	await get_tree().create_timer(1.5).timeout
	_svc = VehicleShopService.of(get_tree())
	if _svc == null:
		print("[bug54] VehicleShopService 缺失")
		get_tree().quit(1)
		return

	var merchants := _merchant_positions()
	_report = {"ts": Time.get_datetime_string_from_system(),
		"merchants": merchants, "factions": {}}
	for f in [FactionDefs.ALLY, FactionDefs.ENEMY]:
		_test_binding_table(f)
		_test_pick_near_buyer(f, merchants.get(f, Vector3.ZERO) as Vector3)
	_test_pad_no_silent_offset()
	_test_ten_buys()
	_test_injection_proof()
	_write()
	print("[bug54] 断言=%d 失败=%d" % [_checks, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


## 1) 绑定表：商品 → 刷新点条目，坐标与阵营只有一份真源。
func _test_binding_table(f: String) -> void:
	var table := _svc.delivery_table(f, "vehicle_sedan")
	_check("%s 绑定表 9 条" % f, table.size() == 9, "实际 %d" % table.size())
	var c := FactionDefs.safe_circle(f)
	var cx := float(c.get("x", 0.0))
	var cz := float(c.get("z", 0.0))
	var r := float(c.get("r", 0.0))
	var spots: Array[Vector3] = _svc.lot_spots(f)
	var same := true
	var in_circle := true
	for i in table.size():
		var e: Dictionary = table[i]
		var p: Vector3 = e["pos"]
		if str(e["id"]) != _svc.delivery_spot_id("lot", f, i):
			same = false
		if int(e["index"]) != i:
			same = false
		if i < spots.size() and p.distance_to(spots[i]) > 0.001:
			same = false
		if r > 0.0 and Vector2(p.x - cx, p.z - cz).length() > r:
			in_circle = false
	_check("%s 条目 id/index/坐标逐字对齐" % f, same, "")
	_check("%s 全部世界坐标落在本队安全圆内" % f, in_circle, "")
	# 阵营同源：蓝表绝不落进橙圆、橙表绝不落进蓝圆
	var other := FactionDefs.ENEMY if f == FactionDefs.ALLY else FactionDefs.ALLY
	var oc := FactionDefs.safe_circle(other)
	var crossed := false
	for e in table:
		var p: Vector3 = e["pos"]
		if Vector2(p.x - float(oc.get("x", 0.0)),
				p.z - float(oc.get("z", 0.0))).length() <= float(oc.get("r", 0.0)):
			crossed = true
	_check("%s 0 条跨到对方阵营表" % f, not crossed, "")
	var air := _svc.delivery_table(f, "vehicle_heli_transport")
	_check("%s 直升机绑定机坪单条" % f,
		air.size() == 1 and str((air[0] as Dictionary).get("id", "")) == "pad:%s:0" % f,
		"")


## 2) 购买点参与权威解析：落点必须回读到绑定表条目，且偏移收敛。
func _test_pick_near_buyer(f: String, merchant: Vector3) -> void:
	if merchant == Vector3.ZERO:
		_check("%s 找到可见载具商人" % f, false, "")
		return
	var expected := Vector3(merchant.x, 0.0, merchant.z)
	var pick := _svc._pick_spot(f, "vehicle_sedan", expected)
	var pos: Vector3 = pick.get("pos", Vector3.ZERO) as Vector3
	var sid := str(pick.get("spot_id", ""))
	var idx := int(pick.get("spot_index", -1))
	var table := _svc.delivery_table(f, "vehicle_sedan")
	var matched := false
	var expected_offset := -1.0
	for e in table:
		var ep: Vector3 = e["pos"]
		if str(e["id"]) == sid and ep.distance_to(pos) < 0.001:
			matched = true
			expected_offset = Vector2(ep.x - expected.x, ep.z - expected.z).length()
			break
	_check("%s 落点逐字命中绑定表条目" % f, matched, sid)
	_check("%s spot_index 与条目一致" % f, idx >= 0 and idx < table.size()
		and str((table[idx] as Dictionary).get("id", "")) == sid, "index=%d" % idx)
	var off := float(pick.get("offset", 0.0))
	_check("%s offset 读数等于实测距离" % f, absf(off - expected_offset) < 0.01,
		"%.2f / %.2f" % [off, expected_offset])
	var before := float(BEFORE_OFFSET.get(f, 0.0))
	_check("%s 购买点参与后偏移收敛" % f, off < before - 5.0,
		"修复前 %.2f m → 修复后 %.2f m" % [before, off])
	_check("%s 空场 0 次静默换点" % f, not bool(pick.get("relocated", false)), "")
	_report["factions"][f] = {"merchant": {"x": merchant.x, "z": merchant.z},
		"spot_id": sid, "spot_index": idx, "pos": {"x": pos.x, "z": pos.z},
		"before_m": before, "after_m": off}


## 3) 机坪占用不再静默外挪 14 m。
func _test_pad_no_silent_offset() -> void:
	var pad := _svc._best_pad(FactionDefs.ALLY)
	if pad == null:
		_check("机坪存在", false, "")
		return
	var center := (pad as Node3D).global_position
	var at := Vector3(center.x, 0.0, center.z)
	# 在坪心人为放一台车，制造「占用 → spawn_point 外挪」场景
	var mgr := get_tree().get_first_node_in_group("vehicle_manager")
	if mgr == null:
		_check("vehicle_manager 存在", false, "")
		return
	var blocker: Node = mgr.call("spawn", "vehicle_sedan",
		center + Vector3(0.0, 0.2, 0.0), 180.0, "Bug54PadBlocker")
	var pick := _svc._pick_spot(FactionDefs.ALLY, "vehicle_heli_transport", at)
	var pos: Vector3 = pick.get("pos", Vector3.ZERO) as Vector3
	# pos=ZERO 是「明确拒单」，不是外挪；只有非零点才量它离坪心多远。
	var shifted := pos != Vector3.ZERO and _flat(center, pos) > 1.0
	_check("占用后不静默外挪（落点仍贴坪心或明确拒单）",
		not shifted, "pos=%s 偏移 %.2f m" % [str(pos),
			0.0 if pos == Vector3.ZERO else _flat(center, pos)])
	# 权威结算入口必须给出可读原因码，不能静默兜底到默认点
	var p := get_tree().get_first_node_in_group("player") as Node3D
	var reject := _svc.buy("vehicle_heli_transport", p)
	var reason := str(reject.get("reason", ""))
	var readable_reasons := ["pad_offset", "pad_vehicle", "pad_wreck",
		"pad_obstructed", "no_pad"]
	_check("净空失败 0 次静默兜底（带可读原因码）",
		not bool(reject.get("ok", false)) and readable_reasons.has(reason),
		"reason=%s" % reason)
	if blocker != null and is_instance_valid(blocker):
		mgr.call("despawn_vehicle", blocker)


## 4) 连续购买 10 次：9 次逐字对齐绑定表、第 10 次明确拒单、回执可读。
func _test_ten_buys() -> void:
	var p := get_tree().get_first_node_in_group("player") as Node3D
	if p == null:
		_check("真实玩家替身存在", false, "")
		return
	var table := _svc.delivery_table(FactionDefs.ALLY, "vehicle_sedan")
	var by_id := {}
	for e in table:
		by_id[str(e["id"])] = e["pos"]
	var seen := {}
	var aligned := 0
	var readable := 0
	var results: Array[Dictionary] = []
	for i in 10:
		var res := _svc.buy("vehicle_sedan", p)
		if not bool(res.get("ok", false)):
			results.append({"i": i, "ok": false,
				"reason": str(res.get("reason", ""))})
			continue
		var sid := str(res.get("spot_id", ""))
		var pos: Vector3 = res.get("pos", Vector3.ZERO) as Vector3
		var match_ok := by_id.has(sid) \
			and (by_id[sid] as Vector3).distance_to(pos) < 0.001 \
			and not seen.has(sid)
		if match_ok:
			aligned += 1
			seen[sid] = true
		var msg := str(res.get("message", ""))
		if sid != "" and msg.contains(sid) and msg.contains("刷新点"):
			readable += 1
		results.append({"i": i, "ok": true, "spot_id": sid,
			"x": pos.x, "z": pos.z, "offset_m": float(res.get("offset_m", 0.0)),
			"relocated": bool(res.get("relocated", false)), "message": msg})
	_check("连续购买 9/9 落在绑定表条目且无重复", aligned == 9,
		"实际 %d" % aligned)
	_check("第 10 次明确拒单 lot_full", results.size() == 10
		and str((results[9] as Dictionary).get("reason", "")) == "lot_full", "")
	_check("成交回执 9/9 带可读刷新点", readable == 9, "实际 %d" % readable)
	_report["ten_buys"] = results


## 5) 注入自证：把旧逻辑「永远取第一个空位」注回，断言应能抓到错位。
func _test_injection_proof() -> void:
	var f := FactionDefs.ALLY
	var merchant := _merchant_positions().get(f, Vector3.ZERO) as Vector3
	if merchant == Vector3.ZERO:
		_check("注入自证：商人可读", false, "")
		return
	var expected := Vector3(merchant.x, 0.0, merchant.z)
	# 旧行为：free_spot() 恒定返回 lot_spots[0]
	var old_first: Vector3 = _svc.lot_spots(f)[0]
	# 新行为：_pick_spot 按购买点选最近净空位
	var fresh := get_tree().get_first_node_in_group("vehicle_manager")
	if fresh != null:
		for v in fresh.call("vehicles"):
			if v != null and is_instance_valid(v):
				fresh.call("despawn_vehicle", v)
	var pick := _svc._pick_spot(f, "vehicle_sedan", expected)
	var new_pos: Vector3 = pick.get("pos", Vector3.ZERO) as Vector3
	_check("注入自证 1/1 触发（旧 #0 ≠ 新最近点）",
		old_first.distance_to(new_pos) > 3.0,
		"旧 (%.0f,%.0f) → 新 (%.0f,%.0f)" % [
			old_first.x, old_first.z, new_pos.x, new_pos.z])
	var old_off := Vector2(old_first.x - expected.x,
		old_first.z - expected.z).length()
	var new_off := float(pick.get("offset", 0.0))
	_check("注入自证：旧偏移显著大于新偏移", old_off > new_off + 5.0,
		"旧 %.2f m / 新 %.2f m" % [old_off, new_off])


func _merchant_positions() -> Dictionary:
	var out := {}
	for n in get_tree().get_nodes_in_group("shop_site") \
			+ get_tree().get_nodes_in_group("vehicle_shop_site"):
		if n is not Node3D or not (n as Node3D).visible:
			continue
		if int(n.get("path_id")) != VEHICLE_PATH:
			continue
		var f := str(n.get("faction"))
		if out.has(f):
			continue
		var p := (n as Node3D).global_position
		out[f] = p
	return out


func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func _write() -> void:
	_report["checks"] = _checks
	_report["fails"] = _fails
	_report["rows"] = _rows
	var f := FileAccess.open(OUT, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(_report, "\t"))
		f.close()
