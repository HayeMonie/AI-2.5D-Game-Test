extends Node
## G4：在导出 pck 中验证配件外观链路（catalog / 模型 / 材质 / 图标 / 包装件）。
## 用法: godot --headless --main-pack <g4.pck> res://games/duckov/tools/g4_export_probe.tscn
const Exterior := preload("res://games/duckov/scripts/attachment_exterior.gd")
const Icons := preload("res://games/duckov/scripts/ui/icon_lib.gd")
const ItemReg := preload("res://games/duckov/scripts/item_registry.gd")
const WeaponReg := preload("res://games/duckov/scripts/weapon_registry.gd")
const MODELS := "res://games/duckov/data/visuals/attachment_exteriors_v3/models/"

var _ok := 0
var _bad := 0


func _ready() -> void:
	ItemReg.reload()
	var raw := FileAccess.file_exists("res://games/duckov/data/visuals/attachment_exteriors_v3/catalog.json")
	_ck("catalog.json 已打包", raw)
	var glb := MODELS + "scope_4x.glb"
	_ck("包内不含散装 glb（走导入资源）", not FileAccess.file_exists(glb))
	_ck("scope_4x 可被 ResourceLoader 识别", ResourceLoader.exists(glb))
	var host := {"m4": 0, "toz106": 0}
	var checked := 0
	var packaging := 0
	var by_host := 0
	for a in WeaponReg.all_attachments():
		var row := Exterior.entry(a.id)
		if row.is_empty():
			continue
		if str(row.get("role", "")) == "inventory_packaging":
			packaging += 1
			_ck("包装件不进枪上显示 %s" % a.id, Exterior.path_for(a.id, "m4").is_empty())
			_ck("包装件有库存预览 %s" % a.id, Exterior.display_mesh(a, "", true) != null)
			continue
		var hosts: Array = row.by_host.keys() if row.has("by_host") else ["m4"]
		for h in hosts:
			if Exterior.path_for(a.id, str(h)).is_empty():
				continue
			var mesh := Exterior.display_mesh(a, str(h))
			var mat := mesh.surface_get_material(0) if mesh != null else null
			var tex_ok := false
			if mat is ShaderMaterial:
				tex_ok = (mat as ShaderMaterial).get_shader_parameter("albedo_tex") != null
			elif mat is BaseMaterial3D:
				tex_ok = (mat as BaseMaterial3D).albedo_texture != null
			if mesh == null or not tex_ok:
				_ck("模型+贴图 %s@%s" % [a.id, h], false, str(mat))
			else:
				checked += 1
			if row.has("by_host"):
				by_host += 1
		var d := ItemReg.item_for_attachment(a)
		if d != null and Icons.icon_for(d.id) == null:
			_ck("配件图标 %s" % d.id, false)
	_ck("导出包内模型全部带材质贴图加载", checked >= 130, "模型=%d by_host=%d 包装=%d" % [checked, by_host, packaging])
	_ck("by_host 弹匣按枪型分别加载", by_host >= 6, str(by_host))
	print("[g4export] 断言=%d 失败=%d" % [_ok + _bad, _bad])
	get_tree().quit(0 if _bad == 0 else 1)


func _ck(name: String, ok: bool, detail := "") -> void:
	if ok:
		_ok += 1
	else:
		_bad += 1
		print("[g4export] FAIL %s %s" % [name, detail])