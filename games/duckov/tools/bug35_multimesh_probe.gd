extends SceneTree
## BUG.35 诊断：确认 MultiMesh 写入"零基 / 远端"终态后 get 回来是什么，
## 用来判断"破坏后模型复现"是不是变换编码本身造成的。


func _initialize() -> void:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	var box := BoxMesh.new()
	box.size = Vector3(0.6, 3.0, 3.0)
	mm.mesh = box
	mm.instance_count = 1
	var xf := Transform3D(Basis.IDENTITY, Vector3(10.0, 1.5, 0.0))
	mm.set_instance_transform(0, xf)
	var a := mm.get_instance_transform(0)
	print("[probe] normal   basis=%.4f origin=%s" % [a.basis.x.length(), str(a.origin)])
	var zero := Transform3D(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, xf.origin)
	mm.set_instance_transform(0, zero)
	var b := mm.get_instance_transform(0)
	print("[probe] zero-set basis=%.4f origin=%s" % [b.basis.x.length(), str(b.origin)])
	var far := Transform3D(Basis.IDENTITY, Vector3(0.0, -100000.0, 0.0))
	mm.set_instance_transform(0, far)
	var c := mm.get_instance_transform(0)
	print("[probe] far-set  basis=%.4f origin=%s" % [c.basis.x.length(), str(c.origin)])
	var small := Transform3D(Basis.IDENTITY.scaled(Vector3(0.0001, 0.0001, 0.0001)), xf.origin)
	mm.set_instance_transform(0, small)
	var d := mm.get_instance_transform(0)
	print("[probe] small-set basis=%.8f origin=%s" % [d.basis.x.length(), str(d.origin)])
	quit(0)
