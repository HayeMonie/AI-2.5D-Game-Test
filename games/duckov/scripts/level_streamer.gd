extends Node3D
class_name LevelStreamer
## M-14 —— 块级流式加载器（第一步：只管碰撞层）。
##
## 参照 `terrain_scatter.gd` 的教训：一次性建 25 块会打出一个几百毫秒的长帧，
## 把逐帧断言的测试全带偏。所以这里**每帧最多完成一块**，其余排队。
##
## 现在的范围是碰撞层，因为碰撞层没有遮挡淡出的耦合（架构文档 §5），收益最大
## （level34 45 MB / level10 33 MB）而风险最小。渲染层与遮挡先保持一次性加载，
## 也就是说：挂上这个节点之后，游戏行为不应该有任何变化 —— 变的只是"碰撞体进树
## 的时机"。
##
## 用法（main.tscn 里与 LevelRender / LevelOcclusion 平级）：
##   var s := LevelStreamer.new()
##   s.lib = load("res://games/duckov/data/levels/level10_chunks.tres")
##   add_child(s)
##   # 每帧：
##   s.update(player.global_position)
##   s.poll()

signal chunk_loaded(cx: int, cz: int)
signal chunk_unloaded(cx: int, cz: int)

## 块清单（烘焙产物）
@export var lib: LevelChunkLib = null
## 常驻半径：1 → 玩家所在块 + 一圈 = 3×3 = 384 m 见方
@export var load_radius := 1
## 卸载半径：超出这个半径才真的释放，留出迟滞免得在块边界来回抖动
@export var keep_radius := 2
## 每帧最多完成几块
@export var max_per_frame := 1
## 只调度不加载：门禁拿它跑全图路径，不用真去读几十 MB 的场景
@export var simulate := false

var _center := Vector2i(0, 0)
var _has_center := false
var _loaded: Dictionary = {}      # "cx,cz" -> Node
var _loading: Dictionary = {}     # "cx,cz" -> String(路径)
var _queue: Array[String] = []    # 待发起 / 待完成的 key
var _abandoned: Dictionary = {}   # "cx,cz" -> true：排队期间又走远了
var _stats := {"loaded": 0, "unloaded": 0, "requests": 0}


func center() -> Vector2i:
	return _center


func is_loaded(cx: int, cz: int) -> bool:
	return _loaded.has(_key(cx, cz))


func is_pending(cx: int, cz: int) -> bool:
	return _queue.has(_key(cx, cz)) or _loading.has(_key(cx, cz))


func loaded_count() -> int:
	return _loaded.size()


func pending_count() -> int:
	return _queue.size() + _loading.size()


func loaded_keys() -> Array[String]:
	var out: Array[String] = []
	for k in _loaded.keys():
		out.append(k as String)
	out.sort()
	return out


func stats() -> Dictionary:
	return _stats.duplicate()


## 按玩家位置刷新期望集合。可以每帧调，内部只在跨块时才重算。
func update(pos: Vector3) -> void:
	if lib == null:
		return
	var c := lib.index_of(pos)
	if _has_center and c == _center:
		return
	_center = c
	_has_center = true
	_unload_far()
	_enqueue_near()


## 每帧调用：完成至多 max_per_frame 块。返回本帧完成的块数。
func poll() -> int:
	if lib == null:
		return 0
	var done := 0
	var guard := 0
	while done < max_per_frame and guard < 64:
		guard += 1
		if _queue.is_empty() and _loading.is_empty():
			break
		var key := ""
		if not _queue.is_empty():
			key = _queue.pop_front() as String
		elif not _loading.is_empty():
			key = _loading.keys()[0] as String
		if _abandoned.has(key):
			_abandoned.erase(key)
			_loading.erase(key)
			continue
		if _loaded.has(key):
			_loading.erase(key)
			continue
		if _finish(key):
			done += 1
	return done


## 同步加载一块（首帧 / 传送 / 测试用）：不等 queue，直接建。
func ensure_now(cx: int, cz: int) -> bool:
	if lib == null or not lib.has(cx, cz):
		return false
	var key := _key(cx, cz)
	if _loaded.has(key):
		return true
	return _finish(key)


func unload_all() -> void:
	for key in _loaded.keys():
		var n: Node = _loaded[key] as Node
		if n != null:
			remove_child(n)
			n.free()
	_loaded.clear()
	_queue.clear()
	_loading.clear()
	_abandoned.clear()


# ---------- 内部 ----------


func _key(cx: int, cz: int) -> String:
	return "%d,%d" % [cx, cz]


func _unload_far() -> void:
	var keep := lib.ring(_center.x, _center.y, keep_radius)
	var keep_keys := {}
	for v in keep:
		keep_keys[_key((v as Vector2i).x, (v as Vector2i).y)] = true
	for key in _loaded.keys():
		if keep_keys.has(key as String):
			continue
		var n: Node = _loaded[key] as Node
		if n != null:
			remove_child(n)
			n.free()
		_loaded.erase(key)
		_stats["unloaded"] = (_stats["unloaded"] as int) + 1
		chunk_unloaded.emit(_cx_of(key as String), _cz_of(key as String))
	for key in _queue:
		if not keep_keys.has(key as String):
			_abandoned[key] = true


func _enqueue_near() -> void:
	var want := lib.ring(_center.x, _center.y, load_radius)
	var want_keys := {}
	for v in want:
		var c := v as Vector2i
		if not lib.has(c.x, c.y):
			continue
		want_keys[_key(c.x, c.y)] = true
	for key in want_keys.keys():
		var k := key as String
		if _loaded.has(k) or _loading.has(k) or _queue.has(k):
			continue
		if _abandoned.has(k):
			_abandoned.erase(k)
		_queue.append(k)
		_stats["requests"] = (_stats["requests"] as int) + 1


## 完成一块：发起请求（线程加载）或把已完成的挂进树。返回 true = 本帧算完成一块。
func _finish(key: String) -> bool:
	var cx := _cx_of(key)
	var cz := _cz_of(key)
	var e := lib.entry(cx, cz)
	if e.is_empty():
		return false
	if simulate:
		_loaded[key] = null
		_loading.erase(key)
		_stats["loaded"] = (_stats["loaded"] as int) + 1
		chunk_loaded.emit(cx, cz)
		return true
	var path := e["path"] as String
	if not _loading.has(key):
		if not ResourceLoader.exists(path):
			_loading.erase(key)
			return false
		var err := ResourceLoader.load_threaded_request(path)
		if err != OK:
			_loading.erase(key)
			return false
		_loading[key] = path
		return false
	var st := ResourceLoader.load_threaded_get_status(path)
	if st != ResourceLoader.THREAD_LOAD_LOADED:
		return false
	var res: Resource = ResourceLoader.load_threaded_get(path)
	_loading.erase(key)
	if res == null or not (res is PackedScene):
		return false
	var inst: Node = (res as PackedScene).instantiate()
	inst.name = "C%d_%d" % [cx, cz]
	add_child(inst)
	_loaded[key] = inst
	_stats["loaded"] = (_stats["loaded"] as int) + 1
	chunk_loaded.emit(cx, cz)
	return true


func _cx_of(key: String) -> int:
	return int(key.split(",")[0])


func _cz_of(key: String) -> int:
	return int(key.split(",")[1])
