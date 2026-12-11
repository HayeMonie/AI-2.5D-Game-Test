extends Node3D
## BUG.65：设置面板里的画面亮度 / 伽马滑条存在、能改值、能落盘。
## 截图落到 docs/04_开发报告/BUG_截图/BUG-65_亮度设置面板.png。

const OUT := "res://docs/04_开发报告/BUG_截图/BUG-65_亮度设置面板.png"
const OUT_ADJUSTED := "res://docs/04_开发报告/BUG_截图/BUG-65_亮度设置面板_可调.png"

func _ready() -> void:
	var old_cfg := SettingsStore.cfg_path
	SettingsStore.cfg_path = "user://settings_bug65_panel.cfg"
	var layer := CanvasLayer.new()
	layer.layer = 130
	add_child(layer)
	var p := SettingsPanel.new()
	p.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layer.add_child(p)
	await get_tree().process_frame
	await get_tree().process_frame
	p._toggle()
	await get_tree().process_frame
	await get_tree().process_frame
	var sb: HSlider = p._sliders.get("brightness")
	var sg: HSlider = p._sliders.get("gamma")
	var checks := 0
	var fails := 0
	checks += 1
	if sb == null or sg == null:
		fails += 1
		print("[settings-probe] FAIL 缺少 brightness/gamma 滑条")
	else:
		print("[settings-probe] PASS 亮度滑条 %.2f..%.2f=%.2f｜伽马 %.2f..%.2f=%.2f" % [
			sb.min_value, sb.max_value, sb.value,
			sg.min_value, sg.max_value, sg.value])
		await get_tree().process_frame
		get_viewport().get_texture().get_image().save_png(OUT)
		print("[settings-probe] shot=%s" % OUT)
		sb.value = 1.25
		sg.value = 1.30
		await get_tree().process_frame
		checks += 1
		if absf(SettingsStore.brightness - 1.25) < 0.001 \
				and absf(SettingsStore.gamma - 1.30) < 0.001:
			print("[settings-probe] PASS 滑条改值落到 SettingsStore")
		else:
			fails += 1
			print("[settings-probe] FAIL b=%.2f g=%.2f" % [
				SettingsStore.brightness, SettingsStore.gamma])
	await get_tree().process_frame
	get_viewport().get_texture().get_image().save_png(OUT_ADJUSTED)
	print("[settings-probe] shot=%s" % OUT_ADJUSTED)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SettingsStore.cfg_path))
	SettingsStore.cfg_path = old_cfg
	SettingsStore.brightness = 1.05
	SettingsStore.gamma = 1.10
	SettingsStore.apply()
	print("[settings-probe] 断言=%d 失败=%d" % [checks, fails])
	get_tree().quit(0 if fails == 0 else 1)
