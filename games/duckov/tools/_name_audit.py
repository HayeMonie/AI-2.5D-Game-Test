"""按 bake_level.gd 的命名规则给 unity_level34 的网格分类，挑出可疑组合。

只读分析：不改动任何场景。
用法: python games/duckov/tools/_name_audit.py
"""
import re
import os

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
TSCN = os.path.join(ROOT, "games", "duckov", "art", "level", "unity_level34.tscn")

NAME_PATTERN = re.compile(r"(?i)terrain|road|floor|ground|stair|step|bridge|plat|wall|build|house|roof")
EXCLUDE_RE = re.compile(r"(?i)(col_|trigger|fowblock|navmesh|occluder|lod_|decal|invisible|blocker)")
DOOR_RE = re.compile(r"(?i)(^|[^a-z])(door|gate|shutter)")
WINDOW_RE = re.compile(r"(?i)window|windnow|glass|blinds|curtain")

NODE_RE = re.compile(r'^\[node name="([^"]*)"(.*)\]$')
MESH_RE = re.compile(r'mesh = ExtResource\("([^"]+)"\)')
EXT_RE = re.compile(r'^\[ext_resource type="ArrayMesh" path="([^"]+)" id="([^"]+)"\]')


def load():
    mesh_of = {}
    rows = []
    cur = None
    with open(TSCN, "r", encoding="utf-8", errors="replace") as fh:
        for line in fh:
            line = line.strip()
            m = EXT_RE.match(line)
            if m:
                mesh_of[m.group(2)] = os.path.basename(m.group(1))[: -len(".obj")]
                continue
            m = NODE_RE.match(line)
            if m:
                cur = {"node": m.group(1), "mesh_id": None}
                rows.append(cur)
                continue
            m = MESH_RE.search(line)
            if m and cur is not None:
                cur["mesh_id"] = m.group(1)
    return rows, mesh_of


def main():
    rows, mesh_of = load()
    print("节点总数=%d" % len(rows))

    combo_door = {}
    combo_win = {}
    excluded_struct = {}
    for r in rows:
        nm = r["node"]
        path = mesh_of.get(r["mesh_id"] or "", "")
        struct_here = NAME_PATTERN.search(nm) or NAME_PATTERN.search(path)
        if struct_here and DOOR_RE.search(nm):
            combo_door[nm] = combo_door.get(nm, 0) + 1
        if struct_here and WINDOW_RE.search(nm):
            combo_win[nm] = combo_win.get(nm, 0) + 1
        if struct_here and EXCLUDE_RE.search(nm):
            excluded_struct[nm] = excluded_struct.get(nm, 0) + 1

    def dump(title, d):
        print("\n== %s (%d 个基名, %d 个实例) ==" % (title, len(d), sum(d.values())))
        for k, v in sorted(d.items(), key=lambda kv: -kv[1])[:40]:
            print("  %4d  %s" % (v, k))

    dump("结构名 且 命中 DOOR_RE（会被当装饰件排除碰撞）", combo_door)
    dump("结构名 且 命中 WINDOW_RE（同上）", combo_win)
    dump("结构名 且 命中 EXCLUDE_RE（隐形代理）", excluded_struct)


if __name__ == "__main__":
    main()
