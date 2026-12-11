extends Node3D
class_name LevelOcclusion
## 俯视角下"人物不被建筑挡住"的处理。
##
## 关卡是烘焙出来的一堆 MultiMesh 分组（1112 组 / 18075 个实例，实例是墙段、
## 屋顶、楼板、家具）。要遮挡谁按三条规则挑：
##
##   1. 视线规则：世界 AABB 压在"摄像机 → 角色胸口"这条线段上的中小件（墙段、
##      篱笆、箱子等）掀掉。只挑中小件，避免整栋楼因为边角擦到视线就整体消失。
##   2. 外壳规则：角色的胸口点落在某个实例的包围盒里，说明人就在它内部（进屋了），
##      这层外壳整体遮挡，露出室内。要求盒子有 2 m 以上层高，地面 / 大平台这种
##      薄片不会被误伤。
##   3. 头顶规则：角色正上方高于头顶的那一层（单独的屋顶 / 上层楼板）掀掉。
##
## 遮挡方式是"淡出"：把被选中的实例从原 MultiMesh 里缩放置零（退化成点，不产生
## 像素也不投影阴影），同时在原位放一个半透明的幽灵副本（MeshInstance3D + 自带
## 材质），alpha 在 fade_out_time 内从 1 降到 min_alpha —— 建筑还在，只是变成
## 一层薄雾，角色透过去看得见。角色走开后 alpha 升回 1，升满再写回原实例、回收
## 幽灵，接缝上看不出来。幽灵不开阴影以外的开销：它复用同一个 mesh 资源，只是多
## 一次绘制调用。
##
## 三条规则都带迟滞，避免在边界上来回闪。逐实例检测的成本用一张 XZ 网格
## （8 m 一格）摊平，只查视线线段附近和角色脚下那几格里的实例，跟关卡总规模无关。
##
## 注意，本引擎构建里 "X as 类型" 遇到 null / 类型不符会抛错（标准 Godot 返回
## null），所以下面所有转换都先用 is / has 判过再取；AABB.intersects_segment
## 返回 Nil，所以自己算 slab。
@export var level_render: Node3D = null
## 视线规则：只掀这么大以内的实例（米）。因为是淡出而不是直接消失，整面墙、整
## 段屋顶变半透明也不会穿帮，所以这里的上限跟外壳规则一致（24 m）；想要更保守
## 就调小，代价是大墙挡人时角色还是看不清。
@export var sight_max_extent := 24.0
## 视线规则：线段外扩多少米算压在视线上。
@export var hide_margin := 0.5
@export var keep_margin := 1.4
## 外壳规则：包围盒至少这么高才可能是房子（米），薄片地面不参与。
@export var shell_min_height := 2.0
@export var shell_max_extent := 24.0
## 头顶规则：以角色脚下为中心，多大的 XZ 范围算"正上方"。
@export var cutaway_radius := 2.6
@export var cutaway_keep_radius := 3.8
## 头顶规则：高于胸口这么多米才算"头顶那层"。
@export var head_clearance := 1.0
@export var update_interval := 0.09
@export var enabled := true
## 诊断：DUCKOV_PERF=1 时每 5 s 打一版 recompute 耗时。
var _perf := OS.has_environment("DUCKOV_PERF")
var _perf_clock := 0.0
var _perf_acc := 0.0
var _perf_n := 0
var _perf_max := 0.0
var _perf_scan_ms := 0.0
var _perf_apply_ms := 0.0
## 视线段长度上限（米）。相机刚入树、或角色被瞬移时相机还落在旧位置，这条线会
## 横跨半张地图，把沿途几十个构件一起扫成半透明。超过这个长度就当相机没就位，
## 这一轮不遮挡（已经淡出的趁机淡回）。正常跟随下视线段就是相机距离那么长。
@export var max_sight_length := 40.0
## 淡出。关掉就是直接隐藏（旧行为）。
@export var fade_enabled := true
## 淡到底保留多少不透明度：太低建筑看不出轮廓，太高角色看不清。
@export var min_alpha := 0.18
## 幽灵副本的尺寸上限（米），现在只用来算"再大就淡得更狠"，不再决定配不配副本。
##
## 以前超过某个尺寸就不配副本（等于让建筑凭空消失），因为那时的副本是纯白无贴图
## 的长方体，会把画面拍平成一片白（tools/_ghost_hunt.gd 实测：一个 15.5 m 白盒
## 改动 48.9% 的画面、刷白 14.6%）。现在副本直接用这一组网格自己的材质，大件淡开
## 之后仍然是"看得见纹理的墙 / 楼板"，所以一律配副本，见 _wants_ghost。
@export var ghost_max_extent := 24.0
## 这个尺寸以内的实例用完整 min_alpha，再大就按比例压淡。
@export var ghost_full_extent := 4.0
## 尺寸顶到 ghost_max_extent 时，幽灵 alpha 压到 min_alpha 的这个比例。
@export var ghost_big_scale := 0.6
## 外壳规则选中的实例（角色就在它肚子里）要不要配幽灵。关掉之后进屋是外墙/屋顶
## 直接让开；打开则淡成一层能看见纹理的薄雾，进屋时屋子还有轮廓。
@export var shell_ghost := true
@export var fade_out_time := 0.20
@export var fade_in_time := 0.30
@export var fade_budget := 64

const CELL := 8.0
## 把"组下标 + 实例下标"编码进一个 int
const STRIDE := 1048576
## 三条规则的编号，记进 _hidden，用来决定这个实例配不配幽灵副本
const RULE_SIGHT := 1
const RULE_SHELL := 2
const RULE_OVERHEAD := 3
## BUG-245｜add_focus() 焦点的有效期（物理帧）。主循环每帧刷新，
## 停止调用（核心被捡起 / 落地态结束）数帧后自动失效，避免残留导致全图淡出。
const FOCUS_TTL_FRAMES := 12
## 幽灵副本的材质：受光的标准材质在本构建里 alpha 混色不生效，
## 所以用自定义 shader 直接写 ALPHA。
const GHOST_CODE := """
shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_back, fog_disabled;
uniform float alpha : hint_range(0.0, 1.0) = 1.0;
uniform vec3 tint : source_color = vec3(1.0, 1.0, 1.0);
void fragment() {
	ALBEDO = tint;
	ALPHA = alpha;
}
"""

var _meshes: Array[MultiMesh] = []
var _mmis: Array[MultiMeshInstance3D] = []
var _orig: Array[PackedFloat32Array] = []
var _boxes: Array[PackedFloat32Array] = []
var _extents: Array[PackedFloat32Array] = []
var _grid: Dictionary = {}
## 规则判定：当前"应该被遮挡"的实例集合
var _hidden: Dictionary = {}
## BUG.35：已经破坏的实例终态。缓存里的原始变换写为零基，幽灵副本清掉，
## 重建索引 / 淡入 / restore_all 都不许再把它写回成完整模型。
var _destroyed: Dictionary = {}
## 索引还没建好时先记下待终态实例，_build() 回填时消费。
var _destroyed_pending: Dictionary = {}
## 淡出状态：code -> {alpha, target, slot}
var _states: Dictionary = {}
## 幽灵副本槽位：{mi, mat, busy}
var _slots: Array[Dictionary] = []
var _ghost_shader: Shader = null
var _built := false
var _timer := 0.0
var _from := Vector3.ZERO
var _to := Vector3.ZERO
## BUG-245｜add_focus() 登记的世界焦点（如落地核心）及其刷新物理帧。
var _focus := Vector3.ZERO
var _focus_frame := -1
## 当前正在扫描的视线段端点（供 _scan_segment_test 读取，主视线 + 焦点视线共用）。
var _scan_from := Vector3.ZERO
var _scan_to := Vector3.ZERO
var _instance_total := 0
var _t0 := 0
## 这一轮有没有因为超出预算砍掉挡路的实例：砍了就说明画面上还有没淡开的东西
## 压着角色，角色轮廓要出来兜底。
var _truncated := false
## 离摄像机最近的那个挡路实例（没有就是 -1）。角色轮廓问"挡路的都淡开了吗"时，
## 真正要回答的是"压在最前面的这一个淡了没有"。
var _first_blocker := -1
## 建表重试次数：实例数据晚于本节点回填时，晚几帧再试。
var _build_retries := 0


func _ready() -> void:
	# 无头服务端没有相机也没有画面，遮挡裁剪纯属浪费。
	# 实测这套索引在这个世界上一次 recompute 要 ~650 ms（扫描 200 + 裁剪 440），
	# 把服务端压到 3~4 FPS，所有联机同步都跟着变成"高延迟"。
	# 服务端的权威模拟完全不需要它，直接整个跳过（连索引都不建）。
	if DisplayServer.get_name() == "headless":
		enabled = false
		set_process(false)
		print("[occlusion] headless：跳过遮挡系统")
		return
	if level_render == null:
		level_render = get_parent().get_node_or_null("LevelRender")
	_ghost_shader = Shader.new()
	_ghost_shader.code = GHOST_CODE
	# LevelRender 可能比本节点晚一帧 _ready，这里自己保证实例数据回填过一次
	set_process(false)
	_t0 = Time.get_ticks_msec()
	call_deferred("_build")


## 无头 / 单元测试没有相机，_ready() 会整体跳过；测试可以显式建索引，
## 专查破坏终态会不会被淡入 / restore_all 写回。
func force_build() -> void:
	enabled = true
	set_process(false)
	_t0 = Time.get_ticks_msec()
	if level_render == null:
		level_render = get_parent().get_node_or_null("LevelRender")
	if _ghost_shader == null:
		_ghost_shader = Shader.new()
		_ghost_shader.code = GHOST_CODE
	_meshes.clear()
	_mmis.clear()
	_orig.clear()
	_boxes.clear()
	_extents.clear()
	_grid.clear()
	_hidden.clear()
	_states.clear()
	_destroyed.clear()
	_slots.clear()
	_instance_total = 0
	_build_retries = 0
	_built = false
	_build()


func _build() -> void:
	if _built or level_render == null:
		set_process(true)
		return
	# 实例变换数据可能比本节点晚就绪（LevelRender._ready 还没跑、或者导出的
	# 变换数组那时还是空的）。用空变换建出来的网格表会把整关当成堆在原点的一坨，
	# 之后每条规则都判错、成片的实例被划进"该淡出"。这里确认数据真的回填过，
	# 没回填就晚几帧再来。
	if level_render.has_method("instance_data_ready"):
		if not bool(level_render.call("instance_data_ready")):
			_build_retries += 1
			if _build_retries > 240:
				push_warning("[occlusion] 关卡实例数据一直没回填，遮挡按空数据建表")
			else:
				call_deferred("_build")
				return
	_built = true
	if level_render.has_method("apply_instance_data"):
		level_render.apply_instance_data()
	var cells: Dictionary = {}
	for child in level_render.get_children():
		if not (child is MultiMeshInstance3D):
			continue
		var mmi := child as MultiMeshInstance3D
		if mmi.multimesh == null:
			continue
		var mm := mmi.multimesh
		var count := mm.instance_count
		if count <= 0 or mm.mesh == null:
			continue
		var gi := _meshes.size()
		_meshes.append(mm)
		_mmis.append(mmi)
		var orig := PackedFloat32Array()
		orig.resize(count * 12)
		var boxes := PackedFloat32Array()
		boxes.resize(count * 6)
		var extents := PackedFloat32Array()
		extents.resize(count)
		var local := mm.mesh.get_aabb()
		var center_local := local.get_center()
		var half_local := local.size * 0.5
		for i in range(count):
			var t := mm.get_instance_transform(i)
			var at := i * 12
			var code := gi * STRIDE + i
			var pending_key := "%d:%d" % [mm.get_instance_id(), i]
			if _destroyed_pending.has(pending_key):
				var terminal := _destroyed_pending[pending_key] as Transform3D
				t = terminal
				_destroyed[code] = true
				for k in range(9):
					orig[at + k] = 0.0
				orig[at + 9] = terminal.origin.x
				orig[at + 10] = terminal.origin.y
				orig[at + 11] = terminal.origin.z
				var bat0 := i * 6
				for k in range(6):
					boxes[bat0 + k] = 0.0
				boxes[bat0] = terminal.origin.x
				boxes[bat0 + 1] = terminal.origin.y
				boxes[bat0 + 2] = terminal.origin.z
				extents[i] = 0.0
				_instance_total += 1
				mm.set_instance_transform(i, terminal)
				continue
			orig[at] = t.basis.x.x
			orig[at + 1] = t.basis.x.y
			orig[at + 2] = t.basis.x.z
			orig[at + 3] = t.basis.y.x
			orig[at + 4] = t.basis.y.y
			orig[at + 5] = t.basis.y.z
			orig[at + 6] = t.basis.z.x
			orig[at + 7] = t.basis.z.y
			orig[at + 8] = t.basis.z.z
			orig[at + 9] = t.origin.x
			orig[at + 10] = t.origin.y
			orig[at + 11] = t.origin.z
			# 变换后的世界包围盒：中心跟着变换走，半边长按三条轴各自累加
			var center := t * center_local
			var half := t.basis.x.abs() * half_local.x \
				+ t.basis.y.abs() * half_local.y \
				+ t.basis.z.abs() * half_local.z
			var bmin := center - half
			var bmax := center + half
			var bat := i * 6
			boxes[bat] = bmin.x
			boxes[bat + 1] = bmin.y
			boxes[bat + 2] = bmin.z
			boxes[bat + 3] = bmax.x
			boxes[bat + 4] = bmax.y
			boxes[bat + 5] = bmax.z
			var sx := bmax.x - bmin.x
			var sy := bmax.y - bmin.y
			var sz := bmax.z - bmin.z
			extents[i] = maxf(sx, maxf(sy, sz))
			_instance_total += 1
			# 大得离谱的整块（地形之类）一律不遮挡，掀了会穿帮
			if extents[i] > shell_max_extent:
				continue
			for cx in range(floori(bmin.x / CELL), floori(bmax.x / CELL) + 1):
				for cz in range(floori(bmin.z / CELL), floori(bmax.z / CELL) + 1):
					var key := _cell_key(cx, cz)
					if not cells.has(key):
						cells[key] = []
					var bucket: Array = cells[key]
					bucket.append(code)
		_orig.append(orig)
		_boxes.append(boxes)
		_extents.append(extents)
	_grid = cells
	set_process(true)
	print("[occlusion] groups=", _meshes.size(), " instances=", _instance_total,
		" cells=", _grid.size(), " build_ms=", Time.get_ticks_msec() - _t0,
		" fade=", fade_enabled)


## 每帧由 main 传入当前视线段（摄像机位置 → 角色胸口），真正重算按间隔节流。
func set_view(from: Vector3, to: Vector3) -> void:
	_from = from
	_to = to


## BUG-245｜额外登记一个世界焦点（落地能量核心）。`_recompute()` 除了
## 「摄像机 → 角色胸口」，还会把「摄像机 → 该焦点」纳入视线扫描，让挡住
## 核心的建筑实例一并淡出，核心不会因走动 / 视角被 AABB 硬边横切成半边。
## 需由 main 每帧在核心处于 WORLD 态时调用刷新；停止调用 FOCUS_TTL_FRAMES
## 帧后焦点自动失效（核心被捡起 / 落地态结束），不会残留导致全图建筑淡出。
## 确切签名：add_focus(world_pos: Vector3) -> void
func add_focus(world_pos: Vector3) -> void:
	_focus = world_pos
	_focus_frame = Engine.get_physics_frames()


## 当前被遮挡（正在淡出 / 已淡到底）的实例数量。角色透视轮廓用它判断
## "遮挡已经被处理过了"。
func hidden_count() -> int:
	return _states.size()


## 挡住角色的东西是不是都被淡开了。角色轮廓据此决定要不要出来兜底：
## 淡开了就不用画轮廓（画面已经看得见人），没淡开 —— 挡路的东西太多超出预算、
## 或者遮挡系统整个关掉 —— 才把人物套一层能透视的纯色。
func blockers_covered() -> bool:
	return enabled and _built and _first_blocker >= 0 \
		and _states.has(_first_blocker) and not _truncated


func restore_all() -> void:
	for raw in _states.keys():
		var code := int(raw)
		var st: Dictionary = _states[code]
		_release_slot(int(st["slot"]))
		if not _destroyed.has(code):
			_apply(code, false)
	_states.clear()
	_hidden.clear()
	_destroyed_pending.clear()
	for raw in _destroyed.keys():
		_apply(int(raw), false)


func _process(delta: float) -> void:
	if not enabled or not _built:
		return
	_timer -= delta
	if _timer <= 0.0:
		_timer = update_interval
		var _t0 := Time.get_ticks_usec()
		_recompute()
		if _perf:
			var _dt := float(Time.get_ticks_usec() - _t0) / 1000.0
			_perf_acc += _dt
			_perf_n += 1
			_perf_max = maxf(_perf_max, _dt)
	if _perf:
		_perf_clock += delta
		if _perf_clock >= 5.0:
			_perf_clock = 0.0
			print("[occlusion-perf] recompute n=%d avg=%.1fms max=%.1fms states=%d cells=%d boxes=%d scan=%.1fms apply=%.1fms" % [
				_perf_n, (_perf_acc / maxf(float(_perf_n), 1.0)), _perf_max,
				_states.size(), _grid.size(), _boxes.size(), _perf_scan_ms, _perf_apply_ms])
			_perf_acc = 0.0
			_perf_n = 0
			_perf_max = 0.0
	_tick_fade(delta)


func _recompute() -> void:
	if not _destroyed.is_empty():
		for raw0 in _destroyed.keys():
			var dead := int(raw0)
			_apply(dead, false)
			_hidden.erase(dead)
	if _from.distance_to(_to) > max_sight_length:
		_truncated = false
		_first_blocker = -1
		return
	var next_hidden: Dictionary = {}
	var _ts := Time.get_ticks_usec()
	_scan_segment(next_hidden)
	# BUG-245｜焦点（落地核心）的视线也纳入扫描：挡住核心的建筑一起淡出。
	# 只有最近 FOCUS_TTL_FRAMES 物理帧内 add_focus 刷新过、且线段不过长才生效；
	# 焦点失效后 next_hidden 不再含这些实例，_tick_fade 走既有淡入过渡把它们
	# 渐回原状（_apply(code,false) 只在 alpha 淡满后调用），无瞬时硬切半边。
	var focus_fresh := _focus_frame >= 0 and Engine.get_physics_frames() - _focus_frame <= FOCUS_TTL_FRAMES
	if focus_fresh and _from.distance_to(_focus) <= max_sight_length:
		_scan_segment_between(_from, _focus, next_hidden)
	_scan_shell(next_hidden)
	_scan_overhead(next_hidden)
	_perf_scan_ms = float(Time.get_ticks_usec() - _ts) / 1000.0
	_truncated = false
	_trim_to_budget(next_hidden)
	var _ta := Time.get_ticks_usec()
	# 记下最前面那个挡路的：它是物理射线真正会撞到的那个，角色看不看得见全看它
	_first_blocker = _nearest_to(_from, next_hidden)
	for raw in _hidden:
		var code := int(raw)
		if not next_hidden.has(code):
			# 不再遮挡：开始淡回
			if _states.has(code):
				var st: Dictionary = _states[code]
				st["target"] = 1.0
	for raw2 in next_hidden:
		var code2 := int(raw2)
		if not _hidden.has(code2):
			_start_occlude(code2, int(next_hidden[code2]))
	_hidden = next_hidden
	_perf_apply_ms = float(Time.get_ticks_usec() - _ta) / 1000.0


## 开始遮挡：原实例缩放置零，放一个不透明起步的幽灵副本，然后淡下去。
func _start_occlude(code: int, rule: int) -> void:
	if _destroyed.has(code):
		return
	# BUG.35：同一 code 被重复 start 会再借一个幽灵槽位并覆盖 _states[code]，
	# 旧槽位就此泄漏、恒 visible —— 破坏后清掉 _states 也收不回它，画面上
	# 就留下一块"虚影"。先归还旧槽位，保证一个 code 同时只占一个槽位。
	if _states.has(code):
		var old: Dictionary = _states[code]
		_release_slot(int(old.get("slot", -1)))
		_states.erase(code)
	_apply(code, true)
	var slot := -1
	if fade_enabled and _wants_ghost(code, rule):
		slot = _acquire_slot(code)
	var st: Dictionary = {}
	st["alpha"] = 1.0
	st["target"] = min_alpha * _ghost_scale(code)
	st["slot"] = slot
	_states[code] = st


func _tick_fade(delta: float) -> void:
	if _states.is_empty():
		return
	var out_speed := (1.0 - min_alpha) / maxf(fade_out_time, 0.001)
	var in_speed := (1.0 - min_alpha) / maxf(fade_in_time, 0.001)
	var done: Array[int] = []
	for raw in _states:
		var code := int(raw)
		var st: Dictionary = _states[code]
		var alpha := float(st["alpha"])
		var target := float(st["target"])
		var step := out_speed if target < alpha else in_speed
		alpha = move_toward(alpha, target, step * delta)
		st["alpha"] = alpha
		var slot := int(st["slot"])
		if slot >= 0:
			var s: Dictionary = _slots[slot]
			var mat := s.get("cur", null) as Material
			if mat != null:
				_set_alpha(mat, alpha)
		if target >= 0.999 and alpha >= 0.999:
			done.append(code)
	for c in done:
		var code3: int = c
		if not _states.has(code3):
			continue
		_release_slot(int(_states[code3]["slot"]))
		if not _destroyed.has(code3):
			_apply(code3, false)
		_states.erase(code3)


## BUG.35：BreachWall 经 LevelRender 调这里，把遮挡缓存一并改成破坏终态。
## 只改这一个实例的 12 个浮点，不重建索引，也不影响邻近实例。
func destroy_instance(mm: MultiMesh, idx: int, terminal_xf: Transform3D) -> bool:
	if mm == null or idx < 0 or idx >= mm.instance_count:
		return false
	var key := "%d:%d" % [mm.get_instance_id(), idx]
	_destroyed_pending[key] = terminal_xf
	mm.set_instance_transform(idx, terminal_xf)
	if not _built:
		return false
	var gi := _meshes.find(mm)
	if gi < 0:
		return true
	var code := gi * STRIDE + idx
	_destroyed[code] = true
	if gi < _orig.size() and idx * 12 + 11 < _orig[gi].size():
		var at := idx * 12
		for k in range(9):
			_orig[gi][at + k] = 0.0
		_orig[gi][at + 9] = terminal_xf.origin.x
		_orig[gi][at + 10] = terminal_xf.origin.y
		_orig[gi][at + 11] = terminal_xf.origin.z
	if gi < _boxes.size() and idx * 6 + 5 < _boxes[gi].size():
		var bat := idx * 6
		for k in range(6):
			_boxes[gi][bat + k] = 0.0
		_boxes[gi][bat] = terminal_xf.origin.x
		_boxes[gi][bat + 1] = terminal_xf.origin.y
		_boxes[gi][bat + 2] = terminal_xf.origin.z
	if gi < _extents.size() and idx < _extents[gi].size():
		_extents[gi][idx] = 0.0
	if _states.has(code):
		var st: Dictionary = _states[code]
		_release_slot(int(st.get("slot", -1)))
		_states.erase(code)
	_hidden.erase(code)
	# 兜底：回收所有指向该实例的幽灵槽位（含历史重复 start 遗留的孤儿槽位）。
	# 只清 _states 记录的那个不够，孤儿槽位会一直画一块半透明残影。
	for i in range(_slots.size()):
		var s: Dictionary = _slots[i]
		if int(s.get("code", -1)) == code and bool(s.get("busy", false)):
			_release_slot(i)
	_apply(code, false)
	return true


func destroyed_count() -> int:
	return _destroyed.size()


func is_destroyed(mm: MultiMesh, idx: int) -> bool:
	var gi := _meshes.find(mm)
	return gi >= 0 and _destroyed.has(gi * STRIDE + idx)


## 这个实例配不配幽灵副本。
##
## 以前 6 m 以上的实例不配副本，理由是副本是纯白无贴图的长方体，会把画面拍平
## 成一片白。现在副本直接用这一组网格自己的材质（贴图、金属度、发光都在），
## 大件淡开之后仍然是"看得见纹理的墙 / 楼板"，所以一律配副本：不配就等于让建筑
## 凭空消失，那正是玩家看到的毛病。尺寸只影响淡到多深（见 _ghost_scale）。
func _wants_ghost(code: int, rule: int) -> bool:
	if rule == RULE_SHELL and not shell_ghost:
		return false
	return true


## 幽灵 alpha 的缩放系数：小件用足 min_alpha，越大越淡。
func _ghost_scale(code: int) -> float:
	var e := _extent_of(code)
	if e <= ghost_full_extent:
		return 1.0
	var span := maxf(ghost_max_extent - ghost_full_extent, 0.001)
	return lerpf(1.0, ghost_big_scale,
		clampf((e - ghost_full_extent) / span, 0.0, 1.0))


## 借一个幽灵槽位：MeshInstance3D 复用同一个 mesh 资源，只是多一次绘制调用。
##
## 材质是这一组网格的材质克隆（贴图照旧，只把透明度打开），每个槽位按组缓存，
## 换组时换材质，同一个组里的实例共用一份克隆 —— alpha 由各自的淡出状态每帧写。
func _acquire_slot(code: int) -> int:
	var gi := code / STRIDE
	var idx := code % STRIDE
	if gi >= _meshes.size() or gi >= _mmis.size():
		return -1
	var slot := -1
	for i in range(_slots.size()):
		var s0: Dictionary = _slots[i]
		if not bool(s0["busy"]):
			slot = i
			break
	if slot < 0:
		if _slots.size() >= fade_budget:
			return -1
		slot = _slots.size()
		var mi := MeshInstance3D.new()
		# 半透明件不再投影：阴影不会被 alpha 削弱，留着会把角色压在暗处，
		# 淡出的构件本来也就该"不挡光"
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_slots.append({"mi": mi, "mats": {}, "busy": false})
	var s: Dictionary = _slots[slot]
	var mi2 := s["mi"] as MeshInstance3D
	if mi2 == null:
		return -1
	var mat := _ghost_material(s, gi)
	if mat == null:
		return -1
	mi2.mesh = _meshes[gi].mesh
	mi2.material_override = mat
	# 记下当前材质：淡出每帧要写它的 alpha，槽位换组时会换成另一份克隆
	s["cur"] = mat
	mi2.global_transform = _mmis[gi].global_transform * _transform_of(gi, idx)
	if mi2.get_parent() == null:
		add_child(mi2)
	mi2.visible = true
	_set_alpha(mat, 1.0)
	# 记下占用这个槽位的实例编码：破坏终态 / 重复 start 时按 code 回收，
	# 避免旧槽位变成没人释放的孤儿幽灵（BUG.35 的"靠近虚影"）。
	s["code"] = code
	s["busy"] = true
	return slot


## 槽位在指定组上用的材质：这一组网格材质的克隆，透明度打开、alpha 可写。
## 同一槽位换组就换一份克隆，按组下标缓存在槽位里，避免每帧新建材质。
func _ghost_material(s: Dictionary, gi: int) -> Material:
	if not s.has("mats"):
		s["mats"] = {}
	var cache: Dictionary = s["mats"]
	# 漫游时槽位会碰到很多组，缓存封顶，免得攒出成百上千份克隆
	if cache.size() > 32:
		cache.clear()
	var key := gi
	if cache.has(key):
		return cache[key] as Material
	var base := _mmis[gi].material_override as Material
	if base == null:
		base = _meshes[gi].mesh.surface_get_material(0) as Material
	# 只有标准材质能直接改透明度；shader 材质（地形、草丛那类）没有统一的 alpha
	# 通道，克隆了也淡不下去，这种情况跟没有材质一样退回一层白色薄雾
	if not (base is StandardMaterial3D):
		base = null
	var mat: Material = null
	if base != null:
		mat = base.duplicate() as Material
	if mat == null:
		var sm := ShaderMaterial.new()
		sm.shader = _ghost_shader
		sm.set_shader_parameter("alpha", 1.0)
		mat = sm
	var std := mat as StandardMaterial3D
	if std != null:
		std.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		# 半透明件仍然写深度：不写的话淡开的墙会被后面的东西穿过来，
		# 屋里的层次就乱了。alpha=1 时跟不透明渲染一模一样。
	cache[key] = mat
	return mat


## 写一个材质的 alpha：标准材质走 albedo_color.a，自定义 shader 走 alpha 参数。
func _set_alpha(mat: Material, alpha: float) -> void:
	var std := mat as StandardMaterial3D
	if std != null:
		var c := std.albedo_color
		c.a = alpha
		std.albedo_color = c
		return
	var sm := mat as ShaderMaterial
	if sm != null:
		sm.set_shader_parameter("alpha", alpha)


func _release_slot(slot: int) -> void:
	if slot < 0 or slot >= _slots.size():
		return
	var s: Dictionary = _slots[slot]
	var mi := s["mi"] as MeshInstance3D
	# 留在树上只关可见性：出树会变成孤儿节点，退出时白白泄漏一堆 RID
	if mi != null:
		mi.visible = false
	s["cur"] = null
	s["code"] = -1
	s["busy"] = false


## 命中的实例太多、一次淡不过来时按"离角色最近"排序截断。
##
## 挡住角色的东西里，压在角色身上最近的那几个最该先淡开；已经在淡的给一个距离
## 优惠，免得在边界上被别人挤掉导致闪烁。截断会记进 _truncated，角色轮廓据此
## 判断该不该兜底（见 blockers_covered）。
func _trim_to_budget(next_hidden: Dictionary) -> void:
	if next_hidden.size() <= fade_budget:
		return
	var items: Array = []
	for raw in next_hidden:
		var code := int(raw)
		var d := _dist_to_chest(code)
		if _states.has(code):
			d -= 1000.0
		# 用紧凑数组代替字典：这条路径在人多 / 进屋时会一次处理上千个候选，
		# 每个候选多一层字典查找和 lambda 取值就是几百毫秒的差距。
		items.append([d, code, int(next_hidden[code])])
	items.sort_custom(func(a, b): return float(a[0]) < float(b[0]))
	next_hidden.clear()
	for i in range(mini(fade_budget, items.size())):
		var it: Array = items[i]
		next_hidden[int(it[1])] = int(it[2])
	_truncated = true


## 实例包围盒到角色胸口点的距离（点在盒子里就是 0）。
func _dist_to_chest(code: int) -> float:
	return _box_dist(code, _to)


## 一堆候选里离某个点最近的那个（用来找"最前面挡路的"）。
func _nearest_to(p: Vector3, codes: Dictionary) -> int:
	var best := -1
	var best_d := 1e9
	for raw in codes:
		var code := int(raw)
		var d := _box_dist(code, p)
		if d < best_d:
			best_d = d
			best = code
	return best


## 实例包围盒到某个点的距离（点在盒子里就是 0）。
func _box_dist(code: int, p: Vector3) -> float:
	var f := _boxes[code / STRIDE]
	var at := (code % STRIDE) * 6
	return Vector3(
		maxf(maxf(f[at] - p.x, 0.0), p.x - f[at + 3]),
		maxf(maxf(f[at + 1] - p.y, 0.0), p.y - f[at + 4]),
		maxf(maxf(f[at + 2] - p.z, 0.0), p.z - f[at + 5])).length()


## 规则 1：压在视线上的中小件
func _scan_segment(next_hidden: Dictionary) -> void:
	_scan_segment_between(_from, _to, next_hidden)


## BUG-245｜把任意一条「视线线段」纳入扫描：主视线（相机→角色胸口）与
## add_focus() 登记的焦点视线（相机→核心）共用同一套规则，端点临时存在
## _scan_from / _scan_to 里供 _scan_segment_test 读取。既有三条规则语义不变。
func _scan_segment_between(from: Vector3, to: Vector3,
		next_hidden: Dictionary) -> void:
	_scan_from = from
	_scan_to = to
	var pad := maxf(hide_margin, keep_margin) + 1.0
	var cx0 := floori((minf(from.x, to.x) - pad) / CELL)
	var cx1 := floori((maxf(from.x, to.x) + pad) / CELL)
	var cz0 := floori((minf(from.z, to.z) - pad) / CELL)
	var cz1 := floori((maxf(from.z, to.z) + pad) / CELL)
	_scan_cells(cx0, cx1, cz0, cz1, next_hidden, RULE_SIGHT, _scan_segment_test)


## 规则 3：角色正上方那一层（单独的屋顶 / 上层楼板）
func _scan_overhead(next_hidden: Dictionary) -> void:
	var r := maxf(cutaway_radius, cutaway_keep_radius) + 1.0
	_scan_cells(floori((_to.x - r) / CELL), floori((_to.x + r) / CELL),
		floori((_to.z - r) / CELL), floori((_to.z + r) / CELL),
		next_hidden, RULE_OVERHEAD, _scan_overhead_test)


func _scan_cells(cx0: int, cx1: int, cz0: int, cz1: int,
		next_hidden: Dictionary, rule: int, test: Callable) -> void:
	for cx in range(cx0, cx1 + 1):
		for cz in range(cz0, cz1 + 1):
			var key := _cell_key(cx, cz)
			if not _grid.has(key):
				continue
			var bucket: Array = _grid[key]
			for raw in bucket:
				var code := int(raw)
				if _destroyed.has(code):
					continue
				if next_hidden.has(code):
					continue
				if test.call(code, next_hidden):
					next_hidden[code] = rule


func _scan_segment_test(code: int, _next_hidden: Dictionary) -> bool:
	if _extent_of(code) > sight_max_extent:
		return false
	var f := _boxes[code / STRIDE]
	var at := (code % STRIDE) * 6
	if _segment_hits(_scan_from, _scan_to, f[at], f[at + 1], f[at + 2],
			f[at + 3], f[at + 4], f[at + 5], hide_margin):
		return true
	if _hidden.has(code) and _segment_hits(_scan_from, _scan_to, f[at], f[at + 1], f[at + 2],
			f[at + 3], f[at + 4], f[at + 5], keep_margin):
		return true
	return false


func _scan_overhead_test(code: int, _next_hidden: Dictionary) -> bool:
	var f := _boxes[code / STRIDE]
	var at := (code % STRIDE) * 6
	if f[at + 1] <= _to.y + head_clearance:
		return false
	if _overlaps_xz(f, at, _to, cutaway_radius):
		return true
	if _hidden.has(code) and _overlaps_xz(f, at, _to, cutaway_keep_radius):
		return true
	return false


## 规则 2：角色身处其中的那层外壳（进屋就把屋子掀开）
func _scan_shell(next_hidden: Dictionary) -> void:
	# 外壳的包围盒要包含角色，那它必然登记在角色所在的这一格里
	var key := _cell_key(floori(_to.x / CELL), floori(_to.z / CELL))
	if not _grid.has(key):
		return
	var bucket: Array = _grid[key]
	for raw in bucket:
		var code := int(raw)
		if _destroyed.has(code):
			continue
		if next_hidden.has(code):
			continue
		var f := _boxes[code / STRIDE]
		var at := (code % STRIDE) * 6
		if f[at + 4] - f[at + 1] < shell_min_height or _extent_of(code) > shell_max_extent:
			continue
		# 胸口点落在盒子里（迟滞放宽 0.8 m）
		var m := 0.0
		if _hidden.has(code):
			m = 0.8
		if _to.x < f[at] - m or _to.x > f[at + 3] + m:
			continue
		if _to.z < f[at + 2] - m or _to.z > f[at + 5] + m:
			continue
		if _to.y < f[at + 1] - m or _to.y > f[at + 4] + m:
			continue
		next_hidden[code] = RULE_SHELL


func _extent_of(code: int) -> float:
	return _extents[code / STRIDE][code % STRIDE]


func _overlaps_xz(f: PackedFloat32Array, at: int, p: Vector3, r: float) -> bool:
	return f[at] <= p.x + r and f[at + 3] >= p.x - r \
		and f[at + 2] <= p.z + r and f[at + 5] >= p.z - r


## 线段 vs 包围盒（slab 法）。本引擎构建里 AABB.intersects_segment 返回 Nil，
## 所以自己算。盒子外扩 m 米。
func _segment_hits(from: Vector3, to: Vector3, minx: float, miny: float, minz: float,
		maxx: float, maxy: float, maxz: float, m: float) -> bool:
	var t0 := 0.0
	var t1 := 1.0
	var dx := to.x - from.x
	if absf(dx) < 1e-8:
		if from.x < minx - m or from.x > maxx + m:
			return false
	else:
		var ax := (minx - m - from.x) / dx
		var bx := (maxx + m - from.x) / dx
		if ax > bx:
			var sx := ax
			ax = bx
			bx = sx
		t0 = maxf(t0, ax)
		t1 = minf(t1, bx)
		if t0 > t1:
			return false
	var dy := to.y - from.y
	if absf(dy) < 1e-8:
		if from.y < miny - m or from.y > maxy + m:
			return false
	else:
		var ay := (miny - m - from.y) / dy
		var by := (maxy + m - from.y) / dy
		if ay > by:
			var sy := ay
			ay = by
			by = sy
		t0 = maxf(t0, ay)
		t1 = minf(t1, by)
		if t0 > t1:
			return false
	var dz := to.z - from.z
	if absf(dz) < 1e-8:
		if from.z < minz - m or from.z > maxz + m:
			return false
	else:
		var az := (minz - m - from.z) / dz
		var bz := (maxz + m - from.z) / dz
		if az > bz:
			var sz := az
			az = bz
			bz = sz
		t0 = maxf(t0, az)
		t1 = minf(t1, bz)
		if t0 > t1:
			return false
	return true


## 隐藏（缩放置零）/ 写回原变换
func _apply(code: int, hidden: bool) -> void:
	var gi := code / STRIDE
	var idx := code % STRIDE
	if gi >= _meshes.size() or idx >= _meshes[gi].instance_count:
		return
	var mm := _meshes[gi]
	var o := _orig[gi]
	var at := idx * 12
	if hidden:
		# 缩放置零、位置保留：退化成一个点，不画任何像素也不投影阴影
		mm.set_instance_transform(idx, Transform3D(
			Vector3.ZERO, Vector3.ZERO, Vector3.ZERO,
			Vector3(o[at + 9], o[at + 10], o[at + 11])))
	else:
		mm.set_instance_transform(idx, _transform_of(gi, idx))


func _transform_of(gi: int, idx: int) -> Transform3D:
	var o := _orig[gi]
	var at := idx * 12
	return Transform3D(
		Vector3(o[at], o[at + 1], o[at + 2]),
		Vector3(o[at + 3], o[at + 4], o[at + 5]),
		Vector3(o[at + 6], o[at + 7], o[at + 8]),
		Vector3(o[at + 9], o[at + 10], o[at + 11]))


func _cell_key(cx: int, cz: int) -> int:
	return (cx + 4096) * 8192 + (cz + 4096)
