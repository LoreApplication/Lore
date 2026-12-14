"""Round 3: simple and beautiful. Fewer controls, one left edge, 8/16/24/32 spacing.

Type: serif (Gelasio for New York) only for the profile name, night titles and the wordmark; sans (Inter for SF)
for everything else. Sizes: 28 serif, 20 serif/sans, 17, 15, 13. Weights 400/600.
Accent only on the one primary action and on the #1 night.
"""
import sys
sys.path.insert(0, "/home/claude/lorework"); sys.path.insert(0, "/home/claude/cardwork")
import base as LB
from base import ic, status, P

PH = LB.PH
CARD = "file:///home/claude/cards-v2/nights/n{}.png"
SCARD = "file:///home/claude/cards-v2/nights2/s{}.png"
P["dots"] = '<circle cx="5" cy="12" r="1.6" fill="currentColor" stroke="none"/><circle cx="12" cy="12" r="1.6" fill="currentColor" stroke="none"/><circle cx="19" cy="12" r="1.6" fill="currentColor" stroke="none"/>'
P["chevleft"] = '<path d="m15 18-6-6 6-6"/>'

SERIF = "'Gelasio','New York',Georgia,serif"
SANS = "'Inter',-apple-system,'SF Pro Text',Helvetica,sans-serif"
M = 24  # the one left edge

CSS = """
*{box-sizing:border-box;margin:0;padding:0}
html,body{width:393px;height:852px;overflow:hidden}
body{font-family:%(SANS)s;-webkit-font-smoothing:antialiased;background:var(--bg);color:var(--text);font-size:15px;line-height:1.35}
.light{--bg:#FFFFFF;--text:#1A1614;--text2:#7A726B;--line:#EDEBE8;--fill:#F4F3F1;--accent:#C23B56;--onAccent:#FFF8F6;--chrome:rgba(255,255,255,.92);--statusink:#000;--shadow:0 1px 2px rgba(26,22,20,.08),0 12px 32px rgba(26,22,20,.14)}
.dark{--bg:#12100E;--text:#F3EEE6;--text2:#9C938A;--line:#26221F;--fill:#1F1C19;--accent:#F2A8B4;--onAccent:#1A1614;--chrome:rgba(18,16,14,.92);--statusink:#fff;--shadow:0 0 0 1px rgba(255,255,255,.06)}
.abs{position:absolute}
.row{display:flex;align-items:center}
.serif{font-family:%(SERIF)s;font-weight:600;letter-spacing:-.01em}
.t2{color:var(--text2)}
.num{font-variant-numeric:tabular-nums}
.status{position:absolute;left:0;right:0;top:0;height:54px;z-index:50;color:var(--statusink)}
.status .time{position:absolute;left:51px;top:18px;font-size:17px;font-weight:600;letter-spacing:-.01em}
.status .icons{position:absolute;right:28px;top:20px;display:flex;gap:6px;align-items:center}
.home{position:absolute;left:50%%;bottom:8px;width:134px;height:5px;margin-left:-67px;border-radius:3px;background:var(--text);z-index:60}
.bar{position:absolute;left:0;right:0;top:0;height:104px;background:var(--chrome);backdrop-filter:blur(20px);z-index:30}
.bar .word{position:absolute;left:%(M)spx;top:60px;font-family:%(SERIF)s;font-style:italic;font-weight:600;font-size:28px;line-height:1;letter-spacing:-.02em}
.bar .r{position:absolute;right:%(M)spx;top:62px;color:var(--text2)}
.sc{position:absolute;left:0;right:0;top:104px;bottom:0;overflow:hidden}
.tabs{position:absolute;left:0;right:0;bottom:0;height:84px;background:var(--chrome);backdrop-filter:blur(20px);z-index:30}
.tab{position:absolute;top:10px;width:110px;display:flex;flex-direction:column;align-items:center;gap:4px;font-size:11px;font-weight:600;color:var(--text2)}
.tab.on{color:var(--text)}
.plus{position:absolute;left:50%%;top:6px;margin-left:-24px;width:48px;height:48px;border-radius:50%%;background:var(--accent);color:var(--onAccent);display:flex;align-items:center;justify-content:center}
.pad{padding:0 %(M)spx}
.who{display:flex;gap:16px;align-items:center;padding:16px %(M)spx 0}
.av{border-radius:50%%;background-size:cover;background-position:center;flex:none}
.name{font-family:%(SERIF)s;font-weight:600;font-size:28px;line-height:1.1;letter-spacing:-.015em}
.meta{font-size:15px;color:var(--text2);margin-top:4px}
.meta b{font-weight:400;color:var(--text)}
.label{font-size:13px;font-weight:600;color:var(--text2);padding:0 %(M)spx}
.label.acc{color:var(--accent)}
.h{display:flex;align-items:baseline;gap:8px;padding:0 %(M)spx}
.h .t{font-size:20px;font-weight:600;letter-spacing:-.01em}
.h .k{font-size:15px;color:var(--text2)}
.h .sp{flex:1}
.h .menu{font-size:15px;color:var(--text2)}
.card{position:relative;overflow:hidden;border-radius:16px;box-shadow:var(--shadow);background:#12100E}
.card img{position:absolute;left:0;width:100%%;display:block}
.faces{display:flex;gap:16px;padding:16px %(M)spx 0}
.f{width:56px;flex:none;text-align:center}
.f .c{width:56px;height:56px;border-radius:50%%;display:flex;align-items:center;justify-content:center;color:#fff;font-family:%(SANS)s;font-weight:600;font-size:20px}
.f .c.none{background:var(--fill);color:var(--text2)}
.f .n{font-size:13px;font-weight:600;margin-top:8px;white-space:nowrap}
.f .k{font-size:13px;color:var(--text2);white-space:nowrap}
.nr{display:flex;align-items:center;gap:16px;padding:8px %(M)spx}
.nr .rk{width:16px;flex:none;font-size:15px;color:var(--text2);font-variant-numeric:tabular-nums}
.nr .th{width:48px;height:48px;border-radius:10px;background-size:cover;background-position:center;flex:none}
.nr .th.none{background:var(--fill)}
.nr .tt{font-family:%(SERIF)s;font-weight:600;font-size:17px;line-height:1.25;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.nr .m{font-size:13px;color:var(--text2);margin-top:2px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.nr .s{font-size:17px;font-weight:600;font-variant-numeric:tabular-nums}
.btn2{height:32px;padding:0 16px;border-radius:16px;background:var(--fill);font-size:15px;font-weight:600;display:flex;align-items:center}
.primary{height:52px;border-radius:26px;background:var(--accent);color:var(--onAccent);font-size:17px;font-weight:600;display:flex;align-items:center;justify-content:center;gap:8px}
.ph{border-radius:16px;background-size:cover;background-position:center}
.menuc{position:absolute;width:250px;border-radius:14px;overflow:hidden;z-index:80;box-shadow:0 16px 48px rgba(0,0,0,.28);backdrop-filter:blur(24px)}
.light .menuc{background:rgba(250,250,250,.94)}
.dark .menuc{background:rgba(44,40,38,.96)}
.menuc .i{display:flex;align-items:center;padding:12px 16px;font-size:17px;border-top:.5px solid var(--line)}
.menuc .i:first-child{border-top:none}
.menuc .i span{flex:1}
.menuc .i svg{color:var(--text)}
.menuc .gap{height:8px;background:var(--line)}
.menuc .red{color:#D23B3B}
""" % dict(SANS=SANS, SERIF=SERIF, M=M)


def page(theme, body):
    return (f'<!doctype html><html><head><meta charset="utf-8"><style>{CSS}</style></head>'
            f'<body class="{theme}">{body}</body></html>')


def topbar(right=None):
    r = right if right is not None else ic("gear", 22, "currentColor", 1.8)
    return f'<div class="bar"><div class="word">lore.</div><div class="r">{r}</div></div>'


def tabs(sel):
    f = "tab on" if sel == "feed" else "tab"
    p = "tab on" if sel == "profile" else "tab"
    return (f'<div class="tabs"><div class="{f}" style="left:28px">{ic("news",22,"currentColor",1.8)}Feed</div>'
            f'<div class="plus">{ic("plus",24,"currentColor",2.4)}</div>'
            f'<div class="{p}" style="right:28px">{ic("userfill" if sel=="profile" else "user",22,"currentColor",1.8)}Profile</div></div>')


def screen(theme, inner, sel="profile", top=0, bar=True):
    return page(theme, f'{status()}{topbar() if bar else ""}<div class="sc"><div style="position:relative;top:{-top}px">{inner}</div></div>'
                       f'{tabs(sel)}<div class="home"></div>')


def card(url, w=393 - 2 * M, crop_top=150, crop_h=1620, radius=16):
    h = w * crop_h / 1080
    return (f'<div class="card" style="width:{w}px;height:{h:.0f}px;border-radius:{radius}px">'
            f'<img src="{url}" style="top:{-crop_top * w / 1080:.1f}px"></div>')


def av(photo, d=72):
    return f'<div class="av" style="width:{d}px;height:{d}px;background-image:url({PH}/{photo}.jpg)"></div>'


def who(name, handle, photo, meta, right=""):
    return (f'<div class="who">{av(photo)}<div style="flex:1;min-width:0"><div class="name">{name}</div>'
            f'<div class="meta">@{handle}</div><div class="meta" style="margin-top:2px">{meta}</div></div>{right}</div>')


PEOPLE = [("Jess", "#5B4A7A", 3), ("Priya", "#7A5A2E", 2), ("Sam", "#3E6B5C", 2), ("Theo", "#7A3E4E", 2), ("Lee", None, 1)]


def faces(people=PEOPLE):
    out = ""
    for n, bg, k in people:
        c = f'<div class="c" style="background:{bg}">{n[0]}</div>' if bg else f'<div class="c none">{n[0]}</div>'
        out += f'<div class="f">{c}<div class="n">{n}</div><div class="k">{k} {"night" if k == 1 else "nights"}</div></div>'
    return f'<div class="faces">{out}</div>'


def head(t, k="", menu=None):
    m = f'<span class="sp"></span><span class="menu">{menu} ▾</span>' if menu else ""
    kk = f'<span class="k">{k}</span>' if k else ""
    return f'<div class="h"><span class="t">{t}</span>{kk}{m}</div>'


def nrow(rank, title, meta, score, cover):
    th = f'<div class="th" style="background-image:url({PH}/{cover}.jpg)"></div>' if cover else '<div class="th none"></div>'
    return (f'<div class="nr"><div class="rk">{rank}</div>{th}<div style="flex:1;min-width:0"><div class="tt">{title}</div>'
            f'<div class="m">{meta}</div></div><div class="s">{score:.1f}</div></div>')


def gap(px):
    return f'<div style="height:{px}px"></div>'
