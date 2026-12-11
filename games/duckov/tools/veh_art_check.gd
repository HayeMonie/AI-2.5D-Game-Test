extends Node3D
## VEH-ART ｜ 载具美术入库检查。
##
## 用法: godot --headless --path <proj> res://games/duckov/tools/veh_art_check.tscn
## 退出码 0 = 全通过，1 = 有失败项。
##
## 目的：把"换了模型没人报错"变成"入库即报错"。载具的美术依赖全是**按节点名 /
## 按字段找**的，找不到不报错、不崩，就是玻璃不碎、轮子不爆、炮塔不后坐 ——
## 这种静默失效排查成本极高，只能靠门禁堵。
##
## 五条断言，用现在的方块占位车就能跑；真模型（V-47）进来同一套脚本直接可验，
## 不用重写：
##   1. Body 节点在 —— VehicleFX 每 0.12s 改它的 position 做抖动，
##      apply_wreck 改它的 rotation.z / position.y，没了车就不会抖也不会歪
##   2. 残骸刷色递归到嵌套层 —— apply_wreck() 那个 get_children() 只扫顶层的
##      回归护栏。故意在 Body 下塞 Node3D→MeshInstance3D 两层（真模型 fbx/gltf
##      实例化后就是这种 RootNode→Mesh 结构），刷完必须变焦灰
##   3. 视觉包围盒 vs def 的 length/width/height —— 读数 + 超差告警（方块车
##      本来就比碰撞盒高，所以现在只告警；真模型阶段这条要改成硬判死）
##   4. 挂点三档 Muzzle 在且在车体上方；无挂点档位不该有多余的 Muzzle
##   5. 座舱玻璃在 —— _crack_glass() 换它的 material_override，没了玻璃就不碎
##
## ⚠ 不在 CI 里（进 CI 要动 run_ci.py，同 vehicle_damage_test 的处境），靠人手跑。
## ⚠ 本工程把 GDScript 警告当错误，所以下面凡是从 Variant 取值的地方都显式标了类型。

const VehicleDefsX := preload("res://games/duckov/scripts/vehicle/vehicle_defs.gd")

## apply_wreck() 刷的焦灰（跟 vehicle.gd 保持同一常量）
const WRECK := Color(0.35, 0.35, 0.37)
## 包围盒偏差告警阈值（%）
const AABB_WARN_PCT := 25.0

var _lines: Array[String] = []
var _bad := 0
var _warn := 0


func _ready() -> void:
	_build_ground()
	_lines.append("[veh-art] 载具美术入库检查（六档基线 + 多功能战车真模型）")
	var i: int = 0
	for id in VehicleDefsX.ORDER:
		await _check_one(id, Vector3(float(i) * 30.0, 0.4, 0.0))
		i += 1
	await _check_one("vehicle_multigunner", Vector3(float(i) * 30.0, 0.4, 0.0))
	for l in _lines:
		print(l)
	print("[veh-art] %s  失败项=%d  告警=%d" % [
		"全部通过" if _bad == 0 else "有失败项", _bad, _warn])
	get_tree().quit(0 if _bad == 0 else 1)


func _check(what: String, ok: bool) -> void:
	if not ok:
		_bad += 1
	var line: String = "  %-42s %s" % [what, "OK " if ok else "BAD"]
	_lines.append(line)
	print(line)


func _build_ground() -> void:
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(400.0, 2.0, 400.0)
	shape.shape = box
	body.add_child(shape)
	body.position = Vector3(0.0, -1.0, 0.0)
	body.collision_layer = 1
	add_child(body)


func _spawn(id: String, pos: Vector3) -> Vehicle:
	var scn: PackedScene = load("res://games/duckov/scenes/vehicle.tscn") as PackedScene
	if scn == null:
		return null
	var v := scn.instantiate() as Vehicle
	if v == null:
		return null
	v.def_id = id
	add_child(v)
	v.global_position = pos
	return v


# ---------------------------------------------------------------- 逐档检查

func _check_one(id: String, pos: Vector3) -> void:
	var v := _spawn(id, pos)
	if v == null:
		_check("%s 刷车" % id, false)
		return
	var def := VehicleDefsX.get_def(id)
	var who: String = str(def.get("name", id))
	var h: float = float(def.get("height", 1.3))

	# 1 ── Body
	var body: Node3D = v._body as Node3D
	_check("%s Body 节点在" % who, body != null)
	if body == null:
		return

	# 真模型炮塔是 _ready() 里延迟一帧挂的；等它挂上再量总包围盒。
	await get_tree().physics_frame

	# 3 ── 包围盒。必须在 apply_wreck() 之前量：残骸态会把车转歪下沉，量出来是脏的
	var model_path := str(def.get("body_model", ""))
	var has_model: bool = model_path != ""
	# ±5% 硬判针对的是「车体模型与碰撞盒是否一致」。
	# 关卡 .obj 真模型档位：Muzzle / TurretVisual 是 Box 拼的程序化枪架，本来
	# 就该高出车顶，量整台车会把合法枪架误判成模型超差 → 只量车身子树。
	# GLB 真模型档位（multigunner）：炮塔属于车体外观、碰撞盒尺寸也含它，
	# 必须量整台车，否则少算炮塔高度反而 -13%。
	var bbox_src: Node3D = body if model_path.ends_with(".obj") else v
	_report_aabb(who, _visual_aabb(bbox_src).size, Vector3(
		float(def.get("width", 1.8)), h, float(def.get("length", 3.2))),
		5.0 if has_model else 0.0)

	# V-47 ｜ .obj 不带 mtl，Godot 导入即白模；把「网格已挂 / 贴图已绑」堵在入库，
	# 免得换了模型没人报错（和 Body / Muzzle / _glass 那几条同一目的）。
	if model_path.ends_with(".obj"):
		var vm := body.get_node_or_null("VehicleModel") as MeshInstance3D
		_check("%s 真模型网格已挂" % who, vm != null and vm.mesh != null)
		_check("%s 车身贴图已绑" % who, vm != null and vm.material_override != null)

	# 5 ── 座舱玻璃。摩托 / 真模型（玻璃烘焙在贴图里）没有程序化 _glass，
	#     _crack_glass() 对 null 有守卫，所以按档位声明来判。
	var want_glass: bool = id != "vehicle_moto" and bool(def.get("glass", true))
	_check("%s 座舱玻璃声明（%s）" % [who, "有" if want_glass else "无"],
		(v._glass != null) == want_glass)

	# 4 ── 挂点
	var hpd: Variant = def.get("hardpoint", null)
	if hpd != null and not (hpd as Dictionary).is_empty():
		var m: Node3D = v.get_node_or_null("Muzzle") as Node3D
		_check("%s Muzzle 挂点在" % who, m != null)
		if m != null:
			var mount: Variant = (hpd as Dictionary).get("muzzle", null)
			if mount is Vector3:
				_check("%s Muzzle 按档位配置" % who, m.position.is_equal_approx(mount))
				var tip: Node3D = v.get_node_or_null("Muzzle/MuzzleTip") as Node3D
				_check("%s MuzzleTip 在" % who, tip != null)
				if tip != null:
					_check("%s MuzzleTip 在车体上方" % who,
						tip.global_position.y > v.global_position.y + h * 0.9)
			else:
				_check("%s Muzzle 在车体上方" % who, m.position.y > h)
	else:
		_check("%s 无挂点档位不建 Muzzle" % who, v.get_node_or_null("Muzzle") == null)

	# 2 ── 放最后：它会把车转成残骸态，后面的检查都得在健康态做
	_test_wreck_recursive(who, v, body)


## apply_wreck() 递归刷色的回归护栏。
## Body 下塞一个 Node3D → MeshInstance3D 的两层结构（真模型 fbx/gltf 实例化后
## 就是这种 RootNode→Mesh 结构）。用 get_children() 只扫顶层的版本在这里会
## 整块漏刷：不报错，就是车毁了还是原色。
func _test_wreck_recursive(who: String, v: Node, body: Node3D) -> void:
	var wrap := Node3D.new()
	wrap.name = "NestedProbe"
	var mi := MeshInstance3D.new()
	mi.name = "NestedMesh"
	var box := BoxMesh.new()
	box.size = Vector3(0.2, 0.2, 0.2)
	mi.mesh = box
	wrap.add_child(mi)
	body.add_child(wrap)

	v.apply_wreck()

	var m: StandardMaterial3D = mi.material_override as StandardMaterial3D
	var ok: bool = m != null and m.albedo_color.is_equal_approx(WRECK)
	_check("%s 残骸刷色递归到嵌套层" % who, ok)
	if not ok:
		_lines.append("      ^ apply_wreck() 漏刷嵌套 mesh：真模型进来会整块不焦")

	var turret := v.get_node_or_null("Muzzle/TurretVisual") as Node3D
	if turret != null:
		var pods := turret.find_child("MissilePods", true, false) as MeshInstance3D
		if pods != null:
			var pm := pods.material_override as StandardMaterial3D
			var tok: bool = pm != null and pm.albedo_color.is_equal_approx(WRECK)
			_check("%s 残骸刷色到炮塔模型" % who, tok)


## 整台车全部可见 MeshInstance3D 的合并包围盒（车辆局部空间）。
## owned 必须传 false：运行期 add_child 出来的节点没有 owner，默认 true 会一个
## 都找不到（同 vehicle_turret_visual.gd:104 那个坑）。
func _visual_aabb(node: Node3D) -> AABB:
	var out := AABB()
	var first: bool = true
	var inv: Transform3D = node.global_transform.affine_inverse()
	for c in node.find_children("*", "MeshInstance3D", true, false):
		var mi: MeshInstance3D = c as MeshInstance3D
		if mi == null or mi.mesh == null or not mi.is_visible_in_tree():
			continue
		var box: AABB = (inv * mi.global_transform) * mi.mesh.get_aabb()
		if first:
			out = box
			first = false
		else:
			out = out.merge(box)
	return out


## 方块车只报数不判死（车顶盖板本来就比碰撞盒高）；真模型档位传 hard_limit，
## 视觉与档位尺寸偏差超过阈值直接算失败。
func _report_aabb(who: String, got: Vector3, want: Vector3, hard_limit := 0.0) -> void:
	var d: Vector3 = Vector3(
		(got.x - want.x) / maxf(want.x, 0.001),
		(got.y - want.y) / maxf(want.y, 0.001),
		(got.z - want.z) / maxf(want.z, 0.001)) * 100.0
	var line: String = "  %-42s 视觉 %.2f×%.2f×%.2f / 碰撞 %.2f×%.2f×%.2f  偏差 %+.0f%%/%+.0f%%/%+.0f%%" % [
		who + " 包围盒", got.x, got.y, got.z, want.x, want.y, want.z, d.x, d.y, d.z]
	_lines.append(line)
	print(line)
	var over: bool = absf(d.x) > AABB_WARN_PCT or absf(d.y) > AABB_WARN_PCT \
		or absf(d.z) > AABB_WARN_PCT
	var hard_bad: bool = hard_limit > 0.0 and (absf(d.x) > hard_limit
		or absf(d.y) > hard_limit or absf(d.z) > hard_limit)
	if hard_bad:
		_bad += 1
		_lines.append("      ^ 真模型包围盒超 ±%.0f%%，视觉与档位尺寸不一致" % hard_limit)
	elif over:
		_warn += 1
		_lines.append("      ^ 偏差超 %.0f%%：真模型阶段要按碰撞盒对齐" % AABB_WARN_PCT)
