extends Resource
## 地表掩码：一张 1 m 一个纹素的权重图，替代"分类塞进顶点色"的粗做法。
## 顶点色只有 2 m 一个、还得靠三角插值，边界必然糊成锯齿；改成贴图后分类精度
## 就是纹素级，shader 还能在边界上叠噪声抖动，看不出格子的存在。
##
## 四个通道 = 四类地表的覆盖权重，剩下的算裸土：
##   R 路面 / 路肩碎石   G 建筑裙边夯实土   B 草量   A 湿泥
## 由 tools/bake_terrain.gd 烘焙，scripts/terrain.gd 在运行时塞给 shader。
## 注意：@export 不能省。Resource 只序列化导出的属性，少了它 .res 里就只有个空壳
## （第一次烘焙出来的 mask.res 只有 308 字节，就是栽在这里）
@export var image: Image = null
## 掩码覆盖的世界矩形（对应 uv 0..1）
@export var origin := Vector2.ZERO
@export var size := Vector2.ONE
@export var cell := 1.0
## 像素缓存：get_pixel() 每次都要走一遍格式转换，撒几万个点时是纯浪费
var _bytes := PackedByteArray()


func _init(p_image: Image = null, p_origin := Vector2.ZERO, p_size := Vector2.ONE,
		p_cell := 1.0) -> void:
	image = p_image
	origin = p_origin
	size = p_size
	cell = p_cell


func texture() -> Texture2D:
	if image == null:
		return null
	var tex := ImageTexture.create_from_image(image)
	return tex


## 按世界坐标取权重（双线性），给地表装饰物撒点用：草多的地方撒草，土多的撒碎石。
func weight_at(wx: float, wz: float) -> Color:
	if image == null:
		return Color(0.0, 0.0, 1.0, 0.0)
	var u: float = (wx - origin.x) / maxf(size.x, 0.001)
	var v: float = (wz - origin.y) / maxf(size.y, 0.001)
	if u < 0.0 or v < 0.0 or u > 1.0 or v > 1.0:
		return Color(0.0, 0.0, 1.0, 0.0)
	var x: float = u * float(image.get_width() - 1)
	var y: float = v * float(image.get_height() - 1)
	var x0: int = int(floor(x))
	var y0: int = int(floor(y))
	var x1: int = mini(x0 + 1, image.get_width() - 1)
	var y1: int = mini(y0 + 1, image.get_height() - 1)
	var fx: float = x - float(x0)
	var fy: float = y - float(y0)
	var w: int = image.get_width()
	if _bytes.size() != w * image.get_height() * 4:
		_bytes = image.get_data()
	var a: Color = _pix(_bytes, x0 + y0 * w, w)
	var b: Color = _pix(_bytes, x1 + y0 * w, w)
	var c: Color = _pix(_bytes, x0 + y1 * w, w)
	var d: Color = _pix(_bytes, x1 + y1 * w, w)
	return a.lerp(b, fx).lerp(c.lerp(d, fx), fy)


## 从 RGBA8 字节里取一个像素（双线性用的四角已经各自取过，这里只解一个点）
func _pix(buf: PackedByteArray, at: int, _w: int) -> Color:
	var i: int = at * 4
	return Color(float(buf[i]) / 255.0, float(buf[i + 1]) / 255.0,
		float(buf[i + 2]) / 255.0, float(buf[i + 3]) / 255.0)
