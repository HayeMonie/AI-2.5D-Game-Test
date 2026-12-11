extends Node3D
## BUG.35 诊断：windowed（有渲染驱动）下 MultiMesh 实例变换是否真的能写/读。
## headless 用 dummy RenderingServer，set/get 全是 identity，不能用来判定视觉终态。


func _ready() -> void:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	var box := BoxMesh.new()
	box.size = Vector3(0.6, 3.0, 3.0)
	mm.mesh = box
	mm.instance_count = 1
	var xf := Transform3D(Basis.IDENTITY, Vector3(10.0, 1.5, 0.0))
	mm.set_instance_transform(0, xf)
	var a := mm.get_instance_transform(0)
	print("[probe-win] normal   basis=%.4f origin=%s driver=%s" % [
		a.basis.x.length(), str(a.origin), DisplayServer.get_name()])
	var zero := Transform3D(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, xf.origin)
	mm.set_instance_transform(0, zero)
	var b := mm.get_instance_transform(0)
	print("[probe-win] zero-set basis=%.4f origin=%s" % [b.basis.x.length(), str(b.origin)])
	var far := Transform3D(Basis.IDENTITY, Vector3(0.0, -100000.0, 0.0))
	mm.set_instance_transform(0, far)
	var c := mm.get_instance_transform(0)
	print("[probe-win] far-set  basis=%.4f origin=%s" % [c.basis.x.length(), str(c.origin)])
	get_tree().quit(0)
