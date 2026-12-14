"""Profile redo, round 2 (Noah's cuts): header -> #1 night card (v2) -> Your people -> nights ranked.

Variants: A2 (hero card + compact rows) / C2 (poster wall); badges B1 (compact row) / B2 (stamps + count).
Frames 393x852 @3x, light + dark, plus XL text.
"""
import sys
sys.path.insert(0, "/home/claude/lorework"); sys.path.insert(0, "/home/claude/cardwork")
import base as LB
from base import ic, status, tabbar, ROSE, ROSE_LT, SERIF, SANS

PH = LB.PH
CARD = "file:///home/claude/cards-v2/nights/n{}.png"
CARD_APP = "file:///home/claude/cards-v2/nights/n{}-app.png"
SCARD = "file:///home/claude/cards-v2/nights2/s{}.png"
SCARD_APP = "file:///home/claude/cards-v2/nights2/s{}-app.png"
CROP_TOP, CROP_H = 150, 1620

# ---------------------------------------------------------------- data
N = LB.NIGHTS   # Riley's 8 nights, ranked
NIGHTS_N = 8
# Automatic, from who you tagged: nights together, then most recent. acct=False: no Lore account (initials, only you see them)
PEOPLE = [("Jess", "#5B4A7A", 3, True), ("Nia", "#7A5A2E", 2, True), ("Sam", "#3E6B5C", 2, True), ("Theo", "#7A3E4E", 2, True),
          ("Lee", None, 1, False), ("Ade", "#2E5A7A", 1, True), ("Kemi", "#6B4A2E", 1, True), ("Maya", None, 1, False),
          ("Omar", "#2E7A6B", 1, True)]
# Lore-native badges, one tier each: (name, icon, where earned, rank of the night it was earned on or None)
BADGES = [("Four-stop night", "map", "Rooftop till sunrise", 1), ("Closed the bar", "moon", "Oysters, then a secret disco", 5),
          ("Birthday crew", "sparkle", "Birthday at Bar Lucia", 2), ("3 nights with Jess", "users", "Oysters, then a secret disco", 8),
          ("Regular at Dante", "book", "Wrong bar, best night", 7), ("First night", "ticket", "Oysters, then a secret disco", 8)]
LOCKED = [("First NYE", "star", "Log a night on Dec 31"), ("5 nights with Sam", "users", "2 of 5"),
          ("Ten nights", "calendar", "8 of 10 · unlocks Places"), ("Out past 4", "moon", "Log a stop after 4 AM")]
BADGE_OF = {b[3]: b for b in BADGES if b[3]}
COVER = {1: "tacos", 2: "candles", 3: "jazz", 4: "wine", 5: "karaoke", 6: None, 7: "neon", 8: "highline"}

SAM_N = {1: dict(title="Ade's 30th on the roof", score=9.6, who="Ade, Kemi +4", date="Nov 14", cover="rooftop"),
         2: dict(title="Karaoke for Kemi", score=9.2, who="you, Kemi", date="Dec 5", cover="karaoke", you=("#4", 7.0)),
         3: dict(title="Rooftop till sunrise", score=8.8, who="you", date="Dec 6", cover="highline", you=("#1", 9.4)),
         4: dict(title="The night Dev learned the tango", score=8.0, who="Kemi", date="Oct 22", cover="pisellino"),
         5: dict(title="Oysters, then a secret disco", score=7.6, who="you, Jess", date="Sep 25", cover="neon", you=("#5", 7.0)),
         6: dict(title="Jazz at midnight, pizza at 3", score=7.1, who="Ade", date="Aug 9", cover="jazz")}

CSS2 = """
.hdr3{position:absolute;left:0;right:0;top:0;height:118px;background:var(--chrome);border-bottom:1px solid var(--border);z-index:30}
.hdr3 .word{position:absolute;left:18px;top:56px;font-family:%(S)s;font-style:italic;font-weight:600;font-size:30px;line-height:1;letter-spacing:-.02em}
.hdr3 .sub{position:absolute;left:18px;top:92px;font-size:12px;font-weight:500;color:var(--text2)}
.hdr3 .btns{position:absolute;right:16px;top:64px;display:flex;gap:10px}
.sc{position:absolute;left:0;right:0;top:118px;bottom:84px;overflow:hidden}
.ph-av{border-radius:50%%;background-size:cover;background-position:center;flex:none}
.who{display:flex;gap:13px;align-items:center;padding:16px 16px 0}
.who .nm{font-family:%(S)s;font-weight:600;font-size:24px;line-height:1.1}
.who .h{font-size:13px;color:var(--text2);margin-top:2px}
.who .ln{font-size:13px;font-weight:600;color:var(--text);margin-top:5px;display:flex;flex-wrap:wrap;column-gap:5px}
.who .ln .d{color:var(--text2);font-weight:500}
.who .ln .tap{color:var(--accent)}
.sech{display:flex;align-items:baseline;gap:8px;padding:0 16px;margin-top:22px}
.sech .t{font-family:%(S)s;font-weight:600;font-size:20px;line-height:1.2}
.sech .k{font-size:13px;color:var(--text2)}
.sech .sp{flex:1}
.toggle{display:flex;background:var(--surface);border:1px solid var(--border);border-radius:16px;padding:2px;font-size:12px;font-weight:600}
.toggle span{white-space:nowrap;padding:5px 10px;border-radius:14px;color:var(--text2)}
.toggle span.on{background:var(--bg);color:var(--text);box-shadow:0 1px 2px rgba(0,0,0,.12)}
.cardimg{position:relative;overflow:hidden;background:#12100E}
.cardimg img{position:absolute;left:0;width:100%%;display:block}
.dark .cardimg{box-shadow:0 0 0 1px rgba(255,255,255,.08)}
.light .cardimg{box-shadow:0 1px 2px rgba(0,0,0,.12),0 10px 24px rgba(0,0,0,.16)}
.tape3{position:absolute;height:18px;background:rgba(251,248,244,.72);box-shadow:0 1px 1px rgba(0,0,0,.12);z-index:4}
.ppl{display:flex;gap:6px;padding:12px 16px 0;overflow:hidden}
.ppl .p{width:72px;flex:none;display:flex;flex-direction:column;align-items:center;text-align:center}
.ppl .p .n{font-size:13px;font-weight:600;margin-top:6px;white-space:nowrap}
.ppl .p .c{font-size:12px;line-height:1.25;color:var(--text2);margin-top:1px;white-space:nowrap}
.face{border-radius:50%%;display:flex;align-items:center;justify-content:center;color:#fff;font-family:%(S)s;font-weight:600;flex:none}
.rows{padding:6px 16px 0}
.nr{display:flex;align-items:center;gap:11px;padding:10px 0;border-bottom:1px solid var(--border)}
.nr .rk{width:26px;flex:none;text-align:center;font-size:15px;font-weight:600;color:var(--text2);font-variant-numeric:tabular-nums}
.nr .rk.top{color:var(--accent)}
.nr .cv{width:48px;height:48px;border-radius:10px;background-size:cover;background-position:center;flex:none;position:relative}
.nr .cv.none{background:var(--surface);border:1px dashed var(--border);display:flex;align-items:center;justify-content:center;color:var(--text2)}
.nr .tt{font-family:%(S)s;font-weight:600;font-size:17px;line-height:1.2;display:flex;align-items:center;gap:6px}
.nr .sb2{font-size:12px;color:var(--text2);margin-top:2px}
.nr .sb2 b{color:var(--accent);font-weight:600}
.nr .sc2{font-family:%(S)s;font-weight:600;font-size:18px;padding:4px 0;min-width:46px;text-align:center;border-radius:10px;font-variant-numeric:tabular-nums}
.locked{display:flex;align-items:center;gap:11px;margin:14px 16px 0;padding:12px 14px;border:1px dashed var(--border);border-radius:14px;color:var(--text2);font-size:13px}
/* badges: one tier, a rose stamp */
.brow{display:flex;gap:4px;padding:14px 12px 0 12px;overflow:hidden}
.bd{width:64px;flex:none;display:flex;flex-direction:column;align-items:center;text-align:center}
.stamp{border-radius:50%%;display:flex;align-items:center;justify-content:center;background:var(--wash);color:var(--accent);position:relative;flex:none}
.stamp::after{content:"";position:absolute;inset:3px;border-radius:50%%;border:1.5px dashed color-mix(in srgb,var(--accent) 55%%,transparent)}
.stamp.off{background:var(--surface);color:var(--text2)}
.stamp.off::after{border-color:var(--border)}
.bd .n{font-size:11px;font-weight:600;line-height:1.2;margin-top:5px}
.more{background:var(--surface);color:var(--text2);font-size:14px;font-weight:700}
.more::after{display:none}
.cstamp{position:absolute;z-index:6;display:flex;align-items:center;gap:6px;padding:5px 8px 5px 7px;border:2px solid %(RL)s;border-radius:8px;color:%(RL)s;
  background:rgba(18,12,10,.55);backdrop-filter:blur(6px);font-size:9.5px;font-weight:700;letter-spacing:.04em;text-transform:uppercase;transform:rotate(-7deg);box-shadow:0 2px 8px rgba(0,0,0,.35)}
.mst{display:inline-flex;align-items:center;justify-content:center;width:18px;height:18px;border-radius:50%%;background:var(--wash);color:var(--accent);flex:none}
.wall{padding:12px 16px 0}
.badge-n{position:absolute;left:-5px;top:-5px;border-radius:50%%;background:var(--accent);color:var(--onAccent);border:2px solid var(--bg);display:flex;align-items:center;justify-content:center;font-family:%(S)s;font-weight:600;z-index:4;box-shadow:0 1px 3px rgba(0,0,0,.25)}
/* XL (AX1-ish) for the header line, the badge row and the people row */
.xl .who{align-items:flex-start}
.xl .who .nm{font-size:30px}
.xl .who .h{font-size:19px}
.xl .who .ln{font-size:19px;flex-direction:column;row-gap:2px}
.xl .who .ln .d{display:none}
.xl .bd{width:96px}
.xl .bd .n{font-size:16px}
.xl .ppl .p{width:112px}
.xl .ppl .p .n{font-size:19px}
.xl .ppl .p .c{font-size:17px}
.xl .sech .t{font-size:26px}
.xl .sech .k{font-size:17px}
""" % dict(S=SERIF, RL=ROSE_LT)


def page(theme, body, xl=False):
    html = LB.page(theme + (" xl" if xl else ""), body)
    return html.replace("</style>", CSS2 + "</style>", 1)


def app_header():
    return (f'<div class="hdr3"><div class="word">lore.</div><div class="sub">Your taste, by the numbers</div>'
            f'<div class="btns"><div class="icbtn">{ic("gear",18)}</div></div></div>')


def frame(theme, inner, xl=False, top=0):
    return page(theme, f'{status()}{app_header()}<div class="sc"><div style="position:relative;top:{-top}px">{inner}</div></div>'
                       f'{tabbar()}<div class="home"></div>', xl)


def photo_av(photo, d, ring=True):
    a = f'<div class="ph-av" style="width:{d}px;height:{d}px;background-image:url({PH}/{photo}.jpg)"></div>'
    if ring:
        a = (f'<div style="padding:2.5px;border-radius:50%;background:conic-gradient(from 200deg,var(--accent),#E58A5A,var(--accent))">'
             f'<div style="padding:2.5px;border-radius:50%;background:var(--bg)">{a}</div></div>')
    return a


def who_block(name, handle, photo, line_parts, right, xl=False):
    d = 76 if xl else 64
    parts = '<span class="d">·</span>'.join(line_parts)
    return (f'<div class="who">{photo_av(photo, d)}<div style="flex:1;min-width:0"><div class="nm">{name}</div>'
            f'<div class="h">@{handle}</div><div class="ln">{parts}</div></div>{right}</div>')


def own_who(b2=False, xl=False):
    parts = ['<span>8 nights</span>', '<span>out with 9 people</span>']
    if b2:
        parts.append(f'<span class="tap">6 badges {ic("chevright",12,"var(--accent)",2.4)}</span>')
    return who_block("Riley Park", "rileypark", "wine", parts, f'<div class="icbtn">{ic("pencil",16)}</div>', xl)


def stamp(icon, d=46, off=False):
    return f'<div class="stamp{" off" if off else ""}" style="width:{d}px;height:{d}px">{ic(icon, round(d*.42), "currentColor", 2)}</div>'


def badge_row(xl=False):
    """B1, kept quieter than the night card and the people: small stamps, then +N, no labels."""
    d = 34 if xl else 28
    shown = BADGES[:5]
    items = "".join(f'<div style="margin-left:{0 if k == 0 else -4}px;border:2px solid var(--bg);border-radius:50%;z-index:{10-k}">{stamp(i, d)}</div>'
                    for k, (n, i, _, _) in enumerate(shown))
    extra = len(BADGES) - len(shown)
    items += (f'<div style="margin-left:-4px;border:2px solid var(--bg);border-radius:50%"><div class="stamp more" '
              f'style="width:{d}px;height:{d}px;font-size:{14 if xl else 11}px">+{extra}</div></div>')
    return (f'<div class="row" style="padding:12px 16px 0;gap:8px"><div class="row">{items}</div>'
            f'<span style="font-size:{17 if xl else 13}px;font-weight:600;color:var(--text2)">Badges</span>'
            f'<span style="color:var(--text2)">{ic("chevright",14 if xl else 12,"var(--text2)",2.4)}</span></div>')


def card_img(url, w, h=None, crop_top=CROP_TOP, radius=12):
    h = h or w * CROP_H / 1080
    return (f'<div class="cardimg" style="width:{w:.1f}px;height:{h:.1f}px;border-radius:{radius}px">'
            f'<img src="{url}" style="top:{-crop_top*w/1080:.1f}px"></div>')


def hero(url, rank_total, w=240, share=True, cstamp=None, tilt=-1.5, top=12):
    """The #1 night: the v2 share card itself (wordmark hidden in-app), rank badge on the corner."""
    st = ""
    if cstamp:
        st = f'<div class="cstamp" style="right:-16px;top:84px;transform:rotate(-8deg)">{ic(cstamp[1],12,ROSE_LT,2.2)}{cstamp[0]}</div>'
    sh = ""
    if share:
        sh = (f'<div style="position:absolute;right:-12px;bottom:-12px;width:40px;height:40px;border-radius:50%;background:var(--accent);'
              f'color:var(--onAccent);display:flex;align-items:center;justify-content:center;border:3px solid var(--bg);z-index:6">{ic("share",17,"currentColor",2.2)}</div>')
    rk = (f'<div class="badge-n" style="width:30px;height:30px;font-size:15px;left:-8px;top:-8px">1</div>'
          f'<div style="position:absolute;left:28px;top:-26px;font-size:12px;font-weight:600;color:var(--text2);white-space:nowrap">{rank_total}</div>')
    return f'''<div style="display:flex;justify-content:center;margin-top:{top + 14}px"><div style="position:relative;transform:rotate({tilt}deg)">
{card_img(url, w)}<div class="tape3" style="left:{w/2-34:.0f}px;top:-8px;width:68px;transform:rotate(-3deg)"></div>{rk}{st}{sh}</div></div>'''


def face(nm, bg, d, acct=True):
    if not acct:
        return (f'<div class="face" style="width:{d}px;height:{d}px;background:var(--surface);color:var(--text2);'
                f'border:1.5px dashed var(--border);font-family:{SANS};font-size:{round(d*.34)}px;font-weight:600">{nm[0]}{nm[1].upper() if False else ""}</div>')
    return f'<div class="face" style="width:{d}px;height:{d}px;background:{bg};font-size:{round(d*.42)}px">{nm[0]}</div>'


def people_row(people=None, title="Your people", count="9", xl=False, lift=None):
    people = people or PEOPLE
    d = 64 if xl else 58
    items = ""
    for n, bg, c, acct in people[:6]:
        style = ' style="visibility:hidden"' if lift == n else ""
        items += (f'<div class="p"{style}>{face(n, bg, d, acct)}<div class="n">{n}</div>'
                  f'<div class="c">{c} {"night" if c == 1 else "nights"}<br>together</div></div>')
    return (f'<div class="sech"><span class="t">{title}</span><span class="k">{count}</span></div>'
            f'<div class="ppl">{items}</div>')


def score_pill(v, band="loved"):
    c = f"var(--{band})"
    return f'<div class="sc2" style="color:{c};background:color-mix(in srgb,{c} 11%,transparent)">{v:.1f}</div>'


def night_row(r, title, sub, score, cover, band="loved", b2_badge=None, rank_label=None):
    cv = (f'<div class="cv" style="background-image:url({PH}/{cover}.jpg)"></div>' if cover else
          f'<div class="cv none">{ic("image",18)}</div>')
    mark = ""
    if b2_badge:
        mark = f'<span class="mst" title="{b2_badge[0]}">{ic(b2_badge[1],11,"var(--accent)",2.4)}</span>'
    rk = rank_label or f"#{r}"
    return (f'<div class="nr"><div class="rk{" top" if r <= 3 else ""}">{rk}</div>{cv}<div style="flex:1;min-width:0">'
            f'<div class="tt">{title}{mark}</div><div class="sb2">{sub}</div></div>{score_pill(score, band)}</div>')


def own_rows(ranks, b2=False):
    out = []
    for r in ranks:
        n = N[r]
        sub = (f'with <b>{n["who"]}</b> · {n["date"].split(", ")[1]}' if n.get("who") else n["date"].split(", ")[1])
        badge = BADGE_OF.get(r) if b2 else None
        out.append(night_row(r, n["title"], sub, n["score"], COVER[r], n["band"], (badge[0], badge[1]) if badge else None))
    return "".join(out)


def nights_head(title="Your nights", count="8"):
    return (f'<div class="sech" style="align-items:center"><span class="t">{title}</span><span class="k">{count}</span><span class="sp"></span>'
            f'<div class="toggle"><span class="on">Best first</span><span>Newest</span></div></div>')


def places_locked():
    return (f'<div class="locked">{ic("lock",16,"var(--text2)",2)}<div style="flex:1"><div style="font-weight:600;color:var(--text)">Places</div>'
            f'<div>Unlocks at 10 nights · 2 to go</div></div></div>')
