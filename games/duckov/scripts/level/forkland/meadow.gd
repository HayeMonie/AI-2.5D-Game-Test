extends RefCounted
# Same height class and root/tip gradient as the game; split the silhouette into four uneven leaves.
static func build() -> ArrayMesh:
	var v:=PackedVector3Array();var uv:=PackedVector2Array();var ns:=PackedVector3Array()
	var idx:=PackedInt32Array();var colors:=PackedColorArray()
	var variant := [[-0.13,-0.016,1.25,0.33,0.074,0.12],[0.035,-0.015,2.48,0.58,0.065,0.115],[0.012,0.025,5.75,0.45,0.073,0.16],[0.036,-0.045,4.35,0.29,0.050,0.10]]
	for q in variant:
		var pos:=Vector3(q[0],0,q[1]);var a:float=q[2];var h:float=q[3];var w:float=q[4];var lean:float=q[5]
		var dx:=Vector3(cos(a),0,sin(a));var side:=Vector3(-sin(a),0,cos(a))
		var origin:=v.size();var mid:=pos+dx*lean*.31+Vector3.UP*h*.51
		var pts:=[pos-side*w*.56,pos+side*w*.56,mid-side*w*.56,mid+dx*.022,mid+side*w*.56,pos+dx*lean+Vector3.UP*h]
		var coords:=[Vector2(.12,0),Vector2(.88,0),Vector2(.18,.51),Vector2(.5,.51),Vector2(.82,.51),Vector2(.5,1)]
		for i in range(6):
			v.append(pts[i]);uv.append(coords[i]);colors.append(Color.WHITE)
			ns.append((Vector3.UP*.88-dx*.22+side*(-.22 if i in [0,2] else .17)).normalized())
		for i in [0,2,3,0,3,1,1,3,4,2,5,3,3,5,4]:idx.append(origin+i)
	var arr:=[];arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX]=v;arr[Mesh.ARRAY_NORMAL]=ns;arr[Mesh.ARRAY_TEX_UV]=uv;arr[Mesh.ARRAY_COLOR]=colors;arr[Mesh.ARRAY_INDEX]=idx
	var mesh:=ArrayMesh.new();mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arr);return mesh

