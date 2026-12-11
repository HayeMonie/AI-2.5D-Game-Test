class_name AutomationLab
extends Node3D
## 可直接 F6 运行的自动化产线体验场景。静态厂区、模块与 HUD 均保存在 tscn；
## 只有带上货包和卡车行驶位置是运行时表现。

@onready var ledger: AutomationLabService = $Ledger
@onready var line: AutomationLine = $Line
@onready var tabs: TabContainer = $HUD/Root/LeftPanel/LeftMargin/LeftVBox/Tabs
@onready var goal_choice: OptionButton = $HUD/Root/LeftPanel/LeftMargin/LeftVBox/Tabs/Operate/Actions/GoalChoice
@onready var speed_choice: OptionButton = $HUD/Root/LeftPanel/LeftMargin/LeftVBox/Tabs/Operate/Actions/SpeedChoice
@onready var ledger_label: Label = $HUD/Root/RightPanel/RightMargin/RightVBox/LedgerLabel
@onready var stage_label: Label = $HUD/Root/RightPanel/RightMargin/RightVBox/StageLabel
@onready var power_label: Label = $HUD/Root/RightPanel/RightMargin/RightVBox/PowerLabel
@onready var truck_label: Label = $HUD/Root/RightPanel/RightMargin/RightVBox/TruckLabel
@onready var status_label: Label = $HUD/Root/RightPanel/RightMargin/RightVBox/StatusLabel
@onready var refine_progress: ProgressBar = $HUD/Root/RightPanel/RightMargin/RightVBox/RefineProgress
@onready var assemble_progress: ProgressBar = $HUD/Root/RightPanel/RightMargin/RightVBox/AssembleProgress
@onready var guide_label: Label = $HUD/Root/GuidePanel/GuideLabel
@onready var tokens_root: Node3D = $World/VisualTokens

const LANE_POINTS := {
	"raw": [Vector3(-7.7, 0.92, -2.2), Vector3(-2.8, 0.92, -2.2)],
	"mat": [Vector3(-1.8, 0.92, -2.2), Vector3(2.0, 0.92, -2.2)],
	"crate": [Vector3(3.1, 0.92, -2.2), Vector3(7.1, 0.92, -2.2)],
}
const TRUCK_START := Vector3(7.8, 0.65, 3.1)
const TRUCK_END := Vector3(7.4, 0.65, 7.5)

var _token_nodes: Dictionary = {}
var _view_clock := 0.0


func _ready() -> void:
	line.setup(ledger)
	line.notice.connect(_on_notice)
	line.state_changed.connect(_refresh)
	tabs.set_tab_title(0, "采集")
	tabs.set_tab_title(1, "施工")
	tabs.set_tab_title(2, "运行")
	goal_choice.add_item("弹药箱 · 40 锈料 → 4 箱", 0)
	goal_choice.add_item("维修件 · 40 锈料 + 12 矿石 → 3 箱", 1)
	goal_choice.item_selected.connect(_on_goal_selected)
	speed_choice.add_item("1× 实时", 0)
	speed_choice.add_item("4× 加速", 1)
	speed_choice.add_item("8× 加速", 2)
	speed_choice.item_selected.connect(_on_speed_selected)
	_bind_buttons()
	_refresh()


func _process(delta: float) -> void:
	line.advance(delta)
	_view_clock += delta
	if _view_clock >= 0.05:
		_view_clock = 0.0
		_update_visuals()


func _bind_buttons() -> void:
	var gather := "HUD/Root/LeftPanel/LeftMargin/LeftVBox/Tabs/Gather/Actions/"
	(get_node(gather + "HarvestScrap") as Button).pressed.connect(_harvest.bind("scrap"))
	(get_node(gather + "HarvestOre") as Button).pressed.connect(_harvest.bind("ore"))
	(get_node(gather + "TakeSledge") as Button).pressed.connect(line.take_sledge)
	(get_node(gather + "Unload") as Button).pressed.connect(line.unload_raw)
	var build := "HUD/Root/LeftPanel/LeftMargin/LeftVBox/Tabs/Build/Actions/"
	(get_node(build + "BuildRefinery") as Button).pressed.connect(_build.bind("refinery"))
	(get_node(build + "BuildAssembler") as Button).pressed.connect(_build.bind("assembler"))
	(get_node(build + "BuildRawBelt") as Button).pressed.connect(_build.bind("raw_belt"))
	(get_node(build + "BuildMatBelt") as Button).pressed.connect(_build.bind("mat_belt"))
	(get_node(build + "BuildCrateBelt") as Button).pressed.connect(_build.bind("crate_belt"))
	(get_node(build + "BuildGenerator") as Button).pressed.connect(_build.bind("generator"))
	(get_node(build + "FuelGenerator") as Button).pressed.connect(line.fuel_generator)
	(get_node(build + "ToggleGenerator") as Button).pressed.connect(line.toggle_generator)
	var operate := "HUD/Root/LeftPanel/LeftMargin/LeftVBox/Tabs/Operate/Actions/"
	(get_node(operate + "StartPlan") as Button).pressed.connect(line.start_plan)
	(get_node(operate + "LoadTruck") as Button).pressed.connect(line.load_truck)
	(get_node(operate + "DispatchTruck") as Button).pressed.connect(line.dispatch_truck)
	(get_node(operate + "ResetDemo") as Button).pressed.connect(_reset_demo)


func _harvest(kind: String) -> void:
	line.harvest(kind)
	_refresh()


func _build(module: String) -> void:
	line.build_module(module)
	_refresh()


func _on_goal_selected(index: int) -> void:
	line.set_goal("repair" if index == 1 else "ammo")
	_refresh()


func _on_speed_selected(index: int) -> void:
	line.speed_scale = [1.0, 4.0, 8.0][index]
	line.notice.emit("模拟速度已设为 %d×。" % int(line.speed_scale))
	_refresh()


func _reset_demo() -> void:
	line.reset_demo()
	goal_choice.select(0)
	speed_choice.select(0)
	tabs.current_tab = 0
	_refresh()


func _on_notice(_text: String) -> void:
	_refresh()


func _refresh() -> void:
	if ledger == null or line == null:
		return
	var depot := AutomationLabService.DEPOT
	var refinery := AutomationLabService.REFINERY
	var factory := AutomationLabService.FACTORY
	var base := AutomationLabService.FRONT_BASE
	var goal_cs := maxi(LogiMats.crate_size(line.goal), 1)
	var produced := ledger.stock_of(depot, line.goal)
	ledger_label.text = (
		"背包  锈料 %d   矿石 %d\n"
		+ "资源田  锈料 %.0f   矿石 %.0f\n"
		+ "工业园大库  锈料 %.0f   矿石 %.0f\n"
		+ "精炼厂  建材 %.0f   金属锭 %.0f\n"
		+ "装配机  建材 %.0f   成品 %.0f\n"
		+ "大库成品  %s %.0f（%.0f 箱）\n"
		+ "前线  弹药 %.0f   维修 %.0f"
	) % [
		int(line.carried.get("scrap", 0)), int(line.carried.get("ore", 0)),
		ledger.remaining(AutomationLabService.FIELD_SCRAP),
		ledger.remaining(AutomationLabService.FIELD_ORE),
		ledger.stock_of(depot, "scrap"), ledger.stock_of(depot, "ore"),
		ledger.stock_of(refinery, "bmats"), ledger.stock_of(refinery, "ingot"),
		ledger.stock_of(factory, "bmats"), ledger.stock_of(factory, line.goal),
		LogiMats.kind_name(line.goal), produced, produced / float(goal_cs),
		ledger.stock_of(base, "ammo"), ledger.stock_of(base, "repair"),
	]
	var stage := "准备施工"
	if line.delivery_complete:
		stage = "完成：前线收到补给"
	elif line.truck_state == "enroute" or line.truck_state == "blocked":
		stage = "运输中：卡车驶向前线"
	elif line.truck_state == "loaded":
		stage = "成品已装车"
	elif line.plan_complete:
		stage = "生产完成：可以装车"
	elif line.plan_active:
		stage = "产线运行中"
	elif line.construction_ready():
		stage = "设备就位：选择配方开工"
	stage_label.text = stage
	power_label.text = "电网 %s  ·  储能 %.0f kJ  ·  大库能源 %.0f" % [
		"运行" if line.powered and line.plan_active else ("待机" if line.generator_on else "断开"),
		line.power_kj, ledger.stock_of(depot, "energy")]
	truck_label.text = "卡车 %s  ·  载货 %d 单位  ·  前线兵员补给 %.0f" % [
		_truck_state_name(line.truck_state), line.truck_units, ledger.stock_of(base, "shirt")]
	status_label.text = line.status_text
	refine_progress.value = ledger.progress_of(refinery, "bmats") * 100.0
	assemble_progress.value = ledger.progress_of(factory, line.goal) * 100.0
	var guide := "① 采集 40 锈料"
	if line.goal == "repair":
		guide += " + 12 矿石"
	guide += "   ② 卸货   ③ 安装六模块 / 装填能源   ④ 选配方开工   ⑤ 装车发往前线"
	guide_label.text = guide
	var build := "HUD/Root/LeftPanel/LeftMargin/LeftVBox/Tabs/Build/Actions/"
	for pair in [["BuildRefinery", "refinery"], ["BuildAssembler", "assembler"],
			["BuildRawBelt", "raw_belt"], ["BuildMatBelt", "mat_belt"],
			["BuildCrateBelt", "crate_belt"], ["BuildGenerator", "generator"]]:
		var button := get_node(build + str(pair[0])) as Button
		button.disabled = bool(line.built.get(str(pair[1]), false))
		button.text = ("✓ " if button.disabled else "+ ") + line.module_name(str(pair[1]))
	(get_node(build + "FuelGenerator") as Button).text = "装填能源块（大库 %.0f）" % ledger.stock_of(depot, "energy")
	(get_node(build + "ToggleGenerator") as Button).text = "关闭电网" if line.generator_on else "接通电网"
	var operate := "HUD/Root/LeftPanel/LeftMargin/LeftVBox/Tabs/Operate/Actions/"
	(get_node(operate + "LoadTruck") as Button).disabled = not line.plan_complete or line.truck_state != "idle"
	(get_node(operate + "DispatchTruck") as Button).disabled = line.truck_state != "loaded"
	(get_node(operate + "StartPlan") as Button).disabled = line.plan_active
	goal_choice.disabled = line.plan_active


func _truck_state_name(state: String) -> String:
	match state:
		"loaded": return "已装车"
		"enroute": return "运输中"
		"blocked": return "等待卸货"
		"arrived": return "已送达"
	return "待命"


func _update_visuals() -> void:
	$World/Factory/Refinery.visible = bool(line.built.get("refinery", false))
	$World/Factory/Assembler.visible = bool(line.built.get("assembler", false))
	$World/Factory/RawBelt.visible = bool(line.built.get("raw_belt", false))
	$World/Factory/MatBelt.visible = bool(line.built.get("mat_belt", false))
	$World/Factory/CrateBelt.visible = bool(line.built.get("crate_belt", false))
	$World/Factory/Generator.visible = bool(line.built.get("generator", false))
	$World/Factory/GeneratorGlow.visible = line.generator_on and line.power_kj > 0.0
	var truck := $World/Truck as Node3D
	truck.visible = line.truck_state != "idle"
	truck.position = TRUCK_START.lerp(TRUCK_END, line.truck_progress)
	var seen: Dictionary = {}
	for lane in ["raw", "mat", "crate"]:
		for packet in line.packets_of(lane):
			var id := int(packet.get("id", 0))
			seen[id] = true
			var visual := _token_nodes.get(id) as MeshInstance3D
			if visual == null:
				visual = MeshInstance3D.new()
				var mesh := BoxMesh.new()
				mesh.size = Vector3(0.38, 0.34, 0.38)
				visual.mesh = mesh
				var material := StandardMaterial3D.new()
				material.albedo_color = _kind_color(str(packet.get("kind", "")))
				material.emission_enabled = true
				material.emission = material.albedo_color * 0.45
				visual.material_override = material
				tokens_root.add_child(visual)
				_token_nodes[id] = visual
			var points := LANE_POINTS[lane] as Array
			visual.position = (points[0] as Vector3).lerp(points[1] as Vector3,
				float(packet.get("progress", 0.0)))
	for id in _token_nodes.keys():
		if not seen.has(id):
			(_token_nodes[id] as Node).queue_free()
			_token_nodes.erase(id)


func _kind_color(kind: String) -> Color:
	match kind:
		"scrap": return Color(0.94, 0.42, 0.25)
		"ore": return Color(0.58, 0.68, 0.80)
		"bmats": return Color(0.93, 0.68, 0.28)
		"ingot": return Color(0.70, 0.80, 0.94)
		"ammo": return Color(0.35, 0.90, 0.68)
		"repair": return Color(0.45, 0.75, 1.0)
	return Color.WHITE
