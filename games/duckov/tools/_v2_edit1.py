# -*- coding: utf-8 -*-
import io, sys

BASE = r"D:\GodotProject\warducks\games\duckov\scripts\ai\rust"

def load(path):
    return io.open(BASE + "\\" + path, encoding="utf-8").read()

def save(path, t):
    io.open(BASE + "\\" + path, "w", encoding="utf-8", newline="\n").write(t)

def rep(t, old, new, log):
    if old not in t:
        log.append(old[:50])
        return t
    return t.replace(old, new, 1)

def rep_lines(t, a, b, new, log):
    ls = t.split("\n")
    if a < 1 or b > len(ls):
        log.append("lines %d-%d out of range" % (a, b))
        return t
    ls[a-1:b] = new.split("\n")
    return "\n".join(ls)

t = load("zone_layout.gd")
log = []

t = rep(t, "## \u8bbe\u5b9a \u00a76.2 / \u7b56\u5212\u6848 \u00a77.1\uff1b\u540c\u5fc3\u73af\u7684\u51e0\u4f55\u53e3\u5f84\u89c1\n## docs/\u300a\u9508\u6f6e_\u56db\u5c42\u5206\u533a\u91cd\u5212\u4e0e\u9635\u8425\u5b89\u5168\u533a_\u8bbe\u8ba1\u6587\u6863_v1.md\u300b\u3002",
            "## \u8bbe\u5b9a \u00a76.2 / \u7b56\u5212\u6848 \u00a77.1\uff1b\u540c\u5fc3**\u692d\u5706**\u7684\u51e0\u4f55\u53e3\u5f84\u89c1\n## docs/\u300a\u9508\u6f6e_\u56db\u5c42\u5206\u533a\u91cd\u5212\u4e0e\u9635\u8425\u5b89\u5168\u533a_\u8bbe\u8ba1\u6587\u6863_v2.md\u300b\u3002", log)

t = rep(t, "## `zones` \u91cc\u6bcf\u6761\u662f\u4e00\u4e2a Dictionary\uff1a`{id, layer, center(Vector2), radius}`\u3002",
            "## `zones` \u91cc\u6bcf\u6761\u662f\u4e00\u4e2a Dictionary\uff1a`{id, layer, center(Vector2), radius, axes(Vector2)}`\u3002", log)

t = rep(t, "## `layer` \u7528 `ZoneMap.Layer` \u7684\u503c\uff1a0 \u5916\u56f4 / 1 \u8d44\u6e90\u533a / 2 \u80fd\u6e90\u533a / 3 \u4e3b\u57ce\u3002",
            "## `layer` \u7528 `ZoneMap.Layer` \u7684\u503c\uff1a0 \u5916\u56f4 / 1 \u8d44\u6e90\u533a / 2 \u80fd\u6e90\u533a / 3 \u4e3b\u57ce\u3002\n## `axes`(Vector2\uff0c\u53ef\u7a7a) \u692d\u5706\u7684 (\u534a\u957f\u8f74 A, \u534a\u77ed\u8f74 B)\uff0c\u8f74\u5bf9\u9f50\uff1aA \u6cbf x\uff0cB \u6cbf z\u3002\n##     v2 \u8d77\u56db\u5c42\u662f**\u540c\u5fc3\u76f8\u4f3c\u692d\u5706** \u2014\u2014 \u5171\u5706\u5fc3\u3001\u957f\u77ed\u8f74\u6bd4\u6052\u5b9a 1.7327\u3001`axes.x == radius`\u3002\n##     \u4e0d\u586b\u5c31\u662f\u6b63\u5706 `(radius, radius)`\uff1a\u8001\u5e03\u5c40\uff08level34\uff09\u8d70\u8fd9\u6761\u517c\u5bb9\u7ebf\uff0c\u884c\u4e3a\u4e00\u70b9\u4e0d\u53d8\u3002", log)

t = rep(t, "## \u9664\u4e86\u8fd9\u56db\u4e2a\u952e\uff0c\u540c\u5fc3\u73af\u5e03\u5c40\u8fd8\u8981\u586b\u4e09\u4e2a\uff08\u90fd\u53ef\u4e0d\u586b\uff0c\u89c1\u9ed8\u8ba4\u503c\uff09\uff1a\n##   `inner`(float\uff0c\u9ed8\u8ba4 0) \u672c\u5c42\u7684\u5185\u534a\u5f84\u3002**\u540c\u5fc3\u73af\u5fc5\u987b\u586b**\uff1a\u56db\u5c42\u5171\u5706\u5fc3\u3001\u534a\u5f84\u9012\u51cf\uff0c\n##       \u5149\u6709 `radius` \u5206\u4e0d\u51fa\"\u5916\u5708\u90a3\u4e00\u5c42\"\u548c\"\u91cc\u5708\u90a3\u4e00\u5c42\"\uff0c\u843d\u70b9\u4f1a\u5168\u584c\u8fdb\u4e3b\u57ce\u3002",
            "## \u9664\u4e86\u8fd9\u4e94\u4e2a\u952e\uff0c\u540c\u5fc3\u692d\u5706\u5e03\u5c40\u8fd8\u8981\u586b\u56db\u4e2a\uff08\u90fd\u53ef\u4e0d\u586b\uff0c\u89c1\u9ed8\u8ba4\u503c\uff09\uff1a\n##   `axes`(Vector2\uff0c\u9ed8\u8ba4 `(radius, radius)`) \u89c1\u4e0a\uff1b\u56db\u5c42\u540c\u5fc3\u65f6\u5fc5\u987b\u586b\uff0c\u4e14 `axes.x == radius`\u3002\n##   `inner`(float\uff0c\u9ed8\u8ba4 0) \u672c\u5c42\u7684\u5185\u534a\u5f84\uff08\u692d\u5706\u4e0b\u8bb0\u7684\u662f**\u5185\u4e00\u5708\u7684\u534a\u957f\u8f74**\uff09\u3002\n##       **\u540c\u5fc3\u5d4c\u5957\u5fc5\u987b\u586b**\uff1a\u56db\u5c42\u5171\u5706\u5fc3\u3001\u534a\u957f\u8f74\u9012\u51cf\uff0c\n##       \u5149\u6709 `radius` \u5206\u4e0d\u51fa\"\u5916\u5708\u90a3\u4e00\u5c42\"\u548c\"\u91cc\u5708\u90a3\u4e00\u5c42\"\uff0c\u843d\u70b9\u4f1a\u5168\u584c\u8fdb\u4e3b\u57ce\u3002", log)

t = rep(t, "##       \u540c\u5fc3\u73af\u4e0b\u5706\u5fc3\u5c31\u662f\u4e3b\u57ce\uff0c\u76f4\u63a5\u62ff\u5b83\u5f53\u843d\u70b9\u4f1a\u628a\u6240\u6709\u5355\u4f4d\u5806\u5728\u4e3b\u57ce\u3002",
            "##       \u540c\u5fc3\u692d\u5706\u4e0b\u5706\u5fc3\u5c31\u662f\u4e3b\u57ce\uff0c\u76f4\u63a5\u62ff\u5b83\u5f53\u843d\u70b9\u4f1a\u628a\u6240\u6709\u5355\u4f4d\u5806\u5728\u4e3b\u57ce\u3002", log)

t = rep_lines(t, 25, 27,
  "## \u692d\u5706\u4e0b**\u5224\u5b9a\u8bed\u4e49\u4e0d\u53d8**\uff1a`ZoneMap.zone_at()` \u6309\u5f52\u4e00\u5316\u692d\u5706\u8ddd\u79bb\n"
  "## sqrt(((x-Cx)/A)^2 + ((z-Cz)/B)^2) <= 1 \u5224\uff0c\u6df1\u7684\u8d62\n"
  "##\uff08\u91cc\u5c42\u534a\u8f74\u66f4\u5c0f\uff0c\"\u6df1\u7684\u8d62\"\u5c31\u662f\"\u6700\u91cc\u90a3\u5708\u8d62\"\uff09\u3002\u53d8\u7684\u662f\u843d\u70b9 \u2014\u2014 \u4e00\u5f8b\u8d70\n"
  "## `ZoneMap.sample_point()`\uff0c\u522b\u518d\u5199\"\u5706\u5fc3 \u00b1 \u534a\u5f84 \u00d7 \u7cfb\u6570\"\u3002", log)

t = rep(t, "## \u672c\u5c42\u7684\u5185\u534a\u5f84\uff08\u540c\u5fc3\u73af\u624d\u6709\u610f\u4e49\uff0c\u5355\u70b9\u5706\u662f 0\uff09\nfunc inner_of(id: String) -> float:\n\treturn float(zone_of(id).get(\"inner\", 0.0))",
            "## \u672c\u5c42\u7684\u5185\u534a\u5f84\uff08\u540c\u5fc3\u5d4c\u5957\u624d\u6709\u610f\u4e49\uff0c\u5355\u70b9\u5706\u662f 0\uff09\u3002\n## \u692d\u5706\u4e0b\u8bb0\u7684\u662f**\u5185\u4e00\u5708\u7684\u534a\u957f\u8f74**\uff1b\u5224\u5b9a\u65f6\u9664\u4ee5\u672c\u5c42\u534a\u957f\u8f74\u5c31\u662f\u5f52\u4e00\u5316\u5185\u534a\u5f84\u3002\nfunc inner_of(id: String) -> float:\n\treturn float(zone_of(id).get(\"inner\", 0.0))\n\n\n## \u672c\u5c42\u7684 (\u534a\u957f\u8f74 A, \u534a\u77ed\u8f74 B)\u3002\u6ca1\u5199 `axes` \u5c31\u662f\u6b63\u5706 (radius, radius)\u3002\n## \u5199\u6210 static \u662f\u7ed9 `ZoneMap.register()` \u7528\u7684 \u2014\u2014 \u90a3\u8fb9\u624b\u91cc\u53ea\u6709\u5b57\u5178\uff0c\u6ca1\u6709\u5e03\u5c40\u5bf9\u8c61\u3002\nstatic func axes_of_zone(z: Dictionary) -> Vector2:\n\tvar r := float(z.get(\"radius\", 0.0))\n\tvar a := z.get(\"axes\", Vector2.ZERO) as Vector2\n\tif a.x > 0.0 and a.y > 0.0:\n\t\treturn a\n\treturn Vector2(r, r)\n\n\nfunc axes_of(id: String) -> Vector2:\n\treturn axes_of_zone(zone_of(id))", log)

t = rep(t, "\t\telif inner >= r:\n\t\t\tout.append(\"%s \u7684\u5185\u534a\u5f84 %.1f \u4e0d\u5c0f\u4e8e\u5916\u534a\u5f84 %.1f\uff08\u73af\u5e26\u662f\u7a7a\u7684\uff09\" % [id, inner, r])",
            "\t\telif inner >= r:\n\t\t\tout.append(\"%s \u7684\u5185\u534a\u5f84 %.1f \u4e0d\u5c0f\u4e8e\u5916\u534a\u5f84 %.1f\uff08\u73af\u5e26\u662f\u7a7a\u7684\uff09\" % [id, inner, r])\n\t\tvar ax := axes_of_zone(z)\n\t\tif ax.y <= 0.0:\n\t\t\tout.append(\"%s \u7684\u534a\u77ed\u8f74\u4e0d\u662f\u6b63\u6570\uff1a%.2f\" % [id, ax.y])\n\t\telif ax.y > ax.x + 0.01:\n\t\t\tout.append(\"%s \u7684\u534a\u77ed\u8f74 %.2f \u6bd4\u534a\u957f\u8f74 %.2f \u8fd8\u957f\" % [id, ax.y, ax.x])\n\t\tif absf(ax.x - r) > 0.01:\n\t\t\tout.append(\"%s \u7684\u534a\u957f\u8f74 %.2f \u4e0e radius %.2f \u4e0d\u4e00\u81f4\uff08radius \u5c31\u662f\u534a\u957f\u8f74\uff09\" % [id, ax.x, r])", log)

t = rep(t, "\t\t\tvar s := sample_of(id)\n\t\t\tif s.y <= s.x:\n\t\t\t\tout.append(\"%s \u7684 sample \u533a\u95f4\u662f\u7a7a\u7684 (%.1f, %.1f)\" % [id, s.x, s.y])\n\treturn out",
            "\t\t\tvar s := sample_of(id)\n\t\t\tif s.y <= s.x:\n\t\t\t\tout.append(\"%s \u7684 sample \u533a\u95f4\u662f\u7a7a\u7684 (%.1f, %.1f)\" % [id, s.x, s.y])\n\t# \u540c\u5fc3\u76f8\u4f3c\u692d\u5706\uff1a\u56db\u5c42\u957f\u77ed\u8f74\u6bd4\u5fc5\u987b\u4e00\u81f4\uff0c\u4e0d\u7136\"\u4e00\u5f20\u56fe\u7b49\u6bd4\u7f29\u653e\"\u7684\u89c2\u611f\u5c31\u6ca1\u4e86\n\tvar ratio := -1.0\n\tfor z2 in zones:\n\t\tvar a2 := axes_of_zone(z2 as Dictionary)\n\t\tif a2.x <= 0.0 or a2.y <= 0.0:\n\t\t\tcontinue\n\t\tvar k := a2.x / a2.y\n\t\tif ratio < 0.0:\n\t\t\tratio = k\n\t\telif absf(k - ratio) > 1e-3:\n\t\t\tout.append(\"\u5404\u5c42\u957f\u77ed\u8f74\u6bd4\u4e0d\u4e00\u81f4\uff1a%.5f vs %.5f\uff08%s\uff09\" % [ratio, k, str(z2.get(\"id\", \"\"))])\n\treturn out", log)

if log:
    print("MISS:")
    for m in log:
        print("  ", repr(m))
    sys.exit(1)
save("zone_layout.gd", t)
print("OK zone_layout.gd")