# -*- coding: utf-8 -*-
import io, collections, os

rows = []
with io.open(r"D:\GodotProject\warducks\_wall_audit.txt", encoding="utf-8") as f:
    head = f.readline()
    for line in f:
        p = line.rstrip("\n").split("|")
        if len(p) < 5:
            continue
        rows.append({
            "group": p[0], "idx": int(p[1]),
            "pos": tuple(float(x) for x in p[2].split(",")),
            "size": tuple(float(x) for x in p[3].split(",")),
            "mesh": os.path.basename(p[4]),
        })
print("no-collision instances:", len(rows))

by_mesh = collections.Counter(r["mesh"] for r in rows)
print("\n== top meshes (%d unique) ==" % len(by_mesh))
for m, n in by_mesh.most_common(25):
    print("  %5d  %s" % (n, m))


def span(r):
    return max(r["size"])


print("\n== biggest ones ==")
for r in sorted(rows, key=span, reverse=True)[:25]:
    print("  span=%5.2f size=%s pos=%s %s %s#%d" % (
        span(r), "%5.2f,%5.2f,%5.2f" % r["size"],
        "%.1f,%.1f,%.1f" % r["pos"], r["mesh"], r["group"], r["idx"]))
