extends RefCounted
const FINISH := preload("res://games/duckov/data/levels/forkland_terrain/pilot/ground_dressing.gdshader")
## Small silhouettes for the pilot patches. Sizes are in metres; grass, leaves
## and stones are ground dressing and never block movement.
static func _t(st: SurfaceTool, a: Vector3,b: Vector3,c: Vector3, ca: Color,cb: Color,cc: Color, n: Vector3) -> void:
	for v in [[a,ca],[b,cb],[c,cc]]:
		st.set_color(v[1])
		st.set_normal(n)
		st.add_vertex(v[0])

static func stone() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed = 88624
	var dark:=Color("#625f53").srgb_to_linear()
	var light:=Color("#a19882").srgb_to_linear()
	var rim:=PackedVector3Array()
	for i in 7:
		var a:=TAU*i/7.
		var r:=rng.randf_range(.72,1.15)
		rim.append(Vector3(.23*r*cos(a),.016*r,.155*r*sin(a)))
	for i in 7:
		var a:=rim[i]
		var b:=rim[(i+1)%7]
		var top:=Vector3(-.035,.085,.012)
		var n:=(top-a).cross(b-a).normalized()
		if n.y<0.: n=-n
		_t(st,a,top,b,dark.lerp(light,.45),light,dark.lerp(light,.64),n)
		_t(st,a,a-Vector3.UP*.055,b,dark,dark,dark,n)
	var mesh:=st.commit()
	var mat:=ShaderMaterial.new()
	mat.shader=FINISH
	mat.set_shader_parameter("vegetation",false)
	mesh.surface_set_material(0,mat)
	return mesh

## Fractured low shale: common rim, two ledges and a tilted cap. Winding is
## clockwise from the outside; collision and rendering use the same triangles.
static func shale(seed_value:int)->ArrayMesh:
	var rng:=RandomNumberGenerator.new()
	rng.seed=seed_value
	var st:=SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var bands:=[[],[],[],[]]
	var count:=9
	var phase:=rng.randf()*TAU
	for i in count:
		var angle:float=TAU*i/count+phase+rng.randf_range(-.10,.10)
		var dx:=cos(angle)*rng.randf_range(.82,1.13)
		var dz:=sin(angle)*rng.randf_range(.79,1.13)
		var shelf:=rng.randf_range(.00,.20)
		for j in 4:
			var scales:float=[.69,1.,.92,.68][j]
			var h:float=[-.24,.16,.42,.78][j]
			bands[j].append(Vector3(dx*scales+.13*j/3.,h+shelf+.12*dx,dz*scales-.10*j/3.))
	var top:=Vector3(.09,.90,-.17)
	var low:=Color("#575c56").srgb_to_linear()
	var high:=Color("#aaab91").srgb_to_linear()
	for i in count:
		var k:=(i+1)%count
		var fleck:=rng.randf_range(-.11,.12)
		for j in 3:
			var a:Vector3=bands[j][i];var b:Vector3=bands[j][k]
			var c:Vector3=bands[j+1][i];var d:Vector3=bands[j+1][k]
			var n:=(c-a).cross(b-a).normalized()
			if n.dot(Vector3(a.x,0,a.z))<0.: n=-n
			var tint:=low.lerp(high,clampf([.12,.38,.63][j]+fleck,0.,1.))
			_t(st,a,b,c,tint,tint,tint,n)
			_t(st,b,d,c,tint,tint,tint,n)
		var a:Vector3=bands[3][i];var b:Vector3=bands[3][k]
		var n:=(top-a).cross(b-a).normalized()
		if n.y<0.: n=-n
		var tint:=low.lerp(high,.76+fleck)
		_t(st,a,b,top,tint,tint,tint,n)
	var mesh:=st.commit()
	var mat:=ShaderMaterial.new()
	mat.shader=FINISH
	mat.set_shader_parameter("vegetation",false)
	mesh.surface_set_material(0,mat)
	return mesh

static func drain() -> ArrayMesh:
	var st:=SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var edge:=Color("#777466").srgb_to_linear()
	var steel:=Color("#595b55").srgb_to_linear()
	var inlay:=Color("#292c2a").srgb_to_linear()
	_plate(st,Vector2.ZERO,Vector2(.96,.49),.018,edge)
	_plate(st,Vector2.ZERO,Vector2(.89,.42),.020,inlay)
	for i in 10:
		_plate(st,Vector2(-.393+i*.087,0),Vector2(.044,.394),.027,steel)
	_plate(st,Vector2.ZERO,Vector2(.89,.042),.030,steel)
	var mesh:=st.commit()
	var mat:=StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo=true
	mat.cull_mode=BaseMaterial3D.CULL_DISABLED
	mat.metallic=.28
	mat.roughness=.69
	mesh.surface_set_material(0,mat)
	return mesh

static func _plate(st: SurfaceTool, p:Vector2,s:Vector2,y:float,c:Color)->void:
	s*=.5
	var a:=Vector3(p.x-s.x,y,p.y-s.y)
	var b:=Vector3(p.x+s.x,y,p.y-s.y)
	var d:=Vector3(p.x-s.x,y,p.y+s.y)
	var e:=Vector3(p.x+s.x,y,p.y+s.y)
	_t(st,a,b,d,c,c,c,Vector3.UP)
	_t(st,b,e,d,c,c,c,Vector3.UP)
