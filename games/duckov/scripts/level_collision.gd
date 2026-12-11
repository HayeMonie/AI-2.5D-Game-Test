extends Node3D
class_name LevelCollision
## 烘焙出来的关卡碰撞层根节点：分块的 StaticBody3D + 出生点元数据。
## 由 tools/bake_level.gd 生成并写入 spawn_position / level_min_y / level_max_y。

@export var spawn_position := Vector3.ZERO
## 拼接世界里其余每张图各自的落脚点，顺序跟 WorldTiles.tiles() 一致
## （extra_spawns[0] 对应第 2 张图）。传送 / 调试切图时直接用。
@export var extra_spawns: Array[Vector3] = []
@export var level_min_y := 0.0
@export var level_max_y := 0.0
@export var collision_triangles := 0
@export var collision_chunks := 0
@export var collision_bodies := 0
@export var collision_coverage_triangles := 0
