extends SceneTree
## BUG.42 模型资源门禁：导出 / 部署前验证四类锈潮单位模型可 load。
## 路径清单直接复用 rust_model_gate.gd 的 missing_models()，避免两处漂移。
## 用法：godot --headless --path <工程根> --script res://games/duckov/tools/model_resource_gate.gd
## 退出码 0 = 资源齐；1 = 有缺失，调用方应中止打包。
## C5：源工程与导出 .pck 都能跑 —— .pck 把 .fbx/.gltf 换成 .remap，
## missing_models() 内部读 .remap 兜底。本脚本额外打印「实际 res:// 路径」
## 与「remap 命中数」两行关键行，供发布脚本按退出码 + 关键行双判（C9）。
## 产物上下文由环境变量标注（--path 已由 Godot 处理，这里只回显）：
##   WARDUCKS_MODEL_GATE_PHASE   source / artifact
##   WARDUCKS_MODEL_GATE_TARGET  产物 .pck 路径（产物侧复跑时填）

const ModelGate := preload("res://games/duckov/scripts/ai/rust_model_gate.gd")


func _initialize() -> void:
	var phase := OS.get_environment("WARDUCKS_MODEL_GATE_PHASE")
	if phase == "":
		phase = "source"
	var target := OS.get_environment("WARDUCKS_MODEL_GATE_TARGET")
	var res_root := ProjectSettings.globalize_path("res://")
	var misses: Array = ModelGate.missing_models()
	for p in misses:
		print("[model-gate] MISSING %s" % p)
	# 关键行：探测上下文（源工程 / 产物）、实际 res:// 根、产物路径。
	# 源工程散文件通常 remap_hits=0；导出 .pck 里源文件换成 .remap 通常 =4。
	print("[model-gate] phase=%s res_root=%s target=%s" % [phase, res_root, target])
	print("[model-gate] remap_hits=%d" % ModelGate.remap_hits())
	print("[model-gate] required=%d missing=%d PASS=%s" % [
		ModelGate.required_paths().size(), misses.size(), str(misses.is_empty())])
	quit(0 if misses.is_empty() else 1)
