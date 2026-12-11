extends Node
## NUM N-09：核心常量表（`data/tuning/core.tres` → `ItemDefs`）的真机测试。
##
## 要回答的四件事：
##   ① `ItemDefs._static_init()` 真的把表读进来了（不是退回代码基线）
##   ② 表里的 11 个字段和原作数值一致（10 / 45 / 40 / 100 / 100 / 4 / 6 / 100 / 10 / 5 / 4）
##   ③ 改表 → `boot()`，运行时构造的背包 / 生命立刻吃新值（真表驱动，不是常量）
##   ④ `reload()` 能回到磁盘上的表，不会把上一轮的注入留在内存里
##
## 用法：
##   godot --headless --path D:\GodotProject\warducks \
##         res://games/duckov/tools/core_tuning_test.tscn

## core.tres 里应当写着的原作数值（改表要连这里一起改，防止悄悄漂）
const WANT := {
	"base_capacity": 10,
	"base_max_weight": 45.0,
	"base_max_health": 40.0,
	"base_max_energy": 100.0,
	"base_max_water": 100.0,
	"base_walk_speed": 4.0,
	"base_run_speed": 6.0,
	"base_max_stamina": 100.0,
	"dash_stamina_cost": 10.0,
	"grid_columns": 5,
	"quick_slots": 4,
}

## 注入用的另一套数值，用来证明"改表就变"
const INJECT := {
	"base_capacity": 20,
	"base_max_weight": 60.0,
	"base_max_health": 55.0,
	"base_max_energy": 200.0,
	"base_max_water": 150.0,
	"base_walk_speed": 3.0,
	"base_run_speed": 5.0,
	"base_max_stamina": 120.0,
	"dash_stamina_cost": 25.0,
	"grid_columns": 8,
	"quick_slots": 6,
}

var _asserts := 0
var _fails := 0


func _ready() -> void:
	_phase_load()
	_phase_override()
	_phase_restore()
	print("[core-tuning-test] 断言=%d 失败=%d" % [_asserts, _fails])
	get_tree().quit(0 if _fails == 0 else 1)


# ---------------------------------------------------------------- ① 表真的读进来了

func _phase_load() -> void:
	print("[core-tuning-test] --- ① _static_init 读表 ---")
	var t := ItemDefs.core_table()
	_check("core.tres 加载成功（没退回空表）", t != null and t.entry_count() >= 0
		and not t.title.is_empty(), "title=%s" % str("null" if t == null else t.title))
	_check("表里 defaults 不为空", not t.defaults.is_empty(),
		"%d 项" % t.defaults.size())
	var got := ItemDefs.core_values()
	_check("core_values() 有 11 个字段，键和 CORE_LABELS 对得上",
		got.size() == ItemDefs.CORE_LABELS.size()
		and got.keys().all(func(k: String) -> bool:
			return ItemDefs.CORE_LABELS.has(k)),
		"%d 项" % got.size())
	for k in WANT:
		var want: float = float(WANT[k])
		var now: float = float(got.get(k, -1.0))
		_check("%s = %s（原作值）" % [k, str(WANT[k])],
			is_equal_approx(now, want),
			"实际 %s ｜ %s" % [str(got.get(k)), str(ItemDefs.CORE_LABELS.get(k, ""))])


# ---------------------------------------------------------------- ② 改表就变

func _phase_override() -> void:
	print("[core-tuning-test] --- ② 注入一张新表 → boot() ---")
	var t := TuningTable.new()
	t.title = "核心常量（测试注入）"
	t.defaults = INJECT.duplicate()
	ItemDefs._core = t
	ItemDefs.boot()
	var got := ItemDefs.core_values()
	for k in INJECT:
		var want: float = float(INJECT[k])
		_check("%s 跟着表变成 %s" % [k, str(INJECT[k])],
			is_equal_approx(float(got.get(k, -1.0)), want),
			"实际 %s" % str(got.get(k)))
	# 运行时构造的两类对象必须吃新值（常量派做不到这一点）
	var inv := Inventory.new()
	_check("Inventory.new() 的格数吃表（20 格）", inv.capacity == 20
		and inv.columns == 8, "capacity=%d columns=%d" % [inv.capacity, inv.columns])
	var v := Vitals.new()
	_check("Vitals.new() 的上限吃表（能量 200 / 水分 150）",
		is_equal_approx(v.max_energy, 200.0) and is_equal_approx(v.max_water, 150.0),
		"energy=%.1f water=%.1f" % [v.max_energy, v.max_water])
	_check("显式传值时表不插手（Inventory.new(3, 2)）",
		Inventory.new(3, 2).capacity == 3, "capacity=%d" % Inventory.new(3, 2).capacity)


# ---------------------------------------------------------------- ③ 回到磁盘的表

func _phase_restore() -> void:
	print("[core-tuning-test] --- ③ reload() 回到磁盘上的表 ---")
	ItemDefs.reload()
	var got := ItemDefs.core_values()
	var back := true
	for k in WANT:
		if not is_equal_approx(float(got.get(k, -1.0)), float(WANT[k])):
			back = false
	_check("reload() 之后 11 个字段全部回到 core.tres 的值", back,
		"base_capacity=%s dash=%s grid=%s" % [str(got.get("base_capacity")),
			str(got.get("dash_stamina_cost")), str(got.get("grid_columns"))])
	var inv := Inventory.new()
	_check("背包也跟着回到 10 格 / 5 列", inv.capacity == 10 and inv.columns == 5,
		"capacity=%d columns=%d" % [inv.capacity, inv.columns])


func _check(title: String, ok: bool, detail := "") -> void:
	_asserts += 1
	if not ok:
		_fails += 1
	print("  %-56s %s  %s" % [title, "OK" if ok else "BAD", detail])
