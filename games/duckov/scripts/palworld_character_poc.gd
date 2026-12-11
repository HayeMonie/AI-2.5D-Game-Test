extends Node3D
## Palworld 角色 PoC（方案 A）：只替换可见模型，不接玩法、不改 player.gd。
## 胶囊已扩大到 humanoid 体型；动画只用 glb 内置的三段，不读 .tracks。

const MATERIAL_DIR := "res://games/duckov/art/character/palworld_poc/materials/"
const MATERIALS := [
	"MI_Player_Female_Body",
	"MI_Player_Female_Outfit_OldCloth001_v01_M01",
	"MI_Player_Female_Outfit_OldCloth001_v01_M02",
	"MI_Player_Female_Outfit_OldCloth001_v01_M03",
	"MI_Player_Head001",
	"MI_Player_Brow001",
	"MI_Player_Eye001",
	"MI_Player_Hair001",
]

const CLIPS := [
	"AS_Player_Female_Idle_None",
	"AS_Player_Female_Walk_None",
	"AS_Player_Female_Jog_None",
]

@onready var _body: CharacterBody3D = $PocBody
@onready var _camera: Camera3D = $Camera3D

var _player: AnimationPlayer = null
var _label: Label = null
var _clip_index := 0

func _ready() -> void:
	_player = _find_animation_player($PocBody)
	if _player == null:
		push_error("POC: AnimationPlayer not found under PocBody")
		return
	_bind_materials($PocBody)
	_camera.global_position = Vector3(1.35, 1.25, 2.7)
	_camera.look_at(Vector3(0.0, 0.9, 0.0))
	_make_label()
	_play_clip(0)
	print("POC_READY capsule=r0.49_h1.75 clips=%d materials=%d" % [CLIPS.size(), MATERIALS.size()])
	if "--poc-bake" in OS.get_cmdline_args():
		_bake_model_scene()
	if "--poc-shot" in OS.get_cmdline_args():
		_capture_shot()

func _bake_model_scene() -> void:
	var traveler := $PocBody/ModelPivot/Traveler
	var packed := PackedScene.new()
	packed.pack(traveler)
	var path := "res://games/duckov/art/character/palworld_poc/models/Traveler_PoC_Baked.tscn"
	var err := ResourceSaver.save(packed, path)
	print("POC_BAKE %s err=%d" % [path, err])

func _capture_shot() -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	var image := get_viewport().get_texture().get_image()
	image.save_png("res://games/duckov/art/character/palworld_poc/poc_shot.png")
	print("POC_SHOT saved")

func _find_animation_player(n: Node) -> AnimationPlayer:
	if n is AnimationPlayer:
		return n
	for c in n.get_children():
		var found := _find_animation_player(c)
		if found != null:
			return found
	return null

func _bind_materials(root: Node) -> void:
	for mi in _find_meshes(root):
		if mi.mesh == null:
			continue
		for surface in range(mi.mesh.get_surface_count()):
			if surface >= MATERIALS.size():
				break
			var mat := load(MATERIAL_DIR + MATERIALS[surface] + ".tres") as Material
			if mat != null:
				mi.set_surface_override_material(surface, mat)

func _find_meshes(n: Node) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	if n is MeshInstance3D:
		out.append(n)
	for c in n.get_children():
		out.append_array(_find_meshes(c))
	return out

func _make_label() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	_label = Label.new()
	_label.position = Vector2(470.0, 16.0)
	_label.add_theme_font_size_override("font_size", 16)
	layer.add_child(_label)

func _play_clip(index: int) -> void:
	_clip_index = index % CLIPS.size()
	var clip_name: String = CLIPS[_clip_index]
	_player.play(clip_name)
	if _label != null:
		_label.text = "Palworld 角色 PoC · 方案 A\n胶囊: r=0.49 h=1.75\n左侧面板切换 558 段动画\n1/2/3 切换 glb 内置三段"
	print("POC_PLAY " + clip_name)

func _input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed):
		return
	var keycode := (event as InputEventKey).keycode
	if keycode == KEY_1:
		_play_clip(0)
	elif keycode == KEY_2:
		_play_clip(1)
	elif keycode == KEY_3:
		_play_clip(2)
