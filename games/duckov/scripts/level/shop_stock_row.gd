@tool
extends MultiMeshInstance3D
## Permanent display merchandise. The four authored slots describe the shelf layout,
## independent of the fixture's searchable inventory and the player's field of view.

@export var product: Mesh:
	set(value):
		product = value
		_refresh()
@export_flags("1", "2", "3", "4") var stock_mask := 15:
	set(value):
		stock_mask = value & 15
		_refresh()
@export_range(0.05, 0.5, 0.005, "suffix:m") var pitch := 0.17:
	set(value):
		pitch = value
		_refresh()
@export var label_tint := Color.WHITE:
	set(value):
		label_tint = value
		_refresh()


func _ready() -> void:
	_refresh()


func _refresh() -> void:
	if not is_inside_tree():
		return
	if product == null:
		multimesh = null
		return
	var row := MultiMesh.new()
	row.transform_format = MultiMesh.TRANSFORM_3D
	row.use_colors = true
	row.mesh = product
	var slots: Array[int] = []
	for i in 4:
		if stock_mask & (1 << i):
			slots.append(i)
	row.instance_count = slots.size()
	for i in slots.size():
		var offset := Vector3((slots[i] - 1.5) * pitch, 0.0, 0.0)
		row.set_instance_transform(i, Transform3D(Basis.IDENTITY, offset))
		row.set_instance_color(i, label_tint)
	multimesh = row
