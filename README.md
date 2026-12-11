# Warducks

**简体中文** · [English](README.en.md) · [日本語](README.ja.md)

Warducks 是一个用 Godot 4.7 开发的 2.5D 俯视动作游戏原型。玩家在 3D 地图中移动、瞄准、战斗和搜刮，用背包与载具搬运物资，在安全区补给，再与队友争夺战局核心。将核心送回己方安全区即可赢得该局。主菜单提供单机、创建主机和加入游戏，默认地图是岔口集旧街（Forkland）。

## 工程如何组成

`project.godot` 配置输入、主菜单和两个全局节点。`NetSession` 负责会话和连接，`EngRuntime` 负责运行时诊断、画质、成就和模组加载。主菜单选择地图，Forkland 在共享的 `main.gd` 上组装地形、建筑、玩家和战局服务。HUD 与菜单通过状态和信号展示结果。入口见 [工程配置](project.godot)、[主菜单](games/duckov/scripts/ui/main_menu.gd)、[Forkland](games/duckov/scripts/level/forkland/forkland_raid_main.gd)、[共享主场景脚本](games/duckov/scripts/main.gd)、[NetSession](games/duckov/scripts/net/net_session.gd) 和 [EngRuntime](games/duckov/scripts/eng/eng_runtime.gd)。

| 模块 | 组成与源码入口 | 交给 AI 的开发任务与验收 |
| --- | --- | --- |
| 玩家与相机 | 移动、冲刺、体力、交互、俯视镜头。[玩家](games/duckov/scripts/player.gd) · [相机](games/duckov/scripts/top_down_camera.gd) | 让 AI 把输入映射到角色状态，并在最小测试场景里验证移动、冲刺和镜头遮挡。 |
| 战斗与装备 | 游戏内弹丸、伤害、换弹、配件和武器属性结算。[武器](games/duckov/scripts/weapon.gd) · [装备配置](games/duckov/scripts/gun_build.gd) | 让 AI 编写结算逻辑和测试数据，检查弹药耗尽、换弹中断和不兼容配件。 |
| 敌人与导航 | 感知、状态机、小队行为和寻路。[敌人 AI](games/duckov/scripts/ai) · [导航](games/duckov/scripts/nav) | 让 AI 定义状态转换和固定测试布局，复现巡逻、发现玩家、丢失目标和绕过障碍。 |
| 地图与战局 | 地形、建筑、区域、核心交付、结果结算和开新局。[地图](games/duckov/scripts/level) · [战局](games/duckov/scripts/raid) | 让 AI 用简单几何体搭出区域，验证只有己方安全区能完成交付，且每局只结算一次。 |
| 搜刮、背包与医疗 | 掉落、容器搜索、物品堆叠、受伤和救援。[掉落](games/duckov/scripts/loot_service.gd) · [背包](games/duckov/scripts/inventory.gd) · [医疗](games/duckov/scripts/medical) | 让 AI 编写物品转移和角色状态的测试，覆盖背包已满、部分转移、救援成功及救援中断。 |
| 任务、商店与经济 | 任务进度、商品、交易和余额。[任务](games/duckov/scripts/quest) · [商店](games/duckov/scripts/shop) · [经济](games/duckov/scripts/economy) | 让 AI 从任务表生成测试数据，验证任务完成、余额不足和奖励只发放一次。 |
| 后勤与生产 | 采集、精炼、库存、运输、据点消耗和生产线实验。[后勤](games/duckov/scripts/logistics) · [生产线](games/duckov/scripts/automation) | 让 AI 模拟物品在各环节的流转，验证库存数量、物料短缺和生产完成后的入库。 |
| 载具 | 地面和空中载具、座位、货物与维修。[载具](games/duckov/scripts/vehicle) | 让 AI 先用占位模型开发上下车和换座，再检验满载、座位占用和载具状态同步。 |
| 界面与教程 | 主菜单、HUD、背包界面、提示和教学步骤。[界面](games/duckov/scripts/ui) · [教程](games/duckov/scripts/tutorial) | 让 AI 按状态制作面板和提示，检查输入焦点、长文本、窗口缩放和教程续接。 |
| 联机 | 创建与加入会话、版本握手、状态同步和重连。[联机](games/duckov/scripts/net) · [联机测试脚本](games/duckov/tools/net) | 让 AI 在本机启动主机和客户端，检查加入、断线重连及关键状态是否一致。 |
| 表现与环境 | 角色动画、材质、天气、音频和特效。[角色](games/duckov/scripts/character) · [天气](games/duckov/scripts/weather) · [音频](games/duckov/scripts/audio) · [特效](games/duckov/scripts/fx) · [着色器](MagicLomix/Shaders) | 让 AI 生成原创占位素材、着色器和导入脚本，并用编辑器预览验证动画挂点、雨效与声音事件。 |
| 运行时与工具 | 诊断、画质、成就、模组、数值编辑和回归脚本。[运行时](games/duckov/scripts/eng) · [调参插件](addons/tuning_editor) · [开发工具](games/duckov/tools) | 让 AI 整理日志、建立复现脚本，并验证改动后的性能、数值读取及现有功能。 |

## 如何让 AI 完成一个模块

在这个流程中，AI 负责调研代码、拆解任务、设计接口、实现、生成测试、运行验证和整理文档。项目负责人提供玩法目标、素材和验收标准，并根据实际运行结果决定是否合入。上表是按当前源码结构编写的开发指南。

1. **给出可观察的目标。** 提供玩家操作、预期结果、失败条件和明确的改动范围。让 AI 先读入口脚本、调用方、信号、`Resource` 数据和现有测试，再给出模块接口与测试用例。
2. **先把最小流程跑通。** 让 AI 用测试数据或原创占位素材搭建小场景，只实现一个端到端行为。流程稳定后，再接入正式场景、数值和本地素材。
3. **按现有接口集成。** 让 AI 复用服务和信号，在对应模块实现规则，再接到地图、HUD 或联机层。需要改动共享接口时，同时检查已有场景和调用方。
4. **执行并记录验收。** 让 AI 运行模块自检、相关回归和完整工程中的主流程，记录实际执行的命令与结果。涉及界面时查看截图，涉及联机时用多个本地实例验证。
5. **提交可复查的改动。** 让 AI 核对差异，更新 README 和测试说明，并检查暂存区。场景和美术资源在完整本地工程中管理，远端仓库提交源码与文档。

可直接交给 AI 的任务示例

> 为背包模块增加一项回归测试。先读 `inventory.gd`、`inventory_test.gd` 和物品转移的调用方。用固定测试数据复现背包只剩一个位置时拾取两件物品，检查背包和地面物品的数量。优先使用现有接口。运行相关测试并报告实际结果、修改文件和需要完整本地工程才能验证的步骤。

现有用例包括 [武器数据](games/duckov/tools/weapon_data_test.gd)、[背包](games/duckov/tools/inventory_test.gd)、[战局重置](games/duckov/tools/raid_reset_test.gd) 和 [载具](games/duckov/tools/vehicle_test.gd)。

## 打开完整工程

GitHub 提供源码、工程配置与测试脚本。运行需要另外取得完整工程中的场景、数据资源和美术素材，并保持原有 `res://` 路径。

1. 解压完整 Windows 工程包。工程包附带 Godot 4.7.1 RC Mono 定制版。
2. 双击 `Open-Warducks.bat`，或用随包编辑器打开 `Warducks/project.godot`。
3. 等待首次资源导入。按 **F5** 打开主菜单，或在编辑器中打开某个测试场景后按 **F6**。
