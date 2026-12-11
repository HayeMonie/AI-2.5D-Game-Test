class_name VehicleAudio
extends Node
## V-45 ｜ 载具音频分层（VH6 / VEH.4）。依赖 V-16（油箱点燃 8 s 倒计时）。
##
## 与 V-46 的分工（别把两套混起来）：
##   V-46 = **AI 噪声总线**（`NoiseBus.emit` 写 POI，锈潮靠它找车，见 `vehicle_logistics.gd`
##          / `vehicle_damage.gd` 里那几处 `NoiseBus.emit`）—— 那是"敌人听到什么"。
##   V-45 = **玩家侧播放分层**（AudioServer 总线 + 5 类音效）—— 这是"玩家听到什么"。
## 本层订阅 V-46 已经发出的 `noise_emitted` 信号来驱动引擎转速层，一行 `NoiseBus.emit`
## 都不重复。
##
## 六个层 → 七条总线（全部汇到 `Vehicle` 总线下：`Vehicle` → `SFX` → `Master`），
## 于是"整台车太吵"只需要拧 `Vehicle` 一条总线：
##   engine 引擎转速（连续音，pitch/音量随 rpm 连续映射）  → Vehicle_Engine
##   tire   爆胎（一次性）                                  → Vehicle_Tire
##   oil    漏油（连续音，音量随症状档）                     → Vehicle_Oil
##   alarm  爆炸预警（周期性，节奏随倒计时加速）             → Vehicle_Alarm
##   crew   上车 / 下车 / 换座 / 弹出（一次性）              → Vehicle_Crew
##   body   中弹 / 部件报废 / 爆炸 / 冒烟 / 玻璃（一次性）   → Vehicle_Body
##
## 挂到每台车身上：`Vehicle._ready()` 末尾 `VehicleAudio.attach(self)`。
##   * 一次性音：直接由车的 7 个 signal 驱动（同步）；
##   * 连续音（引擎 / 漏油 / 预警）：在 `_physics_process` 里按状态维护；
##   * 乘员的四类事件没有独立 signal，靠 `rider_changed` + 座位表快照差分出来
##     （换座 = 同一个人先离席再入席，差分里表现为"座位号变了"），
##     这样 `vehicle_crew.gd` 一行都不用改。
##
## ⚠ 快照的已知前提：差分依赖"座位表的每次变动都发 `rider_changed`"。凡是**静默**改
## `_seats` 的入口（`VehicleCrew.net_apply_seats` 联网同步、`VehicleState._apply_seats`
## 读档还原）改完之后必须调一次 `resync_for(v)`，否则下一次真信号会拿陈快照去 diff。
##
## ⚠ 素材状态：工程里没有任何载具音频（只有 `docs/ref/audio/wav/` 那批枪声 / 换弹，
## 且 `res://games/duckov/assets/audio/` 整个目录都还没建）。所以六层的音目前全是
## **运行时合成的程序化占位音**（与 `Sfx` 同一套做法，16bit PCM 现算），
## 期望素材清单见 `ASSET_WISHLIST()` —— 素材到位后把 `stream_of()` 换成 `load()` 即可，
## 调用点一个字都不用动。

# 同 `vehicle.gd`：用 preload 引同层模块，不依赖 `.godot` 的全局类缓存
const VehicleDamageX := preload("res://games/duckov/scripts/vehicle/vehicle_damage.gd")
const VehicleCrewX := preload("res://games/duckov/scripts/vehicle/vehicle_crew.gd")
const VehiclePartsX := preload("res://games/duckov/scripts/vehicle/vehicle_parts.gd")
## 自己的路径。`load()` 用它做运行时自加载，见 `attach()`
const SELF_PATH := "res://games/duckov/scripts/vehicle/vehicle_audio.gd"

# ---------------------------------------------------------------- 层 / 总线

const NODE_NAME := "VehicleAudio"

const LAYER_ENGINE := &"engine"
const LAYER_TIRE := &"tire"
const LAYER_OIL := &"oil"
const LAYER_ALARM := &"alarm"
const LAYER_CREW := &"crew"
const LAYER_BODY := &"body"

## 层 → 总线。六层互不盖音，且能被 `Vehicle` 总线整体调音量。
## 七条总线写在 `res://games/duckov/data/audio/default_bus_layout.tres`。
const BUS_OF_LAYER := {
	LAYER_ENGINE: &"Vehicle_Engine",
	LAYER_TIRE: &"Vehicle_Tire",
	LAYER_OIL: &"Vehicle_Oil",
	LAYER_ALARM: &"Vehicle_Alarm",
	LAYER_CREW: &"Vehicle_Crew",
	LAYER_BODY: &"Vehicle_Body",
}

## 各层的基准音量（dB）；一次性音没单独给 `volume_db` 时用它。
const LAYER_DB := {
	LAYER_ENGINE: -10.0,
	LAYER_TIRE: -3.0,
	LAYER_OIL: -14.0,
	LAYER_ALARM: -4.0,
	LAYER_CREW: -8.0,
	LAYER_BODY: -6.0,
}

# ---------------------------------------------------------------- 引擎转速映射

const RPM_IDLE := 800.0
const RPM_REDLINE := 6000.0
const PITCH_IDLE := 0.55
const PITCH_REDLINE := 1.85
const VOL_IDLE_DB := -18.0
const VOL_REDLINE_DB := -7.0
## 引擎 warn 档（抖动）的 pitch / 音量扰动幅度
const ENGINE_WARN_PITCH_JITTER := 0.06
const ENGINE_WARN_DB_JITTER := 1.5

# ---------------------------------------------------------------- 爆炸预警（V-16）

const ALARM_INTERVAL_SLOW := 0.90
const ALARM_INTERVAL_FAST := 0.16
const ALARM_PITCH_LOW := 0.85
const ALARM_PITCH_HIGH := 1.60
const ALARM_DB_LOW := -8.0
const ALARM_DB_HIGH := -1.0

## 冒烟嘶声的重复间隔（与 `VehicleLogistics.effects()` 的 0.7 s 同一个节奏）
const SMOKE_INTERVAL := 0.7

const POOL_SIZE := 6
const MIX_RATE := 22050

# ---------------------------------------------------------------- 事件表（验收用）

## V-45 验收口径：载具产生的**全量**事件 → 音效层。
## 覆盖率 = wired / 总数，由 `coverage()` 算，`vehicle_audio_test` 把它打进关键行。
##
## `owner` = `V-45`（本层接线）/ `既有`（V-46 及更早就有的音效，本层不重复加音）。
## `wired` = 这个事件今天真的有声音（覆盖率分母里的分子）。
const EVENTS: Array = [
	{"id": &"crew_enter", "layer": LAYER_CREW, "owner": &"V-45", "wired": true, "desc": "上车"},
	{"id": &"crew_exit", "layer": LAYER_CREW, "owner": &"V-45", "wired": true, "desc": "下车"},
	{"id": &"crew_swap", "layer": LAYER_CREW, "owner": &"V-45", "wired": true, "desc": "换座"},
	{"id": &"crew_eject", "layer": LAYER_CREW, "owner": &"V-45", "wired": true, "desc": "损毁弹出乘员"},
	{"id": &"part_hit", "layer": LAYER_BODY, "owner": &"V-45", "wired": true, "desc": "部件中弹"},
	{"id": &"part_broken_engine", "layer": LAYER_BODY, "owner": &"V-45", "wired": true, "desc": "引擎报废"},
	{"id": &"part_broken_tire", "layer": LAYER_TIRE, "owner": &"V-45", "wired": true, "desc": "爆胎"},
	{"id": &"part_broken_fuel", "layer": LAYER_BODY, "owner": &"V-45", "wired": true, "desc": "油箱击穿"},
	{"id": &"part_broken_armor", "layer": LAYER_BODY, "owner": &"V-45", "wired": true, "desc": "装甲报废"},
	{"id": &"part_broken_mount", "layer": LAYER_BODY, "owner": &"V-45", "wired": true, "desc": "武器站报废"},
	{"id": &"part_broken_hull", "layer": LAYER_BODY, "owner": &"V-45", "wired": true, "desc": "车体报废（兜底分支）"},
	{"id": &"oil_leak", "layer": LAYER_OIL, "owner": &"V-45", "wired": true, "desc": "漏油（warn 慢漏 / dead 快漏）"},
	{"id": &"fuel_ignited", "layer": LAYER_ALARM, "owner": &"V-45", "wired": true, "desc": "油箱点燃（预警起）"},
	{"id": &"alarm_tick", "layer": LAYER_ALARM, "owner": &"V-45", "wired": true, "desc": "爆炸预警滴答（越近越急）"},
	{"id": &"destroyed", "layer": LAYER_BODY, "owner": &"V-45", "wired": true, "desc": "损毁爆炸"},
	{"id": &"engine_move", "layer": LAYER_ENGINE, "owner": &"V-45", "wired": true, "desc": "行驶（V-46 vehicle_move 驱动）"},
	{"id": &"engine_idle", "layer": LAYER_ENGINE, "owner": &"V-45", "wired": true, "desc": "怠速（V-46 vehicle_idle 驱动）"},
	{"id": &"engine_stall", "layer": LAYER_ENGINE, "owner": &"V-45", "wired": true, "desc": "油尽 / 引擎废 → 熄火"},
	{"id": &"body_smoke", "layer": LAYER_BODY, "owner": &"V-45", "wired": true, "desc": "残血冒烟"},
	{"id": &"body_glass", "layer": LAYER_BODY, "owner": &"V-45", "wired": true, "desc": "座舱玻璃碎裂"},
	{"id": &"hardpoint_fire", "layer": LAYER_BODY, "owner": &"V-45", "wired": true, "desc": "车载挂点开火（车内闷响）"},
	{"id": &"hardpoint_dry", "layer": LAYER_BODY, "owner": &"既有", "wired": true, "desc": "挂点空仓 / 卡壳（Sfx.play_click）"},
]

## 缺的音频素材清单（给美术 / 音频的采购单）。当前全部用 `stream_of()` 的占位音顶着。
const ASSET_WISHLIST: Array = [
	{"layer": LAYER_ENGINE, "want": "res://games/duckov/assets/audio/sfx/vehicle/engine_loop.wav",
		"desc": "引擎循环底噪（无缝 loop，1 s，采样率不限），四缸以上通用"},
	{"layer": LAYER_ENGINE, "want": "res://games/duckov/assets/audio/sfx/vehicle/engine_stall.wav",
		"desc": "熄火（转速跌落 0.6 s）"},
	{"layer": LAYER_TIRE, "want": "res://games/duckov/assets/audio/sfx/vehicle/tire_burst.wav",
		"desc": "爆胎（短促爆响 0.35 s，带低频砰）"},
	{"layer": LAYER_OIL, "want": "res://games/duckov/assets/audio/sfx/vehicle/oil_loop.wav",
		"desc": "漏油（无缝 loop，低频咕噜，0.8 s）"},
	{"layer": LAYER_ALARM, "want": "res://games/duckov/assets/audio/sfx/vehicle/fuse_alarm.wav",
		"desc": "爆炸预警滴答（单声 0.16 s，靠 pitch 加速表现紧迫）"},
	{"layer": LAYER_ALARM, "want": "res://games/duckov/assets/audio/sfx/vehicle/fuel_ignite.wav",
		"desc": "油箱被点着那一声轰（0.45 s）"},
	{"layer": LAYER_CREW, "want": "res://games/duckov/assets/audio/sfx/vehicle/seat_swap.wav",
		"desc": "换座（布料摩擦 + 落座 0.26 s）"},
	{"layer": LAYER_CREW, "want": "res://games/duckov/assets/audio/sfx/vehicle/seat_enter.wav",
		"desc": "上车（开门 + 落座 0.20 s）"},
	{"layer": LAYER_CREW, "want": "res://games/duckov/assets/audio/sfx/vehicle/seat_exit.wav",
		"desc": "下车（0.20 s）"},
	{"layer": LAYER_CREW, "want": "res://games/duckov/assets/audio/sfx/vehicle/seat_eject.wav",
		"desc": "损毁弹出（0.42 s）"},
	{"layer": LAYER_BODY, "want": "res://games/duckov/assets/audio/sfx/vehicle/body_hit.wav",
		"desc": "车体金属中弹（0.09 s）"},
	{"layer": LAYER_BODY, "want": "res://games/duckov/assets/audio/sfx/vehicle/body_broken.wav",
		"desc": "部件报废（引擎 / 装甲 / 油箱 / 武器站共用一个底，靠 pitch 区分）"},
	{"layer": LAYER_BODY, "want": "res://games/duckov/assets/audio/sfx/vehicle/vehicle_explosion.wav",
		"desc": "整车爆炸（0.9 s 低沉长尾）"},
	{"layer": LAYER_BODY, "want": "res://games/duckov/assets/audio/sfx/vehicle/vehicle_smoke.wav",
		"desc": "残血冒烟嘶声（0.5 s）"},
	{"layer": LAYER_BODY, "want": "res://games/duckov/assets/audio/sfx/vehicle/glass_crack.wav",
		"desc": "座舱玻璃碎裂（0.12 s 高频）"},
	{"layer": LAYER_BODY, "want": "res://games/duckov/assets/audio/sfx/vehicle/hardpoint_fire.wav",
		"desc": "车载挂点车内闷响（0.20 s，低通；与车外枪声 Sfx.play_shot 分层叠加）"},
]

# ---------------------------------------------------------------- 运行时状态

## 测试用计数桩：装了它就一个真声音都不放（console 版没有音频输出，
## 只能断言"事件 → 播放调用"这条链）。桩只需要有 `emit(v, layer, event, opts)`
## 和 `stop(v, layer)` 两个方法。
static var _sink: Object = null
static var _one_pool: Array = []
static var _one_cursor := 0
static var _loops: Dictionary = {}
static var _streams: Dictionary = {}

# ---------------------------------------------------------------- 静态读数

static func layers() -> Array[StringName]:
	return [LAYER_ENGINE, LAYER_TIRE, LAYER_OIL, LAYER_ALARM, LAYER_CREW, LAYER_BODY]


static func bus_of(layer: StringName) -> StringName:
	return StringName(BUS_OF_LAYER.get(layer, &"SFX"))


## 总线真在 AudioServer 里就用它，不在（老布局 / headless 兜底）退回 Master。
static func resolved_bus(layer: StringName) -> StringName:
	var b := bus_of(layer)
	return b if AudioServer.get_bus_index(b) >= 0 else &"Master"


## 连续层的"载体流"（`engine_loop` / `oil_loop`）不是事件，不进 `EVENTS`
## （进去会把覆盖率的分母算大），单独记一张"这条流归哪层"。
const STREAM_LAYER := {
	&"engine_loop": LAYER_ENGINE,
	&"oil_loop": LAYER_OIL,
}


static func layer_of(event: StringName) -> StringName:
	if STREAM_LAYER.has(event):
		return StringName(STREAM_LAYER[event])
	for e in EVENTS:
		var d := e as Dictionary
		if StringName(d.get("id", &"")) == event:
			return StringName(d.get("layer", LAYER_BODY))
	return LAYER_BODY


## 验收数字：事件覆盖率。
static func coverage() -> Dictionary:
	var wired := 0
	for e in EVENTS:
		if bool((e as Dictionary).get("wired", false)):
			wired += 1
	var total := EVENTS.size()
	return {
		"total": total,
		"wired": wired,
		"ratio": float(wired) / float(maxi(total, 1)),
	}


static func wishlist() -> Array:
	return ASSET_WISHLIST


static func set_sink(s: Object) -> void:
	_sink = s


static func sink() -> Object:
	return _sink


## 引擎转速 → 连续层参数（纯函数，测试直接调）。`ratio` = |速度| / 极速。
static func engine_params(ratio: float) -> Dictionary:
	var r := clampf(ratio, 0.0, 1.0)
	return {
		"rpm": lerpf(RPM_IDLE, RPM_REDLINE, r),
		"pitch": lerpf(PITCH_IDLE, PITCH_REDLINE, r),
		"volume_db": lerpf(VOL_IDLE_DB, VOL_REDLINE_DB, r),
	}


## 爆炸预警 → 滴答参数（纯函数）。`t` = 倒计时走过的比例 0→1。
static func alarm_params(t: float) -> Dictionary:
	var k := clampf(t, 0.0, 1.0)
	return {
		"interval": lerpf(ALARM_INTERVAL_SLOW, ALARM_INTERVAL_FAST, k),
		"pitch": lerpf(ALARM_PITCH_LOW, ALARM_PITCH_HIGH, k),
		"volume_db": lerpf(ALARM_DB_LOW, ALARM_DB_HIGH, k),
	}


# ---------------------------------------------------------------- 挂到车上

static func attach(v: Node) -> Node:
	if v == null or not is_instance_valid(v):
		return null
	var old := v.get_node_or_null(NODE_NAME)
	if old != null:
		return old
	# 这里不能写 `VehicleAudio.new()`：那是全局类名，要靠 `.godot` 的类缓存，
	# 而本文件还没进缓存时 headless 下解析不到（新检出 / CI 必然踩到）。
	# 用 `load()` 运行时自加载绕开；preload 自引用会构成循环依赖，所以不用。
	var a := Node.new()
	a.name = NODE_NAME
	a.set_script(load(SELF_PATH) as Script)
	v.add_child(a)  # `_ready()` 里自己认父节点并接线
	return a


func bind_vehicle(v: Node) -> void:
	if _bound or v == null:
		return
	_bound = true
	_v = v
	if v.has_signal("part_hit"):
		(v.part_hit as Signal).connect(_on_part_hit)
	if v.has_signal("part_broken"):
		(v.part_broken as Signal).connect(_on_part_broken)
	if v.has_signal("fuel_ignited"):
		(v.fuel_ignited as Signal).connect(_on_fuel_ignited)
	if v.has_signal("vehicle_destroyed"):
		(v.vehicle_destroyed as Signal).connect(_on_destroyed)
	if v.has_signal("rider_changed"):
		(v.rider_changed as Signal).connect(_on_rider_changed)
	if v.has_signal("noise_emitted"):
		(v.noise_emitted as Signal).connect(_on_noise)
	if v.has_signal("hardpoint_fired"):
		(v.hardpoint_fired as Signal).connect(_on_hardpoint_fired)
	_last_seats = _snapshot()


func _ready() -> void:
	# 兜底：`attach()` 没走到（比如手工在编辑器里挂了这个节点）时自己认父节点。
	if _bound:
		return
	var p := get_parent()
	if p != null and "def_id" in p:
		bind_vehicle(p)


# ---------------------------------------------------------------- 实例状态

## ⚠ 刻意不标 `Node`：车身是 `Vehicle`，但本层只按鸭子类型读（`max_speed()` /
## `speed()` 这些都在 Vehicle 上），标成 Node 会让 GDScript 报"基类没有该方法"。
var _v = null
var _bound := false
var _last_seats: Dictionary = {}
## instance_id -> 原座号：离席先挂起一帧，确认不是换座才判"下车"
var _pending_left: Dictionary = {}
var _engine_on := false
var _oil_level := -1
var _alarm_on := false
var _alarm_timer := 0.0
var _smoke_timer := 0.0
var _glass_done := false


func _physics_process(delta: float) -> void:
	if _v == null or not is_instance_valid(_v):
		return
	_flush_crew()
	_tick_engine()
	_tick_oil()
	_tick_alarm(delta)
	_tick_body(delta)


# ---------------------------------------------------------------- 连续层

## 引擎：有人坐 / 在动 = 着车；油尽、引擎废、车毁 = 熄火（并给一声熄火音）。
func _tick_engine() -> void:
	var parts := _v.get("parts") as Dictionary
	var dead_engine := parts.has("engine") and VehicleDamageX.is_part_dead(_v, "engine")
	var has_fuel := float(_v.get("fuel")) > 0.0
	var riders := VehicleCrewX.rider_count(_v)
	var moving := absf(float(_v.get("_speed"))) > 0.2
	var want := not bool(_v.get("destroyed")) and not dead_engine and has_fuel \
		and (riders > 0 or moving)
	if want != _engine_on:
		_engine_on = want
		if not want:
			_stop(LAYER_ENGINE)
			# 车毁时已经有爆炸音，不叠熄火
			if not bool(_v.get("destroyed")):
				_emit(&"engine_stall", {})
			return
	if not _engine_on:
		return
	var ratio := clampf(absf(float(_v.get("_speed")))
		/ maxf(_v.max_speed(), 0.001), 0.0, 1.0)
	_apply_engine(ratio)


func _apply_engine(ratio: float) -> void:
	var p := engine_params(ratio)
	var pitch := float(p.get("pitch", 1.0))
	var db := float(p.get("volume_db", 0.0))
	# 引擎 warn 档：抖动（转速不稳），只动 pitch / 音量，不动行为
	if VehicleDamageX.symptom_level(_v, "engine") == 1:
		pitch += randf_range(-ENGINE_WARN_PITCH_JITTER, ENGINE_WARN_PITCH_JITTER)
		db += randf_range(-ENGINE_WARN_DB_JITTER, ENGINE_WARN_DB_JITTER)
	_play(&"engine_loop", {"loop": true, "pitch": pitch, "volume_db": db})


## 漏油：油箱 warn（慢漏）/ dead（快漏）→ 连续咕噜声，音量随档位。
func _tick_oil() -> void:
	var parts := _v.get("parts") as Dictionary
	var lvl := 0
	if not bool(_v.get("destroyed")) and parts.has("fuel_tank") and float(_v.get("fuel")) > 0.0:
		lvl = VehicleDamageX.symptom_level(_v, "fuel_tank")
	if lvl == _oil_level:
		return
	_oil_level = lvl
	if lvl <= 0:
		_stop(LAYER_OIL)
		return
	_emit(&"oil_leak", {"level": lvl})
	_play(&"oil_loop", {"loop": true,
		"pitch": 0.85 if lvl == 1 else 1.0,
		"volume_db": -18.0 if lvl == 1 else -12.0})


## 爆炸预警（V-16）：倒计时越短，滴答越急、越尖、越响。
func _tick_alarm(delta: float) -> void:
	var burning := VehicleDamageX.is_burning(_v)
	if burning != _alarm_on:
		_alarm_on = burning
		_alarm_timer = 0.0
		if not burning:
			_stop(LAYER_ALARM)
	if not _alarm_on:
		return
	var fuse := VehicleDamageX.fuse_left(_v)
	var total := maxf(VehiclePartsX.num("fuel_fire_fuse", str(_v.get("def_id"))), 0.001)
	var t := clampf(1.0 - fuse / total, 0.0, 1.0)
	_alarm_timer -= delta
	if _alarm_timer > 0.0:
		return
	var p := alarm_params(t)
	_alarm_timer = float(p.get("interval", 0.5))
	_emit(&"alarm_tick", {"pitch": p.get("pitch", 1.0), "volume_db": p.get("volume_db", 0.0)})


## 冒烟（周期嘶声）+ 玻璃碎裂（一次性）。
func _tick_body(delta: float) -> void:
	var def := _v.get("def") as Dictionary
	var hp := float(_v.get("hp"))
	var smoking := not bool(_v.get("destroyed")) and hp < float(def.get("hp_max", 100.0)) * 0.3
	if smoking:
		_smoke_timer -= delta
		if _smoke_timer <= 0.0:
			_smoke_timer = SMOKE_INTERVAL
			_emit(&"body_smoke", {})
	else:
		_smoke_timer = 0.0
	if _glass_done or _v.get("_glass") == null:
		return
	var parts := _v.get("parts") as Dictionary
	for key in ["hull", "armor", "engine"]:
		if parts.has(key) and VehicleDamageX.symptom_level(_v, str(key)) >= 1:
			_glass_done = true
			_emit(&"body_glass", {})
			return


# ---------------------------------------------------------------- 信号 → 事件

## 下面几个回调的第一个参数刻意不标类型：`part_hit(vehicle: Vehicle, ...)` 的
## 形参是 Vehicle，标成 Node 之外的类型在 connect 时反而容易被挑刺，鸭子类型最省事。
func _on_part_hit(_veh, part: String, amount: float, spill: float) -> void:
	_emit(&"part_hit", {"part": part, "amount": amount, "spill": spill,
		"volume_db": clampf(-18.0 + amount * 0.08, -18.0, -4.0)})


func _on_part_broken(_veh, part: String) -> void:
	var ev := &"part_broken_hull"
	if part == "engine":
		ev = &"part_broken_engine"
	elif part == "fuel_tank":
		ev = &"part_broken_fuel"
	elif part == "armor":
		ev = &"part_broken_armor"
	elif part == "weapon_mount":
		ev = &"part_broken_mount"
	elif part.begins_with("wheel") or part == "tire":
		ev = &"part_broken_tire"
	_emit(ev, {"part": part})


func _on_fuel_ignited(_veh, fuse: float) -> void:
	_emit(&"fuel_ignited", {"fuse": fuse})


func _on_destroyed(_veh) -> void:
	_emit(&"destroyed", {})
	_stop(LAYER_ENGINE)
	_stop(LAYER_OIL)
	_stop(LAYER_ALARM)


func _on_hardpoint_fired(_veh) -> void:
	# 车内闷响，与车外的 `Sfx.play_shot`（V-46 那一路）分层叠加，不在同一条总线上。
	_emit(&"hardpoint_fire", {})


## V-46 的行驶 / 怠速噪声语义直接驱动引擎转速层 —— 不重复 `NoiseBus.emit`。
func _on_noise(_at: Vector3, _radius: float) -> void:
	if _v == null or not is_instance_valid(_v):
		return
	if absf(float(_v.get("_speed"))) > 0.2:
		_emit(&"engine_move", {})
	else:
		_emit(&"engine_idle", {})
	if _engine_on:
		var ratio := clampf(absf(float(_v.get("_speed"))) / maxf(_v.max_speed(), 0.001), 0.0, 1.0)
		_apply_engine(ratio)


# ---------------------------------------------------------------- 乘员（座位表差分）

func _snapshot() -> Dictionary:
	var out: Dictionary = {}
	var seats := _v.get("_seats") as Array
	for i in seats.size():
		var p := seats[i] as Node
		if p != null and is_instance_valid(p):
			out[p.get_instance_id()] = i
	return out


func _on_rider_changed(_veh) -> void:
	if _v == null or not is_instance_valid(_v):
		return
	var now := _snapshot()
	var before := _last_seats
	for id in now:
		var to := int(now[id])
		if before.has(id):
			if int(before[id]) != to:
				_pending_left.erase(id)
				_emit(&"crew_swap", {"from": int(before[id]), "to": to})
		elif _pending_left.has(id):
			# 离席后同一帧又入席 = 换座（VehicleCrew.swap_seat 就是 exit + enter）
			var from := int(_pending_left[id])
			_pending_left.erase(id)
			_emit(&"crew_swap", {"from": from, "to": to})
		else:
			_emit(&"crew_enter", {"seat": to})
	for id in before:
		if not now.has(id):
			_pending_left[id] = before[id]
	_last_seats = now


## 挂起的离席在下一帧结算：确认不是换座，就是真下车（车毁 = 弹出）。
func _flush_crew() -> void:
	if _pending_left.is_empty():
		return
	if bool(_v.get("destroyed")):
		_emit(&"crew_eject", {})
	else:
		for id in _pending_left:
			_emit(&"crew_exit", {"seat": int(_pending_left[id])})
	_pending_left.clear()


## **座位表被"静默"改过之后必须调这个**，否则下一次真的 `rider_changed` 会拿陈快照去
## diff，可能多放一次音或把"上车"错判成"换座"。两个已知的静默改表入口：
##   * `VehicleCrew.net_apply_seats()` —— 联网同步整张座位表，不发 `rider_changed`；
##   * `VehicleState._apply_seats()` —— 读档批量还原座位，也不发（一次换四个人，
##     发了就是四声上车音齐响，所以那边刻意不发，由本层 resync 兜）。
## 只对齐快照、不放任何音，所以批量还原之后调一次是安全的。
func resync() -> void:
	if _v == null or not is_instance_valid(_v):
		return
	_last_seats = _snapshot()
	_pending_left.clear()


## `resync()` 的静态入口：外部模块（crew / state）手上只有那台车时用这个。
static func resync_for(v: Node) -> void:
	if v == null or not is_instance_valid(v):
		return
	var a: Node = v.get_node_or_null(NODE_NAME)
	if a != null and a.has_method("resync"):
		a.call("resync")


# ---------------------------------------------------------------- 播放出口

func _emit(event: StringName, opts: Dictionary) -> void:
	_play(event, opts)


func _stop(layer: StringName) -> void:
	var s := _sink
	if s != null and s.has_method("stop"):
		s.stop(_v, layer)
		return
	_real_stop(_v, layer)


## 唯一的播放出口：`opts["loop"]` = true 走该层的常驻循环播放器，否则走一次性池。
## 装了计数桩就整条链都不碰 AudioServer（console 版没有音频输出，断言全靠桩）。
func _play(event: StringName, opts: Dictionary) -> void:
	var layer := layer_of(event)
	var s := _sink
	if s != null and s.has_method("emit"):
		s.emit(_v, layer, event, opts)
		return
	_real_emit(_v, layer, event, opts)


# ---------------------------------------------------------------- 真播放

## 车被 `free()` 之后，挂在它身上的播放器会变野指针 —— 这时候 `x as AudioStreamPlayer`
## 会直接抛 "Trying to cast a freed object"，所以统一先问有效性再转。
static func _player(x) -> AudioStreamPlayer:
	return (x as AudioStreamPlayer) if is_instance_valid(x) else null


static func _real_emit(v: Node, layer: StringName, event: StringName, opts: Dictionary) -> void:
	if bool(opts.get("loop", false)):
		_real_loop(v, layer, event, opts)
		return
	var p := _next_one_shot(v)
	if p == null:
		return
	p.bus = resolved_bus(layer)
	p.stream = stream_of(event)
	p.volume_db = float(opts.get("volume_db", LAYER_DB.get(layer, -6.0)))
	p.pitch_scale = float(opts.get("pitch", 1.0))
	p.play()


static func _real_loop(v: Node, layer: StringName, event: StringName, opts: Dictionary) -> void:
	if v == null or not is_instance_valid(v):
		return
	var key := "%d|%s" % [v.get_instance_id(), String(layer)]
	var p := _player(_loops.get(key))
	if p == null:
		p = AudioStreamPlayer.new()
		p.name = "AudioLoop_%s" % String(layer)
		v.add_child(p)
		_loops[key] = p
		p.bus = resolved_bus(layer)
		p.stream = stream_of(event)
		p.play()
	p.volume_db = float(opts.get("volume_db", LAYER_DB.get(layer, -6.0)))
	p.pitch_scale = float(opts.get("pitch", 1.0))


static func _real_stop(v: Node, layer: StringName) -> void:
	if v == null or not is_instance_valid(v):
		return
	var key := "%d|%s" % [v.get_instance_id(), String(layer)]
	var p := _player(_loops.get(key))
	if p == null:
		_loops.erase(key)
		return
	_loops.erase(key)
	p.stop()
	p.queue_free()


## 一次性音的播放器池：挂在车上，跟着车一起没（不往 current_scene 堆垃圾）。
static func _next_one_shot(v: Node) -> AudioStreamPlayer:
	var host: Node = v if (v != null and is_instance_valid(v)) else null
	if host == null:
		var tree := Engine.get_main_loop() as SceneTree
		if tree == null or tree.current_scene == null:
			return null
		host = tree.current_scene
	# 池挂在第一台车上，那台车一 free 整池都变野指针 → 整池重建
	var rebuild := _one_pool.size() < POOL_SIZE
	if not rebuild:
		for i in _one_pool.size():
			if not is_instance_valid(_one_pool[i]):
				rebuild = true
				break
	if rebuild:
		_one_pool.clear()
		_one_cursor = 0
		for i in POOL_SIZE:
			var q := AudioStreamPlayer.new()
			q.name = "AudioOne_%d" % i
			host.add_child(q)
			_one_pool.append(q)
	var p := _player(_one_pool[_one_cursor])
	_one_cursor = (_one_cursor + 1) % _one_pool.size()
	return p


# ---------------------------------------------------------------- 素材（占位合成）

## 事件 → AudioStream。素材到位后这里换成 `load(...) / preload(...)`，调用点不动。
static func stream_of(event: StringName) -> AudioStreamWAV:
	if _streams.has(event):
		return _streams[event] as AudioStreamWAV
	var s := _synth(event)
	_streams[event] = s
	return s


## 一次性音的音色表：[时长, 衰减, 低通截止, 噪声幅度, 基频, 音调幅度]
const TIMBRE := {
	&"part_hit": [0.09, 60.0, 2600.0, 0.50, 320.0, 0.18],
	&"part_broken_engine": [0.55, 7.0, 520.0, 0.70, 62.0, 0.30],
	&"part_broken_tire": [0.35, 16.0, 2200.0, 0.85, 90.0, 0.22],
	&"part_broken_fuel": [0.40, 9.0, 900.0, 0.60, 74.0, 0.22],
	&"part_broken_armor": [0.30, 22.0, 1800.0, 0.55, 180.0, 0.18],
	&"part_broken_mount": [0.30, 18.0, 1500.0, 0.50, 140.0, 0.16],
	&"part_broken_hull": [0.32, 14.0, 1200.0, 0.60, 110.0, 0.20],
	&"destroyed": [0.90, 6.0, 420.0, 0.90, 45.0, 0.42],
	&"body_smoke": [0.50, 4.0, 900.0, 0.22, 60.0, 0.0],
	&"body_glass": [0.12, 45.0, 6000.0, 0.35, 3200.0, 0.12],
	&"hardpoint_fire": [0.20, 14.0, 700.0, 0.55, 70.0, 0.22],
	&"engine_stall": [0.65, 3.2, 400.0, 0.30, 70.0, 0.20],
	&"crew_enter": [0.20, 26.0, 1100.0, 0.30, 120.0, 0.16],
	&"crew_exit": [0.20, 24.0, 1000.0, 0.30, 110.0, 0.16],
	&"crew_swap": [0.26, 18.0, 1400.0, 0.34, 150.0, 0.14],
	&"crew_eject": [0.42, 10.0, 800.0, 0.55, 95.0, 0.24],
	&"fuel_ignited": [0.45, 8.0, 1600.0, 0.50, 130.0, 0.18],
	&"alarm_tick": [0.16, 12.0, 4000.0, 0.02, 880.0, 0.30],
	&"oil_loop": [0.80, 5.0, 240.0, 0.26, 38.0, 0.10],
}


static func _synth(event: StringName) -> AudioStreamWAV:
	if event == &"engine_loop":
		return _engine_wav()
	var t := TIMBRE.get(event, [0.25, 20.0, 1200.0, 0.4, 120.0, 0.15]) as Array
	return _burst_wav(float(t[0]), float(t[1]), float(t[2]), float(t[3]),
		float(t[4]), float(t[5]), false)


## 引擎循环底噪：55 Hz 基频 + 整数倍谐波，1 s 整周期 → 接得上无缝 loop。
## 噪声也用同一份固定数组，循环点不会"咔"一声。
static func _engine_wav() -> AudioStreamWAV:
	var n := int(float(MIX_RATE))
	var noise := PackedFloat32Array()
	noise.resize(n)
	for i in n:
		noise[i] = randf() * 2.0 - 1.0
	var s := PackedFloat32Array()
	s.resize(n)
	for i in n:
		var t := float(i) / float(MIX_RATE)
		var v := 0.42 * sin(TAU * 55.0 * t)
		v += 0.24 * sin(TAU * 110.0 * t + 0.7)
		v += 0.13 * sin(TAU * 165.0 * t + 1.3)
		v += 0.07 * sin(TAU * 220.0 * t + 2.1)
		v += 0.05 * noise[i]
		s[i] = clampf(v, -1.0, 1.0)
	return _to_wav(s, true)


static func _burst_wav(duration: float, decay: float, cutoff_hz: float, noise_amp: float,
		tone_hz: float, tone_amp: float, loop: bool) -> AudioStreamWAV:
	var n := maxi(int(duration * float(MIX_RATE)), 1)
	var s := PackedFloat32Array()
	s.resize(n)
	var alpha := clampf(TAU * cutoff_hz / float(MIX_RATE), 0.01, 1.0)
	var lp := 0.0
	for i in n:
		var t := float(i) / float(MIX_RATE)
		var env := exp(-t * decay)
		var v := (randf() * 2.0 - 1.0) * noise_amp
		v += sin(TAU * tone_hz * t) * tone_amp * 2.0
		v *= env
		lp += (v - lp) * alpha
		s[i] = clampf(lp, -1.0, 1.0)
	return _to_wav(s, loop)


static func _to_wav(samples: PackedFloat32Array, loop: bool) -> AudioStreamWAV:
	var bytes := PackedByteArray()
	bytes.resize(samples.size() * 2)
	for i in samples.size():
		bytes.encode_s16(i * 2, int(clampf(samples[i], -1.0, 1.0) * 32767.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = MIX_RATE
	w.stereo = false
	w.data = bytes
	if loop:
		w.loop_mode = AudioStreamWAV.LOOP_FORWARD
		w.loop_begin = 0
		w.loop_end = samples.size()
	return w
