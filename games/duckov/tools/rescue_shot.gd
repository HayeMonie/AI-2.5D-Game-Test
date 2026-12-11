extends Node3D
## 救助 HUD 截图工具：`downed_self=false` 拍队友倒地/救助读条，
## `true` 拍本地玩家倒地界面。只用于截图，不进正式流程。

const PLAYER_SCENE := preload("res://games/duckov/scenes/player.tscn")
const RESCUE_HUD_SCENE := preload("res://games/duckov/scenes/rescue_hud.tscn")

@export var downed_self := false
@export var incoming_rescue := false
@export var show_hud := true

var _rescuer: Player = null
var _target: Player = null
var _hud: RescueHud = null


func _ready() -> void:
	_build_world()
	_rescuer = _spawn_player(Vector3(1.2, 0.0, 0.0), 21)
	_target = _spawn_player(Vector3(0.0, 0.0, 0.0), 22)
	var hud_layer := RESCUE_HUD_SCENE.instantiate()
	add_child(hud_layer)
	hud_layer.visible = show_hud
	_hud = hud_layer.get_node("Panel") as RescueHud
	if downed_self:
		_rescuer.get_attributes().hit(9999.0)
		if incoming_rescue:
			_target.try_rescue(_rescuer, PlayerMedicalState.RescueMode.HANDS)
			_rescuer.get_medical_state().tick_rescue(_target, 1.8)
		_hud.setup(_rescuer)
	else:
		_target.get_attributes().hit(9999.0)
		_rescuer.try_rescue(_target, PlayerMedicalState.RescueMode.HANDS)
		_target.get_medical_state().tick_rescue(_rescuer, 1.8)
		_hud.setup(_rescuer)


func _build_world() -> void:
	var cam := Camera3D.new()
	cam.fov = 48.0
	add_child(cam)
	cam.look_at_from_position(Vector3(4.8, 3.8, 5.2), Vector3(0.4, 0.8, 0.0), Vector3.UP)
	cam.current = true
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-58.0, -28.0, 0.0)
	sun.light_energy = 1.4
	add_child(sun)
	var floor := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(18.0, 18.0)
	floor.mesh = plane
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.22, 0.25, 0.24)
	mat.roughness = 0.95
	floor.material_override = mat
	floor.position.y = -0.02
	add_child(floor)
	var wall := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(8.0, 2.4, 0.4)
	wall.mesh = box
	wall.material_override = mat
	wall.position = Vector3(0.0, 1.2, -4.5)
	add_child(wall)


func _spawn_player(pos: Vector3, id: int) -> Player:
	var p := PLAYER_SCENE.instantiate() as Player
	p.stock_vehicle_supplies = false
	p.net_id = id
	p.position = pos
	add_child(p)
	p.add_to_group(NetDefs.GROUP_LOCAL)
	p.add_to_group(NetDefs.GROUP_AVATAR)
	return p
