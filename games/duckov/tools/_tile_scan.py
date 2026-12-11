"""Measure the real content rect of a Duckov level tscn, straight from text.

The preview project's unity_levelN.tscn files are plain text and carry every
instance transform, so we can size a world tile without booting Godot: the last
three numbers of `transform = Transform3D(...)` are the instance origin.

Usage:
  python tools/_tile_scan.py <path-to.tscn> [--cell 50] [--pct 0.5]
"""
import re
import sys

XF = re.compile(
    r"transform = Transform3D\([^)]*?,\s*([-\d.e+]+),\s*([-\d.e+]+),\s*([-\d.e+]+)\s*\)"
)


def scan(path: str) -> list:
    pts = []
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            if not line.startswith("transform = "):
                continue
            m = XF.search(line)
            if m:
                pts.append((float(m.group(1)), float(m.group(2)), float(m.group(3))))
    return pts


def pct(vals: list, p: float) -> float:
    vals = sorted(vals)
    if not vals:
        return 0.0
    i = int(round((len(vals) - 1) * p / 100.0))
    return vals[i]


def main() -> int:
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    if not args:
        print(__doc__)
        return 1
    cell = 50.0
    p = 0.5
    rest = sys.argv[1:]
    for i, a in enumerate(rest):
        if a == "--cell":
            cell = float(rest[i + 1])
        elif a == "--pct":
            p = float(rest[i + 1])

    pts = scan(args[0])
    xs = [t[0] for t in pts]
    ys = [t[1] for t in pts]
    zs = [t[2] for t in pts]
    print("instances : %d" % len(pts))
    for name, v in (("x", xs), ("y", ys), ("z", zs)):
        print("%s        : min=%8.1f  max=%8.1f   core[%g%%..%g%%] = [%8.1f, %8.1f]"
              % (name, min(v), max(v), p, 100 - p, pct(v, p), pct(v, 100 - p)))

    x0, x1 = pct(xs, p), pct(xs, 100 - p)
    z0, z1 = pct(zs, p), pct(zs, 100 - p)
    nx = max(1, int((x1 - x0) / cell) + 1)
    nz = max(1, int((z1 - z0) / cell) + 1)
    grid = [[0] * nx for _ in range(nz)]
    inside = 0
    for x, _y, z in pts:
        if x < x0 or x > x1 or z < z0 or z > z1:
            continue
        inside += 1
        grid[min(nz - 1, int((z - z0) / cell))][min(nx - 1, int((x - x0) / cell))] += 1
    print("\nin-core instances: %d / %d  (%.1f%%)" % (inside, len(pts), 100.0 * inside / max(1, len(pts))))
    print("grid %gm  x: %8.1f .. %8.1f   z: %8.1f .. %8.1f" % (cell, x0, x1, z0, z1))
    ramp = " .:-=+*#%@"
    top = max(max(r) for r in grid) if grid else 1
    for r in grid:
        print("".join(ramp[min(len(ramp) - 1, int(c * (len(ramp) - 1) / max(1, top)))] for c in r))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
