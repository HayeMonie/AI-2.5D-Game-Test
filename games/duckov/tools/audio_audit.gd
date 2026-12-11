extends SceneTree
## 音频表门禁（对齐 AUD §15）。
##
## 用法：
##   godot --headless --path D:\GodotProject\warducks \
##         --script res://games/duckov/tools/audio_audit.gd
##
## 失败项 -> 退出码 1。已知缺口（归档 40 条、3D 未定半径）只警告不失败，
## 因为它们是「等 AUD-18 / 替换台账」而不是错误。
##
## 刻意不碰 AudioServer：本机的另一个 Godot 实例会让 AudioBusLayout / 总线 API
## 死锁，所以总线布局只按文本内容校对，真机生效由 AudioConfig.ensure_bus_layout()
## 在游戏里按表重建。

const TABLE := "res://games/duckov/data/audio/audio_events.tres"
const LAYOUT := "res://games/duckov/data/audio/default_bus_layout.tres"

const EXPECTED_EVENTS := 373
const EXPECTED_BUSES := 7
const EXPECTED_ARCHIVED := 40
const NOT_IMPL := "不实现"
const ARCHIVED := "归档未使用"
## 第三方素材一律 ship_ok=0（见 AUD 篇首合规口径），只有自研 / 合成 / 原生能随包。
const SHIP_OK_SOURCES := ["自研", "合成", "原生"]
const NO_SHIP_SOURCES := ["第三方", "授权"]

var _fails := PackedStringArray()
var _warns := PackedStringArray()


func _init() -> void:
	var t := load(TABLE) as AudioEventTable
	if t == null:
		printerr("[audio_audit] 先跑 gen_audio_config.gd，缺 " + TABLE)
		quit(1)
		return
	_check_counts(t)
	_check_playable(t)
	_check_noise(t)
	_check_duration(t)
	_check_compliance(t)
	_check_layout(t)
	_report(t)
	quit(0 if _fails.is_empty() else 1)


func _check_counts(t: AudioEventTable) -> void:
	if t.events.size() != EXPECTED_EVENTS:
		_fail("事件数 %d ≠ %d" % [t.events.size(), EXPECTED_EVENTS])
	if t.buses.size() != EXPECTED_BUSES:
		_fail("总线数 %d ≠ %d" % [t.buses.size(), EXPECTED_BUSES])
	var archived := 0
	for k in t.events.keys():
		var row := t.events[k] as Dictionary
		if String(row.get("usage", "")) == ARCHIVED:
			archived += 1
			if String(row.get("status", "")) != NOT_IMPL:
				_fail("归档事件 %s 未标记不实现" % str(k))
	if archived != EXPECTED_ARCHIVED:
		_fail("归档事件数 %d ≠ %d" % [archived, EXPECTED_ARCHIVED])


func _check_playable(t: AudioEventTable) -> void:
	for k in t.playable_ids():
		var row := t.get_event(k)
		var bus := String(row.get("bus", ""))
		if bus == "" or not t.buses.has(StringName(bus)):
			_fail("%s 的总线「%s」不在总线表里" % [str(k), bus])
		if String(row.get("godot_stream", "")) == "":
			_fail("%s 缺 godot_stream" % str(k))
		if String(row.get("stream_mode", "")) == "":
			_fail("%s 缺 stream_mode（内存 / 流式）" % str(k))
		if bus in AudioEventTable.PLAY_POOLS and String(row.get("voice_pool", "")) == "":
			_fail("%s 缺声部池归属" % str(k))
		if String(row.get("usage", "")) == "":
			_fail("%s 缺用途分类" % str(k))
		if String(row.get("source_ref", "")) == "":
			_fail("%s 缺溯源" % str(k))
		if String(row.get("is3d", "0")) == "1" and String(row.get("attenuation_model", "")) == "":
			_fail("%s 是 3D 但没写衰减模型" % str(k))


## max_distance 必须和 RustDefs.NOISE 的 radius 一个数不差 ——
## 音频可听距离与 AI 可听距离共用同一套数字，对不上就说明表被手改过。
func _check_noise(t: AudioEventTable) -> void:
	for k in t.events.keys():
		var row := t.events[k] as Dictionary
		var behavior := String(row.get("noise_behavior", ""))
		if behavior == "":
			continue
		var wanted := float(RustDefs.NOISE.get(behavior, {}).get("radius", -1.0))
		var got := String(row.get("max_distance", "")).to_float()
		if wanted < 0.0:
			_fail("%s 的 noise_behavior「%s」不在 RustDefs.NOISE 里" % [str(k), behavior])
		elif absf(got - wanted) > 0.001:
			_fail("%s 的 max_distance %f ≠ NOISE[%s].radius %f" % [str(k), got, behavior, wanted])


func _check_duration(t: AudioEventTable) -> void:
	for k in t.events.keys():
		var row := t.events[k] as Dictionary
		var event_ms := String(row.get("event_length_ms", "")).to_float()
		var clip_ms := String(row.get("duration_ms", "")).to_float()
		if event_ms <= 0.0 or clip_ms <= 0.0:
			continue
		if absf(event_ms - clip_ms) / maxf(event_ms, clip_ms) > 0.03:
			_warn("%s 事件时长 %.0f 与 clip 时长 %.0f 差 >3%%" % [str(k), event_ms, clip_ms])


func _check_compliance(t: AudioEventTable) -> void:
	for k in t.events.keys():
		var row := t.events[k] as Dictionary
		var src := String(row.get("asset_source", ""))
		if src == "":
			continue
		var ship := String(row.get("ship_ok", ""))
		if src in SHIP_OK_SOURCES and ship != "1":
			_fail("%s 是 %s 却不能随包" % [str(k), src])
		if src in NO_SHIP_SOURCES and ship != "0":
			_fail("%s 是 %s 却标了随包" % [str(k), src])


func _check_layout(t: AudioEventTable) -> void:
	var f := FileAccess.open(LAYOUT, FileAccess.READ)
	if f == null:
		_fail("缺总线布局 " + LAYOUT)
		return
	var text := f.get_as_text()
	f.close()
	for name in AudioEventTable.BUS_NAMES:
		var key := "name = \"%s\"" % name
		if text.find(key) < 0:
			_fail("总线布局里没有 %s" % name)
		var gain := String(t.get_bus(StringName(name)).get("gain_db", "0"))
		if text.find("volume_db = %s" % str(gain.to_float())) < 0:
			_fail("%s 的增益 %s 没写进总线布局" % [name, gain])
	if text.find("AudioEffectCompressor") < 0 or text.find("sidechain = \"SFX\"") < 0:
		_fail("Music 总线缺闪避压缩器")


func _report(t: AudioEventTable) -> void:
	var gaps := t.missing_max_distance()
	if gaps.size() > 0:
		_warn("%d 条 3D 事件未定半径（AUD-18 处理），例如 %s"
			% [gaps.size(), str(gaps.slice(0, mini(3, gaps.size())))])
	for w in _warns:
		print("[audio_audit] WARN  " + w)
	for f in _fails:
		printerr("[audio_audit] FAIL  " + f)
	print("[audio_audit] 事件 %d / 总线 %d / 全局 %d：失败 %d，警告 %d"
		% [t.events.size(), t.buses.size(), t.globals.size(), _fails.size(), _warns.size()])


func _fail(text: String) -> void:
	_fails.append(text)


func _warn(text: String) -> void:
	_warns.append(text)
