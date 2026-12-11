extends Resource
class_name LevelMap
## 关卡俯视地图：一张正射烘焙出来的贴图 + 它覆盖的世界矩形。
## 世界 (x, z) ↔ 贴图 uv 的换算全在这里，UI 只管画，不重复算比例。
##
## BUG.55 / BUG.56：小地图与大地图必须先经过这里拿到同一个 `world_rect` /
## `texture_size` / `pixels_per_meter`，再做各自的裁切与缩放。任何调用方
## 自己乘一个 `s` 都会重新引入"两套换算"，所以 `mini_view()` 把
## "世界窗口 → 贴图源矩形 → 面板目标矩形"也一并算好。
##
## 贴图跟角色贴图一样走"直接读 PNG"的路子（见 player.gd 的 TINT_PNG）：
## 项目里的 importer 读不了自己产出的 .stex，绕开 import 更稳。

## 贴图 PNG 的 res:// 路径
@export var image_path := ""
## 贴图覆盖的世界矩形：position = (x0, z0)，size = (宽, 高)，单位米
@export var world_rect := Rect2()
## 贴图像素尺寸，只用来算比例尺
@export var texture_size := Vector2i()
@export var spawn := Vector2()
@export var display_name := ""

var _texture: Texture2D = null


func get_texture() -> Texture2D:
	if _texture != null:
		return _texture
	if image_path.is_empty() or not FileAccess.file_exists(image_path):
		return null
	# 正常路径：PNG 已被引擎导入成 CompressedTexture2D（带 mipmap，缩放不闪）
	var res: Resource = ResourceLoader.load(image_path)
	if res is Texture2D:
		_texture = res as Texture2D
		return _texture
	# 兜底：还没生成 .import 时直接读原始 PNG
	var img := Image.new()
	if img.load(image_path) != OK:
		return null
	_texture = ImageTexture.create_from_image(img)
	return _texture


## 世界坐标 → uv（0..1，超出矩形的部分不裁剪，调用方自己判断）
func world_to_uv(p: Vector3) -> Vector2:
	if world_rect.size.x <= 0.001 or world_rect.size.y <= 0.001:
		return Vector2.ZERO
	return Vector2((p.x - world_rect.position.x) / world_rect.size.x,
		(p.z - world_rect.position.y) / world_rect.size.y)


func uv_to_world(uv: Vector2) -> Vector2:
	return world_rect.position + Vector2(uv.x * world_rect.size.x, uv.y * world_rect.size.y)


## 世界 (x, z) → 底图像素。两轴各自换算，不假设贴图一定是 1 px/m。
func world_to_px(p: Vector3) -> Vector2:
	if world_rect.size.x <= 0.001 or world_rect.size.y <= 0.001:
		return Vector2.ZERO
	return Vector2(
		(p.x - world_rect.position.x) / world_rect.size.x * float(texture_size.x),
		(p.z - world_rect.position.y) / world_rect.size.y * float(texture_size.y))


## 底图像素 → 世界 (x, z)。`world_to_px()` 的严格逆运算。
func px_to_world(px: Vector2) -> Vector2:
	if texture_size.x <= 0 or texture_size.y <= 0:
		return Vector2.ZERO
	return world_rect.position + Vector2(
		px.x / float(texture_size.x) * world_rect.size.x,
		px.y / float(texture_size.y) * world_rect.size.y)


## 世界 (x, z) → 某个已经算好的目标矩形（大地图 / 小地图通用）。
func world_to_rect_px(p: Vector3, dest: Rect2) -> Vector2:
	if dest.size.x <= 0.0 or dest.size.y <= 0.0 or world_rect.size.x <= 0.001:
		return Vector2.ZERO
	var u := (p.x - world_rect.position.x) / world_rect.size.x
	var v := (p.z - world_rect.position.y) / world_rect.size.y
	return dest.position + Vector2(u * dest.size.x, v * dest.size.y)


## 目标矩形里的局部像素 → 世界 (x, z)。拖拽 / 光标读数 / 传送共用。
func rect_px_to_world(q: Vector2, dest: Rect2) -> Vector2:
	if dest.size.x <= 0.0 or dest.size.y <= 0.0:
		return Vector2.ZERO
	var u := (q.x - dest.position.x) / dest.size.x
	var v := (q.y - dest.position.y) / dest.size.y
	return world_rect.position + Vector2(u * world_rect.size.x, v * world_rect.size.y)


## 小地图窗口：以玩家为中心、边长 `meters` 米，裁到世界矩形后再铺进面板。
## 返回 `src`（贴图像素）、`dest`（面板像素）、`world_origin`（左上角世界 xz）、
## `world_window`（未裁切窗口）、`scale`（面板像素 / 米）。
##
## 贴图底边与玩家窗口不一定是 1:1；`src` 用 `world_to_px()` 算，`dest` 用
## `world_window` 算，因此两轴都保持同一套世界比例。调用方只使用
## `mini_point()`，不要自己再乘比例。
func mini_view(player_xz: Vector2, panel: Rect2, meters: float) -> Dictionary:
	if meters <= 0.001 or world_rect.size.x <= 0.001 or world_rect.size.y <= 0.001:
		return {}
	var half := Vector2(meters, meters) * 0.5
	var want := Rect2(player_xz - half, Vector2(meters, meters))
	var clipped := want.intersection(world_rect)
	if clipped.size.x <= 0.001 or clipped.size.y <= 0.001:
		return {}
	var scale := panel.size.x / meters
	var p0 := world_to_px(Vector3(clipped.position.x, 0.0, clipped.position.y))
	var p1 := world_to_px(Vector3(clipped.end.x, 0.0, clipped.end.y))
	var src := Rect2(p0, p1 - p0)
	# 未裁切时窗口左上角就落在面板左上角；靠近世界边缘时，裁掉的空白
	# 会把剩余地图往面板内侧推。旧代码用面板中心起步，结果整块地图
	# 只画在面板右下四分之一（BUG.55 的实拍现象）。
	var dest_at := panel.position + (clipped.position - want.position) * scale
	var dest := Rect2(dest_at, clipped.size * scale)
	return {
		"src": src, "dest": dest, "scale": scale,
		"world_origin": clipped.position, "world_window": want,
	}


## 世界点 → 小地图面板像素。只接受 `mini_view()` 的结果。
func mini_point(world_xz: Vector2, view: Dictionary) -> Vector2:
	var origin: Vector2 = view.get("world_origin", Vector2.ZERO)
	var dest: Rect2 = view.get("dest", Rect2())
	return dest.position + (world_xz - origin) * float(view.get("scale", 0.0))


## 小地图面板像素 → 世界 (x, z)。`mini_point()` 的逆运算。
func mini_unpoint(screen: Vector2, view: Dictionary) -> Vector2:
	var origin: Vector2 = view.get("world_origin", Vector2.ZERO)
	var dest: Rect2 = view.get("dest", Rect2())
	var scale := float(view.get("scale", 0.0))
	if scale <= 0.0:
		return Vector2.ZERO
	return origin + (screen - dest.position) / scale


## 每米对应多少贴图像素（两轴取平均，烘焙时两轴比例几乎一致）
func pixels_per_meter() -> float:
	if world_rect.size.x <= 0.001 or world_rect.size.y <= 0.001:
		return 1.0
	var sx: float = float(texture_size.x) / world_rect.size.x
	var sy: float = float(texture_size.y) / world_rect.size.y
	return (sx + sy) * 0.5


func contains(p: Vector3) -> bool:
	var uv := world_to_uv(p)
	return uv.x >= 0.0 and uv.x <= 1.0 and uv.y >= 0.0 and uv.y <= 1.0
