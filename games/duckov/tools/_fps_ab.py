"""在"旧单图"和"新拼接世界"之间切换 main 的指向，用来 A/B 量帧率。
切完必须切回来，脚本自己会校验。用法: python _fps_ab.py old|new
"""
import io
import sys

ROOT = r"D:\GodotProject\warducks\games\duckov"
SWAPS = [
    (ROOT + r"\scenes\main.tscn", [
        ("scenes/world_render.scn", "scenes/level34_render.scn"),
        ("scenes/world_collision.scn", "scenes/level34_collision.scn"),
    ]),
    (ROOT + r"\scenes\terrain.tscn", [
        ("data/terrain_height_world.res", "data/terrain_height.res"),
        ("art/level/terrain_mesh_world.res", "art/level/terrain_mesh.res"),
        ("art/level/terrain_mask_world.res", "art/level/terrain_mask.res"),
    ]),
    (ROOT + r"\scripts\level_render.gd", [
        ("art/level/materials/world_materials.tres",
         "art/level/materials/level34_materials.tres"),
    ]),
]


def apply(mode):
    for path, pairs in SWAPS:
        t = io.open(path, encoding="utf-8").read()
        for new_s, old_s in pairs:
            if mode == "old":
                t = t.replace(new_s, old_s)
            else:
                t = t.replace(old_s, new_s)
        io.open(path, "w", encoding="utf-8", newline="").write(t)


def verify(mode):
    want = "level34_" if mode == "old" else "world_"
    bad = []
    for path, _ in SWAPS:
        t = io.open(path, encoding="utf-8").read()
        if "world_" in t and mode == "old":
            bad.append(path)
        if "level34_" in t and mode == "new" and "level34" not in path:
            bad.append(path)
    return bad


if __name__ == "__main__":
    mode = sys.argv[1] if len(sys.argv) > 1 else "new"
    apply(mode)
    bad = verify(mode)
    print("mode=%s unverified=%s" % (mode, bad))
