extends RefCounted
## Small banks of opaque, indexed ribbon blades. UV.x is across the leaf and
## UV.y is its length; UV2 carries ageing and per-blade colour variation.
const LEAF_SHADER := preload("res://games/duckov/data/levels/forkland_terrain/pilot/grass_blade.gdshader")
enum Kind { VERGE, SEDGE, FORB }

var vertices := PackedVector3Array()
var normals := PackedVector3Array()
var texcoords := PackedVector2Array()
var marks := PackedVector2Array()
var triangles := PackedInt32Array()

static func material(kind: Kind) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = LEAF_SHADER
	mat.set_shader_parameter("species", int(kind))
	return mat

static func build(kind: Kind, variant: int, mat: ShaderMaterial) -> ArrayMesh:
	var clump = new()
	var rng := RandomNumberGenerator.new()
	rng.seed = 39719 + int(kind) * 1019 + variant * 907
	if kind == Kind.FORB:
		clump._herbs(rng)
	else:
		clump._grass(rng, kind == Kind.SEDGE, variant)
	var buffers := []
	buffers.resize(Mesh.ARRAY_MAX)
	buffers[Mesh.ARRAY_VERTEX] = clump.vertices
	buffers[Mesh.ARRAY_NORMAL] = clump.normals
	buffers[Mesh.ARRAY_TEX_UV] = clump.texcoords
	buffers[Mesh.ARRAY_TEX_UV2] = clump.marks
	buffers[Mesh.ARRAY_INDEX] = clump.triangles
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, buffers)
	mesh.surface_set_material(0, mat)
	return mesh

func _grass(rng: RandomNumberGenerator, sedge: bool, variant: int) -> void:
	var crowns := 4 if sedge else 6
	var spread := (0.20 if sedge else 0.33) * (1.0 if variant == 0 else 1.24)
	# Each shoot has its own base, lean and age. A patch grows in a loose fan,
	# not as identical blades radiating from a single pole.
	for shoot in crowns:
		var crown := Vector3(rng.randf_range(-spread, spread), 0, rng.randf_range(-spread, spread)*.65)
		var heading := rng.randf_range(-PI, PI)
		var stature := rng.randf_range(.76, 1.18)
		for blade in (7 if sedge else 5):
			var angle := heading + rng.randf_range(-1.85, 1.85)
			var foot := crown + Vector3(rng.randf_range(-.055,.055), 0, rng.randf_range(-.055,.055))
			var h := (rng.randf_range(.30,.71) if sedge else rng.randf_range(.12,.34)) * stature
			var width := rng.randf_range(.008,.015) if sedge else rng.randf_range(.009,.019)
			var age := rng.randf()
			var spread_ratio := rng.randf_range(.24,.64) if sedge else rng.randf_range(.48,1.06)
			_ribbon(foot, angle, h, h*spread_ratio, width, rng.randf_range(.035,.24) + age*.14,
				rng.randf_range(-.72,.72), Vector2(age, rng.randf()), false)
		if sedge and shoot == 1 and variant == 1:
			# A single restrained, mature spike amongst the leaves.
			var base := crown
			var h := .57 * stature
			_ribbon(base, heading, h, .065, .006, 0., .15, Vector2(.88,.55), false)
			var tip := base + Vector3(cos(heading)*.065,h,sin(heading)*.065)
			_ribbon(tip, heading, .083, .017, .013, .04, .09, Vector2(.99,.42), true)

func _herbs(rng: RandomNumberGenerator) -> void:
	# Opposed leaves at different heights replace the flat star-shaped rosettes.
	for shoot in 3:
		var foot := Vector3(rng.randf_range(-.16,.16), 0, rng.randf_range(-.14,.14))
		var ang := rng.randf_range(0, TAU)
		var h := rng.randf_range(.13,.27)
		_ribbon(foot,ang,h,.035,.008,.08,.24,Vector2(.13,rng.randf()),false)
		for pair in 3:
			var t := .19 + pair*.23
			var branch := foot + Vector3(cos(ang)*.035*t*t,h*t,sin(ang)*.035*t*t)
			for side in 2:
				var yaw := ang+pair*1.36+side*PI+rng.randf_range(-.28,.28)
				_ribbon(branch,yaw,.072+.04*t,.14-.04*t,rng.randf_range(.020,.030),
					.38,rng.randf_range(-.44,.44),Vector2(rng.randf()*.47,rng.randf()),true)

func _ribbon(base: Vector3, ang: float, h: float, reach: float, width: float,
		droop: float, twist: float, pigment: Vector2, oval: bool) -> void:
	var f := Vector3(cos(ang),0,sin(ang))
	var crosswise := Vector3(-f.z,0,f.x)
	var first := vertices.size()
	for row in 4:
		var t: float = [0., .34, .72, 1.][row]
		var center := base + f*(reach*t*(.22+.78*t)) + crosswise*(twist*reach*t*t*.21)
		center.y += h*(t+.20*sin(PI*t)-droop*t*t*t)
		var side := crosswise.rotated(Vector3.UP, twist*t)
		side.y = .30*sin(t*2.7+twist)
		side = side.normalized()
		var span: float = ([.19,1.,.68,0.] if oval else [.62,1.,.57,0.])[row]*width
		for j in (1 if row == 3 else 2):
			var u := .5 if row == 3 else float(j)
			var s := 2.*u-1.
			vertices.append(center + side*span*s)
			normals.append((Vector3.UP - f*(.37-.33*t) + side*(s*.28)).normalized())
			texcoords.append(Vector2(u,t))
			marks.append(pigment)
	triangles.append_array(PackedInt32Array([first,first+2,first+1,first+1,first+2,first+3,
		first+2,first+4,first+3,first+3,first+4,first+5,first+4,first+6,first+5]))
