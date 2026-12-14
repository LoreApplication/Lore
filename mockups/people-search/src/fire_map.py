"""Fire, map-first (rounds 4-6). Stylized, hand-drawn NYC (no tiles, no map styles): Manhattan below
Midtown, the East River, North Brooklyn. Heat pools, glowing routes with numbered stops, one floating
search bar, a peek / half / full sheet. Dark is the hero.

Run: python3 fire_map.py OUTDIR [prefix ...]
"""
import sys, os, math
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import ps
from ps import page, status, ic, gap, M, SERIF, PH, prow, pill, R3, PPL, face, PYMK, P
from render2 import render

W, H = 393, 852

# ------------------------------------------------------------------ geography (screen coords)
MAN = [(30, 0), (236, 0), (244, 90), (250, 200), (258, 300), (262, 380), (256, 470), (262, 540), (250, 610), (226, 660),
       (196, 705), (150, 740), (118, 748), (96, 730), (72, 690), (52, 640), (40, 560), (34, 460), (30, 340), (26, 200), (28, 80)]
BK = [(292, 0), (393, 0), (393, 852), (150, 852), (170, 800), (214, 770), (258, 746), (286, 700), (300, 640), (296, 560),
      (306, 480), (312, 400), (306, 300), (298, 200), (290, 100)]
HOODS = {  # label, x, y
    "chelsea": ("CHELSEA", 70, 190), "wv": ("WEST VILLAGE", 58, 410), "soho": ("SOHO", 120, 545), "ev": ("EAST VILLAGE", 178, 360),
    "les": ("LOWER EAST SIDE", 160, 600), "fidi": ("FINANCIAL DIST.", 70, 700), "gp": ("GREENPOINT", 386, 120),
    "wb": ("WILLIAMSBURG", 386, 420), "bw": ("BUSHWICK", 386, 600), "dumbo": ("DUMBO", 300, 772), "nomad": ("FLATIRON", 120, 140),
}
# heat pools per window: (x, y, radius, strength)
HEAT = {
    "tonight": [(334, 380, 125, 1.1), (215, 540, 80, .75), (110, 440, 70, .55), (205, 400, 55, .45), (345, 170, 50, .3)],
    "weekend": [(110, 440, 110, 1.0), (338, 372, 100, .85), (205, 400, 85, .7), (150, 530, 70, .55), (215, 560, 60, .45), (100, 200, 55, .35)],
    "month": [(338, 372, 95, .8), (110, 440, 95, .8), (205, 400, 80, .7), (345, 170, 85, .65), (360, 560, 90, .6), (215, 550, 75, .6),
              (100, 200, 75, .55), (150, 530, 60, .5), (270, 740, 55, .4)],
    "mood": [(200, 420, 260, .22), (340, 330, 180, .18)],
}
# routes: points with numbers
R_SAM = [(318, 410), (352, 362), (330, 300)]           # Williamsburg: Noodle Bar -> Song Room -> Insa-ish
R_PRIYA = [(205, 560), (226, 520), (210, 470)]         # LES
R_JESS = [(98, 452), (130, 470), (150, 520)]           # West Village
R_AGG = [(196, 392), (236, 420), (318, 470)]           # East Village -> over the bridge (aggregate, unnamed)
R_PICK1 = [(92, 440), (186, 402)]                      # Smalls -> Lucien (Lore pick)
R_PICK2 = [(338, 352), (360, 300), (322, 250)]         # Williamsburg pick
R_PICK3 = [(230, 545), (200, 590)]
R_OWN1 = [(120, 250), (100, 300), (112, 360)]
R_OWN2 = [(170, 640), (210, 600)]

THEMES = {
    "dark": dict(water="#03050A", water2="#08101E", land="#1B1A21", land2="#1E1C24", street="rgba(255,255,255,.045)", ave="rgba(255,255,255,.075)",
                 park="#111C16", label="rgba(255,255,255,.36)", bridge="rgba(255,255,255,.14)", own="rgba(255,255,255,.28)",
                 glass="rgba(24,22,28,.72)", glassline="rgba(255,255,255,.09)", route="#FF8FA3", sel="#FFD1DA", pin="#E8456A", pick="#E2C48A",
                 agg="#FFB86B", heatblend="screen"),
    "light": dict(water="#CFDCE6", water2="#DCE6EE", land="#F3F1ED", land2="#EEEBE6", street="rgba(0,0,0,.05)", ave="rgba(0,0,0,.085)",
                  park="#DDE8D8", label="rgba(40,30,30,.42)", bridge="rgba(0,0,0,.16)", own="rgba(26,22,20,.30)",
                  glass="rgba(255,255,255,.82)", glassline="rgba(0,0,0,.08)", route="#C23B56", sel="#8E1F3A", pin="#C23B56", pick="#A47A2C",
                  agg="#D9822B", heatblend="multiply"),
}


def pts(p):
    return " ".join(f"{x},{y}" for x, y in p)


def grid(x0, y0, x1, y1, sp, ang, col, w):
    """Parallel lines at angle `ang` (deg) every `sp` px, covering the box."""
    out = []
    cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
    L = math.hypot(x1 - x0, y1 - y0)
    a = math.radians(ang)
    dx, dy = math.cos(a), math.sin(a)
    nx, ny = -dy, dx
    k = int(L / sp) + 1
    for i in range(-k, k + 1):
        ox, oy = cx + nx * i * sp, cy + ny * i * sp
        out.append(f'<line x1="{ox-dx*L:.1f}" y1="{oy-dy*L:.1f}" x2="{ox+dx*L:.1f}" y2="{oy+dy*L:.1f}" stroke="{col}" stroke-width="{w}"/>')
    return "".join(out)


def curve(p):
    d = f"M{p[0][0]},{p[0][1]}"
    for (x0, y0), (x1, y1) in zip(p, p[1:]):
        mx, my = (x0 + x1) / 2, (y0 + y1) / 2
        nx, ny = -(y1 - y0), (x1 - x0)
        L = math.hypot(nx, ny) or 1
        cx, cy = mx + nx / L * 14, my + ny / L * 14
        d += f" Q{cx:.1f},{cy:.1f} {x1},{y1}"
    return d


def heat_svg(T, pools, scale=1.0):
    out = ""
    for i, (x, y, r, s) in enumerate(pools):
        gid = f"h{i}{int(x)}{int(y)}"
        if T is THEMES["dark"]:
            stops = (f'<stop offset="0" stop-color="#FFE9B0" stop-opacity="{min(1,1.0*s):.2f}"/><stop offset=".22" stop-color="#FFA05A" stop-opacity="{.9*s:.2f}"/>'
                     f'<stop offset=".55" stop-color="#E8456A" stop-opacity="{.5*s:.2f}"/><stop offset="1" stop-color="#7A1E5A" stop-opacity="0"/>')
        else:
            stops = (f'<stop offset="0" stop-color="#FF8A3D" stop-opacity="{min(1,.8*s):.2f}"/><stop offset=".35" stop-color="#EE4F6E" stop-opacity="{.5*s:.2f}"/>'
                     f'<stop offset="1" stop-color="#EE4F6E" stop-opacity="0"/>')
        out += (f'<radialGradient id="{gid}">{stops}</radialGradient>'
                f'<circle cx="{x}" cy="{y}" r="{r*scale*1.1:.0f}" fill="url(#{gid})" style="mix-blend-mode:{T["heatblend"]}"/>')
    return out


def route_svg(T, p, kind="friend", sel=False, nums=True, dim=False):
    col = {"friend": T["route"], "agg": T["agg"], "pick": T["pick"], "own": T["own"]}[kind]
    if sel:
        col = T["sel"] if T is THEMES["dark"] else T["route"]
    op = .28 if dim else 1
    d = curve(p)
    dash = ' stroke-dasharray="2 7" stroke-linecap="round"' if kind == "pick" else (' stroke-dasharray="0.1 7" stroke-linecap="round"' if kind == "agg" else "")
    glow = (f'<path d="{d}" fill="none" stroke="{col}" stroke-width="{10 if sel else 7}" opacity="{.45*op:.2f}" filter="url(#blur)"/>'
            if kind in ("friend", "agg") or sel else "")
    wdt = {"own": 2, "pick": 3, "agg": 4.5}.get(kind, 3.2 if sel else 2.6)
    if sel and kind == "agg":
        dash = ""
    line = f'<path d="{d}" fill="none" stroke="{col}" stroke-width="{wdt}" opacity="{op}"{dash}/>'
    pins = ""
    if nums:
        pc = T["pick"] if kind == "pick" else (T["agg"] if kind == "agg" else T["pin"])
        r = 11 if sel else 9
        for i, (x, y) in enumerate(p):
            pins += (f'<g opacity="{op}"><circle cx="{x}" cy="{y}" r="{r+2}" fill="{T["land"]}"/><circle cx="{x}" cy="{y}" r="{r}" fill="{pc}"/>'
                     f'<text x="{x}" y="{y+ (4 if sel else 3.4)}" text-anchor="middle" font-family="Inter" font-weight="700" font-size="{12 if sel else 10}" fill="#fff">{i+1}</text></g>')
    elif kind == "own":
        pins = "".join(f'<circle cx="{x}" cy="{y}" r="3" fill="{col}"/>' for x, y in p)
    return glow + line + pins


def crown_svg(x, y, col="#E2C48A"):
    return (f'<g transform="translate({x},{y})"><path d="M-9 4 L-11 -6 L-4 -1 L0 -9 L4 -1 L11 -6 L9 4 Z" fill="{col}" stroke="#0007" stroke-width=".6"/>'
            f'<rect x="-9" y="5" width="18" height="3" rx="1" fill="{col}"/></g>')


def map_svg(T, pools=(), routes=(), labels=True, extra="", zoom=None, crown=False, own=()):
    tf = ""
    if zoom:
        zx, zy, s = zoom
        tf = f' transform="translate({W/2},{H*0.42}) scale({s}) translate({-zx},{-zy})"'
    lab = ""
    if labels:
        for k, (t, x, y) in HOODS.items():
            anc = ' text-anchor="end"' if x > 290 else ""
            lab += f'<text x="{x}" y="{y}"{anc} font-family="Inter" font-size="{9 if zoom else 10}" font-weight="600" letter-spacing="2" fill="{T["label"]}">{t}</text>'
    parks = (f'<rect x="122" y="446" width="20" height="16" rx="2" fill="{T["park"]}"/><rect x="216" y="408" width="18" height="18" rx="2" fill="{T["park"]}"/>'
             f'<path d="M258,420 L266,420 L262,540 L254,540 Z" fill="{T["park"]}"/><rect x="336" y="214" width="34" height="26" rx="3" fill="{T["park"]}" transform="rotate(-25 353 227)"/>')
    bridges = (f'<line x1="256" y1="505" x2="308" y2="478" stroke="{T["bridge"]}" stroke-width="3"/>'
               f'<line x1="232" y1="672" x2="292" y2="690" stroke="{T["bridge"]}" stroke-width="2.4"/>'
               f'<line x1="200" y1="708" x2="270" y2="738" stroke="{T["bridge"]}" stroke-width="2.4"/>')
    own_s = "".join(route_svg(T, p, "own", nums=False) for p in own)
    rt = "".join(route_svg(T, **r) if isinstance(r, dict) else "" for r in routes)
    cr = ""
    return f'''<svg class="abs" style="left:0;top:0" width="{W}" height="{H}" viewBox="0 0 {W} {H}">
<defs><linearGradient id="wg" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="{T["water2"]}"/><stop offset="1" stop-color="{T["water"]}"/></linearGradient>
<clipPath id="cm"><polygon points="{pts(MAN)}"/></clipPath><clipPath id="cb"><polygon points="{pts(BK)}"/></clipPath>
<filter id="blur" x="-50%" y="-50%" width="200%" height="200%"><feGaussianBlur stdDeviation="4"/></filter></defs>
<rect width="{W}" height="{H}" fill="url(#wg)"/>
<g{tf}>
<polygon points="{pts(MAN)}" fill="{T["land"]}" stroke="{T["bridge"]}" stroke-width=".8"/><polygon points="{pts(BK)}" fill="{T["land2"]}" stroke="{T["bridge"]}" stroke-width=".8"/>
<ellipse cx="110" cy="815" rx="24" ry="13" fill="{T["land"]}"/>
<g clip-path="url(#cm)"><g clip-path="url(#none)">
<svg x="0" y="0" width="{W}" height="476" overflow="hidden">{grid(0,0,W,476,22,84,T["ave"],.9)}{grid(0,0,W,476,8,-6,T["street"],.7)}</svg>
<svg x="0" y="470" width="{W}" height="400" overflow="hidden">{grid(0,0,W,400,18,62,T["ave"],.8)}{grid(0,0,W,400,9,-28,T["street"],.7)}</svg>
</g></g>
<g clip-path="url(#cb)">{grid(250,0,W,H,20,64,T["ave"],.8)}{grid(250,0,W,H,9,-26,T["street"],.7)}</g>
{parks}{bridges}{heat_svg(T, pools)}{lab}{own_s}{rt}{cr}{extra}
</g></svg>'''


# ------------------------------------------------------------------ chrome
FM_CSS = """
.glass{position:absolute;backdrop-filter:blur(22px) saturate(1.3);-webkit-backdrop-filter:blur(22px)}
.sbar{left:16px;right:16px;top:56px;height:48px;border-radius:16px;display:flex;align-items:center;gap:10px;padding:0 8px 0 14px;font-size:17px;z-index:30}
.sbar .av{width:32px;height:32px;border-radius:50%;background-size:cover;background-position:center;flex:none}
.sheet{position:absolute;left:0;right:0;border-radius:22px 22px 0 0;z-index:35;box-shadow:0 -8px 30px rgba(0,0,0,.35)}
.grab{width:36px;height:5px;border-radius:3px;background:var(--line);margin:8px auto 0}
.tseg{display:flex;gap:4px;padding:0 24px}
.tseg span{height:30px;padding:0 12px;border-radius:15px;font-size:15px;font-weight:600;color:var(--text2);display:flex;align-items:center}
.tseg span.on{background:var(--fill);color:var(--text)}
.tabs3{position:absolute;left:0;right:0;bottom:0;height:84px;z-index:40;border-top:.5px solid var(--line)}
.tabs3 .tab{position:absolute;top:10px;width:110px;display:flex;flex-direction:column;align-items:center;gap:4px;font-size:11px;font-weight:600;color:var(--text2)}
.tabs3 .tab.on{color:var(--text)}
.mpill{position:absolute;z-index:20;display:flex;align-items:center;gap:6px;height:28px;padding:0 11px;border-radius:14px;font-size:12px;font-weight:600;white-space:nowrap}
.rk{position:absolute;border-radius:50%;z-index:19}
.vpin{position:absolute;z-index:21;display:flex;align-items:center;gap:6px;font-size:12px;font-weight:600;white-space:nowrap;transform:translate(-7px,-7px)}
.vpin i{width:14px;height:14px;border-radius:50%;border:2px solid #fff;flex:none}
.sc9{position:absolute;z-index:21;font-size:12px;font-weight:700;padding:3px 7px;border-radius:9px;color:#fff;transform:translate(-50%,-50%)}
.mav{position:absolute;z-index:22;width:30px;height:30px;border-radius:50%;border:2px solid #fff;display:flex;align-items:center;justify-content:center;color:#fff;font-size:13px;font-weight:700;transform:translate(-50%,-140%);box-shadow:0 4px 12px rgba(0,0,0,.4);background-size:cover;background-position:center}
.me{position:absolute;z-index:22;width:16px;height:16px;border-radius:50%;background:#3B82F6;border:3px solid #fff;box-shadow:0 0 0 8px rgba(59,130,246,.18);transform:translate(-50%,-50%)}
.note{position:absolute;z-index:60;font-size:11.5px;font-weight:600;padding:4px 9px;border-radius:10px;background:#2E5A7A;color:#fff;white-space:nowrap}
"""


def fpage(theme, body):
    return page(theme, f"<style>{FM_CSS}</style>" + body)


def T_(theme):
    return THEMES[theme]


def sbar(theme, q=None, me=False, focus=False):
    T = T_(theme)
    txt = (f'<span style="color:var(--text)">{q}</span><span style="display:inline-block;width:2px;height:20px;background:var(--accent);margin-left:-8px"></span>' if q is not None
           else '<span style="color:var(--text2)">Search people, places, nights</span>')
    av = f'<div class="av" style="background-image:url({PH}/wine.jpg)"></div>' if me else ""
    if focus:
        av = '<span style="font-size:17px;color:var(--text);padding-right:8px">Cancel</span>'
    return (f'<div class="glass sbar" style="background:{T["glass"]};border:1px solid {T["glassline"]}">'
            f'<span class="t2">{ic("search",18,"currentColor",2.1)}</span>{txt}<span style="flex:1"></span>{av}</div>')


TAB = {"label": "Explore", "icon": "compass"}
SEG = [("tonight", "Tonight"), ("weekend", "This weekend"), ("month", "This month")]
P["compass"] = '<circle cx="12" cy="12" r="10"/><path d="m16.24 7.76-2.12 6.36-6.36 2.12 2.12-6.36 6.36-2.12z"/>'
P["bell"] = '<path d="M6 8a6 6 0 0 1 12 0c0 7 3 9 3 9H3s3-2 3-9"/><path d="M10.3 21a1.94 1.94 0 0 0 3.4 0"/>'
P["moonstars"] = '<path d="M11 4a6.5 6.5 0 0 0 9 9 8 8 0 1 1-9-9Z"/><path d="M18 2.5v3"/><path d="M16.5 4h3"/><path d="M21 8v2"/><path d="M20 9h2"/>'
P["sparkle1"] = '<path d="M12 3c.6 4.6 2.4 6.4 7 7-4.6.6-6.4 2.4-7 7-.6-4.6-2.4-6.4-7-7 4.6-.6 6.4-2.4 7-7Z"/>'


def tabs3(theme, sel="fire", four=False, mode="B", tabdef=None):
    T = T_(theme)
    bg = f"background:{'rgba(18,16,14,.86)' if theme=='dark' else 'rgba(255,255,255,.9)'};backdrop-filter:blur(20px)"
    def tab(k, lab, icn, cx):
        on = " on" if sel == k else ""
        g = ic(icn, 22, "currentColor", 1.8)
        if on and k in ("fire", "activity") and icn not in ("map", "moonstars", "compass"):
            g = g.replace('fill="none"', 'fill="currentColor"', 1)
        return f'<div class="tab{on}" style="left:{cx-55}px">{g}{lab}</div>'
    plus = lambda cx: f'<div class="plus" style="left:{cx}px">{ic("plus",24,"currentColor",2.4)}</div>'
    w = W / 5
    tb = tabdef or TAB
    x4 = tab("search", "Search", "search", w*3.5) if mode == "A" else tab("activity", "Activity", "bell", w*3.5)
    inner = tab("feed", "Feed", "news", w/2) + tab("fire", tb["label"], tb["icon"], w*1.5) + plus(w*2.5) + x4 + tab("profile", "Profile", "userfill" if sel == "profile" else "user", w*3.5+w)
    if mode == "B" and sel != "activity":
        inner += f'<div style="position:absolute;left:{w*3.5+6}px;top:10px;width:7px;height:7px;border-radius:50%;background:var(--accent);border:1.5px solid var(--bg)"></div>'
    return f'<div class="tabs3" style="{bg}">{inner}</div>'


def sheet(theme, top, inner, bottom=84):
    return f'<div class="sheet" style="top:{top}px;bottom:{bottom}px;background:var(--bg)"><div class="grab"></div>{inner}</div>'


def tseg(sel="tonight", it=None):
    it = it or SEG
    return '<div class="tseg">' + "".join(f'<span class="{"on" if k==sel else ""}">{t}</span>' for k, t in it) + '</div>'


PEEK_LINE = {"tonight": ("Williamsburg is on fire tonight", "Tap the glow to see what's hot"),
             "weekend": ("The West Village owns the weekend", "Your people's nights are in rose"),
             "month": ("All of North Brooklyn is lit this month", "Greenpoint is the new hot spot")}


def peek(theme, when="tonight", line=None, sub=None):
    l, s = PEEK_LINE[when]
    l, s = line or l, sub or s
    return sheet(theme, H - 84 - 150, f'<div style="height:12px"></div>{tseg(when)}<div style="padding:14px 24px 0"><div class="serif" style="font-size:22px;line-height:1.2">{l}</div>'
                                     f'<div class="t2" style="font-size:13px;margin-top:4px">{s}</div></div>')


def mpill(theme, x, y, html, acc=False):
    T = T_(theme)
    bg = T["glass"]
    col = "var(--text)"
    return (f'<div class="glass mpill" style="left:{x}px;top:{y}px;background:{bg};border:1px solid {T["glassline"]};color:{col}">{html}</div>')


def pulse(theme, x, y, label, left=False):
    T = T_(theme)
    c = "#FFB86B" if theme == "dark" else "#D9822B"
    rings = "".join(f'<div class="rk" style="left:{x-r}px;top:{y-r}px;width:{2*r}px;height:{2*r}px;border:1.5px solid {c};opacity:{o}"></div>'
                    for r, o in ((8, .95), (16, .55), (26, .25)))
    dot = f'<div class="rk" style="left:{x-4}px;top:{y-4}px;width:8px;height:8px;background:{c}"></div>'
    p = mpill(theme, x + 16, y - 14, f'{label}')
    if left:
        p = p.replace(f"left:{x + 16}px", f"right:{W - x + 16}px")
    return rings + dot + p


def mav(x, y, k):
    n, h, c, ph = PPL[k]
    st = f"background-image:url({PH}/{ph}.jpg)" if ph else f"background:{c}"
    return f'<div class="mav" style="left:{x}px;top:{y}px;{st}">{"" if ph else n[0]}</div>'


def base_map(theme, when="tonight", sel=None, cold=None, crown=True, dimroutes=False):
    T = T_(theme)
    routes, own = [], []
    if cold is None:
        pools = HEAT[when]
        friends = {"sam": R_SAM, "priya": R_PRIYA, "jess": R_JESS}
        if when == "tonight":
            show = ["sam", "priya"]
        elif when == "weekend":
            show = ["jess", "sam", "priya"]
        else:
            show = ["jess", "sam", "priya"]
        for k in show:
            routes.append(dict(p=friends[k], kind="friend", sel=(sel == k), nums=(sel == k), dim=(sel is not None and sel != k)))
        routes.append(dict(p=R_AGG, kind="agg", sel=(sel == "agg"), nums=(sel == "agg"), dim=(sel is not None and sel != "agg")))
    else:
        pools = HEAT["mood"]
        crown = False
        picks = [R_PICK1, R_PICK2, R_PICK3]
        for i, p in enumerate(picks):
            routes.append(dict(p=p, kind="pick", nums=True, sel=(sel == f"pick{i}"), dim=(sel is not None and sel != f"pick{i}")))
        if cold == "today":
            own = [R_OWN1, R_OWN2]
    svg = map_svg(T, pools, routes, crown=crown, own=own)
    over = ""
    if cold is None:
        ppl = {"sam": R_SAM, "priya": R_PRIYA, "jess": R_JESS}
        show = ["sam", "priya"] if when == "tonight" else ["jess", "sam", "priya"]
        for k in show:
            if sel is None or sel == k:
                x, y = ppl[k][0]
                over += mav(x, y, k)
        if crown:
            over += mpill(theme, 300, 284, f'<span style="color:#E2C48A">Hottest block</span>').replace("top:284px", "top:280px") if False else ""
    return svg, over


def fire_screen(theme, when="tonight", sel=None, sheet_html=None, cold=None, four=False, notes="", search=True, crown=True, trend=True):
    svg, over = base_map(theme, when, sel, cold, crown=crown)
    if cold is None and crown and sel is None:
        over += mpill(theme, 266, 338, '<span style="color:#E2C48A;font-weight:700">♛</span> Hottest block')
    if cold is None and trend and sel is None and when != "month":
        over += pulse(theme, 190, 292, "Rooftops up this week")
    if cold is None and when == "month" and sel is None:
        over += pulse(theme, 340, 160, "Greenpoint is new this month", left=True)
    over += '<div class="me" style="left:176px;top:470px"></div>'
    sh = sheet_html if sheet_html is not None else peek(theme, when)
    return fpage(theme, f'{svg}{over}{status()}{sbar(theme) if search else ""}{sh}{tabs3(theme, "fire", four)}{notes}<div class="home"></div>')


# ------------------------------------------------------------------ sheets: route card, half, full
def route_card(theme, who="sam"):
    data = {"sam": ("Karaoke for Kemi", "Sam · Thu · with Kemi", 9.2, "Noodle Bar → Song Room → Insa", "karaoke"),
            "priya": ("Wrong bar, best night", "Nia · Wed · with Dev", 8.9, "Attaboy → Ray's → Mr. Saturday", "neon")}[who]
    t, m, s, r, cov = data
    inner = (f'<div style="padding:16px 24px 0" class="row"><div style="width:56px;height:56px;border-radius:12px;background:url({PH}/{cov}.jpg) center/cover;flex:none"></div>'
             f'<div style="flex:1;min-width:0;margin-left:16px"><div class="serif" style="font-size:20px;line-height:1.2">{t}</div>'
             f'<div class="row t2" style="font-size:13px;margin-top:4px;gap:6px">{face(who, 18)}{m}</div></div>'
             f'<div style="font-size:20px;font-weight:600" class="num">{s:.1f}</div></div>'
             f'<div style="padding:12px 24px 0;font-size:15px">{r}</div>'
             f'<div style="padding:16px 24px 0"><div class="primary" style="height:48px">{ic("send2",18,"currentColor",2)}Try this night</div></div>')
    return sheet(theme, H - 84 - 236, inner)


def agg_card(theme):
    inner = (f'<div style="padding:16px 24px 0"><div class="t2" style="font-size:13px;font-weight:600">A route 10+ people did this week</div>'
             f'<div class="serif" style="font-size:20px;line-height:1.2;margin-top:4px">Dinner, a bar, then over the bridge</div>'
             f'<div style="font-size:15px;margin-top:8px">Lucien → Bar Pisellino → Maison Premiere</div>'
             f'<div class="t2" style="font-size:13px;margin-top:2px">No names, ever. Only places 5+ people went.</div></div>'
             f'<div style="padding:16px 24px 0"><div class="primary" style="height:48px">{ic("send2",18,"currentColor",2)}Try this night</div></div>')
    return sheet(theme, H - 84 - 236, inner)


def half(theme, when="tonight", top=None):
    hot = [("Westlight", "Williamsburg", "rooftop", False), ("Maison Premiere", "Williamsburg", "wine", False), ("Insa", "Gowanus", None, True)]
    cards = "".join(ps.pcard(n, a, p, 132, 160, d) for n, a, p, d in hot)
    rows = (R3.nrow("", "Karaoke for Kemi", "Sam · Thu · Noodle Bar → Song Room", 9.2, "karaoke")
            + R3.nrow("", "Wrong bar, best night", "Nia · Wed · Attaboy → Ray's", 8.9, "neon")).replace('<div class="rk"></div>', "")
    top = top if top is not None else 330
    inner = (f'<div style="height:12px"></div>{tseg(when)}'
             f'<div style="padding:16px 24px 0" class="row"><span style="font-size:20px;font-weight:600;flex:1">Hot right now</span></div><div style="height:12px"></div>'
             f'<div class="strip">{cards}</div><div style="height:24px"></div>'
             f'<div style="padding:0 24px;font-size:20px;font-weight:600">Your people out</div><div style="height:4px"></div>{rows}')
    return sheet(theme, top, inner)


def full(theme):
    rows = (R3.nrow("", "Karaoke for Kemi", "Sam · Thu · Noodle Bar → Song Room", 9.2, "karaoke")
            + R3.nrow("", "Wrong bar, best night", "Nia · Wed · Attaboy → Ray's", 8.9, "neon")
            + R3.nrow("", "Jazz at midnight, pizza at 3", "Jess · Fri · Smalls → Joe's Pizza", 8.7, "highline")).replace('<div class="rk"></div>', "")
    hot = "".join(f'<div class="pr">{ps.thumbrow("","","",0,"") if False else ""}<div style="width:44px;height:44px;border-radius:10px;background:{"url("+PH+"/"+p+".jpg) center/cover" if p else "var(--fill)"};flex:none"></div>'
                  f'<div style="flex:1"><div class="nm">{n}</div><div class="sub">{a}</div></div><span class="t2" style="font-size:13px">#{i+1}</span></div>'
                  for i, (n, a, p) in enumerate([("Westlight", "Rooftop · Williamsburg", "rooftop"), ("Maison Premiere", "Oyster bar · Williamsburg", "wine"),
                                                ("Bar Pisellino", "Wine bar · West Village", "pisellino"), ("Smalls Jazz Club", "Jazz · West Village", "jazz")]))
    inner = (f'<div style="height:12px"></div>{tseg("tonight")}<div style="height:16px"></div>'
             f'<div style="padding:0 24px;font-size:20px;font-weight:600">Hot right now</div><div style="height:4px"></div>{hot}'
             f'<div style="height:24px"></div><div style="padding:0 24px;font-size:20px;font-weight:600">Your people out</div><div style="height:4px"></div>{rows}'
             f'<div style="height:24px"></div><div style="padding:0 24px;font-size:20px;font-weight:600">This week</div>'
             f'<div class="trend"><div class="t">Rooftops are up</div><div class="s">More rooftop stops than last week</div></div>')
    return sheet(theme, 112, inner)


# ------------------------------------------------------------------ search inside Fire
def search_over(theme, q=None):
    if q is None:
        rec = prow("sam", "@samokafor") + f'<div class="qrow" style="padding:8px {M}px"><div class="g">{ic("search",18,"currentColor",2)}</div><div class="tx">rooftop</div></div>'
        pymk = "".join(prow(k, s, pill("Follow")) for k, s in PYMK[:3])
        body = (f'<div style="height:16px"></div><div class="lbl">Recent</div><div style="height:4px"></div>{rec}'
                f'<div style="height:24px"></div><div class="lbl">People you may know</div><div style="height:4px"></div>{pymk}'
                + ps.qrow("contact", "Friends from your contacts", "Matched privately, never posted"))
    else:
        ppl = (prow("sam", "@samokafor · Following", hl="Sam") + prow("samira", "@samira.h · 4 mutual friends", pill("Follow"), hl="Sam")
               + prow("samlee", "@samlee · Out with Jess 2×", pill("Follow"), hl="Sam"))
        nights = R3.nrow("", "Rooftop till sunrise", "with <span class='hl'>Sam</span> · Dec 6", 8.8, "highline").replace('<div class="rk"></div>', "")
        places = (f'<div class="qrow" style="padding:8px {M}px"><div class="g" style="border-radius:10px;background:url({PH}/lucien.jpg) center/cover"></div>'
                  f'<div class="tx"><span class="serif">Sampan</span><div class="s">Dinner · East Village · shows on the map</div></div></div>')
        body = (f'<div style="height:16px"></div><div class="lbl">People</div><div style="height:4px"></div>{ppl}'
                f'<div style="height:20px"></div><div class="lbl">Your nights</div><div style="height:4px"></div>{nights}'
                f'<div style="height:20px"></div><div class="lbl">Places</div><div style="height:4px"></div>{places}')
    return sheet(theme, 112, body, bottom=0)


def fire_search(theme, q=None):
    svg, over = base_map(theme, "tonight")
    return fpage(theme, f'{svg}{over}{status()}{sbar(theme, q if q else "", focus=True) if q is not None else sbar(theme, "", focus=True)}{search_over(theme, q)}<div class="home"></div>')


# ------------------------------------------------------------------ zoom: venue pins (Beli-style for your own)
def zoom(theme):
    T = T_(theme)
    svg = map_svg(T, [(338, 372, 60, 1.0), (300, 420, 40, .7), (352, 330, 36, .6)], [dict(p=R_SAM, kind="friend", nums=False)], zoom=(330, 380, 2.6), labels=False)
    svg = svg.replace("</svg>", f'<text x="24" y="150" font-family="Inter" font-size="11" font-weight="600" letter-spacing="3" fill="{T["label"]}">WILLIAMSBURG</text></svg>', 1) if False else svg
    # venue pins in screen space
    def tx(x, y):
        return W / 2 + (x - 330) * 2.6, H * .42 + (y - 380) * 2.6
    pins = ""
    hot = [("Westlight", 338, 368), ("Maison Premiere", 322, 392), ("Union Pool", 352, 342), ("Brooklyn Bowl", 310, 350)]
    for n, x, y in hot:
        sx, sy = tx(x, y)
        pins += f'<div class="vpin" style="left:{sx}px;top:{sy}px;color:{"#fff" if theme=="dark" else "#1A1614"}"><i style="background:#FF9F5A;box-shadow:0 0 14px 4px rgba(255,159,90,.6)"></i>{n}</div>'
    mine = [("8.9", "#3E8E5C", 300, 410), ("7.4", "#B08A2E", 360, 400)]
    for s, c, x, y in mine:
        sx, sy = tx(x, y)
        pins += f'<div class="sc9" style="left:{sx}px;top:{sy}px;background:{c}">{s}</div>'
    sx, sy = tx(*R_SAM[0])
    pins += mav(sx, sy, "sam")
    sh = sheet(theme, H - 84 - 150, f'<div style="padding:16px 24px 0" class="row"><div style="width:48px;height:48px;border-radius:10px;background:url({PH}/rooftop.jpg) center/cover;flex:none"></div>'
                                    f'<div style="margin-left:16px;flex:1"><div class="serif" style="font-size:20px">Westlight</div><div class="t2" style="font-size:13px;margin-top:2px">Rooftop · Williamsburg · hottest tonight</div></div></div>'
                                    f'<div class="t2" style="padding:12px 24px 0;font-size:13px">Glowing dots are hot places. Numbers are your own scores.</div>')
    return fpage(theme, f'{svg}{pins}{status()}{sbar(theme)}{sh}{tabs3(theme)}<div class="home"></div>')


# ------------------------------------------------------------------ cold start
def cold_peek(theme, kind):
    if kind == "today":
        return peek(theme, "tonight", "A quiet week in New York", "Gold lines are Lore picks. Thin lines are your own nights." )
    inner = (f'<div style="height:12px"></div>{tseg("tonight")}<div style="padding:14px 24px 0"><div class="serif" style="font-size:22px;line-height:1.2">Three Lore picks to start</div>'
             f'<div class="t2" style="font-size:13px;margin-top:4px">Follow friends and their nights light up the map</div></div>')
    return sheet(theme, H - 84 - 150, inner)


def pick_card(theme):
    inner = (f'<div style="padding:16px 24px 0"><div style="font-size:13px;font-weight:600;color:{T_(theme)["pick"]}">A Lore pick · an idea, not a plan</div>'
             f'<div class="serif" style="font-size:20px;line-height:1.2;margin-top:4px">Jazz, then a late plate</div>'
             f'<div style="font-size:15px;margin-top:8px">Smalls → Lucien</div><div class="t2" style="font-size:13px;margin-top:2px">9 jazz · 11:30 dinner</div></div>'
             f'<div style="padding:16px 24px 0"><div class="primary" style="height:48px">{ic("send2",18,"currentColor",2)}Try this night</div></div>')
    return sheet(theme, H - 84 - 236, inner)


def fire_cold(theme, kind="today", sel=None):
    svg, over = base_map(theme, cold=kind, sel=sel)
    over += '<div class="me" style="left:176px;top:470px"></div>'
    sh = pick_card(theme) if sel else cold_peek(theme, kind)
    return fpage(theme, f'{svg}{over}{status()}{sbar(theme)}{sh}{tabs3(theme)}<div class="home"></div>')


# ------------------------------------------------------------------ feed with the new tab bar
def feed3(theme):
    inner = gap(16) + gap(40).join(R3.feed_card(*f) for f in R3.FEED)
    right = f'<div style="width:32px;height:32px;border-radius:50%;background:url({PH}/wine.jpg) center/cover;margin-top:-4px"></div>'
    return fpage(theme, f'{status()}{ps.B.topbar("")}<div class="sc"><div>{inner}</div></div>{tabs3(theme, "feed")}<div class="home"></div>')


# ------------------------------------------------------------------ rounds 4 and 5
def r4(theme="dark"):
    T = T_(theme)
    routes = [dict(p=p, kind="friend", nums=True) for p in (R_SAM, R_PRIYA, R_JESS)] + [dict(p=R_AGG, kind="agg", nums=True), dict(p=R_PICK1, kind="pick", nums=True)]
    svg = map_svg(T, HEAT["weekend"], routes, crown=True)
    over = mav(*R_SAM[0], "sam") + mav(*R_PRIYA[0], "priya") + mav(*R_JESS[0], "jess")
    over += pulse(theme, 190, 292, "Rooftops up") + pulse(theme, 340, 160, "Greenpoint new", left=True)
    over += mpill(theme, 266, 338, '♛ Hottest block')
    seg = f'<div class="glass" style="left:16px;top:112px;z-index:30;background:{T["glass"]};border-radius:16px;padding:4px">{tseg("tonight").replace("padding:0 24px","padding:0")}</div>'
    pulse_m = (f'<div class="glass" style="left:16px;top:164px;z-index:30;background:{T["glass"]};border-radius:16px;padding:8px 12px;font-size:12px;font-weight:700">'
               f'NYC pulse <span style="display:inline-block;width:60px;height:6px;border-radius:3px;background:linear-gradient(90deg,#E8456A 70%,#333 70%);vertical-align:1px"></span></div>')
    fab = "".join(f'<div class="glass" style="right:16px;top:{216+i*48}px;width:40px;height:40px;border-radius:12px;z-index:30;background:{T["glass"]};display:flex;align-items:center;justify-content:center;color:var(--text)">{ic(g,18,"currentColor",1.9)}</div>'
                  for i, g in enumerate(["mappin", "list", "users"]))
    sh = half(theme, "tonight", 470)
    return fpage(theme, f'{svg}{over}{status()}{sbar(theme)}{seg}{pulse_m}{fab}{sh}{tabs3(theme, four=True)}<div class="home"></div>')


def r5(theme="dark"):
    T = T_(theme)
    svg, over = base_map(theme, "tonight")
    over += mpill(theme, 266, 338, '♛ Hottest block') + pulse(theme, 190, 292, "Rooftops up this week")
    seg = f'<div class="glass" style="left:16px;top:112px;z-index:30;background:{T["glass"]};border-radius:16px;padding:4px">{tseg("tonight").replace("padding:0 24px","padding:0")}</div>'
    pulse_m = (f'<div class="glass" style="left:16px;top:164px;z-index:30;background:{T["glass"]};border-radius:16px;padding:8px 12px;font-size:12px;font-weight:700">'
               f'Pulse <span style="display:inline-block;width:44px;height:6px;border-radius:3px;background:linear-gradient(90deg,#E8456A 70%,#333 70%);vertical-align:1px"></span></div>')
    sh = sheet(theme, H - 84 - 120, f'<div style="padding:16px 24px 0"><div class="serif" style="font-size:22px">Williamsburg is on fire tonight</div><div class="t2" style="font-size:13px;margin-top:4px">2 of your people are out · 3 hot routes</div></div>')
    return fpage(theme, f'{svg}{over}{status()}{sbar(theme)}{seg}{pulse_m}{sh}{tabs3(theme, four=True)}<div class="home"></div>')


# ------------------------------------------------------------------ tab bar options (5 slots, + centered)
def fire_tabsA(theme):
    """A: Feed · Fire · + · Search · Profile. Search is a tab, so Fire has no floating bar."""
    svg, over = base_map(theme, "tonight")
    over += mpill(theme, 266, 338, '<span style="color:#E2C48A;font-weight:700">♛</span> Hottest block') + pulse(theme, 190, 292, "Rooftops up this week")
    over += '<div class="me" style="left:176px;top:470px"></div>'
    return fpage(theme, f'{svg}{over}{status()}{peek(theme)}{tabs3(theme, "fire", mode="A")}<div class="home"></div>')


def search_tabA(theme):
    html = ps.s_empty(theme).replace('<div class="cancel">Cancel</div>', "").replace('.field{white-space:nowrap;position:absolute;left:24px;right:96px;', '.field{white-space:nowrap;position:absolute;left:24px;right:24px;')
    html = html.replace('<span class="caret" style="margin-right:-6px"></span>', "")
    return html.replace("</head>", f"<style>{FM_CSS}</style></head>", 1).replace('<div class="home"></div>', tabs3(theme, "search", mode="A") + '<div class="home"></div>')


ACT_TODAY = [
    ("jordan", "<b>Follow requests</b><br><span class='t2'>Jordan Reyes-Castillo and 2 others</span>", None, "chev"),
    ("sam", "<b>Sam</b> added you to <b>Karaoke for Kemi</b> <span class='t2'>2h</span>", "karaoke", None),
    ("priya", "<b>Nia</b> and 3 others liked <b>Birthday that ended on a ferry</b> <span class='t2'>5h</span>", "candles", None),
    ("jess", "<b>Jess</b> commented on <b>Birthday that ended on a ferry</b>: “the ferry was the move” <span class='t2'>6h</span>", "candles", None),
    ("kemi", "<b>Kemi</b> added 4 photos to <b>Karaoke for Kemi</b> <span class='t2'>8h</span>", "neon", None),
]
ACT_WEEK = [
    ("ben", "<b>Birthday that ended on a ferry</b> is a top 3 night for all four of you <span class='t2'>Tue</span>", "candles", None),
    ("maya", "<b>Maya</b> ranked <b>Rooftop till sunrise</b> too. Rank yours? <span class='t2'>Mon</span>", "highline", None),
    ("dev", "<b>Dev Patel</b> started following you <span class='t2'>Sun</span>", None, "follow"),
]


def act_row(k, text, thumb, right):
    if right == "chev":
        r = f'<span class="t2">{ic("chevright",18,"currentColor",2)}</span>'
    elif right == "follow":
        r = pill("Follow back")
    else:
        r = f'<div style="width:44px;height:44px;border-radius:10px;background:url({PH}/{thumb}.jpg) center/cover;flex:none"></div>'
    return (f'<div class="pr" style="align-items:center">{face(k)}<div style="flex:1;min-width:0;font-size:15px;line-height:1.35;font-weight:400">{text.replace("<b>","<b style=font-weight:600>")}</div>{r}</div>')


def activity(theme):
    body = (f'<div style="padding:8px 24px 0"><div class="ttl">Activity</div></div><div style="height:16px"></div>'
            f'<div class="lbl">Today</div><div style="height:4px"></div>' + "".join(act_row(*a) for a in ACT_TODAY)
            + f'<div style="height:20px"></div><div class="lbl">This week</div><div style="height:4px"></div>' + "".join(act_row(*a) for a in ACT_WEEK))
    return fpage(theme, f'{status()}<div class="abs" style="left:0;right:0;top:56px;bottom:84px;overflow:hidden">{body}</div>{tabs3(theme, "activity", mode="B")}<div class="home"></div>')


def jobs():
    J = []
    for t in ("dark", "light"):
        J += [(f"m01-fire-map-peek-{t}", fire_screen(t)), (f"m02-fire-map-route-{t}", fire_screen(t, sel="sam", sheet_html=route_card(t))),
              (f"m03-fire-map-half-{t}", fire_screen(t, sheet_html=half(t))), (f"m04-fire-map-full-{t}", fire_screen(t, sheet_html=full(t))),
              (f"m05-fire-map-weekend-{t}", fire_screen(t, "weekend")), (f"m06-fire-map-month-{t}", fire_screen(t, "month")),
              (f"m07-fire-map-zoom-{t}", zoom(t)), (f"m08-fire-map-crowd-route-{t}", fire_screen(t, sel="agg", sheet_html=agg_card(t))),
              (f"m09-fire-search-empty-{t}", fire_search(t)), (f"m10-fire-search-sam-{t}", fire_search(t, "sam")),
              (f"t01-fire-map-tabsB-{t}", fire_screen(t)), (f"t02-activity-tabsB-{t}", activity(t)), (f"t03-feed-tabsB-{t}", feed3(t)),
              (f"t04-fire-map-tabsA-{t}", fire_tabsA(t)), (f"t05-search-tabA-{t}", search_tabA(t)),
              (f"k01-fire-cold-today-{t}", fire_cold(t, "today")), (f"k02-fire-cold-pick-{t}", fire_cold(t, "today", sel="pick0")),
              (f"k03-fire-cold-new-{t}", fire_cold(t, "new"))]
    J += [("r4-fire-map-dark", r4("dark")), ("r5-fire-map-dark", r5("dark"))]
    return J


if __name__ == "__main__":
    out = sys.argv[1]
    only = sys.argv[2:]
    render([j for j in jobs() if not only or any(j[0].startswith(o) for o in only)], out, w=393, h=852, scale=3)
