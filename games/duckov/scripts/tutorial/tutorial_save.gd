class_name TutorialSave
extends RefCounted
## TUT.7 教学进度存档（TU-01 / TU-22）。
## ConfigFile 存 `user://tutorial.cfg`：已完成步骤 id 列表。中途死亡不清进度
## （TU-04）靠的就是"每完成一步立刻落盘"。S-32 局外进度落地后把读写搬过去
## 即可 —— 存取都收在 load_completed / save_completed 两个函数里，调用方不关心
## 落在哪个文件。

const CFG_PATH := "user://tutorial.cfg"


## 首次运行判定（TU-22）：老档升级不误弹。判据是"装了游戏的痕迹"
## （settings.cfg 已存在）但教学档不存在 → 视为老档，静默当作已看过；
## 两个文件都不存在才是真正的新档，首局引导自动开。
static func detect_first_run() -> bool:
	if FileAccess.file_exists(CFG_PATH):
		return false
	return not FileAccess.file_exists("user://settings.cfg")


## 老档升级 / 全部完成的"已看过"标记（TU-22）：下次启动不再自动弹。
static func mark_seen() -> void:
	var cf := ConfigFile.new()
	cf.load(CFG_PATH)
	cf.set_value("progress", "seen", true)
	cf.save(CFG_PATH)


static func is_seen() -> bool:
	var cf := ConfigFile.new()
	if cf.load(CFG_PATH) != OK:
		return false
	return bool(cf.get_value("progress", "seen", false))


static func load_completed() -> Array[String]:
	var out: Array[String] = []
	var cf := ConfigFile.new()
	if cf.load(CFG_PATH) != OK:
		return out
	var raw := cf.get_value("progress", "completed", []) as Array
	for v in raw:
		out.append(str(v))
	return out


static func save_completed(done: Array) -> void:
	var cf := ConfigFile.new()
	var arr: Array = []
	for s in done:
		arr.append(str(s))
	cf.set_value("progress", "completed", arr)
	cf.save(CFG_PATH)


## 重放（TU-22）：清掉进度文件，下次 setup 会从头走。
static func reset() -> void:
	if FileAccess.file_exists(CFG_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(CFG_PATH))
