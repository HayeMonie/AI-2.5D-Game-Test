extends RefCounted
## BUG.42 模型资源门禁：四类锈潮单位模型的路径清单与 load 探测，单一真源。
## 只 preload 轻量的 sc2_silhouette.gd，不 preload 任何场景 —— 导出前用
## `--script` 跑门禁时 autoload 尚未注册，链式加载场景会引发一堆无关的编译错误。
## 运行时（rust_field.gd）与导出门禁（games/duckov/tools/model_resource_gate.gd）
## 都调这里的 missing_models()，避免两份路径清单各自漂移。

const MODEL_NAMES := ["Swarm", "Gnawer", "Butcher", "Husk"]
const MODEL_DIR := "res://assets/fbx/"
const MODEL_SUFFIX := "-bone.fbx"
const SC2_DIR := "res://assets/sc2/units/"
const Sc2SilhouetteScript := preload("res://games/duckov/scripts/ai/rust/sc2_silhouette.gd")


## 本局真正会去 load 的路径。与 RustUnit.attach_model_to() 的解析规则一致：
## SC2 剪影开关打开就走 gltf，否则走 res://assets/fbx/<Name>-bone.fbx。
static func required_paths() -> Array:
	var out: Array = []
	for n in MODEL_NAMES:
		var unit_name := str(n)
		var e: Array = Sc2SilhouetteScript.entry_for(unit_name)
		if not e.is_empty():
			out.append(SC2_DIR + str(e[0]) + ".gltf")
		else:
			out.append(MODEL_DIR + unit_name + MODEL_SUFFIX)
	return out


## 返回载不进来的路径；空数组 = 资源齐。
## C5：导出 .pck 会把 .fbx / .gltf 换成 .remap，此时 load(原路径) 返回 null；
## 读 <path>.remap 文本里 path= 指向的目标再 load（同 item_registry._load_tres）。
## 后缀统一拼 .remap，对 .fbx.remap / .gltf.remap 都生效，不限定扩展名。
static func missing_models() -> Array:
	var misses: Array = []
	for p in required_paths():
		if _load_scene(str(p)) == null:
			misses.append(str(p))
	return misses


## 按完整资源路径载 PackedScene；load 不跟随 remap 时读 .remap 兜底。
static func _load_scene(res_path: String) -> PackedScene:
	var ps := load(res_path) as PackedScene
	if ps != null:
		return ps
	var f := FileAccess.open(res_path + ".remap", FileAccess.READ)
	if f == null:
		return null
	var text := f.get_as_text()
	f.close()
	for line in text.split("\n"):
		var s := line.strip_edges()
		if not s.begins_with("path="):
			continue
		var target := s.substr(5).strip_edges().trim_prefix("\"").trim_suffix("\"")
		if target != "":
			return load(target) as PackedScene
	return null


## 当前 res:// 上下文里有多少个必需模型是以 .remap 形式存在的。
## 源工程（散文件）通常为 0；导出 .pck 里源文件被替换为 .remap，通常为 4。
## 门禁脚本用它打印 remap 命中数关键行，区分源工程探测与产物探测（C9）。
static func remap_hits() -> int:
	var n := 0
	for p in required_paths():
		if FileAccess.file_exists(str(p) + ".remap"):
			n += 1
	return n
