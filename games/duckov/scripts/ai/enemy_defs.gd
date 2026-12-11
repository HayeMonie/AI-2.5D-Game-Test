extends RefCounted
## AID.2 敌人参数表：直接读原作抽取的 docs/ref/data/enemies.json（N-10 落库，205 条预设）。
##
## 只取感知 / 行为 / 射击相关字段；缺字段给原作最常见的默认值（Scav 那一档）。
## 取值：`EnemyDefs.preset("EnemyPreset_Scav")` → 字典；`EnemyDefs.f(cfg, "sightDistance")`。

const SOURCE := "res://docs/ref/data/enemies.json"

## 原作字段 → 默认值（取自 EnemyPreset_Scav）
const DEFAULTS := {
	"health": 45.0,
	"sightDistance": 15.0,
	"sightAngle": 100.0,
	"hearingAbility": 1.0,
	"nightVisionAbility": 0.5,
	"reactionTime": 0.65,
	"nightReactionTimeFactor": 1.5,
	"forgetTime": 8.0,
	"patrolRange": 8.0,
	"patrolTurnSpeed": 600.0,
	"combatTurnSpeed": 1200.0,
	"combatMoveRange": 8.0,
	"combatMoveTimeRange": {"min": 1.0, "max": 3.0, "expected": 2.0},
	"shootTimeRange": {"min": 0.5, "max": 1.2, "expected": 0.8},
	"shootTimeSpaceRange": {"min": 0.8, "max": 2.0, "expected": 1.2},
	"shootDelay": 0.35,
	"shootCanMove": true,
	"gunScatterMultiplier": 0.65,
	"scatterMultiIfOffScreen": 4.0,
	"scatterMultiIfTargetRunning": 3.0,
	"damageMultiplier": 0.9,
	"moveSpeedFactor": 1.0,
	"forceTracePlayerDistance": 0.0,
	"dropBoxOnDead": true,
	"aiCombatFactor": 1.0,
}

static var _by_preset: Dictionary = {}
static var _loaded := false


static func _ensure() -> void:
	if _loaded:
		return
	_loaded = true
	if not FileAccess.file_exists(SOURCE):
		push_warning("[ai] 找不到 %s，敌人全部走默认参数" % SOURCE)
		return
	var v: Variant = JSON.parse_string(FileAccess.get_file_as_string(SOURCE))
	if not (v is Array):
		push_warning("[ai] %s 不是数组" % SOURCE)
		return
	for e in v as Array:
		if e is Dictionary and (e as Dictionary).has("preset"):
			_by_preset[str((e as Dictionary)["preset"])] = e


## 一份预设（缺字段已补默认值）。找不到预设时整份默认 + 打一次警告
static func preset(name: String) -> Dictionary:
	_ensure()
	var out := DEFAULTS.duplicate(true)
	out["preset"] = name
	if _by_preset.has(name):
		var src := _by_preset[name] as Dictionary
		for k in DEFAULTS:
			if src.has(k) and src[k] != null:
				out[k] = src[k]
	elif name != "":
		push_warning("[ai] 敌人预设 %s 不在 enemies.json 里，走默认值" % name)
	return out


static func has_preset(name: String) -> bool:
	_ensure()
	return _by_preset.has(name)


static func count() -> int:
	_ensure()
	return _by_preset.size()


static func f(cfg: Dictionary, key: String) -> float:
	return float(cfg.get(key, DEFAULTS.get(key, 0.0)))


## 原作的 {min, max, expected} 区间随机：在 [min, max] 里取，期望贴近 expected（三角分布）
static func range_sample(cfg: Dictionary, key: String) -> float:
	var r: Variant = cfg.get(key, DEFAULTS.get(key, {}))
	if not (r is Dictionary):
		return float(r)
	var d := r as Dictionary
	var lo := float(d.get("min", 0.0))
	var hi := float(d.get("max", lo))
	var mode := clampf(float(d.get("expected", (lo + hi) * 0.5)), lo, hi)
	if hi <= lo:
		return lo
	var u := randf()
	var c := (mode - lo) / (hi - lo)
	if u < c:
		return lo + sqrt(u * (hi - lo) * (mode - lo))
	return hi - sqrt((1.0 - u) * (hi - lo) * (hi - mode))
