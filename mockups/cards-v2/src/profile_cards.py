"""Profile options that show the v2 share card (393x852 @3x, light + dark).

The posters are the v2 share cards rendered by /home/claude/cardwork (nights.py), shown scaled down:
one renderer for the share card and the profile.
"""
import sys
sys.path.insert(0, "/home/claude/lorework"); sys.path.insert(0, "/home/claude/cardwork")
import base as LB
from base import ic, status, tabbar, profile_row, stats_strip, badges_strip, seg, night_card, OWN_SEG, ROSE_LT, SERIF

NIGHTS = LB.NIGHTS
POSTER = "file:///home/claude/cards-v2/nights/n{}.png"
POSTER_APP = "file:///home/claude/cards-v2/nights/n{}-app.png"   # same card, wordmark hidden (the rank badge sits there)

EXTRA_CSS = """
.hdr2{position:absolute;left:0;right:0;top:0;height:118px;background:var(--chrome);border-bottom:1px solid var(--border);z-index:30}
.hdr2 .word{position:absolute;left:18px;top:56px;font-family:%(S)s;font-style:italic;font-weight:600;font-size:30px;line-height:1;letter-spacing:-.02em}
.hdr2 .sub{position:absolute;left:18px;top:92px;font-size:12px;font-weight:500;color:var(--text2)}
.hdr2 .btns{position:absolute;right:16px;top:64px;display:flex;gap:10px}
.scroll2{position:absolute;left:0;right:0;top:118px;bottom:84px;overflow:hidden}
.poster{position:relative;overflow:hidden;background:#12100E;flex:none}
.poster img{position:absolute;left:0;top:0;width:100%%;display:block}
.dark .poster{box-shadow:0 0 0 1px rgba(255,255,255,.07)}
.light .poster{box-shadow:0 1px 2px rgba(0,0,0,.12),0 6px 16px rgba(0,0,0,.14)}
.rk{position:absolute;display:flex;align-items:center;gap:4px;border-radius:12px;background:rgba(20,12,10,.62);backdrop-filter:blur(8px);color:#fff;font-weight:700;z-index:3}
.sbtn{display:flex;align-items:center;justify-content:center;gap:6px;height:40px;border-radius:20px;background:var(--accent);color:var(--onAccent);font-size:15px;font-weight:600}
.sbtn.ghost{background:var(--wash);color:var(--accent)}
.st2{display:grid;grid-template-columns:1fr 1fr;row-gap:12px;column-gap:8px}
.st2 .v{font-family:%(S)s;font-weight:600;font-size:22px;line-height:1.1;display:flex;align-items:center;gap:3px}
.st2 .l{font-size:12px;font-weight:500;color:var(--text2);margin-top:2px}
.tape2{position:absolute;height:16px;background:rgba(251,248,244,.7);box-shadow:0 1px 1px rgba(0,0,0,.12);z-index:4}
.dark .tape2{background:rgba(251,248,244,.55)}
""" % dict(S=SERIF)


def header2():
    return f'''<div class="hdr2"><div class="word">lore.</div><div class="sub">Your taste, by the numbers</div>
<div class="btns"><div class="icbtn">{ic("bookmark",17)}</div><div class="icbtn">{ic("gear",18)}</div></div></div>'''


def page(theme, body):
    html = LB.page(theme, body)
    return html.replace("</style>", EXTRA_CSS + "</style>", 1)


def rank_chip(r, size=12, pad="4px 8px 4px 6px", pos="left:6px;bottom:6px"):
    tro = ic("trophyfill", size + 1, ROSE_LT, 1.6) if r <= 3 else ""
    return f'<div class="rk" style="{pos};padding:{pad};font-size:{size}px">{tro}#{r}</div>'


CROP_TOP, CROP_H = 150, 1620   # the card without Instagram's empty top and bottom bands: 2:3


def rank_badge(r, d):
    """The night's rank as a round rose badge pinned over the card's top-left corner (where the card's
    own "Lore" wordmark sits, which the profile doesn't need)."""
    return (f'<div style="position:absolute;left:-5px;top:-5px;width:{d}px;height:{d}px;border-radius:50%;'
            f'background:var(--accent);color:var(--onAccent);border:2px solid var(--bg);display:flex;align-items:center;'
            f'justify-content:center;font-family:{SERIF};font-weight:600;font-size:{round(d*.5)}px;z-index:4;'
            f'box-shadow:0 1px 3px rgba(0,0,0,.25)">{r}</div>')


def poster(r, w, h=None, radius=None, chip=True, chip_size=26, crop_top=None, safe_crop=True):
    """The night's share card scaled to width w. safe_crop drops Instagram's empty top and bottom bands
    (2:3); h crops further."""
    if crop_top is None:
        crop_top = CROP_TOP if safe_crop else 0
    full_h = w * (CROP_H if safe_crop else 1920) / 1080
    h = h or full_h
    radius = radius if radius is not None else max(6, round(w * .045))
    off = -crop_top * w / 1080
    c = rank_badge(r, chip_size) if chip else ""
    return (f'<div style="position:relative;flex:none"><div class="poster" style="width:{w:.1f}px;height:{h:.1f}px;border-radius:{radius}px">'
            f'<img src="{(POSTER_APP if chip else POSTER).format(r)}" style="top:{off:.1f}px"></div>{c}</div>')


def own_profile_row():
    right = f'<div class="icbtn">{ic("pencil",16)}</div>'
    return profile_row("Riley Park", "rileypark", "R", "Tacos, jazz, and one more stop.", right)


def stats_cells():
    return [("24", "Nights"), ("61", "Spots"), ("9.4", "Best night"),
            (f'{ic("flame",17,"var(--accent)",2)}5', "Week streak")]


def listmeta(left):
    return LB.listmeta(left)


def frame(theme, inner):
    return page(theme, f'{status()}{header2()}<div class="scroll2">{inner}</div>{tabbar()}<div class="home"></div>')
