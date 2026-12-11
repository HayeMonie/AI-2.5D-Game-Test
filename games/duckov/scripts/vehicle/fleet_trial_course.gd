extends Node3D
## The asphalt is a flat visual ribbon; the pad, rumble pads and ramps have physical surfaces.

const START := Vector3(-12, .06, -17)
const AIR_START := Vector3(104,.08,-94)
var _materials := {}


func _mat(color: String) -> StandardMaterial3D:
	if not _materials.has(color):
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(color)
		mat.roughness = .92
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		_materials[color] = mat
	return _materials[color]


func _box(pos: Vector3, dims: Vector3, color: String, solid := false) -> MeshInstance3D:
	var host: Node3D = self
	if solid:
		var body := StaticBody3D.new()
		add_child(body)
		body.position = pos
		var cs := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = dims
		cs.shape = shape
		body.add_child(cs)
		host = body
	var mi := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = dims
	mi.mesh = mesh
	mi.material_override = _mat(color)
	host.add_child(mi)
	if not solid: mi.position = pos
	return mi


func _ribbon(points: PackedVector3Array, width: float, height: float, color: String) -> void:
	var mesh := ImmediateMesh.new()
	mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP, _mat(color))
	var n := points.size()
	for i in n+1:
		var p := points[i%n] + Vector3.UP*height
		var tangent := (points[(i+1)%n]-points[posmod(i-1,n)]).normalized()
		var offset := Vector3(tangent.z,0,-tangent.x)*width*.5
		mesh.surface_set_normal(Vector3.UP)
		mesh.surface_add_vertex(p+offset)
		mesh.surface_set_normal(Vector3.UP)
		mesh.surface_add_vertex(p-offset)
	mesh.surface_end()
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)


func _circuit(radius: float) -> PackedVector3Array:
	var line := PackedVector3Array()
	for i in 49:
		var a := PI*i/48
		line.append(Vector3(-cos(a)*radius,0,22+sin(a)*radius))
	for i in 49:
		var a := PI*i/48
		line.append(Vector3(cos(a)*radius,0,-22-sin(a)*radius))
	return line


func _pad(x: float,z: float,width: float,length: float,height: float) -> void:
	var body := StaticBody3D.new()
	add_child(body)
	body.position = Vector3(x,0,z)
	var h := length*.5
	var w := width*.5
	var profile := [Vector2(-h,-.015),Vector2(-h+.02,.007),Vector2(-h*.38,height),Vector2(h*.38,height),Vector2(h-.02,.007),Vector2(h,-.015)]
	var points := PackedVector3Array()
	for side in [-w,w]:
		for p: Vector2 in profile: points.append(Vector3(side,p.y,p.x))
	var cs := CollisionShape3D.new()
	var shape := ConvexPolygonShape3D.new()
	shape.points = points
	cs.shape=shape
	body.add_child(cs)
	var mesh := ImmediateMesh.new()
	mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES,_mat("b28d52"))
	for n in 5:
		var normal := (points[n+1]-points[n]).cross(points[n+6]-points[n]).normalized()
		for i in [n,n+1,n+6,n+1,n+7,n+6]:
			mesh.surface_set_normal(normal)
			mesh.surface_add_vertex(points[i])
	for side in [0,6]:
		for n in range(1,5):
			for i in [side,side+n,side+n+1]:
				mesh.surface_set_normal(Vector3.LEFT if side==0 else Vector3.RIGHT)
				mesh.surface_add_vertex(points[i])
	mesh.surface_end()
	var part:=MeshInstance3D.new()
	part.mesh=mesh
	body.add_child(part)


func _sign(pos: Vector3, content: String) -> void:
	_box(pos+Vector3.UP*.66,Vector3(.10,1.32,.10),"354b4b")
	var label:=Label3D.new()
	add_child(label)
	label.position=pos+Vector3.UP*1.5
	label.text=content
	label.font_size=42
	label.pixel_size=.010
	label.modulate=Color("fff0be")
	label.outline_size=12
	label.outline_modulate=Color("293a38")
	label.billboard=BaseMaterial3D.BILLBOARD_ENABLED


func _ready() -> void:
	_box(Vector3(0,-.22,0),Vector3(145,.44,155),"718679",true)
	_ribbon(_circuit(12),9.8,.012,"475351")
	for radius in [7.4,16.6]: _ribbon(_circuit(radius),.10,.019,"e0dbb7")
	for x in [-12.0,12.0]:
		for z in range(-20,23,5):
			_box(Vector3(x,.02,z),Vector3(.10,.014,1.45),"b8bba4")
	for i in 16:
		for j in 2:
			_box(Vector3(-16.5+.6*i,.026,-14+.55*j),Vector3(.59,.016,.54),"dad6b9" if (i+j)%2==0 else "344345")
	for i in 4:
		var z := -14.0+10.0*i
		_box(Vector3(-16,.027,z),Vector3(1.15,.014,.1),"e9c48a")
		_sign(Vector3(-18.2,0,z),"%02d m" % (i*10))
	for i in 3:
		var x := 10.25 if i%2==0 else 13.75
		_pad(x,9.0-i*4.5,2.25,2.0,.22)
	_pad(12,-11,7.2,8,.70)
	for i in 4:
		var p:=Vector3(-12+(-2.5 if i%2==0 else 2.5),0,5.0+i*4.4)
		_box(p+Vector3.UP*.25,Vector3(.46,.5,.46),"c08345",true)
		_box(p+Vector3.UP*.35,Vector3(.47,.12,.47),"ece1b5")
	_sign(Vector3(-5.7,0,9),"02  绕桩")
	_sign(Vector3(18.4,0,7),"03  错位坎")
	_sign(Vector3(18.4,0,-13),"04  缓坡")
	_sign(Vector3(-5.2,0,-18),"01  起点")
	for x in [-4.0,.0,4.0]:
		_box(Vector3(x,.018,-10),Vector3(.11,.014,9),"d3cfad")
	_box(Vector3(0,.018,-14.45),Vector3(8,.014,.11),"d3cfad")
	for i in 16:
		var x:float=-43.0 if i%2==0 else 43.0
		var z:float=-47+floori(i/2.0)*13.0
		_box(Vector3(x,.52,z),Vector3(.7,1.04,.7),"566967")
	for x in [-45.0,45.0]:
		_box(Vector3(x,.9,0),Vector3(.35,1.8,106),"5d706b",true)
	for z in [-53.0,53.0]:
		_box(Vector3(0,.9,z),Vector3(90,1.8,.35),"5d706b",true)
	# Beyond the ground course fencing: continuous, level runway and clear approaches.
	_box(Vector3(AIR_START.x,-.25,0),Vector3(35,.50,550),"475351",true)
	for x in [AIR_START.x-14,AIR_START.x+14]:
		_box(Vector3(x,.014,0),Vector3(.14,.018,530),"e0dbb7")
	for z in range(-253,254,14):
		_box(Vector3(AIR_START.x,.014,z),Vector3(.30,.018,6),"e2dfcd")
	_sign(Vector3(AIR_START.x+19,0,-94),"AIR  /  飞行试驾")
