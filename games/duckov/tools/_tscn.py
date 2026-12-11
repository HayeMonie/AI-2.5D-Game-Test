# -*- coding: utf-8 -*-
"""把 unity_level34.tscn 的节点树解析出来：节点名 -> 世界变换 + 网格文件。

场景里每个 [node] 通过 parent="..." 指向父节点，层级可能很深，
所以先把节点拍平记下来，再沿 parent 链把 local transform 累乘到世界。
"""
import io, os, re, sys

ROOT = r"D:\GodotProject\warducks\games\duckov\art\level"
TSCN = os.path.join(ROOT, "unity_level34.tscn")

EXT = re.compile(r'^\[ext_resource type="(\w+)" path="([^"]+)" id="([^"]+)"\]')
NODE = re.compile(r'^\[node name="([^"]*)"(.*)\]$')
PROP = re.compile(r'(\w+)\s*=\s*(.+)$')
XFORM = re.compile(r'Transform3D\(\s*([^)]*)\)', re.S)

nodes = {}          # path -> dict(name, parent, local Transform3D or None, mesh, )
stack = []          # 当前父子路径栈，按Godot场景文件的"属性行缩进"判断层级其实更稳：这里用 parent= 字段
order = []
meshes = {}         # ext id -> 网格路径


def parse_transform(text):
    m = XFORM.search(text)
    if m is None:
        return None
    nums = re.findall(r'-?\d+(?:\.\d+)?(?:e-?\d+)?', m.group(1))
    v = [float(x) for x in nums]
    if len(v) != 12:
        return None
    # 文件里是 x_axis, y_axis, z_axis, origin 四个 Vector3；
    # 换成 X = row0·(vx,vy,vz) + origin 的行式布局，后面的乘法就统一了。
    out = [0.0] * 12
    out[0], out[1], out[2], out[3] = v[0], v[3], v[6], v[9]
    out[4], out[5], out[6], out[7] = v[1], v[4], v[7], v[10]
    out[8], out[9], out[10], out[11] = v[2], v[5], v[8], v[11]
    return out


def mat_mul(a, b):
    """3x4 行主序 [x.x x.y x.z o.x  y...] 相乘，a 为父 b 为子。"""
    out = [0.0] * 12
    for r in range(3):
        for c in range(3):
            out[r * 4 + c] = sum(a[r * 4 + k] * b[k * 4 + c] for k in range(3))
        out[r * 4 + 3] = sum(a[r * 4 + k] * b[k * 4 + 3] for k in range(3)) + a[r * 4 + 3]
    return out


IDENT = [1, 0, 0, 0,
         0, 1, 0, 0,
         0, 0, 1, 0]

cur = None
with io.open(TSCN, encoding="utf-8", errors="replace") as f:
    for raw in f:
        line = raw.rstrip("\n")
        s = line.strip()
        if not s:
            continue
        m = EXT.match(s)
        if m:
            if m.group(1) == "ArrayMesh":
                meshes[m.group(3)] = m.group(2)
            continue
        m = NODE.match(s)
        if m:
            name = m.group(1)
            rest = m.group(2)
            pm = re.search(r'parent="([^"]*)"', rest)
            parent = pm.group(1) if pm else ""
            parent = parent.strip(".")
            path = (parent + "/" + name) if parent else name
            nodes[path] = {"name": name, "parent": parent, "xform": None,
                           "mesh": None, "visible": True}
            order.append(path)
            cur = path
            continue
        if s.startswith("transform = "):
            if cur is not None:
                nodes[cur]["xform"] = parse_transform(s)
            continue
        if s.startswith("mesh = ExtResource("):
            mid = s.split('"')[1]
            nodes[cur]["mesh"] = meshes.get(mid, "")
            continue
        if s.startswith("visible = "):
            nodes[cur]["visible"] = s.split("=", 1)[1].strip() == "true"


def world_xf(path):
    xf = IDENT
    chain = []
    p = path
    guard = 0
    while p and guard < 64:
        guard += 1
        n = nodes.get(p)
        if n is None:
            break
        chain.append(n)
        p = n["parent"]
        if p == "":
            break
    for n in reversed(chain):
        if n["xform"] is not None:
            xf = mat_mul(xf, n["xform"])
    return xf


def apply_xf(xf, v):
    x, y, z = v
    return (
        xf[0] * x + xf[1] * y + xf[2] * z + xf[3],
        xf[4] * x + xf[5] * y + xf[6] * z + xf[7],
        xf[8] * x + xf[9] * y + xf[10] * z + xf[11],
    )


if __name__ == "__main__":
    want = sys.argv[1:] or ["Pfb_Wall_01_5", "Pfb_Wall_01_4_1", "SM_School_Door_05_36"]
    for path in order:
        n = nodes[path]
        if n["name"] in want:
            xf = world_xf(path)
            o = (xf[3], xf[7], xf[11])
            print("%-28s parent=%-40s pos=%.2f,%.2f,%.2f mesh=%s" % (
                n["name"], n["parent"][-46:], o[0], o[1], o[2],
                os.path.basename(n["mesh"] or "-")))
