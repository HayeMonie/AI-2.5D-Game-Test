# -*- coding: utf-8 -*-
import io, sys
BASE = r"D:\GodotProject\warducks\games\duckov\scripts\ai\rust"
P = BASE + r"\zone_map.gd"
t = io.open(P, encoding="utf-8").read()
log = []

def rep(old, new):
    global t
    if old not in t:
        log.append(old[:60]); return
    t = t.replace(old, new, 1)

def rep_block(sub, n, new):
    global t
    ls = t.split("\n")
    idx = -1
    for i, ln in enumerate(ls):
        if sub in ln:
            idx = i; break
    if idx < 0:
        log.append("BLOCK " + sub); return
    ls[idx:idx+n] = new.split("\n")
    t = "\n".join(ls)

# --- 头注释：同心环 -> 同心相似椭圆，数字换半长轴 ---
rep_block("\u73b0\u5728\u7684\u51e0\u4f55\u662f**\u540c\u5fc3\u73af**", 5,
  "## \u73b0\u5728\u7684\u51e0\u4f55\u662f**\u540c\u5fc3\u76f8\u4f3c\u692d\u5706**\uff1a\u56db\u5c42\u5171\u5706\u5fc3 C(980, -400)\u3001\u8f74\u5bf9\u9f50\uff0c\u534a\u957f\u8f74\u4e25\u683c\u9012\u51cf\n"
  "##\uff08\u5916\u56f4 1532.38 \u2283 \u8d44\u6e90\u533a 702.09 \u2283 \u80fd\u6e90\u533a 495.34 \u2283 \u4e3b\u57ce 285.98\uff0c\n"
  "##  \u534a\u77ed\u8f74 = \u534a\u957f\u8f74 / 1.73270\uff09\uff0c\u9762\u79ef\u6bd4 10:3:2:1 \u5929\u7136\u843d\u5728\u540c\u5fc3\u692d\u5706\u73af\u4e0a\u3002\u843d\u5730\u6210\u4e24\u6761\u53ef\u81ea\u68c0\u7684\u65ad\u8a00\uff1a\n"
  "## **\u534a\u957f\u8f74\u4e25\u683c\u9012\u51cf + \u91cc\u5c42\u7684 inner = \u5916\u4e00\u5c42\u7684\u534a\u957f\u8f74**\uff0c\u518d\u52a0\u4e0a\n"
  "## **`zone_at(spawn) == \"outer\"`**\uff08`tools/rust_test.gd` \u91cc\u8dd1\uff0c\u6539\u574f\u4e86\u7acb\u523b\u7ea2\uff09\u3002")

rep_block("\u540c\u5fc3\u73af\u5e26\u6765\u4e00\u6761\u786c\u89c4\u5219", 1,
  "## \u540c\u5fc3\u692d\u5706\u5e26\u6765\u4e00\u6761\u786c\u89c4\u5219\uff1a**\u5224\u5b9a\u770b center + axes\uff0c\u843d\u70b9\u770b anchor + sample**\u3002")

rep_block("\u5224\u5b9a\u8bed\u4e49\u4e00\u70b9\u6ca1\u53d8", 2,
  "## \u5224\u5b9a\u8bed\u4e49\u4e00\u70b9\u6ca1\u53d8\uff08`zone_at()` \u8fd8\u662f\u53d6\u6700\u6df1\u7684\u90a3\u5c42\uff0c\u53ea\u662f\u628a\"\u5230\u5706\u5fc3\u8ddd\u79bb <= \u534a\u5f84\"\u6362\u6210\n"
  "## \"\u5f52\u4e00\u5316\u692d\u5706\u8ddd\u79bb <= 1\"\uff09\uff1b\u4f46\"\u5706\u5fc3 \u00b1 \u534a\u5f84 \u00d7 \u7cfb\u6570\"\u8fd9\u5957\u843d\u70b9\u89c4\u5219\u5728\u8fd9\u91cc\u4f1a\u5168\u90e8\u584c\u8fdb\u4e3b\u57ce\uff0c\n"
  "## \u6240\u4ee5\u843d\u70b9\u4e00\u5f8b\u8d70 `sample_point()` / `clamp_into()`\u3002")

# --- register：存 axes ---
rep("\tvar inner := float(extra.get(\"inner\", 0.0))\n",
    "\tvar inner := float(extra.get(\"inner\", 0.0))\n"
    "\t# \u692d\u5706\uff1a\u6ca1\u5199 axes \u5c31\u662f\u6b63\u5706\u3002\u5224\u5b9a\u7528\u5b83\uff1b`radius` \u4ecd\u7136\u7559\u7740\u7ed9\u8001\u8c03\u7528\u65b9\u5f53\"\u534a\u957f\u8f74\"\u7528\n"
    "\tvar axes := Vector2(radius, radius)\n"
    "\tif not extra.is_empty():\n"
    "\t\tvar ea := RustZoneLayout.axes_of_zone(extra)\n"
    "\t\tif ea.x > 0.0 and ea.y > 0.0:\n"
    "\t\t\taxes = ea\n")

rep("\t\t\tz[\"layer\"] = layer\n\t\t\tz[\"center\"] = center\n\t\t\tz[\"radius\"] = radius\n\t\t\tz[\"inner\"] = inner\n",
    "\t\t\tz[\"layer\"] = layer\n\t\t\tz[\"center\"] = center\n\t\t\tz[\"radius\"] = radius\n\t\t\tz[\"axes\"] = axes\n\t\t\tz[\"inner\"] = inner\n")

rep("\t\t\"center\": center,\n\t\t\"radius\": radius,\n",
    "\t\t\"center\": center,\n\t\t\"radius\": radius,\n\t\t# \u692d\u5706\u7684 (\u534a\u957f\u8f74 A, \u534a\u77ed\u8f74 B)\uff1b\u6ca1\u914d\u5c31\u662f (radius, radius)\n\t\t\"axes\": axes,\n")

# --- zone_at：归一化椭圆距离 ---
rep_block("## \u8fd9\u4e2a\u70b9\u843d\u5728\u54ea\u4e2a\u5206\u533a\u91cc", 3,
  "## \u5f52\u4e00\u5316\u692d\u5706\u8ddd\u79bb\uff1a<= 1 \u5728\u672c\u5c42\u692d\u5706\u5185\uff0c= 1 \u6b63\u5728\u8fb9\u754c\u4e0a\u3002\n"
  "## \u6b63\u5706\uff08\u8001\u5e03\u5c40\u6ca1\u914d axes\uff09\u65f6\u81ea\u52a8\u9000\u5316\u6210\"\u5230\u5706\u5fc3\u8ddd\u79bb / \u534a\u5f84\"\uff0c\u884c\u4e3a\u4e00\u70b9\u4e0d\u53d8\u3002\n"
  "static func norm_dist(z: Dictionary, pos: Vector3) -> float:\n"
  "\tvar c := z.get(\"center\", Vector2.ZERO) as Vector2\n"
  "\tvar a := z.get(\"axes\", Vector2.ZERO) as Vector2\n"
  "\tif a.x <= 0.0 or a.y <= 0.0:\n"
  "\t\tvar rr := float(z.get(\"radius\", 0.0))\n"
  "\t\ta = Vector2(rr, rr)\n"
  "\tif a.x <= 0.0 or a.y <= 0.0:\n"
  "\t\treturn INF\n"
  "\tvar dx := (pos.x - c.x) / a.x\n"
  "\tvar dz := (pos.z - c.y) / a.y\n"
  "\treturn sqrt(dx * dx + dz * dz)\n"
  "\n"
  "\n"
  "## \u8fd9\u4e2a\u70b9\u843d\u5728\u54ea\u4e2a\u5206\u533a\u91cc\u3002\u843d\u8fdb\u591a\u4e2a\u65f6**\u6df1\u7684\u8d62**\uff08\u63a8\u8fdb\u94fe\u91cc\u8d8a\u6df1\u8d8a\u7b97\u6570\uff09\uff1b\n"
  "## \u4e00\u4e2a\u90fd\u4e0d\u843d\u8fd4\u56de {}\uff08\u90a3\u7247\u5730\u65b9\u4e0d\u5728\u4e3b\u6218\u573a\u56db\u5c42\u91cc\uff09\u3002\n"
  "static func zone_at(pos: Vector3) -> Dictionary:")

rep("\tfor z in _zones:\n\t\tvar c := z.get(\"center\", Vector2.ZERO) as Vector2\n\t\tif Vector2(pos.x - c.x, pos.z - c.y).length() > float(z.get(\"radius\", 0.0)):\n\t\t\tcontinue",
    "\tfor z in _zones:\n\t\tif norm_dist(z, pos) > 1.0:\n\t\t\tcontinue")

# --- axes_of / radius_of / inner_of ---
rep("static func radius_of(id: String) -> float:\n\treturn float(zone_of(id).get(\"radius\", 0.0))",
    "## \u672c\u5c42\u7684 (\u534a\u957f\u8f74 A, \u534a\u77ed\u8f74 B)\u3002\u6ca1\u914d axes \u7684\u8001\u5e03\u5c40\u7ed9 (radius, radius)\n"
    "static func axes_of(id: String) -> Vector2:\n"
    "\tvar z := zone_of(id)\n"
    "\tif z.is_empty():\n"
    "\t\treturn Vector2.ZERO\n"
    "\tvar a := z.get(\"axes\", Vector2.ZERO) as Vector2\n"
    "\tif a.x > 0.0 and a.y > 0.0:\n"
    "\t\treturn a\n"
    "\tvar r := float(z.get(\"radius\", 0.0))\n"
    "\treturn Vector2(r, r)\n"
    "\n"
    "\n"
    "## \u534a\u957f\u8f74 A\uff08\u692d\u5706\u4e0b = axes.x\uff09\u3002\u8001\u8c03\u7528\u65b9\u628a\u5b83\u5f53\"\u534a\u5f84\"\u7528\u4ecd\u7136\u5bf9\n"
    "static func radius_of(id: String) -> float:\n\treturn float(zone_of(id).get(\"radius\", 0.0))")

rep_block("## \u5185\u534a\u5f84\uff08\u540c\u5fc3\u73af\u7684", 1,
  "## \u5185\u534a\u5f84\uff08\u540c\u5fc3\u5d4c\u5957\u7684\"\u8fd9\u4e00\u5708\u4ece\u591a\u8fdc\u5f00\u59cb\"\uff09\u3002\u692d\u5706\u4e0b\u8bb0\u7684\u662f**\u5185\u4e00\u5708\u7684\u534a\u957f\u8f74**\uff0c\u5355\u70b9\u5706\u662f 0")

# --- sample_of / sample_point / sample_at ---
rep_block("## \u843d\u70b9\u5230 anchor \u7684\u8ddd\u79bb\u533a\u95f4 (min, max)\u3002\u6ca1\u5199 `sample` \u5c31\u6309\u73af\u5e26\u5185 15%~85% \u6d3e\u751f", 1,
  "## \u843d\u70b9\u5230 anchor \u7684**\u6b27\u6c0f\u8ddd\u79bb**\u533a\u95f4\uff08\u53ea\u5bf9\u663e\u5f0f\u5199\u4e86 `sample` \u7684\u5c42\u6709\u6548\uff0c\u6bd4\u5982\u5916\u56f4\uff09\u3002\n"
  "## \u6ca1\u5199 `sample` \u5c31\u6309\u73af\u5e26\u5185 15%~85% \u6d3e\u751f\uff1b\u692d\u5706\u5c42\u4e0d\u8d70\u8fd9\u4e2a\uff0c\u6539\u8d70 `sample_point()` \u91cc\u7684\u5f52\u4e00\u5316\u53d6\u70b9")

rep("static func sample_point(id: String) -> Vector3:\n\tvar z := zone_of(id)\n\tif z.is_empty():\n\t\treturn Vector3.ZERO\n\tvar a := z.get(\"anchor\", z.get(\"center\", Vector2.ZERO)) as Vector2\n\tvar s := sample_of(id)\n\tvar ang := randf() * TAU\n\tvar r := randf_range(s.x, s.y)\n\treturn Vector3(a.x + cos(ang) * r, 0.0, a.y + sin(ang) * r)",
    "## \u6309 (\u89d2\u5ea6, \u5f52\u4e00\u5316\u534a\u5f84 t) \u5728\u672c\u5c42\u692d\u5706\u4e0a\u53d6\u70b9\uff1at = 1 \u843d\u5728\u5916\u8fb9\u754c\uff0ct = inner/A \u843d\u5728\u5185\u8fb9\u754c\u3002\n"
    "static func sample_at(id: String, ang: float, t: float) -> Vector3:\n"
    "\tvar z := zone_of(id)\n"
    "\tif z.is_empty():\n"
    "\t\treturn Vector3.ZERO\n"
    "\tvar c := z.get(\"center\", Vector2.ZERO) as Vector2\n"
    "\tvar a := axes_of(id)\n"
    "\treturn Vector3(c.x + cos(ang) * t * a.x, 0.0, c.y + sin(ang) * t * a.y)\n"
    "\n"
    "\n"
    "static func sample_point(id: String) -> Vector3:\n"
    "\tvar z := zone_of(id)\n"
    "\tif z.is_empty():\n"
    "\t\treturn Vector3.ZERO\n"
    "\tvar ang := randf() * TAU\n"
    "\tvar s := z.get(\"sample\", Vector2(-1.0, -1.0)) as Vector2\n"
    "\tif s.x >= 0.0 and s.y > s.x:\n"
    "\t\t# \u663e\u5f0f sample = \u5230 anchor \u7684\u6b27\u6c0f\u8ddd\u79bb\u533a\u95f4\uff08\u5916\u56f4\u8981\u6492\u5728\u84dd\u961f\u5bb6\u95e8\u53e3\uff0c\u5c31\u6307\u5b83\uff09\n"
    "\t\tvar a := z.get(\"anchor\", z.get(\"center\", Vector2.ZERO)) as Vector2\n"
    "\t\tvar r := randf_range(s.x, s.y)\n"
    "\t\treturn Vector3(a.x + cos(ang) * r, 0.0, a.y + sin(ang) * r)\n"
    "\t# \u6ca1\u5199 sample\uff1a\u5728\u672c\u5c42\u692d\u5706\u73af\u5e26\u91cc\u6309\u5f52\u4e00\u5316\u534a\u5f84\u53d6\uff08\u5185 15% ~ 85%\uff09\n"
    "\tvar ax := axes_of(id)\n"
    "\tif ax.x <= 0.0:\n"
    "\t\treturn Vector3.ZERO\n"
    "\tvar lo := inner_of(id) / ax.x\n"
    "\tvar tt := randf_range(lerpf(lo, 1.0, 0.15), lerpf(lo, 1.0, 0.85))\n"
    "\treturn sample_at(id, ang, tt)")

rep_block("\u4e3a\u4ec0\u4e48\u5fc5\u987b\u6709\u8fd9\u4e2a\u51fd\u6570\uff1a\u540c\u5fc3\u73af\u4e0b", 1,
  "## \u4e3a\u4ec0\u4e48\u5fc5\u987b\u6709\u8fd9\u4e2a\u51fd\u6570\uff1a\u540c\u5fc3\u692d\u5706\u4e0b\"\u5706\u5fc3 \u00b1 \u534a\u5f84 \u00d7 \u7cfb\u6570\"\u4f1a\u628a\u4e00\u5207\u585e\u8fdb\u4e3b\u57ce \u2014\u2014")

# --- noise_circle ---
rep("\treturn {\"center\": anchor_of(id), \"radius\": float(sample_of(id).y)}",
    "\tvar s := z.get(\"sample\", Vector2(-1.0, -1.0)) as Vector2\n"
    "\tif s.x >= 0.0 and s.y > s.x:\n"
    "\t\treturn {\"center\": anchor_of(id), \"radius\": float(s.y)}\n"
    "\t# \u692d\u5706\u5c42\u6ca1\u5199 sample\uff1a\u542c\u7684\u662f\u6574\u5c42\u692d\u5706\uff0c\u534a\u5f84\u7ed9\u534a\u957f\u8f74\uff08\u5b81\u53ef\u542c\u5927\u4e00\u70b9\u4e5f\u522b\u542c\u6f0f\uff09\n"
    "\treturn {\"center\": center_of(id), \"radius\": float(axes_of(id).x)}")

# --- clamp_into ---
rep("\tvar c := z.get(\"center\", Vector2.ZERO) as Vector2\n\tvar d := Vector2(p.x - c.x, p.z - c.y)\n\tvar dist := d.length()\n\tif dist < 0.001:\n\t\treturn p\n\tvar lo := float(z.get(\"inner\", 0.0)) + pad\n\tvar hi := float(z.get(\"radius\", 0.0)) - pad\n\tif hi < lo:\n\t\treturn p\n\tvar want := clampf(dist, lo, hi)\n\tif absf(want - dist) < 0.01:\n\t\treturn p\n\treturn Vector3(c.x + d.x / dist * want, p.y, c.y + d.y / dist * want)",
    "\tvar c := z.get(\"center\", Vector2.ZERO) as Vector2\n"
    "\tvar a := axes_of(id)\n"
    "\tif a.x <= 0.0 or a.y <= 0.0:\n"
    "\t\treturn p\n"
    "\t# \u5148\u5f52\u4e00\u5316\u5230\u5355\u4f4d\u5706\u4e0a\u5939\uff0c\u518d\u4e58\u56de\u692d\u5706\uff1a\u8fd9\u6837 pad \u662f\"\u6cbf\u534a\u957f\u8f74\u65b9\u5411\u7b97\"\u7684\u7c73\u6570\u4f59\u91cf\uff0c\u6b63\u5706\u65f6\u4e0e\u8001\u884c\u4e3a\u4e00\u81f4\n"
    "\tvar nx := (p.x - c.x) / a.x\n"
    "\tvar nz := (p.z - c.y) / a.y\n"
    "\tvar d := Vector2(nx, nz)\n"
    "\tvar dist := d.length()\n"
    "\tif dist < 0.0001:\n"
    "\t\treturn p\n"
    "\tvar lo := inner_of(id) / a.x + pad / a.x\n"
    "\tvar hi := 1.0 - pad / a.x\n"
    "\tif hi < lo:\n"
    "\t\treturn p\n"
    "\tvar want := clampf(dist, lo, hi)\n"
    "\tif absf(want - dist) * a.x < 0.01:\n"
    "\t\treturn p\n"
    "\tvar k := want / dist\n"
    "\treturn Vector3(c.x + nx * k * a.x, p.y, c.y + nz * k * a.y)")

if log:
    print("MISS:")
    for m in log: print("  ", repr(m))
    sys.exit(1)
io.open(P, "w", encoding="utf-8", newline="\n").write(t)
print("OK zone_map.gd")