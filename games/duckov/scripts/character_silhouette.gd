extends Node3D
class_name CharacterSilhouette
## 角色透视轮廓（兜底）。
##
## LevelOcclusion 会把挡住角色的关卡实例隐藏掉，但有两种情况它管不了：整块网格
## 太大（超过 shell_max_extent，掀了会穿帮）、以及关卡之外的动态物体（车、箱子）。
## 这里做最后一道保险：用物理射线查"摄像机 → 角色胸口"是否还被挡着，是就把角色
## 模型临时换成不测深度 / 不写深度的纯色材质，直接盖在画面上，保证任何时刻都能
## 看到自己在哪。
##
## 遮挡系统已经处理掉的情况不再套轮廓（否则进屋后角色会一直是一坨纯色），所以
## 这里要读一下遮挡系统当前有没有隐藏掉东西。
##
## 注意：本引擎构建里 "X as 类型" 遇到 null / 类型不符会抛错，所以先 is 判过再取。

@export var tint: Color = Color(1.0, 0.86, 0.42, 0.92)
## 胸口高度：射线终点，也是"看得见角色"的判定点
@export var chest_height := 0.9
@export var check_interval := 0.08
## 关卡碰撞所在的物理层
@export var occlusion_mask := 1
@export var enabled := true
## 关卡遮挡系统。留空则按 Main/LevelOcclusion 找。
@export var occlusion: LevelOcclusion = null
## Local visual cutaways only. Keep testing other geometry behind a hidden roof or facade.
var cutaway_exclusions: Array[RID] = []
## Active render-only cover, for example a venue roof with no walking collider.
var render_cover_obstructs := false

const GHOST_CODE := """
shader_type spatial;
render_mode unshaded, depth_test_disabled, depth_draw_never, cull_back, shadows_disabled, fog_disabled;

uniform vec4 tint : source_color = vec4(1.0, 0.86, 0.42, 0.92);

void fragment() {
	ALBEDO = tint.rgb;
	ALPHA = tint.a;
}
"""

var _ghost: ShaderMaterial = null
var _orig: Dictionary = {}
var _pivot: Node3D = null
var _on := false
var _timer := 0.0


func _ready() -> void:
	var pivot_node := get_parent().get_node_or_null("ModelPivot")
	if pivot_node is Node3D:
		_pivot = pivot_node as Node3D
	if _pivot == null:
		_pivot = get_parent() as Node3D
	if occlusion == null:
		var main := get_parent().get_parent()
		if main != null:
			var occ_node := main.get_node_or_null("LevelOcclusion")
			if occ_node is LevelOcclusion:
				occlusion = occ_node as LevelOcclusion
	_ghost = ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = GHOST_CODE
	_ghost.shader = sh
	_ghost.set_shader_parameter("tint", tint)
	# 透明队列里排在最后画，才会盖在所有不透明物体上面
	_ghost.render_priority = 8


func _process(delta: float) -> void:
	if not enabled or _pivot == null:
		return
	_timer -= delta
	if _timer > 0.0:
		return
	_timer = check_interval
	var want := _is_occluded()
	if want == _on:
		return
	_on = want
	if _on:
		_apply_ghost()
	else:
		_restore()


func _is_occluded() -> bool:
	var host := get_parent()
	if host == null:
		return false
	# 骑乘时镜头跟着车走，人物模型本来就在车上，不套轮廓
	if host.has_method("is_riding") and host.call("is_riding"):
		return false
	if render_cover_obstructs:
		return true
	var cam_node := get_viewport().get_camera_3d()
	if not (cam_node is Camera3D):
		return false
	var cam := cam_node as Camera3D
	var host3d := host as Node3D
	if host3d == null:
		return false
	var chest := host3d.global_position + Vector3(0.0, chest_height, 0.0)
	var from := cam.global_position
	if cam.projection == Camera3D.PROJECTION_ORTHOGONAL:
		# Looking ahead offsets the avatar from screen centre. Use its actual
		# screen pixel's parallel ray, not a diagonal from the camera origin.
		from = cam.project_ray_origin(cam.unproject_position(chest))
	var space := get_world_3d().direct_space_state
	if space == null:
		return false
	var q := PhysicsRayQueryParameters3D.create(from, chest, occlusion_mask)
	q.collide_with_bodies = true
	q.exclude = cutaway_exclusions
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return false
	var hp := hit["position"] as Vector3
	# 撞点要在角色之前才算挡住（留 0.35 m 余量，免得贴着角色就亮轮廓）
	if hp.distance_to(from) >= from.distance_to(chest) - 0.35:
		return false
	# 遮挡系统已经把挡路的东西都淡开了的话，画面上看得见人，不用套轮廓。
	# 反过来 —— 挡路的实例太多、超出淡出预算（多层建筑里一整摞楼板压在视线上）
	# —— 遮挡系统就没兜住，这时候轮廓该出来，否则人物会被压在楼板下面。
	if occlusion != null and occlusion.blockers_covered():
		return false
	return true


func _apply_ghost() -> void:
	_orig.clear()
	_collect(_pivot)
	for node in _orig:
		if node is MeshInstance3D:
			var mi := node as MeshInstance3D
			mi.material_override = _ghost


func _collect(from: Node) -> void:
	for child in from.get_children():
		if child is MeshInstance3D:
			_orig[child] = (child as MeshInstance3D).material_override
		_collect(child)


func _restore() -> void:
	for node in _orig:
		if not is_instance_valid(node):
			continue
		if node is MeshInstance3D:
			var mi := node as MeshInstance3D
			mi.material_override = _orig[node]
	_orig.clear()
