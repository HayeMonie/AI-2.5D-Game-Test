extends SceneTree
## BUG.35 交付边界编译：只逐个加载本次修复涉及的脚本 / 工具，避开其他 Agent
## 正在改写的 WIP 文件（全量 compile_check 会把别人的半成品一起算进去）。

const PATHS := [
	"res://games/duckov/scripts/level_render.gd",
	"res://games/duckov/scripts/level_occlusion.gd",
	"res://games/duckov/scripts/breach_wall.gd",
	"res://games/duckov/scripts/bullet.gd",
	"res://games/duckov/scripts/main.gd",
	"res://games/duckov/scripts/net/net_service.gd",
	"res://games/duckov/tools/bug35_breach_terminal_test.gd",
	"res://games/duckov/tools/bug35_breach_shots.gd",
]


func _initialize() -> void:
	var bad := 0
	for f in PATHS:
		var s: Script = load(f as String)
		if s == null or s.get_instance_base_type() == "":
			print("[bug35-compile] FAIL %s" % (f as String))
			bad += 1
	print("[bug35-compile] scripts=%d failed=%d" % [PATHS.size(), bad])
	quit(0 if bad == 0 else 1)
