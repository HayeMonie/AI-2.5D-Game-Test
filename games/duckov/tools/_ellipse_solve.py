"""四层同心椭圆分区解算（一次性工具，结果写进 rust_zones_world.tres）。

可玩区域 P = desert U farm（L 形），椭圆中心 C，轴对齐相似嵌套椭圆。
求各层尺度 s_i，使 (s_i * E0) 与 P 的交面积 = P * (10,3,2,1)/16 的累进位。
"""
import math

CX, CZ = 980.0, -400.0

# L 形可玩区：两段矩形（x0, x1, z0, z1）
RECTS = [(-40.0, 1200.0, -950.0, 260.0), (1200.0, 2180.0, -950.0, -60.0)]


def playable_area():
    return sum((x1 - x0) * (z1 - z0) for x0, x1, z0, z1 in RECTS)


def z_range_at(x):
    lo, hi = None, None
    for x0, x1, z0, z1 in RECTS:
        if x0 <= x <= x1:
            lo = z0 if lo is None else min(lo, z0)
            hi = z1 if hi is None else max(hi, z1)
    return lo, hi


def ellipse_half_height(x, A, B):
    u = (x - CX) / A
    if abs(u) >= 1.0:
        return None
    return B * math.sqrt(1.0 - u * u)


def inter_area(A, B, n=400000):
    """椭圆 (A,B) 与 L 形可玩区的交面积，按 x 切片数值积分。"""
    x0 = min(CX - A, -40.0)
    x1 = max(CX + A, 2180.0)
    lo_x = max(x0, CX - A)
    hi_x = min(x1, CX + A)
    step = (hi_x - lo_x) / n
    total = 0.0
    for i in range(n):
        x = lo_x + (i + 0.5) * step
        h = ellipse_half_height(x, A, B)
        if h is None:
            continue
        e0, e1 = CZ - h, CZ + h
        p0, p1 = z_range_at(x)
        if p0 is None:
            continue
        ov = min(e1, p1) - max(e0, p0)
        if ov > 0:
            total += ov * step
    return total


def covers_all(A, B):
    pts = [(-40, -950), (-40, 260), (1200, 260), (1200, -60), (2180, -60), (2180, -950)]
    worst = 0.0
    for x, z in pts:
        v = ((x - CX) / A) ** 2 + ((z - CZ) / B) ** 2
        worst = max(worst, v)
    return worst


def solve_ratio():
    """让 (-40,260) 与 (2180,-950) 同时落在外椭圆边界上，解 (A0,B0)。"""
    # (dx1/A)^2 + (dz1/B)^2 = 1 ; (dx2/A)^2 + (dz2/B)^2 = 1
    d1 = (-40 - CX, 260 - CZ)     # (-1020, 660)
    d2 = (2180 - CX, -950 - CZ)   # (1200, -550)
    a1, b1 = d1[0] ** 2, d1[1] ** 2
    a2, b2 = d2[0] ** 2, d2[1] ** 2
    # p = 1/A^2, q = 1/B^2 : a1*p + b1*q = 1 ; a2*p + b2*q = 1
    det = a1 * b2 - a2 * b1
    p = (b2 - b1) / det
    q = (a1 - a2) / det
    return 1.0 / math.sqrt(p), 1.0 / math.sqrt(q)


def solve_scale(A0, B0, target, n=200000):
    lo, hi = 0.01, 1.0
    for _ in range(60):
        mid = (lo + hi) / 2
        if inter_area(A0 * mid, B0 * mid, n) < target:
            lo = mid
        else:
            hi = mid
    return (lo + hi) / 2


def norm(x, z, A, B):
    return math.sqrt(((x - CX) / A) ** 2 + ((z - CZ) / B) ** 2)


def in_playable(x, z):
    for x0, x1, z0, z1 in RECTS:
        if x0 <= x <= x1 and z0 <= z <= z1:
            return True
    return False


def main():
    P = playable_area()
    A0, B0 = solve_ratio()
    # 落盘值（保留两位）
    A0r, B0r = round(A0, 2), round(B0, 2)
    print("P = %.1f" % P)
    print("A0 = %.4f -> %.2f   B0 = %.4f -> %.2f   ratio = %.5f"
          % (A0, A0r, B0, B0r, A0r / B0r))
    print("outer covers worst = %.6f (<=1 罩住整张图)" % covers_all(A0r, B0r))
    print("outer inter area = %.1f (应 = P)" % inter_area(A0r, B0r))

    vals = {}
    for name, frac in (("resource", 6.0 / 16.0), ("energy", 3.0 / 16.0), ("city", 1.0 / 16.0)):
        s = solve_scale(A0r, B0r, P * frac)
        A, B = round(A0r * s, 2), round(B0r * s, 2)
        vals[name] = (A, B)
        print("%-9s s=%.6f  A=%.2f B=%.2f  ratio=%.5f  area=%.1f (target %.1f)"
              % (name, s, A, B, A / B, inter_area(A, B), P * frac))

    layers = [("outer", (A0r, B0r)), ("resource", vals["resource"]),
              ("energy", vals["energy"]), ("city", vals["city"])]
    print()
    areas = [inter_area(A, B) for _, (A, B) in layers]
    rings = [areas[i] - (areas[i + 1] if i + 1 < len(areas) else 0.0) for i in range(4)]
    for i, (name, (A, B)) in enumerate(layers):
        print("%-9s A=%7.2f B=%7.2f  环面积=%10.1f  = P * %.4f"
              % (name, A, B, rings[i], rings[i] / P))
    print("比值 = %.4f : %.4f : %.4f : %.4f"
          % tuple(r / rings[3] for r in rings))

    print()
    Ar, Br = vals["resource"]
    for tag, (sx, sz, sr) in (("ally", (220.0, -620.0, 90.0)),
                              ("enemy", (1740.0, -180.0, 90.0))):
        n_res = norm(sx, sz, Ar, Br)
        n_out = norm(sx, sz, A0r, B0r)
        d = math.hypot(sx - CX, sz - CZ)
        clear = d * (n_res - 1.0) / n_res - sr
        inside = all(in_playable(sx + math.cos(a / 16 * math.tau) * sr,
                                 sz + math.sin(a / 16 * math.tau) * sr) for a in range(16))
        print("%s (%7.1f,%7.1f) r=%.0f  离C %.1f m  外椭圆 t=%.4f  资源椭圆 t=%.4f  "
              "离资源盘 %.1f m  整圈在可玩区=%s" % (tag, sx, sz, sr, d, n_out, n_res, clear, inside))


main()
