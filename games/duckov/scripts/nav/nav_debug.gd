extends Node3D
## AID.1 / A-06 导航调试可视化：已挂载块的导航网（半透明面 + 边线）+ 各单位当前路径。
##
## 只画焦点 `radius` 米内的多边形，块挂载 / 卸载或焦点挪出 24 m 才重建网格，路径每帧重画。
## 路径来源：`nav_debug_agent` 组里实现了 `debug_path() -> PackedVector3Array` 的节点。
## 不做深度测试：俯视相机隔着屋顶也能看见室内的网。

const NavDefs := preload("res://games/duckov/scripts/nav/nav_defs.gd")
const NavServiceScript := preload("res://games/duckov/scripts/nav/nav_service.gd")

const COLORS := {
	"duck": Color(0.15, 0.85, 1.0),
	"large": Color(1.0, 0.82, 0.15),
	"boss": Color(1.0, 0.25, 0.85),
}

## 显示哪几个尺寸（空 = 不画网，只画路径）
@export var show_sizes: Array[String] = ["duck"]
@export var radius := 90.0
@export var fill_alpha := 0.16
@export var show_paths := true
## 焦点；空 = 第一个 player
@export var focus: Node3D = null

var _mesh_mi: MeshInstance3D = null
var _path_mi: MeshInstance3D = null
var _mesh_im := ImmediateMesh.new()
var _path_im := ImmediateMesh.new()
var _dirty := true
var _last_center := Vector3.INF
var _svc: Node = null
var _poly_drawn := 0


func _ready() -> void:
	top_level = true
	global_transform = Transform3D()
	_mesh_mi = _make_mi(_mesh_im)
	_path_mi = _make_mi(_path_im)


func _make_mi(im: ImmediateMesh) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = im
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.no_depth_test = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.render_priority = 120
	mi.material_override = mat
	add_child(mi)
	return mi


func set_sizes(sizes: Array[String]) -> void:
	show_sizes = sizes
	_dirty = true


func polygons_drawn() -> int:
	return _poly_drawn


func _process(_delta: float) -> void:
	var svc := NavServiceScript.of(get_tree())
	if svc != _svc:
		if _svc != null and is_instance_valid(_svc) and _svc.regions_changed.is_connected(_on_regions):
			_svc.regions_changed.disconnect(_on_regions)
		_svc = svc
		if _svc != null:
			_svc.regions_changed.connect(_on_regions)
		_dirty = true
	var c := _center()
	if _last_center == Vector3.INF or Vector2(c.x - _last_center.x, c.z - _last_center.z).length() > 24.0:
		_dirty = true
	if _dirty and visible:
		_rebuild_mesh(c)
	if show_paths and visible:
		_draw_paths()


func _on_regions(_size: String) -> void:
	_dirty = true


func _center() -> Vector3:
	if focus != null and is_instance_valid(focus):
		return focus.global_position
	var ps := get_tree().get_nodes_in_group("player")
	if not ps.is_empty() and ps[0] is Node3D:
		return (ps[0] as Node3D).global_position
	var cam := get_viewport().get_camera_3d()
	return cam.global_position if cam != null else Vector3.ZERO


func _rebuild_mesh(center: Vector3) -> void:
	_dirty = false
	_last_center = center
	_mesh_im.clear_surfaces()
	_poly_drawn = 0
	if _svc == null:
		return
	var r2 := radius * radius
	var lines: Array = []
	var any := false
	for s in show_sizes:
		var col: Color = COLORS.get(s, Color.WHITE)
		var lift := 0.05 + 0.04 * float(NavDefs.SIZES.find(s))
		var nms: Dictionary = _svc.call("loaded_navmeshes", s)
		for key in nms:
			if not NavDefs.chunk_rect(key as Vector2i).grow(radius).has_point(Vector2(center.x, center.z)):
				continue
			var nm := nms[key] as NavigationMesh
			var v := nm.get_vertices()
			for pi in nm.get_polygon_count():
				var poly := nm.get_polygon(pi)
				if poly.size() < 3:
					continue
				var p0 := v[poly[0]]
				if Vector2(p0.x - center.x, p0.z - center.z).length_squared() > r2:
					continue
				if not any:
					_mesh_im.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
					any = true
				var fill := Color(col, fill_alpha)
				for k in range(1, poly.size() - 1):
					_vtx(_mesh_im, v[poly[0]], lift, fill)
					_vtx(_mesh_im, v[poly[k]], lift, fill)
					_vtx(_mesh_im, v[poly[k + 1]], lift, fill)
				for k in poly.size():
					lines.append([v[poly[k]], v[poly[(k + 1) % poly.size()]], lift, Color(col, 0.75)])
				_poly_drawn += 1
	if any:
		_mesh_im.surface_end()
	if not lines.is_empty():
		_mesh_im.surface_begin(Mesh.PRIMITIVE_LINES)
		for l in lines:
			_vtx(_mesh_im, l[0], l[2] + 0.01, l[3])
			_vtx(_mesh_im, l[1], l[2] + 0.01, l[3])
		_mesh_im.surface_end()


func _draw_paths() -> void:
	_path_im.clear_surfaces()
	var segs: Array = []
	for n in get_tree().get_nodes_in_group("nav_debug_agent"):
		if not n.has_method("debug_path"):
			continue
		var p: PackedVector3Array = n.call("debug_path")
		if p.size() < 2:
			continue
		var col: Color = n.call("debug_color") if n.has_method("debug_color") else Color(1, 1, 1)
		segs.append([p, col])
	if segs.is_empty():
		return
	_path_im.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	for s in segs:
		var p: PackedVector3Array = s[0]
		var col: Color = s[1]
		for i in p.size() - 1:
			_ribbon(p[i], p[i + 1], 0.09, col)
		# 路点小方块
		for i in range(1, p.size()):
			_ribbon(p[i] - Vector3(0.18, 0, 0), p[i] + Vector3(0.18, 0, 0), 0.18, col)
	_path_im.surface_end()


## 宽度为 w 的水平带子（线框在高分屏上太细，截图看不清）
func _ribbon(a: Vector3, b: Vector3, w: float, col: Color) -> void:
	var d := Vector3(b.x - a.x, 0.0, b.z - a.z)
	if d.length_squared() < 0.0001:
		return
	var side := Vector3(-d.z, 0.0, d.x).normalized() * w
	var up := Vector3(0.0, 0.25, 0.0)
	_path_im.surface_set_color(col)
	_path_im.surface_add_vertex(a + side + up)
	_path_im.surface_add_vertex(b + side + up)
	_path_im.surface_add_vertex(b - side + up)
	_path_im.surface_add_vertex(a + side + up)
	_path_im.surface_add_vertex(b - side + up)
	_path_im.surface_add_vertex(a - side + up)


static func _vtx(im: ImmediateMesh, p: Vector3, lift: float, col: Color) -> void:
	im.surface_set_color(col)
	im.surface_add_vertex(p + Vector3(0.0, lift, 0.0))
