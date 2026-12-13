import sys; sys.path.insert(0, "/home/claude/cardwork")
from v2card import *
from render2 import render
import build as B
U = B.URL

def mk(spec):
    def lay(picks, stops):
        out = []
        n = len(picks)
        for k, (x, y, pw, ph, rot, cap, tapes, z) in enumerate(spec(n)):
            if k >= n: break
            i = picks[k]; nm, t = stop_of(i, stops)
            extra = {}
            if k == 0 and n == 4:
                nm, t = "", None   # the strip sits on the main photo's caption edge: no caption under it
            if k == 0 and n == 3:
                t = None; extra["cap_center"] = True   # caption between the two lower photos
            if k == 0 and n >= 3:
                extra["ph_pos"] = "center 30%"   # landscape crop of a portrait photo: keep the upper part
            out.append(pol(U[i], nm, t, x, y, pw, ph, rot, cap, tapes, led=(k == 0), z=z, show_time=(k == 0), **extra))
        if n == 1:
            out.append(spark(52, 1240, 40, D["accent"], 30))
        elif n == 2:
            out.append(spark(960, 1350, 40, D["accent"], 30))
        else:
            out.append(spark(990, 1130, 36, D["accent"], 30))
        return "".join(out)
    return lay

def spec(n):
    if n == 1:
        return [(110, 632, 820, 750, -2.5, 56, [tape(320, -26, 200, -3), tape(-36, 690, 130, -40, TAPE_R)], 5)]
    if n == 2:
        return [(56, 636, 720, 740, -2.5, 52, [tape(270, -26, 190, -3)], 5),
                (700, 880, 300, 340, 7, 36, [tape(100, -22, 120, 6, TAPE_R)], 6)]
    main = (90, 636, 820, 540, -2, 50, [tape(320, -26, 190, -2)], 5)
    strip = [(60, 1214, 260, 220, -6, 34, [tape(80, -22, 110, -5)], 6),
             (396, 1228, 260, 220, 2.5, 34, [tape(80, -22, 110, 3, TAPE_R)], 7),
             (722, 1212, 260, 220, -4, 34, [tape(80, -22, 110, -3)], 8)]
    if n == 3:
        strip = [strip[0], strip[2]]
        main = main[:5] + (42,) + main[6:]
    return [main] + strip

KW = dict(route_top=1556, route_max=172, header_max=440)
LAYOUT = mk(spec)

def jobs_all(prefix="v2"):
    J = []
    for n in (1, 2, 3, 4):
        picks = [0, 1, 2, 3][:n]
        J.append((f"cur-{n}", card(picks, layout_185)))
        J.append((f"{prefix}-{n}", card(picks, LAYOUT, **KW)))
    J.append(("cur-long", card([1, 3, 0, 2], layout_185, title=LONG, stops=STOPS7, score="Loved it")))
    J.append((f"{prefix}-long", card([1, 3, 0, 2], LAYOUT, title=LONG, stops=STOPS7, score="Loved it", **KW)))
    J.append(("receipt-0", card([], layout_receipt)))
    return J

if __name__ == "__main__":
    render(jobs_all(), "/home/claude/cards-v2/r4")
