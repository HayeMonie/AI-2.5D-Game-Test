extends Node3D
## APC 四级 LOD 独立预览与六轮驱动验收脚本。
## 不改动六档载具表，不参与联机逻辑；仅供编辑器里运行预览场景时使用。
## LOD1 是默认游戏模型，LOD2/LOD3 按相机距离自动切换。

const LOD_PATHS := {
	"LOD1": "res://games/duckov/art/vehicle/apc/APC_LOD1.glb",
	"LOD2": "res://games/duckov/art/vehicle/apc/APC_LOD2.glb",
	"LOD3": "res://games/duckov/art/vehicle/apc/APC_LOD3.glb",
}
const LOD_RANGES := {
	"LOD1": Vector2(0.0, 22.0),
	"LOD2": Vector2(22.0, 60.0),
	"LOD3": Vector2(60.0, 0.0),
}
const WHEEL_RADIUS := 0.68

@export var speed_mps: float = 6.0
@export var steer_deg: float = 0.0
@export var drive_wheels: bool = true

var _roots: Array[Node3D] = []
var _wheels: Array[Node3D] = []
var _steers: Array[Node3D] = []


func _ready() -> void:
	var camera := get_node_or_null("Camera3D") as Camera3D
	if camera != null:
		camera.position = Vector3(10.0, 8.0, 12.0)
		camera.look_at(Vector3(0.0, 1.8, 0.0))
	var light := get_node_or_null("DirectionalLight3D") as DirectionalLight3D
	if light != null:
		light.rotation_degrees = Vector3(-45.0, -35.0, 0.0)
		light.light_energy = 1.6

	for level in LOD_PATHS.keys():
		var path: String = str(LOD_PATHS[level])
		if not ResourceLoader.exists(path):
			push_warning("[apc_lod] 缺少资源: " + path)
			continue
		var packed := load(path) as PackedScene
		if packed == null:
			push_warning("[apc_lod] 资源不是 PackedScene: " + path)
			continue
		var inst := packed.instantiate() as Node3D
		if inst == null:
			push_warning("[apc_lod] 实例化失败: " + path)
			continue
		inst.name = String(level)
		add_child(inst)
		_roots.append(inst)
		var pair: Vector2 = LOD_RANGES[level]
		_apply_visibility_range(inst, pair.x, pair.y)
		_stop_demo_animation(inst)
		_collect_parts(inst)
	print("[apc_lod] levels=%d wheels=%d steers=%d" % [_roots.size(), _wheels.size(), _steers.size()])


func _apply_visibility_range(root: Node3D, begin: float, end: float) -> void:
	for node in root.find_children("*", "GeometryInstance3D", true, false):
		var gi := node as GeometryInstance3D
		if gi == null:
			continue
		gi.visibility_range_begin = begin
		gi.visibility_range_end = end


func _stop_demo_animation(root: Node3D) -> void:
	for node in root.find_children("*", "AnimationPlayer", true, false):
		var player := node as AnimationPlayer
		if player != null:
			player.stop()


func _collect_parts(root: Node3D) -> void:
	for node in root.find_children("*", "MeshInstance3D", true, false):
		var n := String(node.name)
		if n.begins_with("APC_Wheel_") and not n.ends_with("_Steer") and not n.ends_with("_Axle"):
			_wheels.append(node as Node3D)
	for node in root.find_children("*_Steer", "Node3D", true, false):
		_steers.append(node as Node3D)


func _physics_process(delta: float) -> void:
	if not drive_wheels:
		return
	var angle := speed_mps * delta / WHEEL_RADIUS
	for wheel in _wheels:
		wheel.rotate_x(angle * (-1.0 if String(wheel.name).ends_with("L") else 1.0))
	for steer in _steers:
		steer.rotation.y = deg_to_rad(clampf(steer_deg, -25.0, 25.0))
