extends Node
## 锈雾驱动节点：权威侧摆好雾并逐帧推进，客户端只重放服务器下发的雾况。
## 挂在 main.tscn 下（enemy_test 也是实例化 main，所以那边同样有雾）。
## 顺带驱动 `RustWire`（S2b 导线草）：草的累积网格吃的是同一份雾浓度，
## 放在这里一起 tick，省得再挂一个节点、也让"草只长在雾走过的地方"这条因果挨在一起。
##
## 相位只在权威侧起算（移植说明 §10），之后以 `NetDefs.FOG_HZ` 的频率
## 把圆心 / 速度下发给客户端。旧写法让每个客户端各自从同一初始点起算，
## 于是进服时间不同的人看到雾的位置完全不同 —— 现在全场只有一份雾。

const MAP_RES := "res://games/duckov/data/level_map.tres"
## `level_map.tres` 读不到时的兜底矩形，和 `LevelMap.world_rect` 同源。
const FALLBACK_BOUNDS := Rect2(60.0, -720.0, 680.0, 900.0)

@export var blob_count := 2
@export var enabled := true
## S2b 导线草。关掉它雾照飘，只是不再改变地形（调雾的手感时可以先关）。
@export var wire_enabled := true
## > 0 时每这么多秒往 stdout 打一版雾况（§7 手工验收："站着不动看一分钟"）。
@export var print_interval := 0.0

var _print_timer := 0.0
## 本进程是否跑权威雾逻辑（单机 / 内嵌服务器 / 专用服务器）
var _authority := true
var _net: NetService = null
var _sync_timer := 0.0
## 设 `DUCKOV_FOG_DEBUG=1` 时每 2 s 打一版雾心（含本机时钟），
## 用来核对"两个不同时间进场的客户端在同一时刻看到的雾是否一致"。
var _fog_debug := OS.has_environment("DUCKOV_FOG_DEBUG")
var _debug_timer := 0.0
var _perf := OS.has_environment("DUCKOV_PERF")
var _perf_t := 0.0
var _wire_ms := 0.0


func _ready() -> void:
	_configure()
	# 权威判定必须等 main.gd 的 `boot()` 跑完：子节点的 `_ready` 早于父节点，
	# 那时 NetService 的 role 还是默认 OFFLINE，会把它误判成权威侧。
	_resolve_role()


## GM（网页面板）：暂停 / 速度倍率。静态状态放在 `RustFog` 上，
## 客户端收到 zero-vel 的权威包后也会停住。
func set_paused(on: bool) -> void:
	RustFog.set_paused(on)
	print("[rust-fog] GM %s" % ("暂停" if on else "继续"))


func is_paused() -> bool:
	return RustFog.is_paused()


func set_speed_mult(mult: float) -> void:
	RustFog.set_speed_mult(mult)
	print("[rust-fog] GM 速度倍率 %.2f" % RustFog.speed_mult())


func speed_mult() -> float:
	return RustFog.speed_mult()


func _resolve_role() -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	var svc := NetService.of(get_tree())
	if svc == null:
		return
	_net = svc
	var auth := NetDefs.simulates(svc.role)
	if auth == _authority:
		return
	_authority = auth
	if not _authority:
		# 客户端：清掉本地起算的那两团，等服务器下发同一份雾况
		RustFog.configure(RustFog.bounds(), [])
		RustWire.configure(RustFog.bounds())
		print_fog("[rust-fog] 客户端等待权威雾况")


func _process(delta: float) -> void:
	if not enabled:
		return
	if _authority:
		RustFog.tick(delta)
		if wire_enabled:
			var _wt := Time.get_ticks_usec()
			RustWire.tick(delta)
			if _fog_debug or _perf:
				_wire_ms = maxf(_wire_ms, float(Time.get_ticks_usec() - _wt) / 1000.0)
		if _perf:
			_perf_t += delta
			if _perf_t >= 5.0:
				_perf_t = 0.0
				print("[fog-perf] wireTickMax=%.1fms" % _wire_ms)
				_wire_ms = 0.0
		# 权威侧主动往下推；客户端拿到包后自己在包间推进
		_sync_timer += delta
		if _sync_timer >= 1.0 / NetDefs.FOG_HZ:
			_sync_timer = 0.0
			if _net != null:
				_net.push_fog_state()
	else:
		# 客户端：权威雾况到达前不推进，避免又各自跑出一套相位
		if not RustFog.is_synced():
			return
		RustFog.tick(delta)
		if wire_enabled:
			var _wt2 := Time.get_ticks_usec()
			RustWire.tick(delta)
			if _perf:
				_wire_ms = maxf(_wire_ms, float(Time.get_ticks_usec() - _wt2) / 1000.0)
		if _perf:
			_perf_t += delta
			if _perf_t >= 5.0:
				_perf_t = 0.0
				print("[fog-perf] client wireTickMax=%.1fms" % _wire_ms)
				_wire_ms = 0.0
	if _fog_debug:
		_debug_timer += delta
		if _debug_timer >= 2.0:
			_debug_timer = 0.0
			var all_now := RustFog.blobs()
			var c_now: Vector2 = Vector2.ZERO if all_now.is_empty() \
				else (all_now[0] as Dictionary).get("center", Vector2.ZERO)
			print("[rust-fog-sync] state t=%d auth=%s n=%d first=(%.1f, %.1f)" % [
				int(Time.get_unix_time_from_system() * 1000.0), str(_authority),
				all_now.size(), c_now.x, c_now.y])
	if print_interval > 0.0:
		_print_timer += delta
		if _print_timer >= print_interval:
			_print_timer = 0.0
			print_fog("[rust-fog] %ds" % int(round(print_interval)))


## 沿矩形对角线错开摆，方向各转一个角度，别让它们齐步走。
## 团数 2 是初值：一团压不出走廊，三团以上安全区会碎（移植说明 §3.1）。
func _configure() -> void:
	var bounds := FALLBACK_BOUNDS
	var map := load(MAP_RES) as LevelMap
	if map != null and map.world_rect.size.x > 0.001:
		bounds = map.world_rect
	# 导线草的网格跟雾同一个范围：雾飘不到的地方永远不长草
	RustWire.configure(bounds)
	if not _authority:
		# 客户端只铺范围，雾团等服务器下发
		RustFog.configure(bounds, [])
		print_fog("[rust-fog] 客户端等待权威雾况")
		return
	var blobs: Array = []
	var n := maxi(blob_count, 0)
	for i in n:
		var t := (float(i) + 1.0) / (float(n) + 1.0)
		var c := bounds.position + Vector2(bounds.size.x * (0.15 + 0.70 * t),
			bounds.size.y * (0.85 - 0.70 * t))
		var dir := Vector2(0.62, 0.78).rotated(float(i) * 2.4)
		blobs.append({"center": c, "vel": dir.normalized() * RustFog.drift_speed()})
	RustFog.configure(bounds, blobs)
	print_fog("[rust-fog] 起手")


## 权威侧：当前雾况打包给 NetService 下发。
func authority_state() -> Array:
	return RustFog.export_state() if _authority else []


## 客户端：落地服务器下发的权威雾况。
func apply_authoritative(state: Array) -> void:
	if state.size() < 2:
		return
	var bounds: Variant = state[0]
	if not (bounds is Rect2):
		return
	RustFog.apply_state(bounds as Rect2, state[1] as Array)
	if _fog_debug:
		var all := RustFog.blobs()
		var c: Vector2 = Vector2.ZERO if all.is_empty() \
			else (all[0] as Dictionary).get("center", Vector2.ZERO)
		print("[rust-fog-sync] recv t=%d n=%d first=(%.1f, %.1f)" % [
			int(Time.get_unix_time_from_system() * 1000.0), all.size(), c.x, c.y])


## 打一版雾况到 stdout：圆心 + 半径，手工验收时对着看它确实在动。
func print_fog(tag: String) -> void:
	var parts := PackedStringArray()
	var all := RustFog.blobs()
	for i in all.size():
		var b := all[i] as Dictionary
		var c: Vector2 = b.get("center", Vector2.ZERO)
		parts.append("#%d (%.0f, %.0f) r=%.0f" % [i, c.x, c.y, float(b.get("radius", 0.0))])
	print("%s  雾 %d 团：%s  导线草 max=%.2f" % [
		tag, all.size(), " | ".join(parts), RustWire.max_growth()])
