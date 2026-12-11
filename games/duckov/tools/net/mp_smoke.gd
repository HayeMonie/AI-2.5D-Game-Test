extends Node3D
## 双开自动 smoke（NET-23）：本进程当主机（LISTEN，自动建主），再用
## `OS.create_process` 拉起一个纯客户端子进程（自动加入）。两端都跑真实主场景。
##
## 用法（headless 可跑）:
##   godot --headless --path <repo> res://games/duckov/tools/net/mp_smoke.tscn -- --port=7931
##
## 覆盖：握手 / 注册表 / 昵称 / 移动同步 / 拾取互斥锁 / 商店请求-结算 /
## 断线重连快照恢复 / 事件流序号 / 天气冻结 / 客户端无权威模拟。
## 两端都断言：客户端把每条结果 RPC 回主机，主机汇总退出码。

const MAIN_SCENE := "res://games/duckov/scenes/main.tscn"
const SELF_SCENE := "res://games/duckov/tools/net/mp_smoke.tscn"
const WANT_PEERS := 2
const WAIT_PEERS := 60.0
const WALK_SEC := 6.0
const WALK_MIN := 1.2
const RECONNECT_WAIT := 30.0
const SHOP_WAIT := 8.0
const TOTAL_TIMEOUT := 150.0
## V-61 ｜ 直升机联机段：主机把飞机拉起来后保持多久（要给客户端镜像
## 留出"20 Hz 包到齐 + 快照回执"的时间）
const HELI_HOLD_SEC := 20.0
## 双进程冷启动预热：navmesh 首烘 + Jolt 预热期不测位移（net_smoke 同款经验）
const WARMUP_SEC := 25.0

var _main: Node = null
var _net: NetService = null
var _is_client := false
var _port := 7931
var _asserts := 0
var _fails := 0
var _shop_req := 0
var _shop_done := false
var _shop_res := {}
var _bad_req := 0
var _bad_done := false
var _bad_res := {}
var _veh_req := 0
var _veh_done := false
var _veh_res := {}
var _pre_money := -1
var _heli_ready := false
## --mp-shot=<1>：窗口模式下在收尾前各存一张验证截图（docs/img/）
var _shot := false
## NET-07 事件流验收：客户端收到主机聊天事件 + 旧序号重放被丢弃
var _chat_seen := 0
var _event_reported := false
var _event_report := {}
## BUG.23 ｜ 双开座位链路：客户端观测值 + 主机回执。
var _seat_probe_nm := ""
var _seat_probe_at := Vector3.ZERO
var _seat_watch := ""
var _seat_events: Dictionary = {}
var _seat_times: Dictionary = {}
var _seat_press_ms := 0
var _seat_flips: Dictionary = {}
var _seat_last_riding := false
var _seat_report: Dictionary = {}
## BUG.40：断线重连后必须重新取一次权威商品目录。
var _catalog_ver_before_kick := 0


func _ready() -> void:
	var sess := get_node("/root/NetSession")
	for a in OS.get_cmdline_user_args():
		var s := a as String
		if s.begins_with("--port="):
			_port = int(s.split("=", false, 1)[1])
		elif s == "--mp-client":
			_is_client = true
		elif s == "--mp-shot":
			_shot = true
	if _is_client:
		# 客户端进程：角色来自命令行（--client=127.0.0.1 --port=N）
		pass
	else:
		# 主机进程：不经命令行，直接把会话角色钉成 LISTEN，再拉客户端
		sess.call("force_role", NetDefs.Role.LISTEN, _port)
		if not ("--mp-no-child" in OS.get_cmdline_user_args()):
			_spawn_client()
	_main = (load(MAIN_SCENE) as PackedScene).instantiate()
	add_child(_main)
	_run()


## 主机拉起客户端子进程（同一份场景，--mp-client 标记走客户端流程）。
func _spawn_client() -> void:
	var proj := ProjectSettings.globalize_path("res://")
	var args := ["--path", proj, SELF_SCENE, "--", "--mp-client",
		"--client=127.0.0.1", "--port=%d" % _port, "--name=SmokeClient"]
	# 子进程要跟着父进程一起截屏：`--mp-shot` 是给客户端的本机 UI 留证据的
	if _shot:
		args.push_back("--mp-shot")
	if "--headless" in OS.get_cmdline_args():
		args.push_front("--headless")
	elif DisplayServer.get_name() == "headless" and not _shot:
		# 引擎开关（--headless）不进 `get_cmdline_args()`，经 console 包装器
		# 启动时上面那条会判空；按显示后端判才是可靠口径。
		args.push_front("--headless")
	var pid := OS.create_process(OS.get_executable_path(), args)
	print("[mp-smoke] 客户端子进程 pid=%d port=%d" % [pid, _port])


func _find_rotor(v: Vehicle) -> Node3D:
	if v == null or v._body == null:
		return null
	for c in v._body.get_children():
		var n := c as Node3D
		if n != null and str(n.name).begins_with("Rotor"):
			return n
	return null


func _check(title: String, ok: bool, detail := "") -> void:
	_asserts += 1
	if not ok:
		_fails += 1
	var line := "[mp-smoke] %s %s %s" % ["OK " if ok else "BAD", title, detail]
	print(line)
	if _is_client:
		_srv_log.rpc_id(1, line)


func _run() -> void:
	await _settle(0.5)
	_net = NetService.of(get_tree())
	if _net == null:
		print("[mp-smoke] 联机服务没起来，测不了")
		get_tree().quit(1)
		return
	if _is_client:
		await _client_run()
	else:
		await _host_run()


func _settle(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


# ================================================================ 客户端流程

func _client_run() -> void:
	var sess := get_node("/root/NetSession")
	# ① 入会：等 welcome（local_id>0）+ 自己的替身
	var deadline := Time.get_ticks_msec() + int(WAIT_PEERS * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if int(sess.get("local_id")) > 0 and _net.local_player() != null:
			break
		await _settle(0.2)
	_check("客户端：入会拿到 net_id 与替身", _net.local_player() != null,
		"local_id=%d" % int(sess.get("local_id")))
	_check("客户端：协议握手通过（注册表 ≥1 人）", (sess.get("roster") as Dictionary).size() >= 1)
	if _net.local_player() == null:
		get_tree().quit(1)
		return
	# BUG.40：进场先等服务器权威商品目录；买点必须来自这份目录。
	var catalog_ok := await _wait_catalog(1, 20.0)
	var cshop := ShopService.of(get_tree())
	_check("客户端：收到服务器权威商品目录", catalog_ok
		and cshop != null and cshop.catalog_received,
		"ver=%d sig=%s shops=%d" % [_net.shop_catalog_version,
			"" if cshop == null else cshop.authoritative_sig,
			0 if cshop == null else cshop.authoritative_rows.size()])
	_check("客户端：目录行带服务器展示字段",
		cshop != null and cshop.authoritative_items.size() > 0,
		"items=%d" % (0 if cshop == null else cshop.authoritative_items.size()))
	# ② 报到（带起点），走 3 秒（headless 用 action_press 模拟按键）
	# 预热：等两端把首次 navmesh 烘焙 / 物理预热消化掉（大场景双进程
	# 最初几十秒物理帧率会崩，net_smoke 的 240 s 预算就是为此）。
	await _settle(WARMUP_SEC)
	var start := _net.local_player().global_position
	_srv_ready.rpc_id(1, _net.local_player().net_id, start)
	Input.action_press("move_forward")
	await _settle(WALK_SEC * 0.5)
	var p0 := _net.local_player()
	_srv_walk_probe.rpc_id(1,
		p0.get_net_input().move if p0.get_net_input() != null else Vector2.INF,
		Input.is_action_pressed("move_forward"), p0.global_position)
	await _settle(WALK_SEC * 0.5)
	Input.action_release("move_forward")
	_srv_walked.rpc_id(1, _net.local_player().global_position)
	# ②c 纯客户端的本机 UI（2026-11-04 修复回归）：联机客户端站在精炼厂 /
	# 商人前必须有"按 E"提示，按下去要能开出面板。修之前本机替身被一起打上
	# cosmetic，`_update_prompt` 整段跳过、E 也只发给服务器开在服务器上。
	await _client_local_ui_probe()
	# ③ 商店请求-结算：发 pending 请求，等服务器回执
	var shop := _first_shop()
	if shop != null:
		var item_id := _catalog_item(shop.path_id)
		var req: Variant = _net.request_shop("buy",
			[shop.path_id, item_id, 1, 0, "" if cshop == null else cshop.authoritative_sig])
		_check("客户端：request_shop 返回 pending（不落本地账）", req is Dictionary
			and bool((req as Dictionary).get("pending", false)))
		if req is Dictionary:
			_shop_req = int((req as Dictionary).get("req", 0))
		var t0 := Time.get_ticks_msec()
		while not _shop_done and Time.get_ticks_msec() - t0 < int(SHOP_WAIT * 1000.0):
			await _settle(0.2)
		_check("客户端：收到服务器结算回执", _shop_done, str(_shop_res))
		_check("客户端：合法商品不返回 no_item",
			str(_shop_res.get("reason", "")) != "no_item", str(_shop_res))
		_check("客户端：购买成功文案可读",
			bool(_shop_res.get("ok", false))
			and str(_shop_res.get("message", "")) != ""
			and not str(_shop_res.get("message", "")).contains("no_item"),
			str(_shop_res.get("message", "")))
		# BUG.40 反向用例：非法 ID 只能给中文提示，内部码留在 reason。
		var bad: Variant = _net.request_shop("buy",
			[shop.path_id, "bug40_missing_net_item", 1, 0,
				"" if cshop == null else cshop.authoritative_sig])
		if bad is Dictionary:
			_bad_req = int((bad as Dictionary).get("req", 0))
		var b0 := Time.get_ticks_msec()
		while not _bad_done and Time.get_ticks_msec() - b0 < int(SHOP_WAIT * 1000.0):
			await _settle(0.2)
		_check("客户端：非法商品收到可读失败提示",
			_bad_done and str(_bad_res.get("message", "")) != ""
			and not str(_bad_res.get("message", "")).contains("no_item"),
			str(_bad_res))
		_srv_bug40_report.rpc_id(1, _shop_res, _bad_res,
			"" if cshop == null else cshop.authoritative_sig,
			int(_net.shop_catalog_version))
		_srv_shop_report.rpc_id(1, _shop_done, _shop_res)
	else:
		_check("客户端：注册表里有可用商店", false)
	# ③b 载具购买：客户端买轿车 → 服务器生成 → 两端车辆表都能看到。
	var vshop := ShopRegistry.by_path_id(900001)
	var my_faction := FactionDefs.faction_of(_net.local_player())
	if my_faction == "":
		my_faction = FactionDefs.ALLY
	var vmerchant := _vehicle_merchant(my_faction)
	if vshop != null and vmerchant != null:
		# GM 在生产配置里是关的；测试用自己的摆位 RPC 把服务器替身挪到柜台前。
		_srv_test_place.rpc_id(1, Vector2(
			vmerchant.global_position.x + 2.0,
			vmerchant.global_position.z + 2.0))
		await _settle(1.2)
		# 协议：[载具 id, 商店 path_id]；价格由权威侧查货架表。
		var vreq: Variant = _net.request_shop("vehicle_buy",
			["vehicle_sedan", vshop.path_id])
		_check("客户端：载具购买返回 pending", vreq is Dictionary
			and bool((vreq as Dictionary).get("pending", false)))
		if vreq is Dictionary:
			_veh_req = int((vreq as Dictionary).get("req", 0))
		var vt0 := Time.get_ticks_msec()
		while not _veh_done and Time.get_ticks_msec() - vt0 < int(SHOP_WAIT * 1000.0):
			await _settle(0.2)
		_check("客户端：载具购买回执",
			_veh_done and str(_veh_res.get("def_id", "")) == "vehicle_sedan",
			str(_veh_res))
		# 客户端镜像由下一批载具包触发生成；双开冷启动时渲染/物理会拖慢
		# 包到达，固定 1.5 s 偶发不够，这里最多等 6 s。
		var newcar_deadline := Time.get_ticks_msec() + 6000
		var newcar_seen := false
		while Time.get_ticks_msec() < newcar_deadline:
			if _has_shop_vehicle("ShopVeh_%s_" % my_faction):
				newcar_seen = true
				break
			await _settle(0.3)
		_check("客户端：同步后看到新车", newcar_seen)
		_srv_veh_report.rpc_id(1, _veh_done, _veh_res, my_faction)
	else:
		_check("客户端：注册表里有载具商人", false)
	# ④ 天气冻结 + 无权威模拟
	var w := WeatherService.of(get_tree())
	# 摘要 5 s 一包：等它到（重载下逻辑时间会被拉长，轮询最多 60 s）
	var wdeadline := Time.get_ticks_msec() + 60000
	while w != null and not bool(w.get("net_frozen")) and Time.get_ticks_msec() < wdeadline:
		await _settle(0.5)
	_check("客户端：天气只听权威（net_frozen）", w != null and bool(w.get("net_frozen")),
		"service=%s" % str(w != null))
	_check("客户端：不跑权威模拟", not NetDefs.simulates(_net.role))
	# ④a BUG.23：买到的车在客户端按 E → 服务器裁决 → 座位表回执 → HUD。
	await _client_seat_probe()
	# ④b V-61 ｜ 直升机镜像：主机刷的飞机应自动同步过来（同档位 + 飞行读数）。
	# 镜像由 `_cli_vehicles` 按包起，快照（货舱 / 油量）异步回执；这里只断言
	# 客户端能看到"飞着的同款飞机"，交互（登离机 / 装卸）主机裁决不在客户端测。
	_srv_heli_ready.rpc_id(1)
	var heli_ok := false
	var heli_detail := ""
	var heli_mirror: Node = null
	var heli_deadline := Time.get_ticks_msec() + int(HELI_HOLD_SEC * 1000.0) + 10000
	while Time.get_ticks_msec() < heli_deadline:
		await _settle(0.3)
		var vmgr: Node = _main.get_node_or_null("VehicleManager")
		if vmgr == null or not vmgr.has_method("vehicles"):
			continue
		for v in vmgr.vehicles():
			if v != null and v.is_aircraft() and v.altitude() > 0.5 \
					and v.flight_phase() != "grounded":
				heli_ok = true
				heli_mirror = v
				heli_detail = "%s alt=%.1f phase=%s seats=%d" % [v.def_id, v.altitude(),
					v.flight_phase(), v.seat_count()]
				# BUG.10：客户端旋翼 / 机体朝向必须跟着主机动。
				var rotor := _find_rotor(v)
				var r_prev := rotor.rotation.y if rotor != null else 0.0
				var r_travel := 0.0
				var saw_rotor := rotor != null
				var yaw0: float = v.rotation.y
				var yaw_last := yaw0
				# 旋翼 12 rad/s，直接隔 2 s 采样会被 2π 回绕掩盖；按 0.1 s
				# 连续采样累计角位移，才是它"一直在转"的可靠证据。
				for _i in range(20):
					await _settle(0.1)
					# 主机到点会删车；慢机器上采样可能跨过 despawn，读到
					# 失效引用会直接打断协程，所以每拍都先验活。
					if not is_instance_valid(v):
						break
					yaw_last = v.rotation.y
					# LOD 切换可能换掉旋翼节点，每拍重新找，避免拿失效引用。
					rotor = _find_rotor(v)
					if rotor == null:
						continue
					saw_rotor = true
					var r_now := rotor.rotation.y
					r_travel += absf(angle_difference(r_prev, r_now))
					r_prev = r_now
				_check("客户端：旋翼 2 s 内转动",
					saw_rotor and r_travel > 1.0,
					"累计角位移 %.2f rad" % r_travel)
				_check("客户端：机体 yaw 跟随主机",
					absf(angle_difference(yaw0, yaw_last)) > 0.01,
					"%.3f → %.3f%s" % [yaw0, yaw_last,
						"" if is_instance_valid(v) else "（采样后主机已回收）"])
				break
		if heli_ok:
			break
	_check("客户端：直升机镜像同步（档位 / 高度 / 阶段）", heli_ok, heli_detail)
	var rotor: Node3D = null
	# 用实际模型的旋翼节点验证客户端每帧表现，避免只测到了高度同步。
	if heli_mirror != null:
		var body: Node = heli_mirror.get("_body")
		if body != null:
			for child in body.get_children():
				if child is Node3D and child.name.begins_with("Rotor"):
					rotor = child
					break
	var rotor_angle := rotor.rotation.y if rotor != null else 0.0
	await _settle(0.2)
	_check("客户端：飞行中的旋翼持续旋转", is_instance_valid(rotor) and absf(rotor.rotation.y - rotor_angle) > 0.01)
	# ⑤ 等主机踢人 → 自动重连 → 快照恢复
	_pre_money = _inv_money()
	_catalog_ver_before_kick = _net.shop_catalog_version
	_srv_before_kick.rpc_id(1, _pre_money)
	# 先等"被踢"这一刻真的发生：会话进 RECONNECTING 才说明断线已到。
	# 不等的话，下面那个恢复循环在健康连接上瞬间通过（local_player /
	# 注册表都还是旧值），客户端发完成报文就退了，主机踢的是个死连接，
	# 重连与快照恢复就一条都没测到。
	var kick_deadline := Time.get_ticks_msec() + int(RECONNECT_WAIT * 1000.0)
	while Time.get_ticks_msec() < kick_deadline:
		if sess.is_reconnecting():
			break
		await _settle(0.2)
	var rdeadline := Time.get_ticks_msec() + int(RECONNECT_WAIT * 1000.0)
	while Time.get_ticks_msec() < rdeadline:
		if int(sess.get("local_id")) > 0 and _net.local_player() != null \
				and (sess.get("roster") as Dictionary).size() >= 2:
			break
		await _settle(0.3)
	_check("客户端：断线后自动重连成功", _net.local_player() != null
		and int(sess.get("local_id")) > 0)
	_check("客户端：重连后注册表 ≥2 人", (sess.get("roster") as Dictionary).size() >= 2,
		str((sess.get("roster") as Dictionary).keys()))
	var money_after := _inv_money()
	_check("客户端：重连后钱包与断线前一致（快照恢复）",
		_pre_money < 0 or money_after == _pre_money, "%d → %d" % [_pre_money, money_after])
	var recat := await _wait_catalog(_catalog_ver_before_kick + 1, 20.0)
	_check("客户端：重连后重新同步权威商品目录", recat,
		"ver=%d → %d" % [_catalog_ver_before_kick, _net.shop_catalog_version])
	# BUG.39：重连换新替身后，背包面板必须重绑到新 InventoryComponent，
	# 真实 Tab 仍能看到 6 件装备与权威背包。
	var rp := _net.local_player()
	var rinv := null if rp == null else rp.get_node_or_null("InventoryComponent") as InventoryComponent
	var rpanel := InventoryPanel.current
	# 主场景 `_process` 在替身落地后的下一帧才 `_bind_local → retarget`；
	# 立即断言会读到上一帧的旧 InventoryComponent，给一帧宽限。
	var bind_deadline := Time.get_ticks_msec() + 3000
	while Time.get_ticks_msec() < bind_deadline and rpanel != null and rinv != null \
			and rpanel.get("_comp") != rinv:
		await _settle(0.1)
	_check("客户端：重连后面板绑定当前替身背包",
		rpanel != null and rinv != null and rpanel.get("_comp") == rinv,
		"panel=%s comp=%s" % [str(rpanel != null), str(rinv != null)])
	if rpanel != null and rinv != null:
		await _press_tab()
		await _settle(0.3)
		_check("客户端：重连后真实 Tab 背包仍有 6 件装备",
			rpanel.visible and _gear_filled(rpanel) == 6
			and rinv.backpack.cells.size() == 33,
			"visible=%s filled=%d cells=%d" % [str(rpanel.visible),
				_gear_filled(rpanel), rinv.backpack.cells.size()])
		if _shot and rpanel.visible:
			await _take_shot("docs/04_开发报告/BUG_20261113_BUG39_截图/BUG39_04_双开重连后Tab.png")
		await _press_tab()
		await _settle(0.2)
	if _shot:
		await _take_shot("docs/img/net_mp_client.png")
	_srv_done.rpc_id(1, _asserts, _fails, money_after)
	print("[mp-smoke] 断言=%d 失败=%d" % [_asserts, _fails])
	# 客户端流程到这就完了：主动退出，别挂着 —— CI 用管道收主机输出，
	# 子进程不退会一直占着继承来的 stdout 句柄，run_ci 等不到 EOF。
	await _settle(0.5)
	get_tree().quit(0 if _fails == 0 else 1)


func _inv_money() -> int:
	var p := _net.local_player()
	if p == null:
		return -1
	var inv := p.get_node_or_null("InventoryComponent") as InventoryComponent
	return -1 if inv == null else inv.money


## BUG.23 ｜ 双开座位链路：真实按 E / Z / E，记录事件到达耗时、HUD 读取与
## `is_riding()` 翻转次数。主机侧生成测试车，客户端只发意图。
func _client_seat_probe() -> void:
	var p := _net.local_player()
	if p == null:
		_check("客户端：座位链路有本机替身", false)
		return
	_srv_spawn_seat_car.rpc_id(1)
	var deadline := Time.get_ticks_msec() + 10000
	while _seat_probe_nm == "" and Time.get_ticks_msec() < deadline:
		await _settle(0.1)
	if _seat_probe_nm == "":
		_check("客户端：主机生成座位测试车", false)
		return
	var car := _find_vehicle_named(_seat_probe_nm)
	deadline = Time.get_ticks_msec() + 8000
	while car == null and Time.get_ticks_msec() < deadline:
		await _settle(0.2)
		car = _find_vehicle_named(_seat_probe_nm)
	_check("客户端：座位测试车镜像到达", car != null, _seat_probe_nm)
	if car == null:
		_srv_seat_probe_report.rpc_id(1, {"ok": false, "why": "no_mirror"})
		return
	# 摆到车门边（只挪服务器替身，客户端靠预测校正跟过去）。
	_srv_test_place.rpc_id(1, Vector2(_seat_probe_at.x + 1.6, _seat_probe_at.z + 1.6))
	var placed := false
	deadline = Time.get_ticks_msec() + 8000
	while Time.get_ticks_msec() < deadline:
		if p.global_position.distance_to(_seat_probe_at) <= 3.0:
			placed = true
			break
		await _settle(0.15)
	_check("客户端：走到座位测试车交互半径内", placed,
		"%.2fm" % p.global_position.distance_to(_seat_probe_at))
	if not placed:
		_srv_seat_probe_report.rpc_id(1, {"ok": false, "why": "not_near"})
		return
	await _settle(0.4)
	var mgr: Node = _main.get_node_or_null("VehicleManager")
	var ui: VehicleUI = mgr.ui if mgr != null else null
	var seqs: Array = []
	_seat_watch = _seat_probe_nm
	_seat_events.clear()
	_seat_times.clear()
	_seat_flips = {"enter": 0, "swap": 0, "exit": 0}
	_seat_last_riding = p.is_riding()
	# ① E 登车
	_seat_press_ms = Time.get_ticks_msec()
	await _press_key("vehicle_interact")
	var enter_ok := await _wait_seat_stage("enter", true, 3000)
	var seat_after_enter := p.get_seat_index()
	var hud_enter := false
	if enter_ok:
		await _settle(0.2)
		hud_enter = ui != null and ui.riding_hud_visible()
		seqs.append(car.net_seat_seq)
	_check("客户端：按 E 后 is_riding() 翻到骑乘", enter_ok and p.is_riding()
		and int(_seat_flips["enter"]) == 1,
		"ok=%s flips=%d seat=%d" % [str(enter_ok), int(_seat_flips["enter"]),
			seat_after_enter])
	_check("客户端：E 后 HUD 切到载具读数", hud_enter, str(hud_enter))
	# ② Z 换座
	_seat_press_ms = Time.get_ticks_msec()
	await _press_key("vehicle_seat")
	var swap_ok := await _wait_seat_stage("swap", true, 3000)
	var seat_after_swap := p.get_seat_index()
	seqs.append(car.net_seat_seq)
	_check("客户端：按 Z 换座且骑乘态不翻转", swap_ok and seat_after_swap == 1
		and int(_seat_flips["swap"]) == 0,
		"ok=%s seat=%d flips=%d" % [str(swap_ok), seat_after_swap,
			int(_seat_flips["swap"])])
	# ③ E 下车
	_seat_press_ms = Time.get_ticks_msec()
	await _press_key("vehicle_interact")
	var exit_ok := await _wait_seat_stage("exit", false, 3000)
	seqs.append(car.net_seat_seq)
	var hud_exit := false
	if exit_ok:
		await _settle(0.2)
		hud_exit = ui != null and not ui.riding_hud_visible()
	_check("客户端：按 E 下车且骑乘态只翻一次", exit_ok and not p.is_riding()
		and int(_seat_flips["exit"]) == 1,
		"ok=%s flips=%d" % [str(exit_ok), int(_seat_flips["exit"])])
	_check("客户端：下车后 HUD 回到车况预览", hud_exit, str(hud_exit))
	var monotonic := seqs.size() == 3 and int(seqs[0]) > 0 \
		and int(seqs[1]) > int(seqs[0]) and int(seqs[2]) > int(seqs[1])
	_check("客户端：座位序号单调递增", monotonic, str(seqs))
	var enter_ms := int(_seat_times.get("enter", 9999))
	var swap_ms := int(_seat_times.get("swap", 9999))
	var exit_ms := int(_seat_times.get("exit", 9999))
	_check("客户端：按 E→座位回执 < 500 ms", enter_ok and enter_ms < 500,
		"%d ms" % enter_ms)
	_check("客户端：换座 / 下车回执 < 500 ms", swap_ok and exit_ok
		and swap_ms < 500 and exit_ms < 500, "%d / %d ms" % [swap_ms, exit_ms])
	_seat_report = {
		"ok": enter_ok and swap_ok and exit_ok and hud_enter and hud_exit,
		"enter_ms": enter_ms, "swap_ms": swap_ms, "exit_ms": exit_ms,
		"flips": _seat_flips.duplicate(), "seqs": seqs,
		"hud": [hud_enter, hud_exit],
	}
	_srv_seat_probe_report.rpc_id(1, _seat_report)
	print("[mp-smoke] veh-seat 指标 %s" % str(_seat_report))


func _wait_seat_stage(stage: String, want_riding: bool, limit_ms: int) -> bool:
	var deadline := Time.get_ticks_msec() + limit_ms
	while Time.get_ticks_msec() < deadline:
		var p := _net.local_player()
		if p != null:
			var riding := p.is_riding()
			if riding != _seat_last_riding:
				_seat_flips[stage] = int(_seat_flips.get(stage, 0)) + 1
				_seat_last_riding = riding
			if riding == want_riding and bool(_seat_events.get(stage, false)):
				return true
		await _settle(0.05)
	return false


func _find_vehicle_named(nm: String) -> Vehicle:
	if _main == null:
		return null
	var mgr := _main.get_node_or_null("VehicleManager") as VehicleManager
	if mgr == null:
		return null
	return mgr.find_by_name(nm) as Vehicle


## 联机客户端本机 UI 回归（2026-11-04）：提示行 + E 开面板。
## 修之前 `_apply_role` 把客户端自己的替身也标了 cosmetic（`_update_prompt`
## 整段跳过），E 又被 `simulates()` 挡在本地之外 —— 只有服务器上的替身会
## 建面板，玩家的屏幕上既没有提示也没有反应。
func _client_local_ui_probe() -> void:
	var p := _net.local_player()
	_check("客户端：本机替身不是纯表现（HUD 提示归它）",
		p != null and not bool(p.get("_cosmetic")) and p.owns_local_ui())
	if p == null:
		return
	# 厂区按队伍分账：优先挑本队能用的那一个，挑不到再退回任意精炼厂
	var my_faction := FactionDefs.faction_of(p)
	if my_faction == "":
		my_faction = FactionDefs.ALLY
	var refinery := _first_logi_v2_site(LogiSitesV2.ROLE_REFINERY, my_faction)
	if refinery == null:
		_check("客户端：场上有后勤 v2 精炼厂", false)
	else:
		await _place_at(refinery)
		var d := p.global_position.distance_to(refinery.global_position)
		_check("客户端：摆位后站在精炼厂交互圈里", d <= float(refinery.reach()) + 0.2,
			"%.1fm / reach %.1fm" % [d, float(refinery.reach())])
		await _settle(0.5)
		var hint := HintBroker.interact()
		_check("客户端：精炼厂前有「按 E」提示", hint.contains("按 E"), hint)
		await _press_key("interact")
		_check("客户端：E 在本地打开后勤 v2 设施面板", LogiV2Panel.is_open,
			"open=%s hint=%s" % [str(LogiV2Panel.is_open), HintBroker.interact()])
		if _shot and LogiV2Panel.is_open:
			await _take_shot("docs/img/net_mp_client_refinery.png")
		await _press_key("interact")
		_check("客户端：再按一次 E 收起设施面板", not LogiV2Panel.is_open)
	var merchant := _shop_site_by_path(96435)
	if merchant == null:
		merchant = _first_stocked_shop_site()
	if merchant == null:
		_check("客户端：场上有商店摊位", false)
	else:
		await _place_at(merchant)
		await _settle(0.5)
		var hint2 := HintBroker.interact()
		_check("客户端：商人前有「按 E」提示", hint2.contains("按 E"), hint2)
		await _press_key("interact")
		_check("客户端：E 在本地打开商人面板", TraderPanel.is_open,
			"open=%s hint=%s" % [str(TraderPanel.is_open), HintBroker.interact()])
		if _shot and TraderPanel.is_open:
			await _take_shot("docs/img/net_mp_client_shop.png")
			await _take_shot("docs/04_开发报告/BUG_20261113_截图/BUG-40_双开客户端商店_修复后.png")
		await _press_key("interact")
		_check("客户端：再按一次 E 收起商人面板", not TraderPanel.is_open)


## 客户端看得到的后勤 v2 站点；role 为空 = 任意，faction 指定时优先本队能用的。
func _first_logi_v2_site(role: String, faction := "") -> LogiSiteV2:
	var svc := LogiServiceV2.of(get_tree())
	var fallback: LogiSiteV2 = null
	for n in get_tree().get_nodes_in_group("logi_v2_site"):
		var s := n as LogiSiteV2
		if s == null or not is_instance_valid(s) or not s.visible:
			continue
		if role != "" and s.role() != role:
			continue
		if faction != "" and svc != null and svc.can_use(faction, s.site_id):
			return s
		if fallback == null:
			fallback = s
	return fallback


## 客户端看得到的普通商人摊位（车库摊位留给载具那条断言）。
func _first_shop_site() -> ShopMerchant:
	for n in get_tree().get_nodes_in_group("shop_site"):
		var m := n as ShopMerchant
		if m == null or not is_instance_valid(m) or not m.visible:
			continue
		if m.shop() != null and m.shop().is_vehicle_shop():
			continue
		return m
	return null


## BUG.40：优先挑服务器目录里真有货的摊位，避免截图落在 Albert 这类空货架。
func _first_stocked_shop_site() -> ShopMerchant:
	var svc := ShopService.of(get_tree())
	if svc == null or not svc.catalog_received:
		return _first_shop_site()
	for n in get_tree().get_nodes_in_group("shop_site"):
		var m := n as ShopMerchant
		if m == null or not is_instance_valid(m) or not m.visible or m.shop() == null:
			continue
		var row: Dictionary = svc.authoritative_rows.get(
			str(m.path_id), {}) as Dictionary
		if not (row.get("rows", {}) as Dictionary).is_empty():
			return m
	return _first_shop_site()


func _shop_site_by_path(path_id: int) -> ShopMerchant:
	for n in get_tree().get_nodes_in_group("shop_site"):
		var m := n as ShopMerchant
		if m != null and is_instance_valid(m) and m.visible and m.path_id == path_id:
			return m
	return null


## 让服务器把本机替身摆到站点跟前，客户端靠预测校正跟过去
## （直接改客户端的位置下一帧就会被校正拉回，测不到真实路径）。
func _place_at(site: Node3D) -> void:
	var want := site.global_position + Vector3(1.2, 0.0, 1.2)
	_srv_test_place.rpc_id(1, Vector2(want.x, want.z))
	var reach := float(site.call("reach"))
	var deadline := Time.get_ticks_msec() + 8000
	while Time.get_ticks_msec() < deadline:
		await _settle(0.15)
		var p := _net.local_player()
		if p != null and p.global_position.distance_to(site.global_position) <= reach:
			break
	await _settle(0.3)


## 真按键：Input → PlayerNetInput → 本机 UI 分支，和玩家手按同一条路。
func _press_key(action: String) -> void:
	Input.action_press(action)
	await _settle(0.15)
	Input.action_release(action)
	await _settle(0.25)


## BUG.39：Tab 走真实 InputEventKey，和玩家手按同一条路。
func _press_tab() -> void:
	var down := InputEventKey.new()
	down.keycode = KEY_TAB
	down.physical_keycode = KEY_TAB
	down.pressed = true
	Input.parse_input_event(down)
	await get_tree().process_frame
	var up := InputEventKey.new()
	up.keycode = KEY_TAB
	up.physical_keycode = KEY_TAB
	up.pressed = false
	Input.parse_input_event(up)
	await _settle(0.1)


## 装备区进入共享绘制层的件数（与 InventoryPanel._sync_grid_renderer 同源）。
func _gear_filled(panel: Control) -> int:
	if panel == null or panel.get("_grid_renderer") == null:
		return 0
	var renderer := panel.get("_grid_renderer") as InventoryGridRenderer
	var gear := renderer.group_by_id("gear") if renderer != null else null
	if gear == null:
		return 0
	var n := 0
	for st in gear.slots:
		if not (st as Dictionary).is_empty():
			n += 1
	return n


func _first_shop() -> ShopData:
	for s in ShopRegistry.all():
		if s != null and not (s as ShopData).entries.is_empty():
			return s
	return null


func _shop_item(shop: ShopData) -> String:
	for e in shop.entries:
		if e != null and str((e as ShopEntryData).item_id) != "":
			return str((e as ShopEntryData).item_id)
	return ""


## BUG.40：只从服务器目录挑商品，客户端本地表不作为购买依据。
func _catalog_item(path_id: int) -> String:
	var svc := ShopService.of(get_tree())
	if svc == null or not svc.catalog_received:
		return ""
	var row: Dictionary = svc.authoritative_rows.get(str(path_id), {}) as Dictionary
	var rows: Dictionary = row.get("rows", {}) as Dictionary
	var ids := rows.keys()
	ids.sort()
	return "" if ids.is_empty() else str(ids[0])


func _wait_catalog(min_version: int, timeout_sec: float) -> bool:
	var deadline := Time.get_ticks_msec() + int(timeout_sec * 1000.0)
	while Time.get_ticks_msec() < deadline:
		var svc := ShopService.of(get_tree())
		if _net != null and _net.shop_catalog_version >= min_version \
				and svc != null and svc.catalog_received:
			return true
		await _settle(0.2)
	return false


func _vehicle_merchant(faction: String) -> ShopMerchant:
	for n in get_tree().get_nodes_in_group("shop_site"):
		var m := n as ShopMerchant
		if m == null or m.faction != faction:
			continue
		# 旧口径：场上独立的载具商人实体。
		if m.shop() != null and m.shop().is_vehicle_shop():
			return m
		# BUG-235 新口径：独立载具商人已并入「统一商人」的车库页签，场上不再有
		# is_vehicle_shop() 实体。这里只取统一商人的摆位坐标；购买仍走既有
		# request_shop("vehicle_buy", [...]) 协议，不放宽判定 —— 必须确认
		# 900001 载具货架仍在权威目录里，否则视为货架缺失返回 null。
		if m.merchant_id == ShopRegistry.UNIFIED_MERCHANT_ID \
				and ShopRegistry.by_path_id(900001) != null:
			return m
	return null


func _has_shop_vehicle(prefix: String) -> bool:
	if _main == null:
		return false
	var mgr := _main.get_node_or_null("VehicleManager") as VehicleManager
	if mgr == null:
		return false
	for v in mgr.vehicles():
		if v != null and str(v.name).begins_with(prefix):
			return true
	return false


func _on_shop_result(req: int, res: Dictionary, _money: int) -> void:
	if req == _veh_req:
		_veh_done = true
		_veh_res = res
	elif req == _shop_req:
		_shop_done = true
		_shop_res = res
	elif req == _bad_req:
		_bad_done = true
		_bad_res = res


func _physics_process(_delta: float) -> void:
	if _is_client and _net != null and not _net.shop_result.is_connected(_on_shop_result):
		_net.shop_result.connect(_on_shop_result)
	if _is_client and _net != null and not _net.event_received.is_connected(_on_net_event):
		_net.event_received.connect(_on_net_event)


func _on_net_event(kind: int, args: Array) -> void:
	if kind == NetDefs.WorldEvent.VEHICLE_EVENT and args.size() >= 5 \
			and str(args[0]) == _seat_watch:
		var stage: String = ["enter", "swap", "exit"][clampi(int(args[1]), 0, 2)]
		_seat_events[stage] = true
		_seat_times[stage] = Time.get_ticks_msec() - _seat_press_ms
		print("[mp-smoke] 客户端座位事件 stage=%s seq=%d seats=%s ｜ %d ms" % [
			stage, int(args[3]), str(args[4]), int(_seat_times[stage])])
		return
	if kind != NetDefs.WorldEvent.CHAT:
		return
	_chat_seen += 1
	_check("客户端：收到主机事件流（聊天，last_seq=%d）" % int(_net.get("_last_event_seq")),
		_chat_seen >= 1)
	if not _event_reported:
		_event_reported = true
		_srv_event_report.rpc_id(1, _chat_seen, int(_net.get("_last_event_seq")))


# ================================================================ 主机流程

var _client_peer := 0
var _walk_start := Vector3.ZERO
var _walk_end: Variant = null
var _client_done := {}
var _client_money_after := -1
var _money_before_kick := -1
var _client_shop := {}
var _before_kick_seen := false


func _host_run() -> void:
	var sess := get_node("/root/NetSession")
	# ① 等客户端报到（_srv_ready 只在 admit 完成、替身建好之后发）
	var ready := await _wait_client_ready()
	_check("主机：客户端 60 s 内入会并报到", ready, "peer=%d" % _client_peer)
	if not ready:
		_finish_host()
		return
	var peer_id := _client_peer
	# ② 注册表 / 昵称 / 阵营 / 替身
	var roster := sess.get("roster") as Dictionary
	_check("主机：注册表 2 人（含本机）", roster.size() == WANT_PEERS, str(roster.keys()))
	_check("主机：替身 2 个", _net.avatar_count() == WANT_PEERS,
		str(_net.avatar_list().map(func(p: Player) -> int: return p.net_id)))
	var names_ok := true
	for id in roster:
		if str((roster[id] as Dictionary).get("name", "")).is_empty():
			names_ok = false
	_check("主机：每人都登记了昵称", names_ok)
	var factions := {}
	for id in roster:
		factions[str((roster[id] as Dictionary).get("faction", ""))] = true
	_check("主机：阵营已分配（无空阵营）", not factions.has(""), str(factions))
	# ③ 移动同步（NET-06 链路验收）：客户端按帧上报非零移动输入、权威侧
	# 受理（_srv_input → PROXY 输入缓冲），状态包（含 ack）持续下发。
	# 位移幅度受双进程 CPU 负载（navmesh 同步 + Jolt 慢速分配）影响，
	# 量级由 net_gate 的三进程位置对拍把守。
	await _wait_walk_report()
	var moved := false
	var hits := _net.input_hits_of(int(peer_id))
	var ack := int((_net.get("_state_ack") as Dictionary).get(int(peer_id), 0))
	var d_pred := -1.0
	if _walk_end is Vector3:
		d_pred = (_walk_end as Vector3).distance_to(_walk_start)
	moved = hits > 0 and ack > 0
	_check("主机：移动输入上报且权威受理（hits=%d ack=%d 预测 %.2f m）" % [hits, ack, d_pred],
		moved)
	# ④ 拾取互斥锁（NET-14 语义，权威侧）
	var at := Vector3(12.3, 0.0, 4.5)
	var lock1: bool = _net.acquire_pickup_lock(at, 101)
	var lock2: bool = _net.acquire_pickup_lock(at, 102)
	var lock3: bool = _net.acquire_pickup_lock(at, 101)
	_check("主机：拾取锁——第一个请求抢到", lock1)
	_check("主机：拾取锁——200 ms 内第二个人被拒", not lock2)
	_check("主机：拾取锁——同一所有者可续期", lock3)
	# ⑤ 商店：客户端 pending 请求已结算（_srv_shop_report 带 reason），
	# 主机本地再买一件验证权威结算路径可用
	var host_buy_ok := false
	var buy_detail := ""
	var shop := _first_shop()
	if shop != null:
		var svc := ShopService.of(get_tree())
		var host_inv := _host_inv()
		if svc != null and host_inv != null:
			var res := svc.buy(shop, host_inv, _shop_item(shop), 1)
			# 客户端可能已买走唯一库存：ok=true 或 sold_out 都是"不超卖"的正解
			host_buy_ok = bool(res.get("ok", false)) \
				or str(res.get("reason", "")) == "sold_out"
			buy_detail = str(res)
	_check("主机：商店不超卖（第二份请求被拒或库存单调）", host_buy_ok, buy_detail)
	# ⑥ 事件流（NET-07 / NET-18）
	var seq_before := int(_net.get("_event_seq"))
	_net.note_event(NetDefs.WorldEvent.CHAT, [1, "主机", "mp_smoke 事件流测试"])
	_check("主机：事件序号自增", int(_net.get("_event_seq")) == seq_before + 1,
		"%d → %d" % [seq_before, int(_net.get("_event_seq"))])
	_check("主机：锈潮场在跑（权威模拟）", _main.get_node_or_null("RustField") != null)
	# 旧序号重放：把自增前的序号原样重发，客户端的 _last_event_seq 必须纹丝不动。
	_net._cli_events.rpc(seq_before, [])
	var ev := await _wait_event_report()
	_check("主机：客户端收到事件流（聊天事件 ≥1 条）", int(ev.get("count", 0)) >= 1, str(ev))
	_check("主机：旧序号重放被丢弃（last_seq 停在最新）",
		int(ev.get("seq", -1)) == int(_net.get("_event_seq")), str(ev))
	# ⑥b 直升机联机（V-61 ｜ row 45）：主机刷一台运输直升机拉起来 —— 客户端应
	# 通过镜像同步看到同档位的飞机、飞行读数与座位表。货舱快照走 V-07 的
	# serialize/deserialize（按需回执），交互本身全部主机裁决。
	# 先等客户端买到车、看完天气、进入观察循环再刷车；否则客户端还在做
	# 前面的步骤，20 s 的观察窗已经被主机自己耗掉了。
	var heli_ready := await _wait_heli_ready()
	_check("主机：客户端已进入直升机观察窗口", heli_ready, "")
	var mgr := _main.get_node_or_null("VehicleManager")
	if mgr != null and mgr.has_method("spawn"):
		var heli: Vehicle = mgr.spawn("vehicle_heli_transport",
			_net.local_player().global_position + Vector3(6.0, 0.0, 6.0))
		var pilot := TestDriver.new()
		_main.add_child(pilot)
		if heli != null:
			heli.enter(pilot, 0)
			pilot.lift = 1.0
		var h0 := Time.get_ticks_msec()
		var alt := -1.0
		while Time.get_ticks_msec() - h0 < 8000:
			await _settle(0.2)
			alt = heli.altitude() if heli != null else -1.0
			if alt > 1.0:
				break
		_check("主机：直升机起飞（权威侧 %.1f m）" % alt, alt > 1.0)
		# BUG.10：给右转 + 前进输入，让客户端有 yaw 变化可测。
		# 飞行层只在有速度时转向（原地不会自转），所以 y 必须同时给。
		if pilot != null:
			pilot.input = Vector2(1.0, 1.0)
		# 给客户端镜像留出对包时间（客户端窗口 HELI_HOLD_SEC 内轮询）
		await _settle(HELI_HOLD_SEC)
		pilot.lift = 0.0
		pilot.input = Vector2.ZERO
		if heli != null:
			mgr.despawn_vehicle(heli)
		pilot.queue_free()
	else:
		_check("主机：VehicleManager 可用（直升机联机段）", false)
	# ⑥c BUG.23：双开座位链路回执与四项指标。
	var seat_rep := await _wait_seat_report()
	_check("主机：双开座位链路回执", bool(seat_rep.get("ok", false)), str(seat_rep))
	if not seat_rep.is_empty():
		var flips: Dictionary = seat_rep.get("flips", {})
		_check("主机：E/Z/E 回执均 < 500 ms",
			int(seat_rep.get("enter_ms", 9999)) < 500
			and int(seat_rep.get("swap_ms", 9999)) < 500
			and int(seat_rep.get("exit_ms", 9999)) < 500, str(seat_rep))
		_check("主机：登车 / 换座 / 下车翻转次数 1/0/1",
			int(flips.get("enter", -1)) == 1 and int(flips.get("swap", -1)) == 0
			and int(flips.get("exit", -1)) == 1, str(flips))
		_check("主机：客户端 HUD 进出骑乘分支各一次",
			seat_rep.get("hud", []) == [true, true], str(seat_rep.get("hud", [])))
		_check("主机：座位序号连续分配（≥3）", int(_net.get("_veh_seat_seq")) >= 3,
			str(_net.get("_veh_seat_seq")))
	var probe_car := _find_vehicle_named(_seat_probe_nm)
	if probe_car != null and mgr != null:
		mgr.despawn_vehicle(probe_car)
	# ⑦ 断线重连（NET-10）：kick → 窗口内自动重连 → 快照恢复
	# 先等客户端走完自己的流程（它发 _srv_before_kick 表示"可以踢了"），
	# 否则回执 / 日志会被断线吞掉。
	var kick_ready := await _wait_before_kick()
	_check("主机：客户端在踢人前走完了商店与状态上报", kick_ready)
	_kick_client(peer_id)
	var new_peer := await _wait_reconnected(peer_id)
	_check("主机：客户端窗口内重连回来", new_peer > 0 and new_peer != peer_id,
		"old=%d new=%d" % [peer_id, new_peer])
	_check("主机：重连后注册表回到 2 人",
		(sess.get("roster") as Dictionary).size() == WANT_PEERS,
		str((sess.get("roster") as Dictionary).keys()))
	var money_host := _peer_money(new_peer)
	_check("主机：重连后钱包与断线前一致（快照恢复）", money_host >= 0
		and (_money_before_kick < 0 or money_host == _money_before_kick),
		"%d → %d" % [_money_before_kick, money_host])
	# 收尾：等客户端汇总（带客户端侧钱包，双端对拍）
	var done := await _wait_client_done()
	_asserts += int(done.get("asserts", 0))
	_fails += int(done.get("fails", 0))
	_check("客户端进程跑完并回传结果", int(done.get("asserts", 0)) > 0)
	if _money_before_kick > 0 and _client_money_after > 0:
		_check("两端钱包对拍一致（服务器结算值）",
			_client_money_after == _money_before_kick,
			"client=%d host=%d" % [_client_money_after, _money_before_kick])
	_finish_host()


func _host_inv() -> InventoryComponent:
	var p := _net.local_player()
	if p == null:
		return null
	return p.get_node_or_null("InventoryComponent") as InventoryComponent


func _peer_money(id: int) -> int:
	var p := _net.avatar(id)
	if p == null:
		return -1
	var inv := (p as Player).get_node_or_null("InventoryComponent") as InventoryComponent
	return -1 if inv == null else inv.money


func _kick_client(old_peer: int) -> void:
	_money_before_kick = _peer_money(old_peer)
	# 这里模拟的是网络掉线，不是 GM 封禁：不锁 IP，客户端才能带着令牌
	# 在 NET-10 的 60 秒窗口内自动重连回来。
	_net.kick_peer(old_peer, false)


func _wait_client_ready() -> bool:
	var deadline := Time.get_ticks_msec() + int(WAIT_PEERS * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if _client_peer > 0:
			return true
		await _settle(0.2)
	return false


func _wait_before_kick() -> bool:
	var deadline := Time.get_ticks_msec() + int(TOTAL_TIMEOUT * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if _before_kick_seen:
			return true
		await _settle(0.2)
	return false


## 等一个"替身已建"的新 peer（admit 完成的标志；旧 peer 排除）。
func _wait_reconnected(old_peer: int) -> int:
	var deadline := Time.get_ticks_msec() + int(RECONNECT_WAIT * 1000.0)
	while Time.get_ticks_msec() < deadline:
		# 只认"替身已建"的新 peer：admit 没落地就先把 id 报上去，
		# 下一步读钱包会拿到 -1，快照恢复断言就红一次。
		# roster 里旧条目晚清一拍不影响判断（离场流程是同步的）。
		for id in multiplayer.get_peers():
			if int(id) != old_peer and _net.avatar(int(id)) != null:
				return int(id)
		await _settle(0.3)
	return 0


func _wait_walk_report() -> Variant:
	var deadline := Time.get_ticks_msec() + int((WALK_SEC + 10.0) * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if _walk_end != null:
			return _walk_end
		await _settle(0.2)
	return null


func _wait_client_done() -> Dictionary:
	var deadline := Time.get_ticks_msec() + int(TOTAL_TIMEOUT * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if not _client_done.is_empty():
			return _client_done
		await _settle(0.3)
	return {}


func _wait_event_report() -> Dictionary:
	var deadline := Time.get_ticks_msec() + 30000
	while Time.get_ticks_msec() < deadline:
		if not _event_report.is_empty():
			return _event_report
		await _settle(0.3)
	return {}


func _wait_seat_report() -> Dictionary:
	var deadline := Time.get_ticks_msec() + 30000
	while Time.get_ticks_msec() < deadline:
		if not _seat_report.is_empty():
			return _seat_report
		await _settle(0.2)
	return {}


func _wait_heli_ready() -> bool:
	var deadline := Time.get_ticks_msec() + 90000
	while Time.get_ticks_msec() < deadline:
		if _heli_ready:
			return true
		await _settle(0.2)
	return false


func _finish_host() -> void:
	if _shot:
		await _take_shot("docs/img/net_mp_host.png")
	print("[mp-smoke] 断言=%d 失败=%d" % [_asserts, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


func _take_shot(rel: String) -> void:
	var dir := ProjectSettings.globalize_path("res://").path_join(rel.get_base_dir())
	DirAccess.make_dir_recursive_absolute(dir)
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := ProjectSettings.globalize_path("res://").path_join(rel)
	img.save_png(path)
	print("[mp-smoke] 截图 %s" % path)


# ---------------------------------------------------------------- RPC（两端同路径 /root/MpSmoke）

@rpc("any_peer", "call_remote", "reliable")
func _srv_ready(client_net_id: int, start: Vector3) -> void:
	_client_peer = multiplayer.get_remote_sender_id()
	_walk_start = start
	_check("主机：客户端报到（net_id=%d）" % client_net_id, client_net_id > 0)


@rpc("any_peer", "call_remote", "reliable")
func _srv_test_place(xz: Vector2) -> void:
	if _is_client:
		return
	var id := multiplayer.get_remote_sender_id()
	var p := _net.avatar(id) as Player
	if p == null:
		return
	p.global_position = Vector3(xz.x, p.global_position.y, xz.y)
	p.velocity = Vector3.ZERO
	print("[mp-smoke] 测试摆位 id=%d -> (%.1f, %.1f)" % [id, xz.x, xz.y])


@rpc("any_peer", "call_remote", "reliable")
func _srv_walked(pos: Vector3) -> void:
	_walk_end = pos


@rpc("any_peer", "call_remote", "reliable")
func _srv_walk_probe(move: Vector2, pressed: bool, pos: Vector3) -> void:
	print("[mp-smoke] walk 探针：本地 move=%s pressed=%s pos=%s" % [str(move), str(pressed), str(pos)])


@rpc("any_peer", "call_remote", "reliable")
func _srv_shop_report(done: bool, res: Dictionary) -> void:
	_client_shop = res
	_check("主机：客户端商店回执送达", done, str(res))
	_check("主机：客户端合法购买无 no_item",
		str(res.get("reason", "")) != "no_item", str(res))
	_check("主机：客户端购买文案可读",
		str(res.get("message", "")) != ""
		and not str(res.get("message", "")).contains("no_item"),
		str(res.get("message", "")))


@rpc("any_peer", "call_remote", "reliable")
func _srv_bug40_report(good: Dictionary, bad: Dictionary, sig: String,
		catalog_version: int) -> void:
	_check("主机：客户端目录签名与服务器一致",
		sig != "" and sig == ShopRegistry.signature(), "%s / %s" % [
			sig, ShopRegistry.signature()])
	_check("主机：客户端非法 ID 回执可读且不泄内部码",
		not str(bad.get("message", "")).contains("no_item")
		and str(bad.get("message", "")) != "", str(bad))
	_check("主机：客户端目录版本 ≥1", catalog_version >= 1,
		str(catalog_version))


@rpc("any_peer", "call_remote", "reliable")
func _srv_veh_report(done: bool, res: Dictionary, faction: String) -> void:
	_check("主机：客户端载具回执送达", done
		and str(res.get("def_id", "")) == "vehicle_sedan", str(res))
	_check("主机：载具已在服务器生成",
		_has_shop_vehicle("ShopVeh_%s_" % faction), faction)


@rpc("any_peer", "call_remote", "reliable")
func _srv_before_kick(money: int) -> void:
	_before_kick_seen = true
	print("[mp-smoke] 踢人前客户端钱包=%d" % money)


@rpc("any_peer", "call_remote", "reliable")
func _srv_heli_ready() -> void:
	_heli_ready = true
	print("[mp-smoke] 客户端已就位，开始直升机观察窗")


@rpc("any_peer", "call_remote", "reliable")
func _srv_spawn_seat_car() -> void:
	if _is_client:
		return
	var id := multiplayer.get_remote_sender_id()
	var p := _net.avatar(id) as Player
	var mgr := _main.get_node_or_null("VehicleManager") if _main != null else null
	if p == null or mgr == null or not mgr.has_method("spawn"):
		return
	var nm := "SeatProbe_%d" % id
	_seat_probe_nm = nm
	var car: Vehicle = mgr.spawn("vehicle_sedan",
		p.global_position + Vector3(5.0, 0.3, 0.0), 0.0, nm)
	if car == null:
		return
	car.set_meta("net_probe", true)
	_cli_seat_car.rpc_id(id, nm, car.global_position)


@rpc("authority", "call_remote", "reliable")
func _cli_seat_car(nm: String, at: Vector3) -> void:
	_seat_probe_nm = nm
	_seat_probe_at = at


@rpc("any_peer", "call_remote", "reliable")
func _srv_seat_probe_report(report: Dictionary) -> void:
	_seat_report = report
	print("[mp-smoke] 主机收到座位链路指标 %s" % str(report))


@rpc("any_peer", "call_remote", "reliable")
func _srv_done(asserts: int, fails: int, money_after: int) -> void:
	_client_done = {"asserts": asserts, "fails": fails}
	_client_money_after = money_after


@rpc("any_peer", "call_remote", "reliable")
func _srv_event_report(count: int, last_seq: int) -> void:
	_event_report = {"count": count, "seq": last_seq}


@rpc("any_peer", "call_remote", "reliable")
func _srv_log(line: String) -> void:
	print(line)
