"""v2 share cards for each of the profile's nights (lorework data), same renderer as the share card."""
import sys; sys.path.insert(0, "/home/claude/cardwork"); sys.path.insert(0, "/home/claude/lorework")
from v2card import *
from render2 import render
from r4 import spec
import build as B
from palette import analyze
import base as LB

PHD = "/home/claude/lorework/assets/photos"
NIGHTS = {k: dict(v) for k, v in LB.NIGHTS.items()}
NIGHTS[1]["photos"] = ["tacos", "highline", "dante", "lucien"]
for n in NIGHTS.values():
    for p in n["photos"]:
        if p not in B.URL:
            B.URL[p] = f"file://{PHD}/{p}.jpg"; B.PAL[p] = analyze(f"{PHD}/{p}.jpg")

def clock(m):
    h, mm = divmod(m % 1440, 60); ap = "AM" if h < 12 else "PM"; h12 = h % 12 or 12
    return f"{h12} {ap}" if mm == 0 else f"{h12}:{mm:02d} {ap}"

def parse(t):
    hm, ap = t.split(); h, m = (hm.split(":") + ["0"])[:2]; h = int(h) % 12 + (12 if ap == "PM" else 0); return h * 60 + int(m)

def stops_of(n):
    t0 = parse(n["start"])
    return [(s, clock(t0 + 80 * i)) for i, (s, _) in enumerate(n["stops"])]

def layout_for(n):
    st = stops_of(n)
    mon, day = n['date'].split(', ')[1].split()
    led_text = f"{MONTHS[mon]:02d} {int(day):02d} '26"
    def lay(picks, stops):
        out = []
        k_n = len(picks)
        for k, (x, y, pw, ph, rot, cap, tapes, z) in enumerate(spec(k_n)):
            if k >= k_n: break
            nm, t = st[k % len(st)]
            extra = {}
            if k == 0 and k_n == 4: nm, t = "", None
            if k == 0 and k_n == 3: t = None; extra["cap_center"] = True
            if k == 0 and k_n >= 3: extra["ph_pos"] = "center 30%"
            out.append(pol(B.URL[picks[k]], nm, t, x, y, pw, ph, rot, cap, tapes, led=(k == 0), z=z, show_time=(k == 0), led_text=led_text, **extra))
        return "".join(out)
    return lay

MONTHS = dict(Jan=1, Feb=2, Mar=3, Apr=4, May=5, Jun=6, Jul=7, Aug=8, Sep=9, Oct=10, Nov=11, Dec=12)

def html_for(r, app=False):
    return html_night(NIGHTS[r], app)


def html_night(n, app=False):
    for p in n["photos"]:
        if p not in B.URL:
            B.URL[p] = f"file://{PHD}/{p}.jpg"; B.PAL[p] = analyze(f"{PHD}/{p}.jpg")
    date = n["date"] + ", 2026"; admit = n["date"].split(", ")[1] + ", 2026"
    score = f'{n["score"]:.1f}'
    if not n["photos"]:
        h = card([], layout_receipt, title=n["title"], stops=stops_of(n), score=score, date=date, who=n["who"], admit=admit, show_wordmark=not app)
        rec = stops_of(n)
        import re
        if not n["who"]:
            h = re.sub(r'<div style="display:flex;justify-content:space-between;margin-top:14px"><span>With</span><span>Sam</span></div>', '', h)
        return (h.replace(">Sam<", f">{n['who']}<").replace(">9.4<", f">{score}<")
                 .replace("Sun, Dec 6, 2026", date))
    return card(n["photos"][:4], layout_for(n), title=n["title"], stops=stops_of(n), score=score,
                date=date, who=n["who"], admit=admit, show_wordmark=not app, route_top=1556, route_max=172, header_max=440)

if __name__ == "__main__":
    render([(f"n{r}", html_for(r)) for r in NIGHTS] + [(f"n{r}-app", html_for(r, True)) for r in NIGHTS], "/home/claude/cards-v2/nights")
