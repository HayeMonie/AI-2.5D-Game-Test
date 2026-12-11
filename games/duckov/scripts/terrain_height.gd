class_name TerrainHeight
extends Resource
## 地形高度场资源（由 tools/bake_terrain.gd 烘焙）。
## world_rect 是 XZ 平面上的矩形：position = (x0, z0)，size = (x 方向长度, z 方向长度)。
## heights 行优先存放，行沿 Z、列沿 X，一共 width × depth 个采样点，间距 cell_size；
## 第 (i, j) 个采样点对应世界坐标 (x0 + i * cell_size, z0 + j * cell_size)。

@export var world_rect := Rect2()
@export var cell_size := 2.0
@export var width := 0
@export var depth := 0
@export var heights := PackedFloat32Array()
@export var anti_diagonal := false


func _init(p_rect := Rect2(), p_cell := 2.0, p_heights := PackedFloat32Array(),
		p_width := 0, p_depth := 0) -> void:
	world_rect = p_rect
	cell_size = p_cell
	heights = p_heights
	width = p_width if p_width > 0 else maxi(int(round(p_rect.size.x / p_cell)) + 1, 0)
	depth = p_depth if p_depth > 0 else maxi(int(round(p_rect.size.y / p_cell)) + 1, 0)


## 世界 XZ → 网格索引（可能越界，调用方自己夹）。
func world_to_index(wx: float, wz: float) -> Vector2i:
	return Vector2i(int(round((wx - world_rect.position.x) / cell_size)),
		int(round((wz - world_rect.position.y) / cell_size)))


## 网格索引 → 世界 XZ。
func index_to_world(i: int, j: int) -> Vector2:
	return Vector2(world_rect.position.x + float(i) * cell_size,
		world_rect.position.y + float(j) * cell_size)


func has(i: int, j: int) -> bool:
	return i >= 0 and j >= 0 and i < width and j < depth


## 双线性插值取高度；越界就夹到边界上。
func height_at(wx: float, wz: float) -> float:
	if width <= 0 or depth <= 0 or heights.size() < width * depth:
		return 0.0
	var fx: float = (wx - world_rect.position.x) / cell_size
	var fz: float = (wz - world_rect.position.y) / cell_size
	var i0: int = clampi(int(floor(fx)), 0, width - 1)
	var j0: int = clampi(int(floor(fz)), 0, depth - 1)
	var i1: int = mini(i0 + 1, width - 1)
	var j1: int = mini(j0 + 1, depth - 1)
	var tx: float = clampf(fx - float(i0), 0.0, 1.0)
	var tz: float = clampf(fz - float(j0), 0.0, 1.0)
	var h00: float = heights[i0 + j0 * width]
	var h10: float = heights[i1 + j0 * width]
	var h01: float = heights[i0 + j1 * width]
	var h11: float = heights[i1 + j1 * width]
	return lerpf(lerpf(h00, h10, tx), lerpf(h01, h11, tx), tz)
