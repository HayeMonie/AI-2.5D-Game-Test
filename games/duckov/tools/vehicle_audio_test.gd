extends Node3D
## V-45 ｜ 载具音频分层断言（vehicle_audio）。
## 用法: godot --headless --path <proj> res://games/duckov/tools/vehicle_audio_test.tscn
##
## 断言的是"事件 → 播放调用"这条链：把 `VehicleAudio` 的出口换成计数桩
## （`CountSink`），一个真声音都不放 —— console 版没有音频输出，听感没法验，
## 只能验链路。桩同时记下"哪个事件放了几次"和"各连续层当前的参数"。
##
## 相位机：每个相位占两帧 —— 第 1 帧在测试根节点里造事件（根节点的
## `_physics_process` 先于车跑），第 2 帧断言（此时车上的 VehicleAudio 节点
## 已经跑过一帧，连续层 / 离席结算都落地了）。
##
## 建议 CI 项名：`veh_audio`，判据末行 `[v-audio] 全部通过  断言=N  失败项=0`。

const AudioX := preload("res://games/duckov/scripts/vehicle/vehicle_audio.gd")
const Damage := preload("res://games/duckov/scripts/vehicle/vehicle_damage.gd")

const BUS_LAYOUT := "res://games/duckov/data/audio/default_bus_layout.tres"
const VEHICLE_SCENE := "res://games/duckov/scenes/vehicle.tscn"

## 计数桩（测试专用）：只记调用，不碰 AudioServer。
class CountSink extends RefCounted:
	var counts: Dictionary = {}
	var loops: Dictionary = {}

	func emit(_v, layer: StringName, event: StringName, opts: Dictionary) -> void:
		counts[event] = int(counts.get(event, 0)) + 1
		if bool(opts.get("loop", false)):
			loops[layer] = {
				"event": event,
				"pitch": float(opts.get("pitch", 1.0)),
				"volume_db": float(opts.get("volume_db", 0.0)),
			}

	func stop(_v, layer: StringName) -> void:
		loops.erase(layer)

	func count(event: StringName) -> int:
		return int(counts.get(event, 0))

	## 只清一次性事件的计数，保留 `loops`（连续层的当前状态还得接着看）
	func reset_counts() -> void:
		counts.clear()

	func reset() -> void:
		counts.clear()
		loops.clear()


var _n := 0
var _bad := 0
var _sink: CountSink = null
var _v: Vehicle = null          # 主车（相位机用，全程不被打废）
var _v2: Vehicle = null         # 带挂点的档位（武器站 / 挂点开火）
var _vb: Vehicle = null         # 消耗车（中弹 / 爆胎 / 报废那几条同步断言）
var _d0: TestDriver = null
var _phase := 0
var _f := 0
var _idle_pitch := 0.0


func _ready() -> void:
	_build_ground()
	_sink = CountSink.new()
	AudioX.set_sink(_sink)
	print("[v-audio] 载具音频分层断言（V-45）")
	_spawn()
	_check_layers()
	_check_bus_layout()
	_check_mappings()
	_check_sync_events()
	_sink.reset()  # 同步断言的计数清掉，后面相位机从头数
	# 消耗车 / 挂点车就地撤掉：留着它们每帧也会 tick（比如消耗车的玻璃早就碎了），
	# 会污染"每台车只算自己那份"的计数。
	_vb.free()
	_v2.free()


func _physics_process(_delta: float) -> void:
	_f += 1
	if _f == 1:
		_act(_phase)
		return
	if _f == 2:
		_assert(_phase)
		_phase += 1
		_f = 0
		return


# ---------------------------------------------------------------- 场地

func _build_ground() -> void:
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(400.0, 2.0, 400.0)
	shape.shape = box
	body.add_child(shape)
	body.position = Vector3(0.0, -1.0, 0.0)
	body.collision_layer = 1
	add_child(body)


func _make(id: String, pos: Vector3) -> Vehicle:
	var v := (load(VEHICLE_SCENE) as PackedScene).instantiate() as Vehicle
	v.def_id = id
	add_child(v)
	v.global_position = pos
	return v


func _spawn() -> void:
	_v = _make("vehicle_sedan", Vector3(0.0, 0.4, 0.0))
	_v2 = _make("vehicle_apc", Vector3(25.0, 0.4, 0.0))
	_vb = _make("vehicle_sedan", Vector3(50.0, 0.4, 0.0))
	_d0 = TestDriver.new()
	add_child(_d0)


# ---------------------------------------------------------------- 静态断言

func _check_layers() -> void:
	var a := _v.get_node_or_null("VehicleAudio")
	_check("挂点 attach：车上有 VehicleAudio 节点",
		a != null and a.get_script() == AudioX)
	var cov := AudioX.coverage()
	_check("事件覆盖 ≥90%%（%d/%d）" % [int(cov.get("wired", 0)), int(cov.get("total", 0))],
		float(cov.get("ratio", 0.0)) >= 0.9)
	# 五类必需音效各走各的总线（互不盖音）
	var seen: Dictionary = {}
	var ok := true
	for l in [AudioX.LAYER_ENGINE, AudioX.LAYER_TIRE, AudioX.LAYER_OIL,
			AudioX.LAYER_ALARM, AudioX.LAYER_CREW]:
		var b := AudioX.bus_of(l)
		if seen.has(b):
			ok = false
		seen[b] = true
	_check("分层：五类音效各走各的总线", ok)
	# 素材清单（给美术的采购单）
	var wl := AudioX.wishlist()
	var missing := 0
	var shaped := wl.size() > 0
	for w in wl:
		var d := w as Dictionary
		if str(d.get("want", "")) == "" or str(d.get("desc", "")) == "":
			shaped = false
		if not ResourceLoader.exists(str(d.get("want", ""))):
			missing += 1
	_check("素材清单：%d 条全都有路径与说明且盘上尚无" % wl.size(),
		shaped and missing == wl.size())
	_check("层归属 引擎转速→engine", AudioX.layer_of(&"engine_move") == AudioX.LAYER_ENGINE)
	_check("层归属 爆胎→tire", AudioX.layer_of(&"part_broken_tire") == AudioX.LAYER_TIRE)
	_check("层归属 漏油→oil", AudioX.layer_of(&"oil_leak") == AudioX.LAYER_OIL)
	_check("层归属 爆炸预警→alarm", AudioX.layer_of(&"fuel_ignited") == AudioX.LAYER_ALARM)
	_check("层归属 换座→crew", AudioX.layer_of(&"crew_swap") == AudioX.LAYER_CREW)


func _check_bus_layout() -> void:
	var f := FileAccess.open(BUS_LAYOUT, FileAccess.READ)
	if f == null:
		_check("总线布局可读", false)
		return
	var text := f.get_as_text()
	f.close()
	var ok := true
	for n in ["Vehicle", "Vehicle_Engine", "Vehicle_Tire", "Vehicle_Oil",
			"Vehicle_Alarm", "Vehicle_Crew", "Vehicle_Body"]:
		if text.find("&\"%s\"" % n) < 0:
			ok = false
	_check("总线布局：七条载具总线都在 default_bus_layout.tres", ok)
	# 六条层总线都 send 到 Vehicle → 拧 Vehicle 一条就能整车调音量
	_check("总线布局：六条层总线都汇到 Vehicle（可整体调音量）",
		text.count("send = &\"Vehicle\"") == 6)


func _check_mappings() -> void:
	var p0 := AudioX.engine_params(0.0)
	var pm := AudioX.engine_params(0.5)
	var p1 := AudioX.engine_params(1.0)
	_check("引擎映射 rpm 随转速单调", float(p1.get("rpm", 0.0)) > float(p0.get("rpm", 0.0)))
	_check("引擎映射 pitch 随转速连续变化（不是开关）",
		float(p1.get("pitch", 0.0)) > float(p0.get("pitch", 0.0)) + 0.5
		and absf(float(pm.get("pitch", 0.0))
			- (float(p0.get("pitch", 0.0)) + float(p1.get("pitch", 0.0))) * 0.5) < 0.001)
	_check("引擎映射 音量随转速连续变化",
		float(p1.get("volume_db", 0.0)) > float(p0.get("volume_db", 0.0)) + 5.0)
	var a0 := AudioX.alarm_params(0.0)
	var a1 := AudioX.alarm_params(1.0)
	_check("预警映射 倒计时越近滴答越急",
		float(a1.get("interval", 0.0)) < float(a0.get("interval", 0.0)) - 0.5)
	_check("预警映射 倒计时越近越尖越响",
		float(a1.get("pitch", 0.0)) > float(a0.get("pitch", 0.0))
		and float(a1.get("volume_db", 0.0)) > float(a0.get("volume_db", 0.0)))


## 同步事件：signal 一发就到，不需要帧。
func _check_sync_events() -> void:
	_vb.damage_part("engine", 5.0)
	_check("事件 部件中弹 → part_hit", _sink.count(&"part_hit") >= 1)
	_vb.damage_part("wheel_fr", 9999.0)
	_check("事件 爆胎 → part_broken_tire（tire 层）", _sink.count(&"part_broken_tire") == 1)
	_vb.damage_part("engine", 9999.0)
	_check("事件 引擎报废 → part_broken_engine", _sink.count(&"part_broken_engine") == 1)
	_vb.damage_part("fuel_tank", 9999.0)
	_check("事件 油箱击穿 → part_broken_fuel", _sink.count(&"part_broken_fuel") == 1)
	_vb.damage_part("armor", 9999.0)
	_check("事件 装甲报废 → part_broken_armor", _sink.count(&"part_broken_armor") == 1)
	if _v2.parts.has("weapon_mount"):
		_v2.damage_part("weapon_mount", 9999.0)
		_check("事件 武器站报废 → part_broken_mount", _sink.count(&"part_broken_mount") == 1)
	else:
		_check("事件 武器站报废 → part_broken_mount", false)
	# V-46 的噪声语义直接驱动引擎层（不重复 NoiseBus.emit）
	_v.set("_speed", 8.0)
	_v.noise_emitted.emit(_v.global_position, 90.0)
	_check("事件 行驶噪声 → engine_move（引擎转速层）", _sink.count(&"engine_move") == 1)
	_v.set("_speed", 0.0)
	_v.noise_emitted.emit(_v.global_position, 40.0)
	_check("事件 怠速噪声 → engine_idle（引擎转速层）", _sink.count(&"engine_idle") == 1)
	# 车载挂点开火：车内闷响（车外那声是 V-46 的 Sfx.play_shot，两条总线分层）
	_v2.hardpoint_fired.emit(_v2)
	_check("事件 挂点开火 → hardpoint_fire（车内闷响）", _sink.count(&"hardpoint_fire") == 1)
	_check("装了计数桩：一个真播放器都没建", AudioX._one_pool.size() == 0)
	_check_resync()


## 座位表被**静默**改过（`net_apply_seats` 联网同步 / `VehicleState._apply_seats` 读档还原
## 都不发 `rider_changed`）之后必须 `resync_for`，否则下一次真信号会拿陈快照去 diff，
## 把"上车"错判成"换座"。这条就是钉住这个契约。
func _check_resync() -> void:
	var vc := _make("vehicle_sedan", Vector3(80.0, 0.4, 0.0))
	var p := TestDriver.new()
	add_child(p)
	vc.enter(p, 0)           # 真上车 → 快照 {p: 0座}
	vc._seats[0] = null      # 静默清座（模拟读档还原 / 联网同步）
	AudioX.resync_for(vc)    # ← 对齐快照
	vc._seats[1] = p         # 静默换到 1 号座……
	vc.rider_changed.emit(vc)  # ……这次发了信号：应判"上车"，不是"换座"
	_check("静默改座位表 → resync 后不错判成换座",
		_sink.count(&"crew_swap") == 0 and _sink.count(&"crew_enter") == 2)
	vc.free()
	p.free()


# ---------------------------------------------------------------- 相位机

func _act(p: int) -> void:
	match p:
		0: _v.enter(_d0, 0)                                  # 上车
		1: _v.swap_seat(_d0, 1)                              # 换座
		2: _v.exit(_d0)                                      # 下车
		3: _v.enter(_d0, 0)                                  # 再上车 → 着车
		4:
			_v.set("_speed", 8.0)
			_v.noise_emitted.emit(_v.global_position, 90.0)  # 行驶 → 转速拉高
		# bleed 传 0：只打穿这一个部件，别让溢流把 hull 灌死（hull 归零 = 整车损毁，
		# 后面的相位就测不下去了）。爆胎 / 报废那些同步断言走的是默认 bleed。
		5: _v.damage_part("fuel_tank", 9999.0, 0.0)          # 油箱击穿 → 漏油
		6: _v.set("hp", 10.0)                                # 残血 → 冒烟
		7: _v.damage_part("armor", 9999.0, 0.0)              # 主部件进 warn → 玻璃碎
		# 全员下车（相位 2）本来就会熄火一次，这里只数"油尽"这一声
		8:
			_sink.reset_counts()
			_v.set("fuel", 0.0)                            # 油尽 → 熄火
		9:
			_v.set("fuel", 50.0)
			Damage.try_ignite(_v)                            # 点燃 → 爆炸预警
		10: Damage.destroy(_v)                               # 损毁 → 爆炸 + 弹出
		_: pass


func _assert(p: int) -> void:
	match p:
		0: _check("事件 上车 → crew_enter", _sink.count(&"crew_enter") == 1)
		1: _check("事件 换座 → crew_swap（不是下车+上车）",
			_sink.count(&"crew_swap") == 1 and _sink.count(&"crew_exit") == 0)
		2: _check("事件 下车 → crew_exit", _sink.count(&"crew_exit") == 1)
		3:
			_idle_pitch = float(_loop(AudioX.LAYER_ENGINE).get("pitch", 0.0))
			_check("连续层 引擎起机（engine_loop 在 Vehicle_Engine 上）",
				_sink.loops.has(AudioX.LAYER_ENGINE)
				and String(_loop(AudioX.LAYER_ENGINE).get("event", &"")) == "engine_loop")
		4: _check("连续层 转速随车速抬高 pitch（%.2f → %.2f）" % [
				_idle_pitch, float(_loop(AudioX.LAYER_ENGINE).get("pitch", 0.0))],
			_sink.count(&"engine_move") >= 1
			and float(_loop(AudioX.LAYER_ENGINE).get("pitch", 0.0)) > _idle_pitch + 0.1)
		5: _check("连续层 漏油 → oil_leak + oil_loop",
			_sink.count(&"oil_leak") >= 1 and _sink.loops.has(AudioX.LAYER_OIL))
		6: _check("事件 残血冒烟 → body_smoke", _sink.count(&"body_smoke") >= 1)
		7: _check("事件 座舱玻璃碎裂 → body_glass", _sink.count(&"body_glass") == 1)
		8: _check("事件 油尽熄火 → engine_stall 且引擎层停了",
			_sink.count(&"engine_stall") == 1 and not _sink.loops.has(AudioX.LAYER_ENGINE))
		9: _check("事件 油箱点燃 → fuel_ignited + alarm_tick（爆炸预警）",
			_sink.count(&"fuel_ignited") == 1 and _sink.count(&"alarm_tick") >= 1)
		10:
			_check("事件 损毁 → destroyed 爆炸", _sink.count(&"destroyed") == 1)
			_check("事件 损毁弹出乘员 → crew_eject", _sink.count(&"crew_eject") == 1)
			_check("损毁后六个层全部停干净", _sink.loops.is_empty())
		11: _finish()
		_: _finish()


func _finish() -> void:
	var cov := AudioX.coverage()
	print("[v-audio] 事件覆盖 %d/%d = %.1f%%（验收线 ≥90%%）" % [
		int(cov.get("wired", 0)), int(cov.get("total", 0)),
		float(cov.get("ratio", 0.0)) * 100.0])
	print("[v-audio] 缺音频素材 %d 个（清单见 VehicleAudio.ASSET_WISHLIST）"
		% AudioX.wishlist().size())
	print("[v-audio] %s  断言=%d  失败项=%d" % [
		"全部通过" if _bad == 0 else "有失败项", _n, _bad])
	AudioX.set_sink(null)
	get_tree().quit(0 if _bad == 0 else 1)


## 连续层当前参数（层没在放就给空字典，别让 `as Dictionary` 抛错把整段断言吞掉）。
func _loop(layer: StringName) -> Dictionary:
	var d: Dictionary = _sink.loops.get(layer, {}) as Dictionary
	return d


func _check(what: String, ok: bool) -> void:
	_n += 1
	if not ok:
		_bad += 1
	print("  %-46s %s" % [what, "OK " if ok else "BAD"])
