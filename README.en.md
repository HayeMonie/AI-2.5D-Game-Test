# Warducks

[简体中文](README.md) · **English** · [日本語](README.ja.md)

Warducks is a 2.5D top-down action game prototype built in Godot 4.7. Players move, aim, fight, and scavenge in a 3D world. They use inventories and vehicles to carry supplies, resupply in safe zones, and contest the raid core with their team. Delivering the core to your team's safe zone wins the round. The main menu offers solo play, hosting, and joining. Forkland is the default map.

## How the project fits together

`project.godot` configures input, the main menu, and two autoloads. `NetSession` handles sessions and connections. `EngRuntime` manages runtime diagnostics, graphics quality, achievements, and mod loading. The main menu selects a map. Forkland extends the shared `main.gd` script to assemble terrain, buildings, players, and raid services. The HUD and menus display state and respond to signals. See the [project configuration](project.godot), [main menu](games/duckov/scripts/ui/main_menu.gd), [Forkland](games/duckov/scripts/level/forkland/forkland_raid_main.gd), [shared scene script](games/duckov/scripts/main.gd), [NetSession](games/duckov/scripts/net/net_session.gd), and [EngRuntime](games/duckov/scripts/eng/eng_runtime.gd).

| Module | Components and source | AI development and verification |
| --- | --- | --- |
| Player and camera | Movement, sprinting, stamina, interaction, and the top-down camera. [Player](games/duckov/scripts/player.gd) · [Camera](games/duckov/scripts/top_down_camera.gd) | Have AI map inputs to character states and check movement, sprinting, and camera occlusion in a minimal test scene. |
| Combat and equipment | In-game projectiles, damage, reloads, attachments, and weapon stats. [Weapon](games/duckov/scripts/weapon.gd) · [Loadout calculation](games/duckov/scripts/gun_build.gd) | Have AI write stat calculations and fixtures. Check empty ammo, interrupted reloads, and incompatible attachments. |
| Enemies and navigation | Perception, state machines, squad behavior, and pathfinding. [Enemy AI](games/duckov/scripts/ai) · [Navigation](games/duckov/scripts/nav) | Have AI define state transitions and a fixed test layout. Reproduce patrols, player detection, lost targets, and obstacle avoidance. |
| Map and raid | Terrain, buildings, zones, core delivery, round resolution, and reset. [Map](games/duckov/scripts/level) · [Raid](games/duckov/scripts/raid) | Have AI build zones with primitive shapes. Verify that the core scores only in the team's own safe zone and the round resolves once. |
| Loot, inventory, and medical | Drops, container searches, item stacks, injuries, and rescue. [Loot](games/duckov/scripts/loot_service.gd) · [Inventory](games/duckov/scripts/inventory.gd) · [Medical](games/duckov/scripts/medical) | Have AI test item transfers and player states. Cover full inventories, partial transfers, successful rescue, and interrupted rescue. |
| Quests, shops, and economy | Quest progress, goods, purchases, and balances. [Quests](games/duckov/scripts/quest) · [Shops](games/duckov/scripts/shop) · [Economy](games/duckov/scripts/economy) | Have AI generate fixtures from quest definitions. Check completion, insufficient funds, and one-time rewards. |
| Logistics and production | Gathering, refining, stockpiles, transport, outpost consumption, and a production-line sandbox. [Logistics](games/duckov/scripts/logistics) · [Production lines](games/duckov/scripts/automation) | Have AI simulate the supply chain. Verify stock counts, material shortages, and finished goods entering storage. |
| Vehicles | Ground and air vehicles, seats, cargo, and repairs. [Vehicles](games/duckov/scripts/vehicle) | Have AI implement entering, exiting, and seat changes with placeholder models. Check full cargo, occupied seats, and vehicle state synchronization. |
| UI and tutorial | Main menu, HUD, inventory views, prompts, and tutorial steps. [UI](games/duckov/scripts/ui) · [Tutorial](games/duckov/scripts/tutorial) | Have AI build panels and prompts for each state. Check input focus, long text, window scaling, and resuming a tutorial. |
| Multiplayer | Hosting, joining, version handshake, state sync, and reconnection. [Networking](games/duckov/scripts/net) · [Network test scripts](games/duckov/tools/net) | Have AI start a local host and client. Check joining, reconnecting after a disconnect, and agreement on important game state. |
| Presentation and environment | Character animation, materials, weather, audio, and effects. [Characters](games/duckov/scripts/character) · [Weather](games/duckov/scripts/weather) · [Audio](games/duckov/scripts/audio) · [Effects](games/duckov/scripts/fx) · [Shaders](MagicLomix/Shaders) | Have AI generate original placeholders, shaders, and import scripts. Use editor previews to verify animation attachment points, rain effects, and sound events. |
| Runtime and tools | Diagnostics, graphics quality, achievements, mods, tuning, and regression scripts. [Runtime](games/duckov/scripts/eng) · [Tuning plugin](addons/tuning_editor) · [Development tools](games/duckov/tools) | Have AI organize logs and write reproduction scripts. Check performance, configuration reads, and existing behavior after changes. |

## Developing a module with AI

In this workflow, AI reads the code, breaks down the task, designs interfaces, implements changes, writes and runs tests, and documents the result. The project owner supplies the gameplay goals, assets, and acceptance criteria and decides whether to merge based on observed results. The table above maps this workflow to the current source tree.

1. **Define an observable result.** Describe the player action, expected result, failure conditions, and scope. Ask AI to read the entry scripts, callers, signals, `Resource` data, and existing tests before proposing interfaces and test cases.
2. **Get a minimal end-to-end flow working.** Ask AI to build a small test scene with fixtures or original placeholders and implement one complete behavior. Once it works, connect the full scenes, tuning data, and local assets.
3. **Integrate through existing interfaces.** Have AI reuse services and signals, implement rules in the owning module, and connect them to the map, HUD, or networking layer. When a shared interface changes, check its existing scenes and callers.
4. **Run and record verification.** Have AI run the module checks, relevant regression tests, and the main flow in the complete project. Record the actual commands and results. Review screenshots for UI changes and verify multiplayer changes with multiple local instances.
5. **Prepare a reviewable commit.** Have AI review the diff, update the README and test notes, and inspect the staged files. Scenes and art assets are managed in the complete local project. The remote repository carries source and documentation.

Example task to give AI

> Add an inventory regression test. Read `inventory.gd`, `inventory_test.gd`, and the callers that transfer items. Use a fixed fixture to test picking up two items with space for only one, then check the quantities in the inventory and on the ground. Use the existing interfaces where possible. Run the relevant tests and report actual results, changed files, and any checks that require the complete local project.

Existing checks include [weapon data](games/duckov/tools/weapon_data_test.gd), [inventory](games/duckov/tools/inventory_test.gd), [raid reset](games/duckov/tools/raid_reset_test.gd), and [vehicles](games/duckov/tools/vehicle_test.gd).

## Opening the complete project

GitHub provides the source, project configuration, and test scripts. To run the game, obtain the scenes, data resources, and art assets from the complete project package and preserve their original `res://` paths.

1. Extract the complete Windows project package. It includes a custom build of Godot 4.7.1 RC Mono.
2. Double-click `Open-Warducks.bat` or open `Warducks/project.godot` with the bundled editor.
3. Wait for the first resource import to finish. Press **F5** to open the main menu, or open a test scene in the editor and press **F6**.
