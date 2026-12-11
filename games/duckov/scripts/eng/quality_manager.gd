extends Node
## ENG 画质档位：低 / 中 / 高 / 极高。
##
## 档位只改运行时副本，不写回 .tres；设置由 SettingsStore 持久化。
## 渲染后端必须在进程启动前选择，所以这里只负责画质参数。

const TIERS: Array[String] = ["low", "medium", "high", "ultra"]

const PROFILES := {
	"low": {
		"render_scale": 0.67, "msaa": Viewport.MSAA_DISABLED,
		"fxaa": Viewport.SCREEN_SPACE_AA_FXAA,
		"shadow": false, "shadow_distance": 48.0,
		"ssao": false, "ssil": false, "glow": false,
		"fog": true, "fog_density": 0.0014, "volumetric_fog": false,
	},
	"medium": {
		"render_scale": 0.8, "msaa": Viewport.MSAA_2X,
		"fxaa": Viewport.SCREEN_SPACE_AA_FXAA,
		"shadow": true, "shadow_distance": 90.0,
		"ssao": false, "ssil": false, "glow": true,
		"fog": true, "fog_density": 0.0020, "volumetric_fog": false,
	},
	"high": {
		"render_scale": 1.0, "msaa": Viewport.MSAA_4X,
		"fxaa": Viewport.SCREEN_SPACE_AA_FXAA,
		"shadow": true, "shadow_distance": 160.0,
		"ssao": false, "ssil": false, "glow": true,
		"fog": true, "fog_density": 0.0025, "volumetric_fog": false,
	},
	"ultra": {
		"render_scale": 1.0, "msaa": Viewport.MSAA_4X,
		"fxaa": Viewport.SCREEN_SPACE_AA_FXAA,
		"shadow": true, "shadow_distance": 220.0,
		"ssao": true, "ssil": true, "glow": true,
		"fog": true, "fog_density": 0.0030, "volumetric_fog": true,
	},
}

var current_tier := "high"
var _main: Node3D = null
var _env: Environment = null
var _sun: DirectionalLight3D = null
var _world_env: WorldEnvironment = null


func available_tiers() -> Array[String]:
	return TIERS.duplicate()


func normalize(tier: String) -> String:
	var t := tier.strip_edges().to_lower()
	return t if TIERS.has(t) else "high"


func label(tier: String) -> String:
	match normalize(tier):
		"low":
			return "低"
		"medium":
			return "中"
		"high":
			return "高"
		"ultra":
			return "极高"
	return "高"


func bind_world(main: Node3D) -> void:
	_main = main
	_world_env = main.get_node_or_null("WorldEnvironment") as WorldEnvironment
	_sun = main.get_node_or_null("Sun") as DirectionalLight3D
	if _world_env != null and _world_env.environment != null:
		# 每个进程一份副本，改档位不污染天气资源。
		_env = _world_env.environment.duplicate(true) as Environment
		_world_env.environment = _env
	apply(current_tier)


func apply(tier: String) -> void:
	current_tier = normalize(tier)
	var p := PROFILES[current_tier] as Dictionary
	var vp := get_viewport()
	if vp != null:
		var scale := float(p["render_scale"])
		vp.scaling_3d_scale = scale
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
		vp.msaa_3d = int(p["msaa"])
		vp.screen_space_aa = int(p["fxaa"])
	if _env != null:
		_env.ssao_enabled = bool(p["ssao"])
		_env.ssil_enabled = bool(p["ssil"])
		_env.glow_enabled = bool(p["glow"])
		_env.fog_enabled = bool(p["fog"])
		_env.fog_density = float(p["fog_density"])
		_env.set("volumetric_fog_enabled", bool(p["volumetric_fog"]))
	if _sun != null:
		_sun.shadow_enabled = bool(p["shadow"])
		_sun.directional_shadow_max_distance = float(p["shadow_distance"])
	print("[quality] tier=%s scale=%.2f msaa=%d shadow=%s fog=%.4f" % [
		current_tier, float(p["render_scale"]), int(p["msaa"]),
		str(p["shadow"]), float(p["fog_density"])])


func snapshot() -> Dictionary:
	var p := PROFILES[current_tier] as Dictionary
	return {
		"tier": current_tier,
		"label": label(current_tier),
		"render_scale": p["render_scale"],
		"msaa": p["msaa"],
		"shadow": p["shadow"],
		"shadow_distance": p["shadow_distance"],
		"ssao": p["ssao"],
		"ssil": p["ssil"],
		"volumetric_fog": p["volumetric_fog"],
	}
