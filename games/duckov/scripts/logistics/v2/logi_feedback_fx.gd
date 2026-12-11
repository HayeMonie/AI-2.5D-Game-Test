class_name LogiFeedbackFx
extends RefCounted
## L-46：装箱 / 开箱 / 起重 / 到货的最小表现层。
## 音效走 `Sfx` 的合成音，粒子是运行时一次性 CPUParticles，不引入新素材。

const KINDS: Array[String] = ["pack", "open", "lift", "arrive"]


static func play(kind: String, at := Vector3.INF) -> void:
	match kind:
		"pack":
			Sfx.play_pack()
		"open":
			Sfx.play_open()
		"lift":
			Sfx.play_lift()
		"arrive":
			Sfx.play_arrive()
		_:
			return
	if at != Vector3.INF:
		spawn(kind, at)


static func spawn(kind: String, at: Vector3) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.current_scene == null:
		return
	var p := CPUParticles3D.new()
	p.one_shot = true
	p.emitting = true
	p.amount = 18
	p.lifetime = 0.55
	p.explosiveness = 1.0
	p.direction = Vector3.UP
	p.spread = 55.0
	p.initial_velocity_min = 1.4
	p.initial_velocity_max = 3.0
	p.gravity = Vector3(0.0, -8.0, 0.0)
	p.scale_amount_min = 0.10
	p.scale_amount_max = 0.22
	p.color = _color(kind)
	tree.current_scene.add_child(p)
	p.global_position = at + Vector3(0.0, 0.8, 0.0)
	p.finished.connect(p.queue_free)


static func _color(kind: String) -> Color:
	match kind:
		"pack":
			return Color(0.85, 0.68, 0.28)
		"open":
			return Color(0.62, 0.78, 0.95)
		"lift":
			return Color(0.72, 0.75, 0.82)
		"arrive":
			return Color(0.45, 0.88, 0.55)
	return Color.WHITE
