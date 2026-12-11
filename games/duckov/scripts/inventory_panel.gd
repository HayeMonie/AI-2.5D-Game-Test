extends RefCounted
## BUG-111/112：背包 / 后备箱 / 仓库的共享渲染入口。
##
## 当前主场景仍绑定 `scripts/inventory_ui.gd` 的 InventoryPanel 类；按本次
## 写入边界不改那个文件 / 场景，DuckovSkin.apply() 会识别面板并把网格收紧、
## 把逐格与跨格绘制接到现有 `InventoryPanel` 实例上。后备箱 / 仓库不在本次
## 写入范围，整合时直接调用下面三个接口即可，不需要复制绘制代码：
##
##   DuckovSkin.configure_inventory_grid(my_grid)
##   var st := DuckovSkin.inventory_cell_state(inv, i, cell_px)
##   DuckovSkin.draw_inventory_cell(button, st)
##   var fp := DuckovSkin.inventory_footprint_state(inv, buttons, root, i, cell_px)
##   DuckovSkin.draw_inventory_footprint(root, fp)
##
## `inv` 是 Inventory；`buttons` 与 inv.cells 一一对应；`root` 是带 _draw()
## 的面板 Control；`cell_px` 是布局完成后的实际格边长。

const GRID_GAP := DuckovSkin.INVENTORY_GRID_GAP


## 给整合者的单格入口：把按钮与 Inventory 的第 i 格绑定。
static func draw_cell(button: Button, inv: Inventory, index: int, cell_px: float) -> Dictionary:
	var state := DuckovSkin.inventory_cell_state(inv, index, cell_px)
	DuckovSkin.draw_inventory_cell(button, state)
	return state


## 给整合者的整块入口：返回可断言状态并在 root 上画合并区域。
static func draw_footprint(root: Control, inv: Inventory, buttons: Array,
		index: int, cell_px: float) -> Dictionary:
	var state := DuckovSkin.inventory_footprint_state(inv, buttons, root, index, cell_px)
	DuckovSkin.draw_inventory_footprint(root, state)
	return state


## 给整合者的网格入口。
static func configure_grid(grid: GridContainer) -> void:
	DuckovSkin.configure_inventory_grid(grid)
