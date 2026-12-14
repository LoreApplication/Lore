"""Fire map rounds 7-9: real NYC geometry (geo.py), heat as light spilling along streets, one map moment at a time,
bigger friend faces, a friends-out cluster, copy in Lore's voice, a richer light palette.

Run: python3 fire_map2.py OUTDIR [prefix ...]
"""
import sys, os
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import geo as G
import fire_map as F
from fire_map import fpage, status, ic, PH, face, PPL, sbar, tabs3, sheet, tseg, mpill, route_svg, curve, half, full, fire_search, pick_card
from render2 import render

W, H = G.W, G.H

TH = {
    "dark": dict(water="#04060B", water2="#0A1222", land="#18171E", land2="#1B1A21", coast="rgba(255,255,255,.10)",
                 ave="rgba(255,255,255,.07)", street="rgba(255,255,255,.04)", road="rgba(255,255,255,.13)", park="#13201A",
                 parkline="rgba(120,180,140,.10)", bridge="rgba(255,255,255,.30)", label="rgba(255,255,255,.34)", water_label="rgba(120,150,200,.35)",
                 heat=[("#FFF1C4", 1.0), ("#FFB061", .95), ("#F2456C", .6), ("#8A1E5E", 0)], amb=.55, lit=1.0, blend="screen",
                 route="#FF8FA3", sel="#FFD1DA", pin="#E8456A", pick="#E2C48A", agg="#FFB86B", own="rgba(255,255,255,.30)",
                 glass="rgba(24,22,28,.74)", glassline="rgba(255,255,255,.09)"),
    "light": dict(water="#BCD3E3", water2="#CFE0EC", land="#F7F5F1", land2="#F4F1EC", coast="rgba(40,60,90,.18)",
                  ave="rgba(30,30,40,.08)", street="rgba(30,30,40,.045)", road="rgba(30,30,40,.16)", park="#D7E7D2",
                  parkline="rgba(60,120,70,.18)", bridge="rgba(30,30,40,.35)", label="rgba(40,30,30,.45)", water_label="rgba(40,80,120,.45)",
                  heat=[("#FF7A1A", .9), ("#FF4A3D", .75), ("#E0306A", .4), ("#E0306A", 0)], amb=.3, lit=1.0, blend="multiply",
                  route="#C23B56", sel="#8E1F3A", pin="#C23B56", pick="#A47A2C", agg="#D9822B", own="rgba(26,22,20,.30)",
                  glass="rgba(255,255,255,.86)", glassline="rgba(0,0,0,.08)"),
}


def pts(p):
    return " ".join(f"{x},{y}" for x, y in p)


def _grid_lines(region, ang, sp, col, w):
    xs = [p[0] for p in region]; ys = [p[1] for p in region]
    x0, x1, y0, y1 = max(min(xs), -40), min(max(xs), W + 40), max(min(ys), -40), min(max(ys), H + 40)
    return F.grid(x0, y0, x1, y1, sp, ang, col, w)


def streets(T, mask=False, wmul=1.0):
    """Grid lines clipped to each grid region and to land, plus the main roads."""
    out = ""
    for i, (region, (aa, asp), (sa, ssp)) in enumerate(G.GRIDS):
        ca = "#fff" if mask else T["ave"]
        cs = "#fff" if mask else T["street"]
        out += (f'<g clip-path="url(#land)"><g clip-path="url(#g{i})">'
                f'{_grid_lines(region, aa, asp, ca, (1.2 if mask else .9) * wmul)}{_grid_lines(region, sa, ssp, "#999" if mask else cs, (.8 if mask else .6) * wmul)}</g></g>')
    rc = "#fff" if mask else T["road"]
    out += "".join(f'<polyline points="{pts(r)}" fill="none" stroke="{rc}" stroke-width="{(2.6 if mask else 1.3) * wmul}" stroke-linecap="round"/>' for r in G.ROADS)
    return out


def heat_defs(T, pools, key):
    out = ""
    for i, (x, y, r, s) in enumerate(pools):
        st = "".join(f'<stop offset="{o}" stop-color="{c}" stop-opacity="{a * s:.2f}"/>' for (c, a), o in zip(T["heat"], (0, .25, .62, 1)))
        out += f'<radialGradient id="{key}{i}">{st}</radialGradient>'
    return out


def heat_blobs(pools, key, scale=1.0):
    return "".join(f'<circle cx="{x}" cy="{y}" r="{r*scale:.0f}" fill="url(#{key}{i})"/>' for i, (x, y, r, s) in enumerate(pools))


def map_svg(theme, window="tonight", routes=(), labels=True, zoom=None, cold=False, extra=""):
    T = TH[theme]
    pools = [] if cold else G.heat(window)
    if cold:
        pools = [(*G.P(40.7240, -73.9800), 230, .16), (*G.P(40.7200, -73.9560), 150, .14)]
    tf = ""
    wm = 1.0 / zoom[2] * 1.6 if zoom else 1.0
    if zoom:
        zx, zy, s = zoom
        tf = f' transform="translate({W/2},{H*0.40}) scale({s}) translate({-zx},{-zy})"'
    land = [G.MAN, G.BROOKLYN, G.QUEENS, G.ROOSEVELT, G.GOVERNORS]
    clips = "".join(f'<clipPath id="g{i}"><polygon points="{pts(r)}"/></clipPath>' for i, (r, a, b) in enumerate(G.GRIDS))
    lab = ""
    if labels:
        for k, v in G.LABELS.items():
            t, a, b, an = v
            x, y = G.P(a, b)
            if k in ("er", "hr"):
                rot = -72 if k == "er" else -86
                lab += (f'<text x="{x}" y="{y}" text-anchor="middle" transform="rotate({rot} {x} {y})" font-family="Gelasio" font-style="italic" '
                        f'font-size="11" fill="{T["water_label"]}" letter-spacing="1">{t}</text>')
            else:
                lab += f'<text x="{x}" y="{y}" text-anchor="{an}" font-family="Inter" font-size="9.5" font-weight="600" letter-spacing="2" fill="{T["label"]}">{t}</text>'
    parks = "".join(f'<polygon points="{pts(p)}" fill="{T["park"]}" stroke="{T["parkline"]}" stroke-width=".8"/>' for p in G.PARKS)
    bridges = "".join(f'<polyline points="{pts(b)}" fill="none" stroke="{T["bridge"]}" stroke-width="1.3"/>'
                      f'<polyline points="{pts(b)}" fill="none" stroke="{T["bridge"]}" stroke-width="4" stroke-dasharray="1 5" opacity=".6"/>' for b in G.BRIDGES)
    rt = "".join(route_svg(T, **r) for r in routes)
    hk = f"h{theme[0]}{window[0]}{'c' if cold else ''}"
    lit = (f'<g mask="url(#sm)" opacity=".8" style="mix-blend-mode:{T["blend"]}">{heat_blobs(pools, hk, 1.0)}</g>'
           f'<g mask="url(#sm)" filter="url(#glow)" opacity=".9" style="mix-blend-mode:{T["blend"]}">{heat_blobs(pools, hk, 1.0)}</g>') if not cold else ""
    amb = f'<g opacity="{T["amb"] if not cold else 1}" filter="url(#soft)" style="mix-blend-mode:{T["blend"]}">{heat_blobs(pools, hk, 1.05)}</g>'
    return f'''<svg class="abs" style="left:0;top:0" width="{W}" height="{H}" viewBox="0 0 {W} {H}">
<defs><linearGradient id="wg" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="{T["water2"]}"/><stop offset="1" stop-color="{T["water"]}"/></linearGradient>
<clipPath id="land">{"".join(f'<polygon points="{pts(p)}"/>' for p in land)}</clipPath>{clips}
<filter id="blur" x="-50%" y="-50%" width="200%" height="200%"><feGaussianBlur stdDeviation="4"/></filter>
<filter id="glow" x="-20%" y="-20%" width="140%" height="140%"><feGaussianBlur stdDeviation="2.6"/></filter>
<filter id="soft" x="-30%" y="-30%" width="160%" height="160%"><feGaussianBlur stdDeviation="10"/></filter>
<mask id="sm" maskUnits="userSpaceOnUse" x="-200" y="-200" width="{W+400}" height="{H+400}"><rect x="-200" y="-200" width="{W+400}" height="{H+400}" fill="#000"/>{streets(T, True, wm)}</mask>
{heat_defs(T, pools, hk)}</defs>
<rect width="{W}" height="{H}" fill="url(#wg)"/>
<g{tf}>
{"".join(f'<polygon points="{pts(p)}" fill="{T["land"] if p is G.MAN else T["land2"]}" stroke="{T["coast"]}" stroke-width="1"/>' for p in land)}
{streets(T, wmul=wm)}{parks}{amb}{lit}{bridges}{lab}{rt}{extra}
</g></svg>'''


# ------------------------------------------------------------------ overlays
EX_CSS = """
.face{position:absolute;z-index:22;border-radius:50%;border:2.5px solid #fff;display:flex;align-items:center;justify-content:center;color:#fff;font-weight:700;
transform:translate(-50%,-115%);box-shadow:0 6px 16px rgba(0,0,0,.45);background-size:cover;background-position:center}
.face::after{content:"";position:absolute;left:50%;bottom:-7px;margin-left:-5px;border:5px solid transparent;border-top-color:#fff;border-bottom:0}
.cluster{position:absolute;z-index:31;display:flex;align-items:center;gap:8px;height:40px;padding:0 14px 0 6px;border-radius:20px;font-size:13px;font-weight:600}
.cluster .st{display:flex}.cluster .st div{width:28px;height:28px;border-radius:50%;border:2px solid var(--bg);margin-left:-8px;display:flex;align-items:center;justify-content:center;color:#fff;font-size:12px;font-weight:700;background-size:cover;background-position:center}
.cluster .st div:first-child{margin-left:0}
.crown{position:absolute;z-index:23;transform:translate(-50%,-50%)}
.ring{position:absolute;border-radius:50%;z-index:19}
"""


def page(theme, body):
    return fpage(theme, f"<style>{EX_CSS}</style>" + body)


def bigface(x, y, k, d=40):
    n, h, c, ph = PPL[k]
    st = f"background-image:url({PH}/{ph}.jpg)" if ph else f"background:{c}"
    return f'<div class="face" style="left:{x}px;top:{y}px;width:{d}px;height:{d}px;font-size:{int(d*.42)}px;{st}">{"" if ph else n[0]}</div>'


def cluster(theme, ks=("sam", "priya", "jess"), text="3 friends out tonight"):
    T = TH[theme]
    st = ""
    for k in ks:
        n, h, c, ph = PPL[k]
        st += f'<div style="{"background-image:url("+PH+"/"+ph+".jpg)" if ph else "background:"+c}">{"" if ph else n[0]}</div>'
    return (f'<div class="glass cluster" style="left:16px;top:116px;background:{T["glass"]};border:1px solid {T["glassline"]};color:var(--text)">'
            f'<div class="st">{st}</div>{text}</div>')


def crown(x, y, label=None, theme="dark"):
    g = ('<svg width="34" height="30" viewBox="-17 -15 34 30"><defs><filter id="cg"><feGaussianBlur stdDeviation="2.2"/></filter></defs>'
         '<path d="M-11 5 L-13 -7 L-5 -1 L0 -11 L5 -1 L13 -7 L11 5 Z" fill="#FFD27A" filter="url(#cg)" opacity=".9"/>'
         '<path d="M-11 5 L-13 -7 L-5 -1 L0 -11 L5 -1 L13 -7 L11 5 Z" fill="#F3C969" stroke="#7A5A1E" stroke-width=".8"/>'
         '<rect x="-11" y="6" width="22" height="3.5" rx="1" fill="#F3C969" stroke="#7A5A1E" stroke-width=".6"/></svg>')
    lab = mpill(theme, x + 18, y - 14, label).replace(f"left:{x + 18}px", f"right:{W - x + 18}px") if label else ""
    return f'<div class="crown" style="left:{x}px;top:{y-6}px">{g}</div>{lab}'


def ring(theme, x, y, label=None):
    c = "#FFB86B" if theme == "dark" else "#D9822B"
    rr = "".join(f'<div class="ring" style="left:{x-r}px;top:{y-r}px;width:{2*r}px;height:{2*r}px;border:1.5px solid {c};opacity:{o}"></div>'
                 for r, o in ((7, 1), (15, .6), (25, .3), (36, .14)))
    dot = f'<div class="ring" style="left:{x-4}px;top:{y-4}px;width:8px;height:8px;background:{c}"></div>'
    return rr + dot + (mpill(theme, x + 18, y - 14, label).replace(f"left:{x + 18}px", f"right:{W - x + 18}px") if label else "")


def me():
    x, y = G.ME
    return f'<div class="me" style="left:{x}px;top:{y}px"></div>'


PEEK = {
    "fire": ("Williamsburg is on fire tonight", "Westlight, Union Pool and Maison Premiere are leading"),
    "crown": ("Bedford & N 6th: hottest block", "The crown moves every Monday"),
    "rooftop": ("Rooftops are up this week", "Westlight is leading the climb"),
    "weekend": ("West Village owns the weekend", "Bar Pisellino is the favorite"),
    "month": ("Greenpoint keeps climbing", "North Brooklyn's best month yet"),
    "old": ("Williamsburg is on fire tonight", "Tap the glow to see what's hot"),
}


def peek(theme, when, key, dots=None):
    l, s = PEEK[key]
    d = ""
    if dots is not None:
        d = ('<div class="row" style="gap:5px;padding:12px 24px 0">' + "".join(
            f'<i style="width:{14 if i==dots else 5}px;height:5px;border-radius:3px;background:{"var(--text)" if i==dots else "var(--line)"}"></i>' for i in range(3)) + '</div>')
    return sheet(theme, H - 84 - 156, f'<div style="height:12px"></div>{tseg(when)}<div style="padding:14px 24px 0"><div class="serif" style="font-size:22px;line-height:1.2">{l}</div>'
                                     f'<div class="t2" style="font-size:13px;margin-top:4px">{s}</div></div>{d}')


FR_SHOW = {"tonight": ["sam", "priya"], "weekend": ["jess", "sam", "priya"], "month": ["jess", "sam", "priya"]}


def scene(theme, window="tonight", sel=None, crowd=False, faces=True, big=True, moment=None, clus=True, cold=None, zoom=None):
    routes, over = [], ""
    if cold:
        for i in range(3):
            k = f"pick{i}"
            routes.append(dict(p=G.ROUTES[k], kind="pick", nums=True, sel=(sel == k), dim=(sel is not None and sel != k)))
        if cold == "today":
            routes = [dict(p=G.ROUTES["own1"], kind="own", nums=False), dict(p=G.ROUTES["own2"], kind="own", nums=False)] + routes
    elif False:
        pass
    else:
        for k in FR_SHOW[window]:
            routes.append(dict(p=G.ROUTES[k], kind="friend", sel=(sel == k), nums=(sel == k), dim=(sel is not None and sel != k)))
            if faces and (sel is None or sel == k):
                x, y = G.ROUTES[k][0]
                over += bigface(x, y, k, 40 if big else 28)
        if crowd == "force" or ((crowd or sel == "crowd") and window != "tonight"):  # crowd routes: next day only, never "now"
            routes.append(dict(p=G.ROUTES["crowd"], kind="agg", sel=(sel == "crowd"), nums=(sel == "crowd"), dim=(sel is not None and sel != "crowd")))
    svg = map_svg(theme, window, routes, cold=bool(cold), zoom=zoom)
    if moment == "crown":
        over += crown(*G.CROWN, theme=theme)
    elif moment == "crown-pill":
        over += crown(*G.CROWN, "Hottest block", theme)
    elif moment == "rooftop":
        over += ring(theme, *G.ROOFTOP)
    elif moment == "rooftop-pill":
        over += ring(theme, *G.ROOFTOP, "Rooftops up this week")
    over += me()
    if clus and not cold and sel is None:
        over += cluster(theme, FR_SHOW[window][:3] if window != "tonight" else ("sam", "priya", "jess"),
                        "3 friends out tonight" if window == "tonight" else ("3 friends out this weekend" if window == "weekend" else "Your people's month"))
    return svg, over


def screen(theme, window="tonight", sheet_html=None, moment="crown", sel=None, crowd=False, clus=True, cold=None, peek_key=None, dots=0,
           tabdef=None, seg=None, search=True):
    svg, over = scene(theme, window, sel, crowd, moment=moment, clus=clus, cold=cold)
    if sheet_html is None:
        key = peek_key or {"crown": "crown", "rooftop": "rooftop", None: "fire"}.get(moment, "fire")
        if window != "tonight":
            key = window
        sheet_html = peek(theme, window, key, dots)
        if seg:
            sheet_html = sheet_html.replace(tseg(window), tseg(window, seg))
    return page(theme, f'{svg}{over}{status()}{sbar(theme) if search else ""}{sheet_html}{tabs3(theme, tabdef=tabdef)}<div class="home"></div>')


def card(theme, kind="sam"):
    if kind == "crowd":
        inner = (f'<div style="padding:16px 24px 0"><div style="font-size:13px;font-weight:600;color:{TH[theme]["agg"]}">A crowd favorite this week</div>'
                 f'<div class="serif" style="font-size:20px;line-height:1.2;margin-top:4px">Dinner, a bar, then over the bridge</div>'
                 f'<div style="font-size:15px;margin-top:8px">Lucien → Bar Pisellino → Maison Premiere</div>'
                 f'<div class="t2" style="font-size:13px;margin-top:2px">10+ people did this one this week</div></div>'
                 f'<div style="padding:16px 24px 0"><div class="primary" style="height:48px">{ic("send2",18,"currentColor",2)}Try this night</div></div>')
        return sheet(theme, H - 84 - 236, inner)
    return F.route_card(theme, kind)


def zoom_screen(theme):
    T = TH[theme]
    zx, zy, s = (*G.P(40.7195, -73.9575), 2.4)
    svg = map_svg(theme, "tonight", [dict(p=G.ROUTES["sam"], kind="friend", nums=False)], labels=False, zoom=(zx, zy, s))

    def tx(p):
        return W / 2 + (p[0] - zx) * s, H * .40 + (p[1] - zy) * s
    pins = ""
    for n, a, b in [("Westlight", 40.7216, -73.9573), ("Maison Premiere", 40.7143, -73.9616), ("Union Pool", 40.7153, -73.9516), ("The Commodore", 40.7127, -73.9562)]:
        x, y = tx(G.P(a, b))
        pins += f'<div class="vpin" style="left:{x}px;top:{y}px;color:{"#fff" if theme=="dark" else "#1A1614"}"><i style="background:#FFB061;box-shadow:0 0 14px 4px rgba(255,160,90,.65)"></i>{n}</div>'
    for sc, c, a, b in [("8.9", "#3E8E5C", 40.7172, -73.9645), ("7.4", "#B08A2E", 40.7245, -73.9520)]:
        x, y = tx(G.P(a, b))
        pins += f'<div class="sc9" style="left:{x}px;top:{y}px;background:{c}">{sc}</div>'
    x, y = tx(G.ROUTES["sam"][0])
    pins += bigface(x, y, "sam", 40)
    x, y = tx(G.CROWN)
    pins += crown(x, y, theme=theme)
    sh = sheet(theme, H - 84 - 156, f'<div style="padding:16px 24px 0" class="row"><div style="width:48px;height:48px;border-radius:10px;background:url({PH}/rooftop.jpg) center/cover;flex:none"></div>'
                                    f'<div style="margin-left:16px;flex:1"><div class="serif" style="font-size:20px">Westlight</div><div class="t2" style="font-size:13px;margin-top:2px">Rooftop · Williamsburg · hottest tonight</div></div></div>'
                                    f'<div class="t2" style="padding:12px 24px 0;font-size:13px">You gave Maison Premiere an 8.9</div>')
    return page(theme, f'{svg}{pins}{status()}{sbar(theme)}{sh}{tabs3(theme)}<div class="home"></div>')


def pick_card2(theme):
    inner = (f'<div style="padding:16px 24px 0"><div style="font-size:13px;font-weight:600;color:{TH[theme]["pick"]}">A pick · suggested from well-known spots</div>'
             f'<div class="serif" style="font-size:20px;line-height:1.2;margin-top:4px">Jazz, then a late plate</div>'
             f'<div style="font-size:15px;margin-top:8px">Smalls → Lucien</div><div class="t2" style="font-size:13px;margin-top:2px">Music around 9, dinner after 11</div></div>'
             f'<div style="padding:16px 24px 0"><div class="primary" style="height:48px">{ic("send2",18,"currentColor",2)}Try this night</div></div>')
    return sheet(theme, H - 84 - 236, inner)


def fade_screen(theme):
    """Picks step back as real data fills a module: Williamsburg has 3+ people, so it glows; picks stay only where it's quiet."""
    T = TH[theme]
    routes = [dict(p=G.ROUTES["pick0"], kind="pick", nums=True, dim=True), dict(p=G.ROUTES["pick2"], kind="pick", nums=True, dim=True),
              dict(p=G.ROUTES["sam"], kind="friend", nums=False)]
    svg = map_svg(theme, "tonight", routes)
    pools = [(*G.P(40.7185, -73.9575), 85, .9), (*G.P(40.7300, -73.9560), 40, .4)]
    svg = map_svg(theme, "tonight", routes).replace("FADEPOOLS", "")
    import re
    # rebuild with only the Williamsburg pools
    G.HEAT["fade"] = [(40.7185, -73.9575, 85, .9), (40.7300, -73.9560, 40, .4)]
    svg = map_svg(theme, "fade", routes)
    over = bigface(*G.ROUTES["sam"][0], "sam") + me()
    sh = sheet(theme, H - 84 - 156, f'<div style="height:12px"></div>{tseg("tonight")}<div style="padding:14px 24px 0"><div class="serif" style="font-size:22px;line-height:1.2">Williamsburg is warming up</div>'
                                    f'<div class="t2" style="font-size:13px;margin-top:4px">Picks step back wherever people log nights</div></div>')
    return page(theme, f'{svg}{over}{status()}{sbar(theme)}{sh}{tabs3(theme)}<div class="home"></div>')


def search_screen(theme, q="sam"):
    svg, over = scene(theme, moment=None, clus=False)
    return page(theme, f'{svg}{status()}{sbar(theme, q, focus=True)}{F.search_over(theme, q)}<div class="home"></div>')


def tabsA(theme):
    return screen(theme, moment="crown", search=False).replace(tabs3(theme), tabs3(theme, mode="A"))


NAMES = [({"label": "Explore", "icon": "compass"}, None), ({"label": "Tonight", "icon": "moon"}, [("tonight", "Now"), ("weekend", "Weekend"), ("month", "Month")]), ({"label": "Scene", "icon": "sparkle1"}, [("tonight", "Tonight"), ("weekend", "This weekend"), ("month", "This month")]),
         ({"label": "Out", "icon": "moonstars"}, [("tonight", "Tonight"), ("weekend", "This weekend"), ("month", "This month")]),
         ({"label": "Map", "icon": "map"}, [("tonight", "Tonight"), ("weekend", "This weekend"), ("month", "This month")])]


def cold_screen(theme, kind="today", sel=None):
    svg, over = scene(theme, sel=sel, cold=kind, moment=None)
    if sel:
        sh = pick_card2(theme)
    elif kind == "today":
        sh = sheet(theme, H - 84 - 156, f'<div style="height:12px"></div>{tseg("tonight")}<div style="padding:14px 24px 0"><div class="serif" style="font-size:22px;line-height:1.2">A quiet week in New York</div>'
                                        f'<div class="t2" style="font-size:13px;margin-top:4px">Picks to start, plus your own nights</div></div>')
    else:
        sh = sheet(theme, H - 84 - 156, f'<div style="height:12px"></div>{tseg("tonight")}<div style="padding:14px 24px 0"><div class="serif" style="font-size:22px;line-height:1.2">Picks to start</div>'
                                        f'<div class="t2" style="font-size:13px;margin-top:4px">Follow friends and their nights light up the map</div></div>')
    return page(theme, f'{svg}{over}{status()}{sbar(theme)}{sh}{tabs3(theme)}<div class="home"></div>')


# ------------------------------------------------------------------ rounds 7 and 8
def r7(theme="dark"):
    svg, over = scene(theme, crowd="force", big=False, moment="crown-pill", clus=False)
    return page(theme, f'{svg}{over}{status()}{sbar(theme)}{peek(theme, "tonight", "old")}{tabs3(theme)}<div class="home"></div>')


def r8(theme="dark"):
    svg, over = scene(theme, moment="rooftop-pill")
    return page(theme, f'{svg}{over}{status()}{sbar(theme)}{peek(theme, "tonight", "fire")}{tabs3(theme)}<div class="home"></div>')


def jobs():
    J = []
    for t in ("dark", "light"):
        J += [(f"n01-fire-peek-crown-{t}", screen(t, moment="crown", dots=0)), (f"n02-fire-peek-rooftop-{t}", screen(t, moment="rooftop", dots=1)),
              (f"n03-fire-route-{t}", screen(t, sel="sam", moment=None, sheet_html=card(t, "sam"))),
              (f"n04-fire-crowd-{t}", screen(t, "weekend", sel="crowd", moment=None, sheet_html=card(t, "crowd"))),
              (f"n11-fire-search-{t}", search_screen(t)), (f"q04-fire-picks-fade-{t}", fade_screen(t)),
              (f"u01-tabsA-{t}", tabsA(t)), (f"u02-search-tabA-{t}", F.search_tabA(t)), (f"u03-tabsB-{t}", screen(t, moment="crown")), (f"u04-activity-{t}", F.activity(t)),
              (f"n05-fire-half-{t}", screen(t, moment=None, sheet_html=half(t, top=330))), (f"n06-fire-full-{t}", screen(t, moment=None, sheet_html=full(t))),
              (f"n07-fire-weekend-{t}", screen(t, "weekend", moment=None, dots=None)), (f"n08-fire-month-{t}", screen(t, "month", moment=None, dots=None)),
              (f"n09-fire-zoom-{t}", zoom_screen(t)), (f"n10-fire-peek-fire-{t}", screen(t, moment=None, dots=2)),
              (f"q01-fire-cold-today-{t}", cold_screen(t, "today")), (f"q02-fire-cold-pick-{t}", cold_screen(t, "today", "pick0")),
              (f"q03-fire-cold-new-{t}", cold_screen(t, "new"))]
    J += [("r7-fire-map-dark", r7()), ("r8-fire-map-dark", r8())]
    for i, (tb, seg) in enumerate(NAMES):
        html = screen("dark", moment="crown", tabdef=tb, seg=seg)
        if i == 0:
            html = html.replace('<div class="home"></div>', '<div class="note" style="left:50%;top:14px;transform:translateX(-50%);background:#2E7D4F;font-size:13px;padding:5px 12px">✓ Chosen: Explore</div><div class="home"></div>')
        J.append((f"v{i}-name-{tb['label'].lower()}-dark", html))
    return J


if __name__ == "__main__":
    out = sys.argv[1]
    only = sys.argv[2:]
    render([j for j in jobs() if not only or any(j[0].startswith(o) for o in only)], out, w=393, h=852, scale=3)
