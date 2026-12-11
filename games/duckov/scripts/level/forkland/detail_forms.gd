extends RefCounted
# Low dressing only: centimetre-scale shale tabs and split dry sedge. No body/collider.
static func form(k:int)->ArrayMesh:
	var v:=PackedVector3Array();var co:=PackedColorArray();var ix:=PackedInt32Array()
	if k==0:
		var rim:=[Vector2(-.32,.06),Vector2(-.17,.19),Vector2(.17,.16),Vector2(.32,.04),Vector2(.23,-.13),Vector2(.02,-.17),Vector2(-.25,-.11)]
		for band in 3:
			for i in rim.size():
				var p:Vector2=rim[i];var sc:float=[1.,1.01,.74][band]
				v.append(Vector3(p.x*sc+band*.012,[-.022,.028,.067][band]+.009*sin(i*3.1),p.y*sc));co.append([Color(.115,.107,.085),Color(.24,.22,.16),Color(.29,.265,.20)][band])
		v.append(Vector3(.034,.092,-.007));co.append(Color(.32,.29,.215))
		for i in 7:
			var j:=(i+1)%7
			for k2 in 2:ix.append_array(PackedInt32Array([k2*7+i,k2*7+j,(k2+1)*7+i,k2*7+j,(k2+1)*7+j,(k2+1)*7+i]))
			ix.append_array(PackedInt32Array([14+i,14+j,21]))
	else:
		for j in 8:
			var a:=j*2.39996;var h:=.19+.12*(.5+.5*sin(j*7.));var w:=.021;var d:=Vector3(cos(a),0,sin(a));var side:=Vector3(-d.z,0,d.x)*w;var b:=d*.035;var mid:=b+d*.048+Vector3.UP*h*.65
			var f:=v.size();v.append_array(PackedVector3Array([b-side,b+side,mid-side*.7,mid+side*.7,b+d*.14+Vector3.UP*h]));co.append_array(PackedColorArray([Color(.082,.10,.055),Color(.09,.105,.05),Color(.19,.19,.083),Color(.19,.185,.079),Color(.29,.27,.13)]))
			ix.append_array(PackedInt32Array([f,f+2,f+1,f+1,f+2,f+3,f+2,f+4,f+3]))
	var no:=PackedVector3Array();no.resize(v.size());no.fill(Vector3.UP)
	var a:=[];a.resize(Mesh.ARRAY_MAX);a[Mesh.ARRAY_VERTEX]=v;a[Mesh.ARRAY_NORMAL]=no;a[Mesh.ARRAY_COLOR]=co;a[Mesh.ARRAY_INDEX]=ix
	var mesh:=ArrayMesh.new();mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,a)
	var mat:=StandardMaterial3D.new();mat.vertex_color_use_as_albedo=true;mat.cull_mode=BaseMaterial3D.CULL_DISABLED;mat.roughness=.96;mat.metallic_specular=.12;mesh.surface_set_material(0,mat);return mesh

