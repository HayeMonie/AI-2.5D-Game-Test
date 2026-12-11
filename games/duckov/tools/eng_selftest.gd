extends Node
## ENG 运行时自检：画质、成就、Mod、版本与加载预算常量。

const QUALITY := preload("res://games/duckov/scripts/eng/quality_manager.gd")
const ACH := preload("res://games/duckov/scripts/eng/achievement_service.gd")
const MODS := preload("res://games/duckov/scripts/eng/mod_loader.gd")
const CRASH := preload("res://games/duckov/scripts/eng/crash_journal.gd")

var _ok := 0
var _total := 0


func _ready() -> void:
	_test_quality()
	_test_achievements()
	_test_mods()
	_test_mod_pck()
	_test_crash_report()
	_test_version()
	_test_limits()
	_test_single_tuning_entry()
	print("[eng-selftest] result: %d/%d passed" % [_ok, _total])
	get_tree().quit(0 if _ok == _total else 1)


func _check(name: String, ok: bool, detail := "") -> void:
	_total += 1
	if ok:
		_ok += 1
	print("[eng-selftest] %-40s %s %s" % [name, "PASS" if ok else "FAIL", detail])


func _test_quality() -> void:
	var q = QUALITY.new()
	add_child(q)
	q.apply("low")
	_check("低档写入渲染比例", is_equal_approx(get_viewport().scaling_3d_scale, 0.67),
		"%.2f" % get_viewport().scaling_3d_scale)
	q.apply("ultra")
	_check("极高档写入 1.0 比例", is_equal_approx(get_viewport().scaling_3d_scale, 1.0))
	_check("档位列表齐全", q.available_tiers() == ["low", "medium", "high", "ultra"])
	_check("非法档位回退 high", q.normalize("nope") == "high")
	q.queue_free()


func _test_achievements() -> void:
	var a = ACH.new()
	add_child(a)
	a.reset_for_tests()
	var first := a.unlock("first_blood")
	var dup := a.unlock("first_blood")
	_check("首次解锁成功", first)
	_check("重复解锁幂等", not dup)
	a.notify("kill")
	_check("事件计数不重复解锁", a.count() == 1, "count=%d" % a.count())
	a.reset_for_tests()
	a.queue_free()


func _test_mods() -> void:
	var m = MODS.new()
	add_child(m)
	var entries: Array = m.scan()
	var found := false
	for e in entries:
		if str((e as Dictionary).get("id", "")) == "eng_demo":
			found = true
	_check("能读到示例 Mod manifest", found, "count=%d" % entries.size())
	m.set_enabled("eng_demo", true)
	_check("启用状态可持久化到内存", m.is_enabled("eng_demo"))
	m.set_enabled("eng_demo", false)
	m.queue_free()


func _test_mod_pck() -> void:
	var dir := "user://mods/selftest_pck"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	var src := "user://eng/selftest_pck_marker.txt"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://eng"))
	var sf := FileAccess.open(src, FileAccess.WRITE)
	sf.store_string("eng-pck-ok")
	sf.close()
	var pck_abs := ProjectSettings.globalize_path(dir.path_join("test.pck"))
	var packer := PCKPacker.new()
	var err := packer.pck_start(pck_abs)
	if err == OK:
		packer.add_file("res://eng_mod_test/marker.txt", ProjectSettings.globalize_path(src))
		err = packer.flush()
	var mf := FileAccess.open(dir.path_join("manifest.json"), FileAccess.WRITE)
	mf.store_string(JSON.stringify({
		"id": "selftest_pck", "name": "PCK self test", "version": "1.0.0",
		"api": 1, "enabled": true, "pack": "test.pck",
	}))
	mf.close()
	var m = MODS.new()
	add_child(m)
	# 上一次失败也会把启用状态写成 false；自检必须显式重置，避免被用户态污染。
	m.set_enabled("selftest_pck", true)
	m.load_enabled()
	_check("PCK 能通过 manifest 加载",
		err == OK and FileAccess.file_exists("res://eng_mod_test/marker.txt"),
		"err=%d" % err)
	m.set_enabled("selftest_pck", false)
	m.queue_free()
	_rmtree(dir)


func _test_crash_report() -> void:
	var sf := FileAccess.open("user://eng/session.json", FileAccess.WRITE)
	sf.store_string(JSON.stringify({
		"status": "running",
		"started_at": "2026-10-30 00-00-00",
		"pid": -1,
	}))
	sf.close()
	var c = CRASH.new()
	add_child(c)
	_check("非正常退出能生成本地崩溃报告", not c.last_report.is_empty(), c.last_report)
	c.queue_free()
	if not c.last_report.is_empty():
		_rmtree(c.last_report.get_base_dir())


func _test_version() -> void:
	var f := FileAccess.open("res://version.json", FileAccess.READ)
	var d: Variant = null if f == null else JSON.parse_string(f.get_as_text())
	if f != null:
		f.close()
	_check("version.json 可解析且语义版本非空",
		d is Dictionary and str((d as Dictionary).get("version", "")) != "",
		str((d as Dictionary).get("version", "")) if d is Dictionary else "null")


func _test_limits() -> void:
	_check("死亡重生预算 5.0s <= 5.5s", NetService.RESPAWN_DELAY <= 5.5,
		"%.1f" % NetService.RESPAWN_DELAY)
	var q = QUALITY.new()
	add_child(q)
	q.apply("high")
	_check("高质量保持 1.0 渲染比例", is_equal_approx(get_viewport().scaling_3d_scale, 1.0))
	q.queue_free()


func _test_single_tuning_entry() -> void:
	var f := FileAccess.open("res://addons/tuning_editor/plugin.gd", FileAccess.READ)
	var text := "" if f == null else f.get_as_text()
	if f != null:
		f.close()
	_check("编辑器插件复用统一 tuning 面板",
		text.contains("games/duckov/tools/tuning_editor.gd")
		and not FileAccess.file_exists("res://addons/tuning_editor/tuning_panel.gd"),
		"single-entry")


func _rmtree(path: String) -> void:
	var abs := ProjectSettings.globalize_path(path)
	if not DirAccess.dir_exists_absolute(abs):
		return
	var da := DirAccess.open(abs)
	if da == null:
		return
	da.list_dir_begin()
	var n := da.get_next()
	while n != "":
		if n != "." and n != "..":
			var p := abs.path_join(n)
			if DirAccess.dir_exists_absolute(p):
				_rmtree(p)
			else:
				DirAccess.remove_absolute(p)
		n = da.get_next()
	da.list_dir_end()
	DirAccess.remove_absolute(abs)
