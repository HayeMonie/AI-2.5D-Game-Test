extends RefCounted
## Shared geometry for the library's measured walking surfaces, rails and lift cars.
## Batches the repeated nosings and posts by material rather than spawning a node per tread.
var _cube := BoxMesh.new()
var _materials: Dictionary = {}
var _unit_faces: Array = []

static func floor_finish(floor_number: int) -> Color:
	return Color("#a8a598") if floor_number % 2 else Color("#b0ada0")

func group(parent: Node, title: String) -> Node3D:
	var g := Node3D.new()
	g.name = title
	parent.add_child(g)
	return g

func material(color: Color, hint := false) -> StandardMaterial3D:
	var key := color.to_html() + ("/hint" if hint else "")
	if not _materials.has(key):
		var m := StandardMaterial3D.new()
		m.albedo_color = Color(color,0.38) if hint else color
		m.roughness = 0.76
		if hint or color.a<.999:
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_materials[key] = m
	return _materials[key]

func box_xf(at: Vector3, size: Vector3, basis := Basis.IDENTITY) -> Transform3D:
	return Transform3D(basis * Basis.from_scale(size), at)

func bar(a: Vector3, b: Vector3, width: float, height := -1.0) -> Transform3D:
	var z := (b-a).normalized()
	var x := Vector3.UP.cross(z)
	if x.length_squared()<0.001: x=Vector3.RIGHT
	x=x.normalized()
	var axis:=Basis(x,z.cross(x).normalized(),z)
	return box_xf((a+b)*0.5,Vector3(width,width if height<0 else height,a.distance_to(b)),axis)

func batches(parent:Node3D, title:String, shapes:Array, color:Color) -> MeshInstance3D:
	# append_from reads the source surface back for each tread and railing post.
	# Keep one CPU-side copy of the unit cube, then upload the complete batch once.
	if _unit_faces.is_empty():_unit_faces=_cube.get_mesh_arrays()
	var unit_v:PackedVector3Array=_unit_faces[Mesh.ARRAY_VERTEX]
	var unit_n:PackedVector3Array=_unit_faces[Mesh.ARRAY_NORMAL]
	var unit_uv:PackedVector2Array=_unit_faces[Mesh.ARRAY_TEX_UV]
	var unit_i:PackedInt32Array=_unit_faces[Mesh.ARRAY_INDEX]
	var vertices:=PackedVector3Array();var normals:=PackedVector3Array()
	var uvs:=PackedVector2Array();var indices:=PackedInt32Array()
	for xf:Transform3D in shapes:
		var offset:=vertices.size()
		vertices.append_array(xf*unit_v)
		var normal_basis:=xf.basis.inverse().transposed()
		for normal:Vector3 in unit_n:normals.append((normal_basis*normal).normalized())
		uvs.append_array(unit_uv)
		for index:int in unit_i:indices.append(index+offset)
	var mesh:=ArrayMesh.new()
	if not vertices.is_empty():
		var arrays:=[];arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX]=vertices;arrays[Mesh.ARRAY_NORMAL]=normals
		arrays[Mesh.ARRAY_TEX_UV]=uvs;arrays[Mesh.ARRAY_INDEX]=indices
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
	var vis:=MeshInstance3D.new()
	vis.name=title
	vis.mesh=mesh
	vis.material_override=material(color)
	vis.set_meta(&"qijuan_vertical_tint",color)
	parent.add_child(vis)
	return vis

func one(parent:Node3D,title:String,at:Vector3,size:Vector3,color:Color) -> MeshInstance3D:
	var vis:=MeshInstance3D.new()
	vis.name=title
	vis.mesh=_cube
	vis.material_override=material(color)
	vis.set_meta(&"qijuan_vertical_tint",color)
	vis.transform=box_xf(at,size)
	parent.add_child(vis)
	return vis

func solid(parent:Node3D,title:String) -> StaticBody3D:
	var b:=StaticBody3D.new()
	b.name=title
	b.collision_layer=1;b.collision_mask=0
	parent.add_child(b)
	return b

func box_shape(body:CollisionObject3D,at:Vector3,size:Vector3,basis:=Basis.IDENTITY) -> CollisionShape3D:
	var shape:=BoxShape3D.new();shape.size=size
	var cs:=CollisionShape3D.new()
	cs.shape=shape;cs.transform=Transform3D(basis,at)
	body.add_child(cs)
	return cs

func ramp_guard(body:StaticBody3D,a:Vector3,b:Vector3,width:float,height:float) -> void:
	# Vertical end faces, so neither sloped guard projects into the 180-degree landing.
	var quad:=PackedVector3Array()
	for p:Vector3 in [a,b]:
		for dx:float in [-width*0.5,width*0.5]:
			for dy:float in [-0.035,height]:quad.append(p+Vector3(dx,dy,0))
	var s:=ConvexPolygonShape3D.new();s.points=quad
	var n:=CollisionShape3D.new();n.shape=s;body.add_child(n)

func note(parent:Node3D,title:String,caption:String,at:Vector3,yaw:float,pixels:=0.008) -> Label3D:
	var l:=Label3D.new()
	l.name=title;l.text=caption;l.pixel_size=pixels;l.font_size=32;l.outline_size=5
	l.modulate=Color("#f0ecd8");l.outline_modulate=Color("#274945")
	l.double_sided=true;l.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	l.position=at;l.rotation.y=yaw
	parent.add_child(l)
	return l
