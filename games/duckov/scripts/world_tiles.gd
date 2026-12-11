class_name WorldTiles
extends RefCounted
## 拼接世界的唯一事实源。
##
## 原作一张主图就是一次 raid，没有跨图连续世界；这里把多张主图的户外子场景
## 各自平移到世界坐标里拼成一张连通大地图。平移量、每张图的烘焙矩形都只在这
## 里写一遍，bake_level / bake_terrain / bake_map 三个脚本全部 preload 它，
## 避免三个脚本各写一份常量然后悄悄跑偏。
##
## offset 是 XZ 平移（米），两张图都是绕各自原点搭的、地面都在 y≈0，所以不
## 需要 Y 对齐。rect 是这张图在自身局部坐标里的烘焙矩形（地形 / 俯视图只烘
## 这一块），cull 是可选的实例剔除框（碰撞 / 渲染丢弃框外的离群物件）。
##
## 数值来自 tools/_tile_scan.py + tools/_tile_plan.py 的实测：
##   desert 内容 x[-41,1195] z[-1346,447]，核心 x[65,756] z[-1300,19]
##   farm   内容 x[-278,927] z[-943,-77]，核心 x[59,897] z[-875,-171]
## 两张图沿 x 相接：desert 全量保留（不剔除）内容最东到 x=1194.6，地形东延到
## x=1200；farm 平移 +1240，世界 x 从 1200 起。实测内容缝隙 45 m（< 60 m 验收
## 线），且无重叠，缝隙由地形烘焙自动填上连续地面。
## desert 的 z 保持原样（z[-950,260]）不动，南侧 21% 先不扩，保证零回归。

const TILES: Array = [
	{
		"name": "desert",
		"scene": "res://games/duckov/art/level/unity_level34.tscn",
		"offset": Vector2(0.0, 0.0),
		# 比原来宽 400 m：只为把地形东延到 x=1200 接上 farm，z 不变
		"rect": Rect2(-40.0, -950.0, 1240.0, 1210.0),
		# desert 不剔除：今天渲染层就是全量烘的，裁掉会让现有地图边缘少东西
		"cull": null,
	},
	{
		"name": "farm",
		"scene": "res://games/duckov/art/level/unity_level10.tscn",
		"offset": Vector2(1240.0, 0.0),
		"rect": Rect2(-40.0, -950.0, 980.0, 890.0),
		# farm 西边 -278 m 处有两个离群实例，会落进 desert 里，剔掉
		"cull": Rect2(-40.0, -950.0, 980.0, 890.0),
	},
]


static func count() -> int:
	return TILES.size()


static func tile(i: int) -> Dictionary:
	return TILES[i] as Dictionary


static func name_of(i: int) -> String:
	return (TILES[i] as Dictionary)["name"] as String


static func scene_of(i: int) -> String:
	return (TILES[i] as Dictionary)["scene"] as String


## 世界平移量：两张图地面同高，只有 XZ
static func offset_of(i: int) -> Vector3:
	var o: Vector2 = (TILES[i] as Dictionary)["offset"] as Vector2
	return Vector3(o.x, 0.0, o.y)


## 该图在世界坐标里的烘焙矩形（地形 / 俯视图用）
static func rect_of(i: int) -> Rect2:
	var r: Rect2 = (TILES[i] as Dictionary)["rect"] as Rect2
	var o: Vector2 = (TILES[i] as Dictionary)["offset"] as Vector2
	r.position += o
	return r


## bake_level 用不用剔除框；null 表示全量烘
static func cull_of(i: int) -> Rect2:
	var v: Variant = (TILES[i] as Dictionary)["cull"]
	if v == null:
		return Rect2()
	return v as Rect2


## 拼接后的世界烘焙矩形，地形 / 俯视图都按它来
static func world_rect(margin := 0.0) -> Rect2:
	var r := Rect2()
	var first := true
	for i in TILES.size():
		var c := rect_of(i)
		if first:
			r = c
			first = false
		else:
			r = r.merge(c)
	return r.grow(margin)
