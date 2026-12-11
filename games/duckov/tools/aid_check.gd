extends Node
## AID 编译自检：逐个 reload 列表里的脚本，结果写 res://tools/_out/nav/aid_check.txt。
## 解析错误的详细文字进本次运行的 Godot 日志（user://logs），文件里记下标记串方便定位。

const LIST := [
	"res://games/duckov/scripts/nav/nav_defs.gd",
	"res://games/duckov/scripts/nav/nav_source.gd",
	"res://games/duckov/scripts/nav/nav_service.gd",
	"res://games/duckov/scripts/nav/nav_agent.gd",
	"res://games/duckov/scripts/nav/nav_debug.gd",
	"res://games/duckov/scripts/ai/enemy_defs.gd",
	"res://games/duckov/scripts/ai/ai_world.gd",
	"res://games/duckov/scripts/ai/ai_perception.gd",
	"res://games/duckov/scripts/ai/ai_fsm.gd",
	"res://games/duckov/scripts/ai/ai_cover.gd",
	"res://games/duckov/scripts/ai/ai_aim.gd",
	"res://games/duckov/scripts/ai/ai_squad.gd",
	"res://games/duckov/scripts/ai/ai_grenade.gd",
	"res://games/duckov/scripts/ai/ai_test_target.gd",
	"res://games/duckov/scripts/ai/ai_soldier.gd",
	"res://games/duckov/scripts/ai/ai_spawner.gd",
	"res://games/duckov/tools/aid_main_shot.gd",
	"res://games/duckov/scripts/ai/ai_debug.gd",
	"res://games/duckov/scripts/ai/rust/rust_unit.gd",
	"res://games/duckov/scripts/ai/rust/noise_bus.gd",
	"res://games/duckov/scripts/ai/rust/rust_defs.gd",
	"res://games/duckov/scripts/gm_panel.gd",
	"res://games/duckov/scripts/main.gd",
	"res://games/duckov/scripts/aid_test.gd",
	"res://games/duckov/tools/nav_smoke.gd",
]


func _ready() -> void:
	var marker := "AID_CHECK_%d" % Time.get_ticks_usec()
	print(marker)
	var out := PackedStringArray([marker])
	var bad := 0
	for p in LIST:
		if not FileAccess.file_exists(p):
			out.append("MISSING %s" % p)
			continue
		var s := load(p) as GDScript
		if s == null:
			out.append("FAIL %s (load null)" % p)
			bad += 1
			continue
		var gd := GDScript.new()
		gd.source_code = s.source_code
		gd.resource_path = ""
		var err := s.reload(true)
		if err != OK or not s.can_instantiate():
			out.append("FAIL %s err=%d" % [p, err])
			bad += 1
		else:
			out.append("ok   %s" % p)
	out.append("bad=%d" % bad)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://tools/_out/nav"))
	var f := FileAccess.open("res://tools/_out/nav/aid_check.txt", FileAccess.WRITE)
	f.store_string("\n".join(out))
	f.close()
	get_tree().quit()
