class_name SettingsStore
extends Node
## 全局设置（U-12）：画质 / 音量 / 键位 / 辅助项的唯一存储与应用入口。
##
## ConfigFile 存 `user://settings.cfg`；节点挂在 group "settings" 下，
## 场景里谁都能 `SettingsStore.of(tree)` 拿到同一份。工具场景没有这个节点时
## 静态默认值兜底（辅助项默认开），读取方永远不会被阻塞。

const CFG_PATH := "user://settings.cfg"
const GROUP := "settings"
## 键位配置格式版本。v1 里改枪台开发探针曾把 F9 直接写进玩家键位配置，
## 导致工程默认的 B 被顶掉、按 B 静默无反应；v2 起探针改用独立 cfg_path，
## 并在首次加载旧配置时清掉这条遗留重绑。玩家之后主动重绑会写入 schema=2，
## 不会被再次清理。
const KEYBIND_SCHEMA := 2
## 测试场景可以指到临时文件，避免改写玩家真实设置。
static var cfg_path := CFG_PATH

static var fullscreen := false
static var vsync := true
static var vol_master := 0.8
static var vol_music := 0.8
static var vol_sfx := 0.8
## ENG 画质档位：low / medium / high / ultra（EngRuntime 负责实际应用）
static var quality_tier := "high"
## BUG.65：画面亮度 / 伽马。只作用于 3D 世界层，HUD 保持原色。
static var brightness := 1.05
static var gamma := 1.10
## 辅助项：屏幕震动 / 伤害数字开关（U-12）
static var screen_shake := true
static var damage_numbers := true
## 新手引导总开关（TU-22）：关掉后不再弹（重放进设置面板）。
static var tutorial_on := true
## 重绑过的键位：action -> physical_keycode。启动时覆盖回 InputMap。
static var keybinds := {}
static var _loaded := false

## 工具场景可自行管理窗口，同时沿用已保存的键位和音量。
var apply_saved_window_mode := true


func _ready() -> void:
	add_to_group(GROUP)
	ensure()
	apply(apply_saved_window_mode)


## 场景里那个设置节点；没有就退回静态默认（工具脚本常没有节点）。
static func of(tree: SceneTree) -> SettingsStore:
	if tree == null:
		return null
	for n in tree.get_nodes_in_group(GROUP):
		var s := n as SettingsStore
		if s != null:
			return s
	return null


static func ensure() -> void:
	if _loaded:
		return
	_loaded = true
	var cf := ConfigFile.new()
	if cf.load(cfg_path) != OK:
		return
	fullscreen = bool(cf.get_value("video", "fullscreen", fullscreen))
	vsync = bool(cf.get_value("video", "vsync", vsync))
	vol_master = float(cf.get_value("audio", "master", vol_master))
	vol_music = float(cf.get_value("audio", "music", vol_music))
	vol_sfx = float(cf.get_value("audio", "sfx", vol_sfx))
	quality_tier = str(cf.get_value("video", "quality_tier", quality_tier))
	brightness = clampf(float(cf.get_value("video", "brightness", brightness)), 0.75, 1.4)
	gamma = clampf(float(cf.get_value("video", "gamma", gamma)), 0.8, 1.4)
	screen_shake = bool(cf.get_value("assist", "screen_shake", screen_shake))
	damage_numbers = bool(cf.get_value("assist", "damage_numbers", damage_numbers))
	tutorial_on = bool(cf.get_value("assist", "tutorial_on", tutorial_on))
	var kb := cf.get_value("keys", "binds", {}) as Dictionary
	if kb != null:
		keybinds = kb
		# 一次性迁移：旧探针把 gunsmith 写成 F9 并落进了玩家配置。
		# 只在无 schema 标记的旧配置下清理，且只清 F9 这一个已知污染值。
		if int(cf.get_value("keys", "schema", 1)) < KEYBIND_SCHEMA \
				and int(keybinds.get("gunsmith", 0)) == KEY_F9:
			keybinds.erase("gunsmith")
			print("[settings] 清理历史探针写入的 gunsmith=F9 重绑，恢复工程默认 B")


static func save_cfg() -> void:
	var cf := ConfigFile.new()
	cf.set_value("video", "fullscreen", fullscreen)
	cf.set_value("video", "vsync", vsync)
	cf.set_value("audio", "master", vol_master)
	cf.set_value("audio", "music", vol_music)
	cf.set_value("audio", "sfx", vol_sfx)
	cf.set_value("video", "quality_tier", quality_tier)
	cf.set_value("video", "brightness", brightness)
	cf.set_value("video", "gamma", gamma)
	cf.set_value("assist", "screen_shake", screen_shake)
	cf.set_value("assist", "damage_numbers", damage_numbers)
	cf.set_value("assist", "tutorial_on", tutorial_on)
	cf.set_value("keys", "binds", keybinds)
	cf.set_value("keys", "schema", KEYBIND_SCHEMA)
	cf.save(cfg_path)


## 从当前 cfg_path 重新读一遍（设置持久化自检用；正常启动只读一次）。
static func reload_from_disk() -> void:
	_loaded = false
	ensure()
	apply()


## 把当前设置应用到引擎（窗口 / 垂直同步 / 音量总线 / 键位）。
static func apply(use_saved_window_mode := true) -> void:
	if use_saved_window_mode:
		var mode := DisplayServer.WINDOW_MODE_FULLSCREEN if fullscreen \
			else DisplayServer.WINDOW_MODE_WINDOWED
		DisplayServer.window_set_mode(mode)
	DisplayServer.window_set_vsync_mode(
		DisplayServer.VSYNC_ENABLED if vsync else DisplayServer.VSYNC_DISABLED)
	_set_bus("Master", vol_master)
	_set_bus("Music", vol_music)
	_set_bus("SFX", vol_sfx)
	for a in keybinds.keys():
		var act := str(a)
		if not InputMap.has_action(act):
			continue
		_strip_keys(act)
		var ev := InputEventKey.new()
		ev.physical_keycode = int(keybinds[a])
		InputMap.action_add_event(act, ev)


static func _set_bus(bus_name: String, v: float) -> void:
	var i := AudioServer.get_bus_index(bus_name)
	if i < 0:
		return
	AudioServer.set_bus_mute(i, v <= 0.001)
	AudioServer.set_bus_volume_db(i, linear_to_db(maxf(v, 0.0001)))


## 只摘掉键盘绑定，鼠标 / 手柄绑定原样保留（换弹 R 这类才可安全重绑）。
static func _strip_keys(action: String) -> void:
	for ev in InputMap.action_get_events(action):
		if ev is InputEventKey:
			InputMap.action_erase_event(action, ev)


## 键位重绑入口：把 action 的键盘事件换成 ev 这一个，落盘。
static func rebind(action: String, ev: InputEventKey) -> void:
	if not InputMap.has_action(action):
		return
	_strip_keys(action)
	var nk := InputEventKey.new()
	nk.physical_keycode = ev.physical_keycode if ev.physical_keycode != 0 \
		else ev.keycode
	InputMap.action_add_event(action, nk)
	keybinds[action] = nk.physical_keycode
	save_cfg()


## UI 面板按 key 读写静态字段的桥（GDScript 类不能直接 .get() 静态成员）
static func get_value(k: String) -> Variant:
	match k:
		"fullscreen":
			return fullscreen
		"vsync":
			return vsync
		"vol_master":
			return vol_master
		"vol_music":
			return vol_music
		"vol_sfx":
			return vol_sfx
		"quality_tier":
			return quality_tier
		"brightness":
			return brightness
		"gamma":
			return gamma
		"screen_shake":
			return screen_shake
		"damage_numbers":
			return damage_numbers
		"tutorial_on":
			return tutorial_on
	return null


static func set_value(k: String, v: Variant) -> void:
	match k:
		"fullscreen":
			fullscreen = bool(v)
		"vsync":
			vsync = bool(v)
		"vol_master":
			vol_master = float(v)
		"vol_music":
			vol_music = float(v)
		"vol_sfx":
			vol_sfx = float(v)
		"quality_tier":
			quality_tier = str(v)
		"brightness":
			brightness = clampf(float(v), 0.75, 1.4)
		"gamma":
			gamma = clampf(float(v), 0.8, 1.4)
		"screen_shake":
			screen_shake = bool(v)
		"damage_numbers":
			damage_numbers = bool(v)
		"tutorial_on":
			tutorial_on = bool(v)
