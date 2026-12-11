extends RefCounted
## The pilot's fields are world-space data used by the shader, foliage and water.
## They never move buildings or roads and need no external textures at runtime.
const Art := preload("res://games/duckov/scripts/level/forkland/pilot_ground_detail.gd")
const Grass := preload("res://games/duckov/scripts/level/forkland/pilot_grass_mesh.gd")
const SPEC := preload("res://games/duckov/data/levels/forkland_terrain/pilot/surface_pilot.tres")
const STREET := preload("res://games/duckov/data/levels/forkland_terrain/pilot/street.res")
const MARSH := preload("res://games/duckov/data/levels/forkland_terrain/pilot/marsh.res")
const SWARD := preload("res://games/duckov/data/levels/forkland_terrain/pilot/sward.res")
const WATER_SHADER := preload("res://games/duckov/data/levels/forkland_terrain/pilot/rain_pool.gdshader")
const COLOR_LAYERS := [
	preload("res://games/duckov/data/levels/forkland_terrain/pilot/color0.res"),
	preload("res://games/duckov/data/levels/forkland_terrain/pilot/color1.res"),
	preload("res://games/duckov/data/levels/forkland_terrain/pilot/color2.res"),
	preload("res://games/duckov/data/levels/forkland_terrain/pilot/color3.res"),
	preload("res://games/duckov/data/levels/forkland_terrain/pilot/color4.res"),
]
const RELIEF_LAYERS := [
	preload("res://games/duckov/data/levels/forkland_terrain/pilot/orm0.res"),
	preload("res://games/duckov/data/levels/forkland_terrain/pilot/orm1.res"),
	preload("res://games/duckov/data/levels/forkland_terrain/pilot/orm2.res"),
	preload("res://games/duckov/data/levels/forkland_terrain/pilot/orm3.res"),
	preload("res://games/duckov/data/levels/forkland_terrain/pilot/orm4.res"),
]
var dry := Rect2()
var wet := Rect2()
var _base_textures: Array = []

func _init() -> void:
	dry=_rect(SPEC.data.street_rect)
	wet=_rect(SPEC.data.wet_rect)

static func _rect(a: Array) -> Rect2:
	return Rect2(a[0],a[1],a[2],a[3])

static func _v4(r: Rect2) -> Vector4:
	return Vector4(r.position.x,r.position.y,r.size.x,r.size.y)

func offsets(half_world:int,cell:float,stride:int)->Dictionary:
	var out:={}
	var cols:=int(SPEC.data.grade_cols)
	var data:Array=SPEC.data.grade_delta
	var origin:=Vector2i((wet.position+Vector2.ONE*half_world)/cell)
	for z in int(SPEC.data.grade_rows):
		for x in cols:
			var d:=float(data[z*cols+x])
			if absf(d)>.002:
				out[(origin.y+z)*stride+origin.x+x]=d
	return out

static func _weight(p:Vector2,r:Rect2,fade:float)->float:
	var d:=(p-r.position).min(r.end-p)
	return smoothstep(0.,fade,minf(d.x,d.y))

func replaces_scatter(p:Vector2,phase:float)->bool:
	return maxf(_weight(p,dry,9.),_weight(p,wet,8.))>phase

static func _array_texture(images:Array)->Texture2DArray:
	var src:Array[Image]=[]
	src.assign(images)
	var tex:=Texture2DArray.new()
	return tex if tex.create_from_images(src)==OK else null

## Low rock shelves frame the hollow on its outer banks. Their faces are
## present on dedicated servers too and feed the same local navigation bake.
func install_outcrops(field:Node3D) -> void:
	var geology:=Node3D.new()
	geology.name="PilotGeology"
	field.add_child(geology)
	var meshes:Array[ArrayMesh]=[]
	for i in 4: meshes.append(Art.shale(1844+i*133))
	var rows:=[
		[-212.3,197.0,1.95,.89,1.21,-.4],[-210.2,195.7,1.56,.65,.92,-.68],
		[-213.8,198.7,.80,.36,.61,-.51],[-208.9,195.0,.80,.38,.63,-.71],
		[-199.2,206.2,1.54,.75,.88,-.44],[-197.7,205.7,.87,.41,.70,-.71],
		[-191.6,208.2,1.22,.53,.80,-.21],[-190.3,207.8,.65,.28,.49,-.67],
		[-219.1,190.4,1.48,.69,.92,-.5],[-217.6,190.0,.70,.35,.64,-.78]]
	for i in rows.size():
		var row:Array=rows[i]
		var mesh:=meshes[i%4]
		var body:=StaticBody3D.new()
		body.name="Shale%02d"%i
		body.position=Vector3(row[0],field.height_at(row[0],row[1]),row[1])
		body.rotation.y=float(row[5])
		geology.add_child(body)
		# Bake the scale into the shape; Jolt does not need scaled static bodies.
		var scale:=Vector3(row[2],row[3],row[4])
		var faces:=mesh.get_faces()
		for j in faces.size(): faces[j]*=scale
		var shape:=ConcavePolygonShape3D.new()
		shape.backface_collision=true
		shape.set_faces(faces)
		var collider:=CollisionShape3D.new()
		collider.shape=shape
		body.add_child(collider)
		if DisplayServer.get_name()!="headless":
			var rock:=MeshInstance3D.new()
			rock.mesh=mesh
			rock.scale=scale
			body.add_child(rock)

func setup(field:Node3D, material:ShaderMaterial, noise:Texture2D)->bool:
	var colors:=_array_texture(COLOR_LAYERS)
	var relief:=_array_texture(RELIEF_LAYERS)
	if colors==null or relief==null: return false
	var street:=ImageTexture.create_from_image(STREET)
	var marsh:=ImageTexture.create_from_image(MARSH)
	_base_textures=[colors,relief,street,marsh]
	material.set_shader_parameter("pilot_colors",colors)
	material.set_shader_parameter("pilot_relief",relief)
	material.set_shader_parameter("pilot_street_mask",street)
	material.set_shader_parameter("pilot_marsh_mask",marsh)
	material.set_shader_parameter("pilot_sward", ImageTexture.create_from_image(SWARD))
	material.set_shader_parameter("pilot_street_rect",_v4(dry))
	material.set_shader_parameter("pilot_marsh_rect",_v4(wet))
	material.set_shader_parameter("pilot_enabled",true)
	var root:=Node3D.new()
	root.name="SurfacePilots"
	field.add_child(root)
	for i in SPEC.data.pools.size():
		var pool:Dictionary=SPEC.data.pools[i]
		var at:=Vector2(pool.xz[0],pool.xz[1])
		var water:=MeshInstance3D.new()
		var plane:=PlaneMesh.new()
		plane.size=Vector2(pool.size[0],pool.size[1])
		water.mesh=plane
		var shader:=ShaderMaterial.new()
		shader.shader=WATER_SHADER
		shader.set_shader_parameter("margin_map",marsh)
		shader.set_shader_parameter("wave_detail",noise)
		shader.set_shader_parameter("map_rect",_v4(wet))
		shader.set_shader_parameter("basin_center",at)
		shader.set_shader_parameter("basin_shape",Vector3(pool.shape[0],pool.shape[1],pool.shape[2]))
		water.material_override=shader
		water.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		water.name="ShallowPool%d"%i
		water.position=Vector3(at.x,pool.level,at.y)
		root.add_child(water)
	var verge := Grass.material(Grass.Kind.VERGE)
	var sedge := Grass.material(Grass.Kind.SEDGE)
	var forms: Array[Mesh] = [Grass.build(Grass.Kind.VERGE, 0, verge),
		Grass.build(Grass.Kind.SEDGE, 0, sedge), Grass.build(Grass.Kind.FORB, 0, Grass.material(Grass.Kind.FORB)),
		Art.stone(), Grass.build(Grass.Kind.VERGE, 1, verge), Grass.build(Grass.Kind.SEDGE, 1, sedge)]
	_dress(field,root,forms,dry,false)
	_dress(field,root,forms,wet,true)
	_drains(field,root)
	return true

static func _sample(im:Image,r:Rect2,p:Vector2)->Color:
	var k:Vector2i=Vector2i((p-r.position)/r.size*Vector2(im.get_size()))
	return im.get_pixelv(k.clamp(Vector2i.ZERO,im.get_size()-Vector2i.ONE))

func _dress(field:Node3D,root:Node3D,forms:Array[Mesh],area:Rect2,marsh:bool)->void:
	var stride:=28
	var cover := FastNoiseLite.new()
	cover.seed = 21653
	cover.frequency = .31
	cover.fractal_octaves = 2
	for iz in range(floori(area.position.y/stride),ceili(area.end.y/stride)):
		for ix in range(floori(area.position.x/stride),ceili(area.end.x/stride)):
			var rng:=RandomNumberGenerator.new()
			rng.seed=hash(Vector3i(ix,iz,1027))
			var groups:=[[],[],[],[],[],[]]
			for j in (1870 if marsh else 1340):
				var p:=(Vector2(ix,iz)+Vector2(rng.randf(),rng.randf()))*stride
				if rng.randf()>=_weight(p,area,8. if marsh else 9.): continue
				var w:Color=field.weight_at(p.x,p.y)
				var ctl:=_sample(MARSH if marsh else STREET,area,p)
				var clusters:=clampf(.46+.26*sin(p.x*.68+p.y*.17)+.23*cos(p.y*.93-p.x*.11)+.15*sin(p.x*1.95+p.y*.73),0.,1.)
				var kind:=0
				if marsh:
					if ctl.a>.035 or w.r>.27 or w.g>.44: continue
					if ctl.b>.34 and rng.randf()<.60: kind=3
					elif ctl.r>.83 and rng.randf()<.79: continue
					elif ctl.g>.23 and rng.randf()<.68: kind=1
					elif rng.randf()<.24: kind=2
					if rng.randf()>clampf(.10+clusters*1.05+ctl.g*.74,0.,1.): continue
				else:
					if ctl.r>.15 or (w.r>.44 and ctl.a<.27) or w.g>.58: continue
					if ctl.a>.22 and rng.randf()<.65: kind=3
					elif w.b<.32 or rng.randf()>.08+clusters*.97: continue
					elif rng.randf()<.16: kind=2
				var scale:=rng.randf_range(.46,1.17)
				var basis:=Basis(Vector3.UP,rng.randf()*TAU).scaled_local(Vector3(scale*1.10,scale*rng.randf_range(.70,1.05),scale))
				if kind != 3:
					# Preserve the fixed pebble layout and the original sample boundary.
					# Patch vigour changes the size and lean of shoots, not the terrain.
					if (marsh and ctl.a > .022) or (not marsh and (w.r > .29 or ctl.r > .10)):
						continue
					var patch := smoothstep(-.48,.50,cover.get_noise_2d(p.x,p.y))
					var form := (hash(Vector2i(roundi(p.x*17.),roundi(p.y*17.))) & 1023) / 1024.0
					if kind == 2 and form > (.43 if marsh else .25): kind = 0
					if kind < 2 and form > .48: kind += 4
					var damp := clampf(ctl.g*.65+ctl.r*.35,0.,1.) if marsh else 0.
					var turf_height := lerpf(.54,1.09,patch)*lerpf(.89,1.13,damp)
					var width := lerpf(1.11,1.58,patch)
					# Spread-out shoots need a shared footing on the tilted banks.
					var dx: float = field.height_at(p.x+.30,p.y)-field.height_at(p.x-.30,p.y)
					var dz: float = field.height_at(p.x,p.y+.30)-field.height_at(p.x,p.y-.30)
					var up := Vector3(-dx,.60,-dz).normalized()
					basis = Basis(Quaternion(Vector3.UP,up))*basis.scaled_local(Vector3(width,turf_height,width*.94))
				var at:=Vector3(p.x,float(field.height_at(p.x,p.y))-.012,p.y)
				groups[kind].append(Transform3D(basis,at))
			for kind in forms.size():
				var rows:Array=groups[kind]
				if rows.is_empty(): continue
				var mm:=MultiMesh.new()
				mm.transform_format=MultiMesh.TRANSFORM_3D
				mm.mesh=forms[kind]
				mm.instance_count=rows.size()
				for j in rows.size(): mm.set_instance_transform(j,rows[j])
				var node:=MultiMeshInstance3D.new()
				node.multimesh=mm
				# Sedge and the taller verge form cast grass shadows; short ground
				# cover stays in the cheaper opaque pass.
				node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_DOUBLE_SIDED if kind in [1,4,5] else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				root.add_child(node)

func _drains(field:Node3D,root:Node3D)->void:
	var mesh:=Art.drain()
	for row in [[55.8,94.55,-.08],[32.6,96.55,0.],[65.5,78.,1.57],[-4.5,101.6,.07],[86.1,89.9,-.25]]:
		var x:=float(row[0]);var z:=float(row[1]);var a:=float(row[2])
		var nearx:float=field.height_at(x+.4,z)-field.height_at(x-.4,z)
		var nearz:float=field.height_at(x,z+.4)-field.height_at(x,z-.4)
		var up:=Vector3(-nearx/.8,1.,-nearz/.8).normalized()
		var axis:=Vector3(cos(a),0.,sin(a)).slide(up).normalized()
		var grate:=MeshInstance3D.new()
		grate.mesh=mesh
		grate.transform=Transform3D(Basis(axis,up,axis.cross(up)),Vector3(x,field.height_at(x,z)+.007,z))
		grate.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(grate)
