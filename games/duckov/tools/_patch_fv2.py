# -*- coding: utf-8 -*-
import io

P = r"D:\GodotProject\warducks\games\duckov\tools\_frameview2.gd"
t = io.open(P, encoding="utf-8").read()
t = t.replace("var st := _game.get_world_3d().direct_space_state",
              "var st: PhysicsDirectSpaceState3D = _game.get_world_3d().direct_space_state")
t = t.replace("var player: Node3D = null", "")
assert "PhysicsDirectSpaceState3D = _game" in t
io.open(P, "w", encoding="utf-8", newline="").write(t)
print("ok")
