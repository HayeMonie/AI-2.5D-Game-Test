extends Node3D
## S-54 噪音 / S-55 锈蚀 / S-56 感知 / S-57 载具 / S-58 卡壳 的天气调制自检。
##
## 判据不是"调用了 coeff()"就算过，而是**量出来的比值要等于系数表**：同一个入量、
## 同一把枪、同一辆车，在 晴 / 雨 / 风暴二阶 三种天气下量出三个数，逐个跟
## weather_defs 里的策划案基线对照（容差 1e-3）。系数表以后被人改了，这里就会红。
##
## 用法: godot --headless --path <proj> res://games/duckov/tools/s54_58_weather_mod_smoke.tscn
## 退出码 0 = 全部通过。

const MAIN := "res://games/duckov/scenes/main.tscn"
const AiPerception := preload("res://games/duckov/scripts/ai/ai_perception.gd")
const EnemyDefs := preload("res://games/duckov/scripts/ai/enemy_defs.gd")

## 与 weather_defs.gd 里的策划案基线一一对应；改表就要改这里（故意写死，不当复读机）
const EXPECT := {
	"sunny": {"rust": 1.0, "radius": 1.0, "scale": 1.0, "ambient": 0.0,
		"vision": 1.0, "grip": 1.0, "jam": 0.0},
	"rainy": {"rust": 1.35, "radius": 0.85, "scale": 0.9, "ambient": 0.3,
		"vision": 0.8, "grip": 0.85, "jam": 0.02},
	"storm_ii": {"rust": 2.0, "radius": 0.55, "scale": 1.25, "ambient": 1.0,
		"vision": 0.45, "grip": 0.55, "jam": 0.06},
}
const KEYS := ["sunny", "rainy", "storm_ii"]
const RUST_IN := 10.0
## 听力测点：距声源这么远（m），小于晴天半径，保证三种天气都还在传播范围内
const HEAR_DIST := 20.0

var _frames := 0
var _done := false
var _results: Array = []


func _ready() -> void:
	add_child((load(MAIN) as PackedScene).instantiate())


func _physics_process(_delta: float) -> void:
	_frames += 1
	if _done:
		return
	if _frames < 20:
		return
	var ws := WeatherService.of(get_tree())
	# 按名字找 main 根（别按"最后一个子节点"找：玩家 / FX 会把调试节点挂到
	# current_scene 也就是探针根上，顺序不可靠）
	var main := get_node_or_null("Main") as Node3D
	var player := main.get_node_or_null("Player") as Player
	if ws == null or player == null:
		# main 的玩家 / 载具是后续阶段才挂的，轮询等（gm_test 同款写法）
		if _frames > 600:
			var names: Array = []
			for c in main.get_children():
				names.append(c.name)
			print("[s54-58] main children: %s" % str(names))
			_fail("拿不到天气服务或玩家节点（ws=%s player=%s）" % [str(ws), str(player)])
			_finish()
		return
	_run(ws, player)
	_finish()


func _run(ws: WeatherService, player: Player) -> void:
	var attrs := player.get_attributes()
	if attrs == null:
		_fail("玩家没有 AttributesComponent")
		return
	var main := get_node_or_null("Main") as Node3D
	var veh := get_tree().get_first_node_in_group("vehicle") as Node
	# 主场景不再预刷车（vehicles=0 是正常开局），S-57 需要一台真实载具
	# 才能量出天气抓地系数；没有就借 VehicleManager 刷一台测试车。
	if veh == null:
		var mgr: Node = main.get_node_or_null("VehicleManager") if main != null else null
		if mgr != null and mgr.has_method("spawn"):
			veh = mgr.call("spawn", "vehicle_sedan",
				player.global_position + Vector3(5.0, 0.0, 0.0)) as Node
	var perc := AiPerception.new(EnemyDefs.preset("EnemyPreset_Scav"), player)
	var base_radius := float((RustDefs.noise_of("rifle") as Dictionary).get("radius", 0.0))
	var sunny_sight := 0.0
	var sunny_max := 0.0
	for key in KEYS:
		var exp_d := EXPECT[key] as Dictionary
		ws.force_phase("day")
		ws.force_weather(key)
		if ws.current_weather() != key:
			_fail("%s 强制天气没生效" % key)
			continue

		# S-55 锈蚀入量
		attrs.rust = 0.0
		var got_rust := attrs.add_rust(RUST_IN)
		_near("S-55 %s 锈蚀入量" % key, got_rust, RUST_IN * float(exp_d["rust"]))

		# S-54 传播半径
		NoiseBus.clear()
		NoiseBus.emit("rifle", Vector3.ZERO, "probe")
		var snap := NoiseBus.snapshot()
		var radius := 0.0
		if not snap.is_empty():
			radius = float((snap[0] as Dictionary).get("radius", 0.0))
		_near("S-54 %s 噪音半径" % key, radius, base_radius * float(exp_d["radius"]))

		# S-54 环境底噪掩盖（听者站在 20 m 外）
		var heard := NoiseBus.heard_by(Vector3(HEAR_DIST, 0.0, 0.0), 1.0)
		var loud := 0.0
		if not heard.is_empty():
			loud = float((heard[0] as Dictionary).get("loudness", 0.0))
		var reach := maxf(base_radius * float(exp_d["radius"]), 0.001)
		# 期望值照 heard_by 的公式算：表内三通道和 × 天气强度乘区 × 线性衰减
		# × (1 - 环境底噪)，底噪最高盖到 90%（storm_ii 留 10% 让 AI 还能模糊听到）
		var raw := float((RustDefs.noise_of("rifle") as Dictionary).get("shake", 0.0)) \
			+ float((RustDefs.noise_of("rifle") as Dictionary).get("heat", 0.0)) \
			+ float((RustDefs.noise_of("rifle") as Dictionary).get("radio", 0.0))
		var want_loud := raw * float(exp_d["scale"]) * (1.0 - HEAR_DIST / reach) \
			* (1.0 - minf(float(exp_d["ambient"]), 0.9))
		_near("S-54 %s 听觉响度" % key, loud, maxf(want_loud, 0.0))

		# S-56 视觉有效视距
		perc.update(0.016, 1.0, [])
		if key == "sunny":
			sunny_sight = perc.eff_dist
		_near("S-56 %s 有效视距" % key, perc.eff_dist,
			sunny_sight * float(exp_d["vision"]) / float((EXPECT["sunny"] as Dictionary)["vision"]))

		# S-57 载具极速
		if veh != null and veh.has_method("max_speed"):
			var mx := float(veh.call("max_speed"))
			if key == "sunny":
				sunny_max = mx
			_near("S-57 %s 极速" % key, mx,
				sunny_max * float(exp_d["grip"]) / float((EXPECT["sunny"] as Dictionary)["grip"]))
		else:
			_fail("S-57 场上没有载具可比")

		# S-58 卡壳：天气那一项是独立累加的（rust / fog 都置零时只看到天气）
		var jam0 := RustRepair.jam_chance(0.0, 0.0, 0.0)
		var jamw := RustRepair.jam_chance(0.0, 0.0, float(exp_d["jam"]))
		_near("S-58 %s 天气附加卡壳" % key, jamw - jam0, float(exp_d["jam"]))
	ws.force_weather("")
	ws.force_phase("")
	_check("解除强制后交回时钟", ws.forced_weather() == "" and ws.forced_phase() == "",
		"forced=%s/%s" % [ws.forced_weather(), ws.forced_phase()])


func _check(name: String, ok: bool, detail: String) -> void:
	_results.append([ok, name, detail])


func _near(name: String, got: float, want: float) -> void:
	_check(name, absf(got - want) <= 0.001 * maxf(1.0, absf(want)),
		"got=%.4f want=%.4f" % [got, want])


func _fail(detail: String) -> void:
	_results.append([false, "初始化", detail])


func _finish() -> void:
	_done = true
	var bad := 0
	for r in _results:
		var ok := bool((r as Array)[0])
		print("[s54-58] %-28s %s  %s" % [
			str((r as Array)[1]), "PASS" if ok else "FAIL", str((r as Array)[2])])
		if not ok:
			bad += 1
	print("[s54-58] result: %d/%d passed" % [_results.size() - bad, _results.size()])
	get_tree().quit(1 if bad > 0 else 0)
