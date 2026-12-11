class_name TutorialManager
extends Node
## TUT.1 教学总控（TU-01）：读 `data/tutorial/steps.tres`，按表推进；
## TUT.4 首局剧本（TU-04）的编排就是这张表的顺序与节奏。
## 进度写 `user://tutorial.cfg`（TU-22），中途死亡不清档（TU-04）。
##
## done.kind 一览（与 steps.tres 对应，新增判定在这里加分支 + 表里填 kind）：
##   continue      按"继续"按钮
##   move_dist     累计步行 n 米        sprint_time  累计冲刺 n 秒
##   dash          翻滚 n 次            bullet_hit   子弹命中 n 次
##   ads_time      累计开镜 n 秒        reload       换弹 1 次
##   weapon_switch 切枪 1 次            fire_mode    切射击模式 1 次
##   search        搜刮容器 n 次        panel_open   打开面板 id
##   equip         穿上 1 件装备        consumable   用掉 1 件消耗品
##   zone          进入分区 id          kill         击杀 n 个非玩家单位
##   weather_seen  见过 n 种天气        riding       驾驶累计 n 秒
##   refuel        加油 1 次            logi_deposit 公共库存入 n 次
##   shop_buy      商店购买 n 次        quest        接取任务 1 次

const GROUP := "tutorial"
const TABLE_PATH := "res://games/duckov/data/tutorial/steps.tres"
## 消耗品判定按类前缀：med*（医疗）、food、drink。
const CONSUME_PREFIX := "med"
const CONSUME_KINDS := ["food", "drink"]

signal changed

var table: TutorialSteps = null
var _player: Player = null
var _done: Dictionary = {}
var _active := -1
var _running := false
var _paused_death := false
var _ui: TutorialUi = null
var _help: TutorialHelp = null

## 当前步骤的过程量：move/sprint/ads/ride 秒米数，dash/hits/kills/... 计数。
var _prog: Dictionary = {}
var _pos_prev := Vector3.ZERO
var _dodge_was := false
var _weapon: Weapon = null
var _mag_last := -1
var _reserve_last := -1
var _fmode_last := -1
var _equip_last := -1
var _cat_last: Dictionary = {}
var _fuel_last := -1.0
var _weather_seen: Dictionary = {}
var _services: Dictionary = {}
var _service_clock := 0.0
## P 手册暂停只由本节点改；关闭时恢复打开前的暂停状态，避免误解除别的暂停。
var _manual_tree_paused := false
var _manual_prev_paused := false


func _ready() -> void:
	add_to_group(GROUP)
	# 单机打开 P 手册会暂停 SceneTree；本节点必须继续收键才能用 P/F1/Esc 关闭。
	process_mode = Node.PROCESS_MODE_ALWAYS


## mode：force=true 无视首运行检测 / 设置开关，直接从头走（测试 / GM 重放）。
func setup(player: Player, force := false) -> void:
	_player = player
	TutorialText.ensure()
	table = load(TABLE_PATH) as TutorialSteps
	if table == null or table.count() == 0:
		push_error("[tutorial] 步骤表加载失败：%s" % TABLE_PATH)
		return
	_ui = TutorialUi.new()
	add_child(_ui)
	_ui.continue_pressed.connect(continue_step)
	_ui.skip_pressed.connect(skip_current)
	_help = TutorialHelp.new()
	add_child(_help)
	_help.replay_requested.connect(replay_phase)
	_help.opened.connect(_on_help_opened)
	_help.closed.connect(_on_help_closed)
	_load_progress()
	TutorialBus.listen(_on_bus)
	## `--tut`：截图 / 演示用强制启动（capture 场景没法点按钮）。
	var force_arg := OS.get_cmdline_user_args().has("--tut")
	if force or force_arg:
		_done.clear()
		_running = true
		_enter(0)
		return
	if not SettingsStore.tutorial_on:
		return
	if TutorialSave.detect_first_run():
		_running = true
		_enter(_next_incomplete(0))
	elif not FileAccess.file_exists(TutorialSave.CFG_PATH):
		# 老档升级（有 settings.cfg、没有教学档）：静默标记已看过，不误弹。
		TutorialSave.mark_seen()
	elif not TutorialSave.is_seen():
		if _done.size() >= table.count():
			TutorialSave.mark_seen()
		else:
			_running = true
			_enter(_next_incomplete(0))


func _exit_tree() -> void:
	TutorialBus.ignore(_on_bus)


func _load_progress() -> void:
	_done.clear()
	for id in TutorialSave.load_completed():
		_done[id] = true


## 从 from 开始第一个未完成的步骤；没有返回 -1。
func _next_incomplete(from: int) -> int:
	for i in range(maxi(from, 0), table.count()):
		if not _done.has(str(table.at(i).get("id", ""))):
			return i
	return -1


func _enter(i: int) -> void:
	_active = i
	if i < 0 or i >= table.count():
		_finish()
		return
	var s := table.at(i)
	_prog = {
		"move": 0.0, "sprint": 0.0, "ads": 0.0, "ride": 0.0,
		"dash": 0, "hits": 0, "kills": 0, "search": 0, "shop": 0,
		"consumable": 0, "logi": 0, "weather": 0, "reload": 0,
		"switch": 0, "fmode": 0, "equip": 0, "quest": 0,
	}
	_dodge_was = false
	_mag_last = -1
	_reserve_last = -1
	_fmode_last = -1
	_fuel_last = -1.0
	if _player != null and is_instance_valid(_player):
		_pos_prev = _player.global_position
		_equip_last = _equip_count()
		_cat_last = _category_counts()
	changed.emit()
	_refresh_ui()


func _finish() -> void:
	_running = false
	TutorialSave.mark_seen()
	if _ui != null:
		_ui.hide_all()
	changed.emit()


func is_running() -> bool:
	return _running


func active_id() -> String:
	if _active < 0 or _active >= table.count():
		return ""
	return str(table.at(_active).get("id", ""))


# ---------------------------------------------------------------- 玩家输入侧

func continue_step() -> void:
	if not _running:
		return
	if _paused_death:
		_paused_death = false
		_refresh_ui()
		return
	if _active < 0 or _active >= table.count():
		return
	var s := table.at(_active)
	if str(s.get("done", {}).get("kind", "")) == "continue":
		_complete()


func skip_current() -> void:
	if not _running or _paused_death:
		return
	if _active < 0 or _active >= table.count():
		return
	if bool(table.at(_active).get("skippable", true)):
		_complete()


## GM 强制步骤入口（TU-23）：把进度指针拨到指定步骤，不影响既有完成记录。
func force_step(id: String) -> void:
	var i := table.index_of(id) if table != null else -1
	if i < 0:
		return
	_running = true
	_paused_death = false
	_enter(i)


## 手册页"重看教学"：从该页对应阶段的第一个未完成（或第一个）步骤进入。
func replay_phase(phase: String) -> void:
	if table == null:
		return
	var i := table.first_of_phase(phase)
	if i < 0:
		return
	_running = true
	_paused_death = false
	_enter(_next_incomplete(i) if _done.has(str(table.at(i).get("id", ""))) else i)


## 重放（TU-22）：清进度重走。
func reset_all() -> void:
	_done.clear()
	TutorialSave.reset()
	_running = true
	_paused_death = false
	_enter(0)


## GM 强制触发（TU-02 验收：每类触发器可从 GM 面板强制来一遍）。
func force_event(kind: String, data: Dictionary = {}) -> void:
	_on_bus(kind, data)


# ---------------------------------------------------------------- 完成判定

func _complete() -> void:
	if _active < 0 or _active >= table.count():
		return
	var id := str(table.at(_active).get("id", ""))
	_done[id] = true
	var arr: Array = []
	for k in _done.keys():
		arr.append(k)
	TutorialSave.save_completed(arr)
	var nxt := _next_incomplete(_active + 1)
	if nxt < 0:
		_finish()
	else:
		_enter(nxt)


func _maybe_done(kind: String, count_key: String, need: float) -> void:
	var got := float(_prog.get(count_key, 0.0))
	if got >= maxf(need, 1.0):
		_complete()


# ---------------------------------------------------------------- 事件入口

func _on_bus(kind: String, data: Dictionary) -> void:
	if not _running or _active < 0:
		return
	var s := table.at(_active)
	match kind:
		"bullet_hit":
			if data.get("target") is Player:
				return
			_prog["hits"] = int(_prog.get("hits", 0)) + 1
			if str(s.get("done", {}).get("kind", "")) == "bullet_hit":
				_maybe_done(kind, "hits", float(s.get("done", {}).get("n", 1)))
		"unit_died":
			if data.get("node") is Player:
				return
			_prog["kills"] = int(_prog.get("kills", 0)) + 1
			if str(s.get("done", {}).get("kind", "")) == "kill":
				_maybe_done(kind, "kills", float(s.get("done", {}).get("n", 1)))
		"search":
			_prog["search"] = int(_prog.get("search", 0)) + 1
			if str(s.get("done", {}).get("kind", "")) == "search":
				_maybe_done(kind, "search", float(s.get("done", {}).get("n", 1)))
		"shop_buy":
			_prog["shop"] = int(_prog.get("shop", 0)) + 1
			if str(s.get("done", {}).get("kind", "")) == "shop_buy":
				_maybe_done(kind, "shop", float(s.get("done", {}).get("n", 1)))
		"core_deliver":
			if active_id() == "tut_core":
				_complete()


func _on_ammo_changed(mag: int, reserve: int) -> void:
	if not _running or _active < 0:
		return
	if _mag_last >= 0 and mag > _mag_last and reserve < _reserve_last:
		_prog["reload"] = int(_prog.get("reload", 0)) + 1
		var s := table.at(_active)
		if str(s.get("done", {}).get("kind", "")) == "reload":
			_complete()
	_mag_last = mag
	_reserve_last = reserve


func _on_weapon_changed(_build: GunBuild) -> void:
	if not _running or _active < 0:
		return
	_prog["switch"] = int(_prog.get("switch", 0)) + 1
	var s := table.at(_active)
	if str(s.get("done", {}).get("kind", "")) == "weapon_switch":
		_complete()


func _on_quest_changed(id: int, state: int) -> void:
	if not _running or _active < 0:
		return
	if state == QuestDefs.State.ACTIVE or state == QuestDefs.State.COMPLETED:
		_prog["quest"] = int(_prog.get("quest", 0)) + 1
		var s := table.at(_active)
		if str(s.get("done", {}).get("kind", "")) == "quest":
			_complete()


func _on_log_added(e: Dictionary) -> void:
	if not _running or _active < 0:
		return
	if str(e.get("act", "")) != "存":
		return
	_prog["logi"] = int(_prog.get("logi", 0)) + 1
	var s := table.at(_active)
	if str(s.get("done", {}).get("kind", "")) == "logi_deposit":
		_maybe_done("logi_deposit", "logi", float(s.get("done", {}).get("n", 1)))


func _on_weather_changed(key: String) -> void:
	_weather_seen[key] = true
	if not _running or _active < 0:
		return
	_prog["weather"] = _weather_seen.size()
	var s := table.at(_active)
	if str(s.get("done", {}).get("kind", "")) == "weather_seen":
		_maybe_done("weather_seen", "weather", float(s.get("done", {}).get("n", 2)))


func _on_raid_resolved(_winner: String, _stats: Dictionary) -> void:
	_close_manual()
	_on_bus("core_deliver", {})


func _on_player_died(_info: DamageInfo) -> void:
	_close_manual()
	if not _running:
		return
	_paused_death = true
	_refresh_ui()


func _on_inventory_changed() -> void:
	if not _running or _active < 0:
		return
	var s := table.at(_active)
	var kind := str(s.get("done", {}).get("kind", ""))
	if kind == "consumable":
		var now := _category_counts()
		for c in _cat_last.keys():
			if float(now.get(c, 0.0)) < float(_cat_last[c]):
				_prog["consumable"] = int(_prog.get("consumable", 0)) + 1
				_maybe_done(kind, "consumable", float(s.get("done", {}).get("n", 1)))
				break
		_cat_last = now


# ---------------------------------------------------------------- 服务挂钩

func _bind_services() -> void:
	_service_clock = 99.0


func _tick_services(delta: float) -> void:
	_service_clock += delta
	if _service_clock < 1.0:
		return
	_service_clock = 0.0
	# 武器（换弹 / 切枪 / 射击模式）
	if _player != null and is_instance_valid(_player):
		var w := _player.get_weapon()
		if w != null and w != _weapon:
			_weapon = w
			if not w.ammo_changed.is_connected(_on_ammo_changed):
				w.ammo_changed.connect(_on_ammo_changed)
			if not w.weapon_changed.is_connected(_on_weapon_changed):
				w.weapon_changed.connect(_on_weapon_changed)
	# 生命（死亡暂停；受击由 bullet_hit/health 信号覆盖）
	if _player != null and is_instance_valid(_player):
		var at := _player.get_attributes()
		if at != null and at.health != null \
				and not at.health.died.is_connected(_on_player_died):
			at.health.died.connect(_on_player_died)
	# 场景服务（找不到下一秒再试，纯客户端 / 工具场景没有也不报错）
	for kv in [["QuestService", _on_quest_changed], ["LogiService", _on_log_added],
			["RaidService", _on_raid_resolved]]:
		var svc := _find_service(str(kv[0]))
		if svc != null and _services.get(kv[0]) != svc:
			_services[kv[0]] = svc
			match kv[0]:
				"QuestService":
					(svc as QuestService).quest_changed.connect(_on_quest_changed)
				"LogiService":
					(svc as LogiService).log_added.connect(_on_log_added)
				"RaidService":
					(svc as RaidService).raid_resolved.connect(_on_raid_resolved)
	var ws := _find_service("WeatherService")
	if ws != null and _services.get("WeatherService") != ws:
		_services["WeatherService"] = ws
		(ws as WeatherService).weather_changed.connect(_on_weather_changed)


func _find_service(klass: String) -> Node:
	var root := get_tree().root if get_tree() != null else null
	if root == null:
		return null
	var found := root.find_children("*", klass, true, false)
	return found[0] as Node if found.size() > 0 else null


# ---------------------------------------------------------------- 帧轮询

func _physics_process(delta: float) -> void:
	if _help != null and _help.is_open:
		# 联机不暂停，但手册开着时教学进度也停住；单机则由 SceneTree 暂停。
		if _player != null and is_instance_valid(_player) \
				and (_player.is_dead() or _player.is_downed()):
			_close_manual()
		return
	if not _running:
		return
	_tick_services(delta)
	if _paused_death:
		if _player != null and is_instance_valid(_player) \
				and not _player.is_dead():
			_paused_death = false
			_refresh_ui()
		return
	if _active < 0 or _active >= table.count():
		return
	if _player == null or not is_instance_valid(_player):
		_update_target_ui()
		return
	var s := table.at(_active)
	var kind := str(s.get("done", {}).get("kind", ""))
	# 计时 / 计距类
	if kind == "move_dist":
		var dv := _player.global_position - _pos_prev
		dv.y = 0.0
		if dv.length() < 3.0:
			_prog["move"] = float(_prog.get("move", 0.0)) + dv.length()
		if _prog["move"] >= float(s.get("done", {}).get("n", 8.0)):
			_complete()
			return
	elif kind == "sprint_time" and _player.is_running():
		_prog["sprint"] = float(_prog.get("sprint", 0.0)) + delta
		if _prog["sprint"] >= float(s.get("done", {}).get("n", 1.5)):
			_complete()
			return
	elif kind == "ads_time" and _player.is_aiming():
		_prog["ads"] = float(_prog.get("ads", 0.0)) + delta
		if _prog["ads"] >= float(s.get("done", {}).get("n", 1.0)):
			_complete()
			return
	elif kind == "riding":
		if _player.is_riding():
			_prog["ride"] = float(_prog.get("ride", 0.0)) + delta
			if _prog["ride"] >= float(s.get("done", {}).get("n", 3.0)):
				_complete()
				return
	# 翻滚（任何步骤下都数，供后续步骤直接完成）
	var dodging := _player.is_dodging()
	if dodging and not _dodge_was:
		_prog["dash"] = int(_prog.get("dash", 0)) + 1
		if kind == "dash" and int(_prog["dash"]) >= int(s.get("done", {}).get("n", 1)):
			_complete()
			return
	_dodge_was = dodging
	# 射击模式切换（weapon 私有字段读一下，切枪时 weapon 对象会换）
	if _weapon != null and is_instance_valid(_weapon):
		var fm := int(_weapon._fire_mode)
		if _fmode_last >= 0 and fm != _fmode_last:
			_prog["fmode"] = int(_prog.get("fmode", 0)) + 1
			if kind == "fire_mode":
				_complete()
				return
		_fmode_last = fm
	# 加油
	var v := _player.get_vehicle()
	if v != null and is_instance_valid(v):
		if _fuel_last >= 0.0 and v.fuel > _fuel_last + 0.5:
			_prog["equip"] = int(_prog.get("equip", 0))
			if kind == "refuel":
				_complete()
				return
		_fuel_last = v.fuel
	# 面板打开
	if kind == "panel_open":
		if _panel_open(str(s.get("done", {}).get("id", ""))):
			_complete()
			return
	# 分区
	if kind == "zone":
		var z := ZoneMap.zone_at(_player.global_position)
		var want := str(s.get("done", {}).get("id", ""))
		if str(z.get("id", "")).find(want) >= 0:
			_complete()
			return
	# 装备数（穿上 = 数量增加）
	if kind == "equip":
		var n := _equip_count()
		if _equip_last >= 0 and n > _equip_last:
			_complete()
			return
		_equip_last = n
	_pos_prev = _player.global_position
	_update_target_ui()


func _equip_count() -> int:
	if _player == null or not is_instance_valid(_player):
		return -1
	var inv := _player.get_inventory()
	if inv == null or inv.equipment == null:
		return -1
	return inv.equipment.equipped_list().size()


func _category_counts() -> Dictionary:
	var out: Dictionary = {}
	if _player == null or not is_instance_valid(_player):
		return out
	var inv := _player.get_inventory()
	if inv == null or inv.backpack == null:
		return out
	for i in inv.backpack.cells.size():
		var st := inv.backpack.get_stack(i)
		if st == null or st.data == null:
			continue
		var c := str(st.data.category)
		var hit := c.begins_with(CONSUME_PREFIX) or c in CONSUME_KINDS
		if hit:
			out[c] = float(out.get(c, 0.0)) + float(st.count)
	return out


func _panel_open(id: String) -> bool:
	match id:
		"inventory":
			return InventoryPanel.is_open
		"map":
			return MapHud.is_open
		"gunsmith":
			return GunsmithPanel.is_open
		"logi":
			return LogiPanel.is_open
		"trader":
			return TraderPanel.is_open
		"economy":
			return EconomyPanel.is_open
		"raid":
			return RaidPanel.is_open
	return false


# ---------------------------------------------------------------- 帮助 / UI

func _unhandled_key_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var k := event as InputEventKey
		if not k.pressed or k.echo:
			return
		var manual_key := k.keycode == KEY_P or k.keycode == KEY_F1
		if InputMap.has_action("manual") and event.is_action_pressed("manual"):
			manual_key = true
		if _help != null and _help.is_open:
			if manual_key or k.keycode == KEY_ESCAPE:
				_close_manual()
				get_viewport().set_input_as_handled()
			return
		if manual_key and _help != null and not UiGuard.mouse_taken():
			_open_manual()
			get_viewport().set_input_as_handled()


func _open_manual() -> void:
	if _help == null:
		return
	_manual_prev_paused = get_tree().paused
	var pause_world := _is_offline()
	_help.open("", pause_world)
	_manual_tree_paused = pause_world
	if pause_world:
		get_tree().paused = true


func _close_manual() -> void:
	if _help == null or not _help.is_open:
		return
	_help.close_manual()


func _on_help_opened() -> void:
	if _player != null and is_instance_valid(_player) and _player.has_method("set_manual_lock"):
		_player.set_manual_lock(true)
	_refresh_ui()


func _on_help_closed() -> void:
	# 面板自己的「关闭 / 重看本页」按钮也走 close_manual()，不经过
	# `_close_manual()`；暂停状态必须在这里统一恢复，否则单机关掉手册后
	# SceneTree 还停着，角色不动、E 也永远等不到输入。
	if _manual_tree_paused and is_inside_tree():
		get_tree().paused = _manual_prev_paused
		_manual_tree_paused = false
	if _player != null and is_instance_valid(_player) and _player.has_method("set_manual_lock"):
		_player.set_manual_lock(false)
	_refresh_ui()


## 单机 = NetSession 不在或处于 OFFLINE；主机/加入都按联机处理，不能暂停世界。
func _is_offline() -> bool:
	var sess := get_node_or_null("/root/NetSession")
	return sess == null or int(sess.get("state")) == 0


func _refresh_ui() -> void:
	if _ui == null:
		return
	if _help != null and _help.is_open:
		_ui.hide_all()
		return
	if not _running or _active < 0 or _active >= table.count():
		_ui.hide_all()
		return
	var s := table.at(_active)
	var need_continue := str(s.get("done", {}).get("kind", "")) == "continue"
	_ui.show_step(s, _active, table.count(), need_continue, _paused_death)
	_update_target_ui()


func _update_target_ui() -> void:
	if _ui == null or _active < 0 or _active >= table.count():
		return
	var s := table.at(_active)
	var t := str(s.get("target", "none"))
	var vp := get_viewport()
	if vp == null:
		return
	var vs := vp.get_visible_rect().size
	var center := vs * 0.5
	if t == "none" or t == "":
		_ui.set_target(Rect2(), false, Vector2.ZERO, Vector2.ZERO)
		return
	var world_pos := Vector3.ZERO
	var have_world := false
	if t == "player" and _player != null and is_instance_valid(_player):
		world_pos = _player.global_position + Vector3(0.0, 0.9, 0.0)
		have_world = true
	elif t == "crosshair":
		_ui.set_target(Rect2(center - Vector2(26, 26), Vector2(52, 52)), true,
			Vector2.ZERO, Vector2.ZERO)
		return
	elif t.begins_with("zone:"):
		var z := ZoneMap.zone_of(t.substr(5))
		if not z.is_empty():
			var zc := z.get("center", Vector2.ZERO) as Vector2
			world_pos = Vector3(zc.x, 1.0, zc.y)
			have_world = true
	if have_world:
		var cam := vp.get_camera_3d()
		if cam != null:
			if cam.is_position_behind(world_pos):
				_ui.set_target(Rect2(), false, _clamp_arrow(center, world_pos, cam, vs),
					_arrow_dir(world_pos, cam))
				return
			var sp := cam.unproject_position(world_pos)
			var r := Rect2(sp - Vector2(60, 60), Vector2(120, 120))
			var inside := sp.x > 20.0 and sp.y > 20.0 \
				and sp.x < vs.x - 20.0 and sp.y < vs.y - 20.0
			if inside:
				_ui.set_target(r, true, Vector2.ZERO, Vector2.ZERO)
			else:
				_ui.set_target(Rect2(), false, _clamp_arrow(center, world_pos, cam, vs),
					_arrow_dir(world_pos, cam))
			return
	# 面板 / 其他：屏幕中央大框
	_ui.set_target(Rect2(center - vs * 0.3, vs * 0.6), true, Vector2.ZERO, Vector2.ZERO)


func _arrow_dir(world_pos: Vector3, cam: Camera3D) -> Vector2:
	var flat := Vector2(world_pos.x, world_pos.z) - Vector2(
		cam.global_position.x, cam.global_position.z)
	# 相机不转头（top-down 固定朝 -Z 看），世界 +Z 在屏幕上是 +Y
	return Vector2(flat.x, flat.y).normalized() if flat.length() > 0.01 \
		else Vector2.DOWN


func _clamp_arrow(center: Vector2, world_pos: Vector3, cam: Camera3D,
		vs: Vector2) -> Vector2:
	var sp := Vector2.ZERO
	if not cam.is_position_behind(world_pos):
		sp = cam.unproject_position(world_pos)
	var margin := 46.0
	sp.x = clampf(sp.x, margin, vs.x - margin)
	sp.y = clampf(sp.y, margin, vs.y - margin)
	return sp
