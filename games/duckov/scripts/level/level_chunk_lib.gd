extends Resource
class_name LevelChunkLib
## M-14 —— 块清单：一张图按 chunk_size 切网格之后，每块的矩形 / 体数 / 三角 / 场景路径。
##
## 由 `tools/level_chunk.gd` 从整图碰撞层产物切出来，运行时由 `LevelStreamer` 读。
## 清单存在的意义是"streamer 不扫目录猜块在哪"：块矩形与体数是烘焙时写死的，
## 门禁 `map0_stream` 拿它跟整图产物对拍（体数守恒、并集覆盖、不重叠）。

## 块边长（米）。128 的依据见 MAP0_多图流式加载架构.md §3.1
@export var chunk_size := 128.0
@export var level_id := ""
## 整图碰撞层（对拍的分母）
@export var source := ""
@export var source_bodies := 0
@export var source_tris := 0
## 整图被门洞开凿过的碰撞体数（carve.csv 的去重行数）：切块不许把它拆开
@export var carved_total := 0
## 整图碰撞体的世界 AABB 并集，判"块并集有没有把图盖住"用
@export var whole_min := Vector2()
@export var whole_max := Vector2()
## 每项：{cx, cz, min, max, bodies, tris, doors, bytes, path}
## min/max 是块内碰撞体 AABB 的并集（会外溢出网格矩形，这是正常的）
@export var chunks: Array[Dictionary] = []


func index_of(p: Vector3) -> Vector2i:
	return Vector2i(int(floor(p.x / chunk_size)), int(floor(p.z / chunk_size)))


func entry(cx: int, cz: int) -> Dictionary:
	for c in chunks:
		if (c["cx"] as int) == cx and (c["cz"] as int) == cz:
			return c
	return {}


func has(cx: int, cz: int) -> bool:
	return not entry(cx, cz).is_empty()


## 块的网格矩形（不是碰撞体并集）：相邻块严格相接、不重叠
func grid_rect(cx: int, cz: int) -> Rect2:
	return Rect2(float(cx) * chunk_size, float(cz) * chunk_size, chunk_size, chunk_size)


## 以 (cx,cz) 为中心、半径 r 的方形环内的块索引（r=1 → 3×3）
func ring(cx: int, cz: int, r: int) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for dz in range(-r, r + 1):
		for dx in range(-r, r + 1):
			out.append(Vector2i(cx + dx, cz + dz))
	return out


func keys() -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for c in chunks:
		out.append(Vector2i(c["cx"] as int, c["cz"] as int))
	return out


func total_bodies() -> int:
	var n := 0
	for c in chunks:
		n += c["bodies"] as int
	return n


func total_tris() -> int:
	var n := 0
	for c in chunks:
		n += c["tris"] as int
	return n


func total_doors() -> int:
	var n := 0
	for c in chunks:
		n += c.get("doors", 0) as int
	return n


## 块清单里出现过的"被开凿体"名字（去重）
func carved_names() -> Array[String]:
	var out: Array[String] = []
	for c in chunks:
		for n in (c.get("carved_names", []) as Array):
			var s := n as String
			if not out.has(s):
				out.append(s)
	out.sort()
	return out


func total_bytes() -> int:
	var n := 0
	for c in chunks:
		n += c.get("bytes", 0) as int
	return n


func summary() -> Dictionary:
	return {
		"level_id": level_id,
		"chunk_size": chunk_size,
		"chunks": chunks.size(),
		"bodies": total_bodies(),
		"tris": total_tris(),
		"doors": total_doors(),
		"bytes": total_bytes(),
	}
