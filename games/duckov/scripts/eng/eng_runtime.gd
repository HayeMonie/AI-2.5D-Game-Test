extends Node
## ENG 运行时统一入口：画质、成就、Mod、崩溃会话与验收浮层。

const QUALITY_SCRIPT := preload("res://games/duckov/scripts/eng/quality_manager.gd")
const ACHIEVEMENT_SCRIPT := preload("res://games/duckov/scripts/eng/achievement_service.gd")
const MOD_SCRIPT := preload("res://games/duckov/scripts/eng/mod_loader.gd")
const CRASH_SCRIPT := preload("res://games/duckov/scripts/eng/crash_journal.gd")
const OVERLAY_SCRIPT := preload("res://games/duckov/scripts/eng/eng_overlay.gd")
const TOAST_SCRIPT := preload("res://games/duckov/scripts/eng/achievement_toast.gd")
const SETTINGS_SCRIPT := preload("res://games/duckov/scripts/settings.gd")

var quality = null
var achievements = null
var mods = null
var crash = null
var toast = null
var overlay = null

var _main: Node = null
var _boot_usec := 0
var _marks: Dictionary = {}
var _showcase := false
var _probe := false


func _ready() -> void:
	_boot_usec = Time.get_ticks_usec()
	add_to_group("eng_runtime")
	SETTINGS_SCRIPT.ensure()
	quality = QUALITY_SCRIPT.new()
	quality.name = "Quality"
	add_child(quality)
	achievements = ACHIEVEMENT_SCRIPT.new()
	achievements.name = "Achievements"
	add_child(achievements)
	mods = MOD_SCRIPT.new()
	mods.name = "Mods"
	add_child(mods)
	crash = CRASH_SCRIPT.new()
	crash.name = "Crash"
	add_child(crash)
	toast = TOAST_SCRIPT.new()
	toast.name = "AchievementToast"
	add_child(toast)
	achievements.unlocked.connect(_on_unlocked)

	var tier := SETTINGS_SCRIPT.quality_tier
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--quality="):
			tier = arg.trim_prefix("--quality=")
		elif arg == "--eng-showcase":
			_showcase = true
		elif arg == "--eng-probe":
			_probe = true
	quality.apply(tier)
	mods.load_enabled()
	get_tree().node_added.connect(_on_node_added)
	for n in get_tree().root.find_children("*", "", true, false):
		_on_node_added(n)
	crash.update_context({
		"quality": quality.current_tier,
		"mods": _mod_names(),
		"version": _version(),
	})
	if OS.get_cmdline_user_args().has("--eng-crash-test"):
		await get_tree().create_timer(0.5).timeout
		get_tree().quit(42)


func bind_main(main: Node3D) -> void:
	_main = main
	quality.bind_world(main)
	mark_load("main_ready")
	if _showcase or _probe:
		overlay = OVERLAY_SCRIPT.new()
		overlay.name = "EngOverlay"
		add_child(overlay)
	if _showcase:
		await get_tree().create_timer(1.0).timeout
		if achievements != null and not achievements.has("first_blood"):
			achievements.unlock("first_blood")


func mark_load(mark: String) -> void:
	if _marks.has(mark):
		return
	var ms := float(Time.get_ticks_usec() - _boot_usec) / 1000.0
	_marks[mark] = ms
	print("[eng-load] %s=%.1fms" % [mark, ms])
	if crash != null:
		crash.update_context({"load_ms": _marks.duplicate(true)})


func set_quality(tier: String) -> void:
	if quality == null:
		return
	quality.apply(tier)
	SETTINGS_SCRIPT.quality_tier = quality.current_tier
	if crash != null:
		crash.update_context({"quality": quality.current_tier})


func profile() -> Dictionary:
	return {
		"version": _version(),
		"quality": quality.snapshot() if quality != null else {},
		"mods": active_mods(),
		"achievements": achievements.state() if achievements != null else {},
		"load": _marks.duplicate(true),
		"last_crash_report": crash.last_report if crash != null else "",
	}


func active_mods() -> Array:
	return mods.active_mods() if mods != null else []


func _on_node_added(node: Node) -> void:
	if node == self:
		return
	if node.has_signal("killed") and not node.is_connected("killed", _on_kill):
		node.connect("killed", _on_kill)
	if node.has_signal("quest_changed") and not node.is_connected("quest_changed", _on_quest_changed):
		node.connect("quest_changed", _on_quest_changed)
	if node.has_signal("raid_resolved") and not node.is_connected("raid_resolved", _on_raid_resolved):
		node.connect("raid_resolved", _on_raid_resolved)
	if node.has_signal("rider_changed") and not node.is_connected("rider_changed", _on_rider_changed):
		node.connect("rider_changed", _on_rider_changed)


func _on_kill() -> void:
	achievements.notify("kill")


func _on_quest_changed(_id: int, state: int) -> void:
	if state == 3:
		achievements.notify("quest_completed")


func _on_raid_resolved(_winner: String, _stats: Dictionary) -> void:
	achievements.notify("raid_resolved")


func _on_rider_changed(vehicle: Variant) -> void:
	if vehicle != null:
		achievements.notify("vehicle_drive")


func _on_unlocked(_id: String, data: Dictionary) -> void:
	if toast != null:
		toast.show_achievement(data)


func _mod_names() -> Array:
	var out: Array = []
	for d in active_mods():
		out.append(str((d as Dictionary).get("id", "")))
	return out


func _version() -> String:
	if FileAccess.file_exists("res://version.json"):
		var f := FileAccess.open("res://version.json", FileAccess.READ)
		if f != null:
			var parsed: Variant = JSON.parse_string(f.get_as_text())
			f.close()
			if parsed is Dictionary:
				return str((parsed as Dictionary).get("version", "0.0.0"))
	return str(ProjectSettings.get_setting("application/config/version", "0.0.0"))
