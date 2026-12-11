extends Node3D
## REF.2 参照捕获实验室 —— Godot 侧确定性回放器（R-19）。
##
## 读一份「输入脚本」（`docs/ref/capture/clips/<clip>.ins.json`，schema `ref.input/1`），
## 以固定种子 + 固定时间步驱动真实主场景，逐物理帧输出状态摘要与逐帧哈希。
##
## 用法：
##   godot --headless --fixed-fps 60 --path <proj> \
##         res://games/duckov/tools/replay_runner.tscn -- \
##         --clip <clip.ins.json> --out <输出目录>
##
## **`--fixed-fps 60` 是硬要求**：主场景的相机阻尼、武器 bloom、雾都跑在
## `_process(delta)` 上，渲染帧间隔不固定时两次回放会逐帧漂移。实测
## 去掉这个参数后两帧之内就开始分叉，加上之后 90 帧逐字节一致。
## 日常请用 `tools/ref/replay.py` 包一层，它会自动带上这些参数。
##
## 可选参数：
##   --frames N            只跑前 N 帧（覆盖脚本里的 frames，用于快测）
##   --capture-frames N    每 N 帧抓一张视口 PNG（需要真实窗口，headless 下无效）
##   --warmup N            先空跑 N 个物理帧再开始记录（默认 6，等物理落定）
##
## 产物：
##   <out>/frames.csv   frame, digest（逐帧哈希，两次回放应逐字节一致）
##   <out>/trace.csv    frame, 关键状态明文（供人工 / diff）
##   <out>/run.json     元信息 + 全程摘要哈希 + 帧数
##   <out>/frames/*.png --capture-frames 抓取的逐帧图
##
## 确定性靠三件事：seed() 固定、physics_ticks_per_second 固定、每帧最多 1 个物理步。
## 另外 main.gd 每帧按鼠标位置重写瞄准点，所以这里在 process_frame（一帧的最后）
## 再把脚本给的瞄准点覆盖回去，否则 aim 事件会被冲掉。

const MAIN := "res://games/duckov/scenes/main.tscn"

const DEFAULT_WARMUP := 6
const DEFAULT_FPS := 60
## main.gd 的 _post_start 在第 3 个渲染帧撒靶子 / 战利品 / 载具，
## 记录必须等它跑完，否则前几帧的随机流会和正式录制错开。
const MIN_PROCESS_FRAMES := 5
## 装备装配也要等 _post_start 之后，否则背包还没播种。
const KIT_FRAME := 4

## 时段档：太阳角度 / 强度 / 天空色。录「各时段」片段时由脚本的 tod 字段选。
const TOD := {
	"noon":  {"rot": Vector3(-55.0, 30.0, 0.0), "energy": 1.60,
			"top": Color(0.36, 0.52, 0.72), "horizon": Color(0.62, 0.72, 0.82),
			"sun": Color(1.00, 0.98, 0.94)},
	"dawn":  {"rot": Vector3(-14.0, 105.0, 0.0), "energy": 1.05,
			"top": Color(0.28, 0.40, 0.66), "horizon": Color(0.86, 0.62, 0.48),
			"sun": Color(1.00, 0.80, 0.62)},
	"dusk":  {"rot": Vector3(-12.0, 252.0, 0.0), "energy": 0.95,
			"top": Color(0.24, 0.30, 0.55), "horizon": Color(0.88, 0.50, 0.36),
			"sun": Color(1.00, 0.72, 0.52)},
	"night": {"rot": Vector3(-38.0, 30.0, 0.0), "energy": 0.20,
			"top": Color(0.04, 0.06, 0.13), "horizon": Color(0.10, 0.13, 0.22),
			"sun": Color(0.62, 0.72, 1.00)},
}

## 天气档：环境光 / 雾。clear 之外都会开体积雾。
const WEATHER := {
	"clear":  {"ambient": 1.00, "fog": 0.0, "fog_color": Color(0.62, 0.72, 0.82)},
	"cloudy": {"ambient": 1.30, "fog": 0.004, "fog_color": Color(0.70, 0.74, 0.78)},
	"rain":   {"ambient": 0.62, "fog": 0.010, "fog_color": Color(0.42, 0.48, 0.55)},
	"fog":    {"ambient": 0.90, "fog": 0.032, "fog_color": Color(0.66, 0.70, 0.72)},
	"snow":   {"ambient": 1.45, "fog": 0.014, "fog_color": Color(0.80, 0.85, 0.92)},
}

var _clip_path := ""
var _out_dir := ""
var _frame_limit := 0
var _capture_every := 0
var _warmup := DEFAULT_WARMUP

var _player: Player = null
var _cam: Camera3D = null
var _weapon: Weapon = null
var _main: Node = null

var _script: Dictionary = {}
var _events_by_frame: Dictionary = {}   # int -> Array[Dictionary]
var _frame := 0
var _process_frames := 0
var _recorded := 0
var _run_ctx: HashingContext = null
var _frames_csv := PackedStringArray()
var _trace_csv := PackedStringArray()
var _aim_point := Vector3.ZERO
var _aim_valid := false
var _kit_done := false
## 脚本 equip 指定的那把枪（没有就退回主武器下标 0）
var _equip_want: ItemData = null


func _ready() -> void:
	if not _parse_args():
		get_tree().quit(2)
		return
	if not _load_script():
		get_tree().quit(2)
		return
	# 瞄准交给脚本：不让 main.gd 拿真实光标位置改写瞄准点
	ReplayLock.active = true
	_apply_determinism()
	_spawn_main()
	_apply_environment()
	set_physics_process(true)
	get_tree().process_frame.connect(_on_process_frame)


# ---------------------------------------------------------------- 参数与脚本
func _parse_args() -> bool:
	var args := OS.get_cmdline_user_args()
	for a in args:
		if a.begins_with("--clip="):
			_clip_path = a.substr(len("--clip="))
		elif a.begins_with("--out="):
			_out_dir = a.substr(len("--out="))
		elif a.begins_with("--frames="):
			_frame_limit = int(a.substr(len("--frames=")))
		elif a.begins_with("--capture-frames="):
			_capture_every = int(a.substr(len("--capture-frames=")))
		elif a.begins_with("--warmup="):
			_warmup = int(a.substr(len("--warmup=")))
	if _clip_path == "" or _out_dir == "":
		printerr("[replay] 需要 --clip=<脚本> --out=<输出目录>")
		return false
	if not FileAccess.file_exists(_clip_path):
		printerr("[replay] 输入脚本不存在: %s" % _clip_path)
		return false
	return true


func _load_script() -> bool:
	var fh := FileAccess.open(_clip_path, FileAccess.READ)
	if fh == null:
		printerr("[replay] 无法读取: %s" % _clip_path)
		return false
	var text := fh.get_as_text()
	fh.close()
	var parsed: Variant = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		printerr("[replay] 输入脚本不是 JSON 对象")
		return false
	_script = parsed as Dictionary
	if str(_script.get("schema", "")) != "ref.input/1":
		printerr("[replay] schema 必须是 ref.input/1，实际 %s" % str(_script.get("schema", "")))
		return false
	var total := int(_script.get("frames", 0))
	if _frame_limit > 0:
		total = mini(total, _frame_limit)
	_script["frames"] = total
	_events_by_frame = {}
	for e in (_script.get("events", []) as Array):
		var d := e as Dictionary
		var f := int(d.get("f", 0))
		if not _events_by_frame.has(f):
			_events_by_frame[f] = []
		(_events_by_frame[f] as Array).append(d)
	print("[replay] clip=%s frames=%d events=%d" % [
		str(_script.get("clip", "?")), total, (_script.get("events", []) as Array).size()])
	return true


## 固定种子 + 固定时间步。任何一处漏掉都会让两次回放出现逐帧偏差。
func _apply_determinism() -> void:
	var fps := int(_script.get("fps", DEFAULT_FPS))
	var sd := int(_script.get("seed", 0))
	seed(sd)
	randf()  # 预热一次，保证 GDScript RNG 状态只由 seed 决定
	Engine.physics_ticks_per_second = fps
	Engine.max_physics_steps_per_frame = 1
	Engine.time_scale = 1.0
	PhysicsServer3D.set_active(true)
	print("[replay] determinism: seed=%d fps=%d max_steps=1 time_scale=1.0" % [sd, fps])


func _spawn_main() -> void:
	_main = (load(MAIN) as PackedScene).instantiate()
	add_child(_main)
	_player = _main.get_node_or_null("Player") as Player
	_cam = _main.get_node_or_null("Camera3D") as Camera3D
	if _player != null:
		var sp: Array = _script.get("spawn", []) as Array
		if sp.size() >= 3:
			_player.set_spawn(Vector3(float(sp[0]), float(sp[1]), float(sp[2])))
			_player.global_position = Vector3(float(sp[0]), float(sp[1]), float(sp[2]))
		_weapon = _player.get_weapon()
	var aim: Array = _script.get("aim", []) as Array
	if aim.size() >= 2:
		_aim_valid = true
		_aim_point = Vector3(float(aim[0]), 0.0, float(aim[1]))


## 时段 / 天气：改太阳和雾，录「各时段各天气」片段时由脚本字段决定。
func _apply_environment() -> void:
	var env_node := _main.get_node_or_null("WorldEnvironment") as WorldEnvironment
	var sun := _main.get_node_or_null("Sun") as DirectionalLight3D
	if sun != null and TOD.has(str(_script.get("tod", "noon"))):
		var t: Dictionary = TOD[str(_script.get("tod", "noon"))]
		sun.rotation_degrees = t["rot"] as Vector3
		sun.light_energy = float(t["energy"])
		sun.light_color = t["sun"] as Color
	if env_node == null or env_node.environment == null:
		return
	var env: Environment = env_node.environment
	var w: Dictionary = WEATHER.get(str(_script.get("weather", "clear")),
			WEATHER["clear"])
	env.ambient_light_energy = float(w["ambient"])
	var density := float(w["fog"])
	env.fog_enabled = density > 0.0
	if density > 0.0:
		env.fog_density = density
		env.fog_light_color = w["fog_color"] as Color
		env.fog_aerial_perspective = 0.6
	var sky: Sky = env.sky
	if sky != null and sky.sky_material is ProceduralSkyMaterial:
		var sm := sky.sky_material as ProceduralSkyMaterial
		if TOD.has(str(_script.get("tod", "noon"))):
			var t2: Dictionary = TOD[str(_script.get("tod", "noon"))]
			sm.sky_top_color = t2["top"] as Color
			sm.sky_horizon_color = t2["horizon"] as Color


## 额外装备：脚本的 kit / equip 字段。必须等 main.gd 的 _post_start 播完起始背包，
## 否则先发的东西会被随后的播种顶掉。
func _apply_kit() -> void:
	_kit_done = true
	var kit: Array = _script.get("kit", []) as Array
	var equip: Array = _script.get("equip", []) as Array
	if kit.is_empty() and equip.is_empty():
		return
	if _player == null:
		return
	var inv := _player.get_inventory()
	if inv == null:
		push_warning("[replay] 拿不到背包，kit 被跳过")
		return
	for row in kit:
		var r := row as Array
		var item := ItemRegistry.item_by_id(str(r[0]))
		if item == null:
			push_warning("[replay] kit 物品不存在: %s" % str(r[0]))
			continue
		inv.pickup(item, int(r[1]))
	for row in equip:
		var r2 := row as Array
		var item2 := ItemRegistry.item_by_id(str(r2[0]))
		var slot := int(ItemDefs.EquipSlot.get(str(r2[1]), -1))
		if item2 == null or slot < 0:
			push_warning("[replay] equip 非法: %s" % str(r2))
			continue
		_equip_want = item2
		# 已经挂在某个槽上（例如 TOZ-66 起始就在副武器）就别搬了 ——
		# unequip 一把不在背包里的枪只会把背包和槽位搅乱，直接切过去即可。
		if _equipped_slot_of(inv, item2) >= 0:
			continue
		inv.unequip(slot)
		for i in inv.backpack.cells.size():
			var s := inv.backpack.get_stack(i)
			if s != null and s.data == item2:
				inv.equip_cell(i, slot)
				break
	_weapon = _player.get_weapon()
	if _weapon != null:
		_weapon.setup_from_equipment(inv.equipment)
		var idx := _select_index()
		_weapon.select(idx)
		print("[replay] kit: 装备=%s 选中下标=%d 手上的枪=%s" % [
			"无" if _equip_want == null else _equip_want.display_name,
			idx, _weapon.get_weapon_name()])


## 物品现在占着哪个装备槽；没占返回 -1。
func _equipped_slot_of(inv: InventoryComponent, data: ItemData) -> int:
	if inv == null or inv.equipment == null or data == null:
		return -1
	for s in inv.equipment.slots:
		var st := inv.equipment.slots[s] as ItemStack
		if st != null and st.data != null and st.data.resource_path == data.resource_path:
			return int(s)
	return -1


## 该切到 `_builds` 的哪个下标。不能直接用 `build_index_for_slot`：
## `setup_from_equipment` 会跳过空槽，主武器空着时副武器的下标其实是 0。
func _select_index() -> int:
	if _equip_want == null or _weapon == null:
		return 0
	if _equip_want.weapon == null:
		return 0
	var builds := _weapon.get_builds()
	for i in builds.size():
		var b := builds[i] as GunBuild
		if b != null and b.data != null \
				and b.data.resource_path == _equip_want.weapon.resource_path:
			return i
	return 0


## main.gd 在 _process 里按鼠标位置重写瞄准点；process_frame 是一帧的最后，
## 在这里覆盖回去，aim 事件才真正生效（否则每帧都被鼠标投影冲掉）。
func _on_process_frame() -> void:
	_process_frames += 1
	if not _kit_done and _process_frames >= KIT_FRAME:
		_apply_kit()
	if not _aim_valid or _player == null:
		return
	_aim_point.y = _player.global_position.y + 0.5
	_player.set_aim_point(_aim_point)


# ---------------------------------------------------------------- 主循环
func _physics_process(_delta: float) -> void:
	_frame += 1
	_apply_frame_events(_frame)
	if _frame <= _warmup or _process_frames < MIN_PROCESS_FRAMES:
		return
	_recorded += 1
	_record_frame(_recorded)
	if _capture_every > 0 and _recorded % _capture_every == 0:
		_capture_png(_recorded)
	if _recorded >= int(_script.get("frames", 0)):
		_finish()


func _apply_frame_events(f: int) -> void:
	var evs: Array = _events_by_frame.get(f, []) as Array
	for e in evs:
		var d := e as Dictionary
		var kind := str(d.get("type", ""))
		match kind:
			"press":
				Input.action_press(str(d.get("action", "")))
			"release":
				Input.action_release(str(d.get("action", "")))
			"tap":
				var act := str(d.get("action", ""))
				Input.action_press(act)
				_tap_release(act, maxi(1, int(d.get("frames", 2))))
			"aim":
				var p: Array = d.get("p", []) as Array
				if _player != null and p.size() >= 2:
					_aim_valid = true
					_aim_point = Vector3(float(p[0]), _player.global_position.y + 0.5,
						float(p[1]))
					_player.set_aim_point(_aim_point)
			"hurt":
				if _player != null and _player.get_attributes() != null:
					var _at := _player.get_attributes()
					var _v := float(d.get("value", 10.0))
					_at.hit(_v)
			"release_all":
				for a in (d.get("actions", []) as Array):
					Input.action_release(str(a))
			_:
				printerr("[replay] 未知事件类型: %s" % kind)


func _tap_release(act: String, frames: int) -> void:
	# tap 用「按住 N 帧后释放」实现，N 由脚本给定，保证与原作按键时长对齐
	var target := _frame + frames
	if not _events_by_frame.has(target):
		_events_by_frame[target] = []
	(_events_by_frame[target] as Array).append({
		"f": target, "type": "release", "action": act})


# ---------------------------------------------------------------- 记录

func _snapshot() -> Dictionary:
	var s := {
		"frame": _recorded,
		"px": 0.0, "py": 0.0, "pz": 0.0,
		"yaw": 0.0, "speed": 0.0,
		"ax": 0.0, "az": 0.0,
		"cx": 0.0, "cy": 0.0, "cz": 0.0,
		"hp": 0.0,
		"ammo": 0, "reserve": 0, "ads": 0, "shots": 0,
		"spread": 0.0, "bloom": 0.0, "recoil": 0.0,
		"wpn": "",
	}
	if _player != null:
		var p := _player.global_position
		s["px"] = p.x
		s["py"] = p.y
		s["pz"] = p.z
		s["yaw"] = _player.get_facing_yaw()
		s["speed"] = _player.get_speed()
		s["hp"] = _player.health_ratio()
		var ap := _player.get_aim_point()
		s["ax"] = ap.x
		s["az"] = ap.z
	if _cam != null:
		var c := _cam.global_position
		s["cx"] = c.x
		s["cy"] = c.y
		s["cz"] = c.z
	if _weapon != null:
		s["ammo"] = _weapon.get_ammo()
		s["reserve"] = _weapon.get_reserve()
		s["ads"] = 1 if _weapon.is_ads() else 0
		s["shots"] = _weapon.get_shot_count()
		s["spread"] = _weapon.get_spread_degrees()
		s["bloom"] = _weapon.get_bloom_degrees()
		s["recoil"] = _weapon.get_recoil_drift_degrees()
		s["wpn"] = _weapon.get_weapon_name()
	return s


func _line(s: Dictionary) -> String:
	var parts := PackedStringArray()
	var keys := s.keys()
	keys.sort()
	for k in keys:
		var v: Variant = s[k]
		if typeof(v) == TYPE_FLOAT:
			parts.append("%s=%.5f" % [str(k), float(v)])
		elif typeof(v) == TYPE_INT:
			parts.append("%s=%d" % [str(k), int(v)])
		else:
			parts.append("%s=%s" % [str(k), str(v)])
	return "|".join(parts)


func _sha256(text: String) -> String:
	var c := HashingContext.new()
	c.start(HashingContext.HASH_SHA256)
	c.update(text.to_utf8_buffer())
	return (c.finish() as PackedByteArray).hex_encode()


func _record_frame(rec: int) -> void:
	var s := _snapshot()
	var line := _line(s)
	var dg := _sha256(line).substr(0, 32)
	_frames_csv.append("%d,%s" % [rec, dg])
	if _trace_csv.size() < 4096:
		_trace_csv.append(line)
	if _run_ctx == null:
		_run_ctx = HashingContext.new()
		_run_ctx.start(HashingContext.HASH_SHA256)
	_run_ctx.update(("%s\n" % dg).to_utf8_buffer())


func _capture_png(rec: int) -> void:
	var img := get_viewport().get_texture().get_image()
	if img == null:
		return
	DirAccess.make_dir_recursive_absolute(_out_dir.path_join("frames"))
	img.save_png(_out_dir.path_join("frames/f%05d.png" % rec))


func _finish() -> void:
	var run_hash := ""
	if _run_ctx != null:
		run_hash = (_run_ctx.finish() as PackedByteArray).hex_encode()
	DirAccess.make_dir_recursive_absolute(_out_dir)
	_write_csv("frames.csv", "frame,digest\n" + "\n".join(_frames_csv) + "\n")
	_write_csv("trace.csv", "\n".join(_trace_csv) + "\n")
	var meta := {
		"clip": str(_script.get("clip", "?")),
		"schema": "ref.input/1",
		"seed": int(_script.get("seed", 0)),
		"fps": int(_script.get("fps", DEFAULT_FPS)),
		"frames": _recorded,
		"warmup": _warmup,
		"run_hash": run_hash,
		"first_digest": _frames_csv[0].split(",")[1] if _frames_csv.size() > 0 else "",
		"last_digest": _frames_csv[-1].split(",")[1] if _frames_csv.size() > 0 else "",
		"godot": Engine.get_version_info().get("string", ""),
		"physics_engine": ProjectSettings.get_setting("physics/3d/physics_engine", ""),
	}
	var f := FileAccess.open(_out_dir.path_join("run.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify(meta, "  "))
	f.close()
	print("[replay] frames=%d run_hash=%s out=%s" % [_recorded, run_hash.substr(0, 16), _out_dir])
	get_tree().quit(0)


func _write_csv(name: String, text: String) -> void:
	var f := FileAccess.open(_out_dir.path_join(name), FileAccess.WRITE)
	if f == null:
		printerr("[replay] 写盘失败: %s" % name)
		return
	f.store_string(text)
	f.close()
