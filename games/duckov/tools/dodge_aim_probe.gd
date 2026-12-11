extends Node3D
## 翻滚前后朝向一致性探针：
## 1) 鼠标放到屏幕右侧，等转身收敛，量「模型可见朝向」与「瞄准方向」的夹角；
## 2) 放一次翻滚，等结束并重新收敛；
## 3) 再把鼠标放回右侧，量一次。
## 修好之后三次夹角都应当接近 0，且 Player 根节点 rotation.y 恒为 0。
const MAIN := "res://games/duckov/scenes/main.tscn"

var _game: Node = null
var _frame := 0
var _dodge_at := -1


func _ready() -> void:
	_game = (load(MAIN) as PackedScene).instantiate()
	add_child(_game)


func _process(_delta: float) -> void:
	_frame += 1
	var vp := get_viewport()
	var right := Vector2(vp.get_size().x * 0.78, vp.get_size().y * 0.5)
	match _frame:
		150:
			Input.warp_mouse(right)
		250:
			_report("翻滚前 · 鼠标在右")
			Input.action_press("dodge")
			_dodge_at = _frame
		252:
			Input.action_release("dodge")
		400:
			_report("翻滚刚结束")
			Input.warp_mouse(right)
		560:
			_report("翻滚后 · 鼠标在右")
		570:
			get_tree().quit(0)


func _report(label: String) -> void:
	var player := _game.get_node("Player") as Player
	var pivot := player.get_node("ModelPivot") as Node3D
	var p := player.global_position
	var aim := player.get_aim_point()
	var to_aim := Vector2(aim.x - p.x, aim.z - p.z)
	if to_aim.length() < 0.01:
		return
	to_aim = to_aim.normalized()
	var total := player.rotation.y + pivot.rotation.y
	# 模型局部 +Z 经两级偏转后的世界方向 = 角色看得见的正面
	var fwd := Vector2(sin(total), cos(total))
	var ang := rad_to_deg(fwd.angle_to(to_aim))
	print("[dodge] %s" % label)
	print("[dodge]   根节点 yaw=%+.1f 轴 yaw=%+.1f 合成=%+.1f 度" % [
		rad_to_deg(player.rotation.y), rad_to_deg(pivot.rotation.y), rad_to_deg(total)])
	print("[dodge]   瞄准方向=(%+.2f, %+.2f) 模型正面=(%+.2f, %+.2f) 夹角=%+.1f 度" % [
		to_aim.x, to_aim.y, fwd.x, fwd.y, ang])
