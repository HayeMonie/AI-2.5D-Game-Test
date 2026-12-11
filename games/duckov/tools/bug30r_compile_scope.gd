extends SceneTree
## BUG.30R 交付边界编译：只逐个加载本次修复涉及的脚本 / 工具。
const PATHS := [
	"res://games/duckov/scripts/ammo_presentation.gd",
	"res://games/duckov/scripts/item_data.gd",
	"res://games/duckov/scripts/ammo_data.gd",
	"res://games/duckov/scripts/caliber_data.gd",
	"res://games/duckov/scripts/vehicle/vehicle_snapshot_bridge.gd",
	"res://games/duckov/scripts/vehicle/vehicle_cargo.gd",
	"res://games/duckov/scripts/vehicle/vehicle_ui.gd",
	"res://games/duckov/scripts/inventory_ui.gd",
	"res://games/duckov/scripts/ui/duckov_skin.gd",
	"res://games/duckov/scripts/ui/tooltip.gd",
	"res://games/duckov/scripts/net/net_service.gd",
	"res://games/duckov/scripts/net/net_defs.gd",
	"res://games/duckov/tools/bug30r_fake_player.gd",
	"res://games/duckov/tools/bug30r_test.gd",
	"res://games/duckov/tools/bug30r_shots.gd",
	"res://games/duckov/tools/gen_weapon_data.gd",
	"res://games/duckov/tools/net_session_boundary_test.gd",
]

func _initialize() -> void:
	var bad := 0
	for f in PATHS:
		var s: Script = load(f as String)
		if s == null or s.get_instance_base_type() == "":
			print("[bug30r-compile] FAIL %s" % (f as String))
			bad += 1
	print("[bug30r-compile] scripts=%d failed=%d" % [PATHS.size(), bad])
	quit(0 if bad == 0 else 1)
