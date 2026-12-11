class_name Sfx
extends RefCounted
## 程序化音效：工程里没有枪声素材，就在运行时合成 16bit PCM 当 AudioStreamWAV 用。
## 枪声 = 噪声爆发 + 低频"咚"，命中 = 短促高频噪声，空仓/换弹 = 咔哒。

const MIX_RATE := 22050
const POOL_SIZE := 8

static var _players: Array[AudioStreamPlayer] = []
static var _cursor := 0
static var _shots: Dictionary = {}
static var _click_stream: AudioStreamWAV = null
static var _hit_stream: AudioStreamWAV = null
static var _hit_confirm_streams: Dictionary = {}
static var _boom_streams: Dictionary = {}
static var _pack_stream: AudioStreamWAV = null
static var _open_stream: AudioStreamWAV = null
static var _lift_stream: AudioStreamWAV = null
static var _arrive_stream: AudioStreamWAV = null


## 消音的枪声另做一条：低通砍到 380 Hz（听着闷）、音量压到 -14 dB。
static func play_shot(stats: WeaponStats, silenced := false) -> void:
	var key := "%d_%.1f_%.1f_%s" % [stats.get_instance_id(), stats.damage, stats.pellets,
		"sil" if silenced else "raw"]
	if not _shots.has(key):
		_shots[key] = _make_shot(stats, silenced)
	_play(_shots[key] as AudioStreamWAV, -14.0 if silenced else -6.0, randf_range(0.94, 1.06))


static func play_impact() -> void:
	if _hit_stream == null:
		_hit_stream = _make_burst(0.06, 90.0, 1800.0, 0.55, 0.35)
	_play(_hit_stream, -12.0, randf_range(0.9, 1.15))


## 射手耳中的命中层：与世界弹着声分开。爆头更尖、击杀再加一层低音。
static func play_hit_confirm(head := false, killed := false, armored := false) -> void:
	var key := "kill" if killed else ("head" if head else ("armor" if armored else "body"))
	if not _hit_confirm_streams.has(key):
		var cutoff := 2400.0 if head else (1100.0 if armored else 1850.0)
		_hit_confirm_streams[key] = _make_burst(0.055, 120.0, cutoff, 0.34, 0.15)
	_play(_hit_confirm_streams[key] as AudioStreamWAV, -10.0, 1.05 if head else 1.0)
	if killed:
		if not _hit_confirm_streams.has("kill_tail"):
			_hit_confirm_streams["kill_tail"] = _make_burst(0.16, 30.0, 510.0, 0.16, 0.30)
		_play(_hit_confirm_streams["kill_tail"] as AudioStreamWAV, -13.0, 0.95)


static func play_click() -> void:
	if _click_stream == null:
		_click_stream = _make_burst(0.035, 260.0, 900.0, 0.35, 0.15)
	_play(_click_stream, -14.0, randf_range(0.95, 1.05))


## 爆炸声：低沉的长尾噪声，规模越大越沉越响。
static func play_explosion(scale := 1.0) -> void:
	var key := int(clampf(scale, 0.2, 2.0) * 10.0)
	if not _boom_streams.has(key):
		_boom_streams[key] = _make_burst(0.55, 7.0, 420.0 / clampf(scale, 0.3, 2.0),
			0.85 * clampf(scale, 0.4, 1.6), 0.55)
	_play(_boom_streams[key] as AudioStreamWAV, -4.0, randf_range(0.92, 1.08))


## L-46：后勤四类反馈。全用合成音，不引入外部素材。
static func play_pack() -> void:
	if _pack_stream == null:
		_pack_stream = _make_burst(0.07, 55.0, 520.0, 0.40, 0.42)
	_play(_pack_stream, -12.0, randf_range(0.98, 1.04))


static func play_open() -> void:
	if _open_stream == null:
		_open_stream = _make_burst(0.09, 75.0, 1150.0, 0.48, 0.22)
	_play(_open_stream, -12.0, randf_range(0.92, 1.06))


static func play_lift() -> void:
	if _lift_stream == null:
		_lift_stream = _make_burst(0.16, 26.0, 300.0, 0.34, 0.36)
	_play(_lift_stream, -12.0, randf_range(0.94, 1.06))


static func play_arrive() -> void:
	if _arrive_stream == null:
		_arrive_stream = _make_burst(0.12, 34.0, 760.0, 0.30, 0.45)
	_play(_arrive_stream, -10.0, randf_range(0.96, 1.03))


# ---------- 波形合成 ----------

## 噪声爆发 + 低频正弦，一阶低通削掉刺耳的高频。
## 枪声按"伤害 × 弹丸数"定强弱：霰弹和狙击听着就该比手枪沉。
static func _make_shot(stats: WeaponStats, silenced := false) -> AudioStreamWAV:
	var power := clampf((stats.damage * stats.pellets) / 60.0, 0.35, 1.6)
	if silenced:
		return _make_burst(0.11, 52.0, 380.0, 0.34 * power, 0.10)
	return _make_burst(0.16, 34.0, 1200.0 * (0.6 + power * 0.4), 0.75 * power, 0.22)


static func _make_burst(duration: float, decay: float, cutoff_hz: float, noise_amp: float, tone_amp: float) -> AudioStreamWAV:
	var n := int(duration * float(MIX_RATE))
	var samples := PackedFloat32Array()
	samples.resize(n)
	var alpha := clampf(TAU * cutoff_hz / float(MIX_RATE), 0.01, 1.0)
	var lp := 0.0
	for i in n:
		var t := float(i) / float(MIX_RATE)
		var env := exp(-t * decay)
		var s := (randf() * 2.0 - 1.0) * noise_amp
		s += sin(TAU * 90.0 * t) * tone_amp * 2.0
		s *= env
		lp += (s - lp) * alpha
		samples[i] = clampf(lp, -1.0, 1.0)
	return _to_wav(samples)


static func _to_wav(samples: PackedFloat32Array) -> AudioStreamWAV:
	var bytes := PackedByteArray()
	bytes.resize(samples.size() * 2)
	for i in samples.size():
		bytes.encode_s16(i * 2, int(clampf(samples[i], -1.0, 1.0) * 32767.0))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = MIX_RATE
	wav.stereo = false
	wav.data = bytes
	return wav


# ---------- 播放器池 ----------

static func _play(stream: AudioStreamWAV, volume_db: float, pitch: float) -> void:
	var p := _next_player()
	if p == null:
		return
	p.stream = stream
	p.volume_db = volume_db
	p.pitch_scale = pitch
	p.play()


static func _next_player() -> AudioStreamPlayer:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.current_scene == null:
		return null
	if _players.size() != POOL_SIZE:
		_players.clear()
		for _i in POOL_SIZE:
			var p := AudioStreamPlayer.new()
			tree.current_scene.add_child(p)
			_players.append(p)
	var p := _players[_cursor] as AudioStreamPlayer
	_cursor = (_cursor + 1) % POOL_SIZE
	if not is_instance_valid(p):
		return null
	return p
