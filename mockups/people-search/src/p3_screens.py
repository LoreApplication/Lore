import sys
sys.path.insert(0, "/home/claude/lorework"); sys.path.insert(0, "/home/claude/cardwork")
from p3base import *
import base as LB
from render2 import render

N = LB.NIGHTS
COVER = {1: "tacos", 2: "candles", 3: "jazz", 4: "wine", 5: "karaoke", 6: None, 7: "neon", 8: "highline"}


def own_meta(n):
    d = n["date"].split(", ")[1]
    return f'{n["who"]} · {d}' if n.get("who") else d


def own_rows(ranks):
    return "".join(nrow(r, N[r]["title"], own_meta(N[r]), N[r]["score"], COVER[r]) for r in ranks)


# ---------------------------------------------------------------- own profile
def own_body():
    return (who("Riley Park", "rileypark", "wine", "8 nights · 9 people · <b>6 badges</b>")
            + gap(32) + '<div class="label acc">Your #1 night</div>' + gap(8)
            + f'<div class="pad">{card(CARD.format(1))}</div>'
            + gap(32) + head("Your people", "9") + faces()
            + gap(32) + head("Your nights", "8", "Best first") + gap(8) + own_rows(range(2, 9)) + gap(32))


def own(theme, top=0):
    return screen(theme, own_body(), "profile", top)


# ---------------------------------------------------------------- friend profile (sheet)
SAM = {1: ("Ade's 30th on the roof", "Ade, Kemi +4 · Nov 14", 9.6, "rooftop"),
       2: ("Karaoke for Kemi", "You, Kemi · Dec 5", 9.2, "karaoke"),
       3: ("Rooftop till sunrise", "You · Dec 6", 8.8, "highline"),
       4: ("The night Dev learned the tango", "Kemi · Oct 22", 8.0, "pisellino"),
       5: ("Oysters, then a secret disco", "You, Jess · Sep 25", 7.6, "neon"),
       6: ("Jazz at midnight, pizza at 3", "Ade · Aug 9", 7.1, "jazz")}
SHARED = [(3, "You ranked it #1"), (2, "You ranked it #4"), (5, "You ranked it #5")]


def friend(theme, top=0):
    grab = '<div class="abs" style="left:50%;top:8px;width:36px;height:5px;margin-left:-18px;border-radius:3px;background:var(--line)"></div>'
    nav = (f'<div class="abs row" style="left:{M}px;right:{M}px;top:22px;z-index:5"><span class="t2">{ic("dots",24,"currentColor",2)}</span>'
           f'<span style="flex:1"></span><span style="font-size:17px;font-weight:600">Done</span></div>')
    shared = "".join(nrow("", SAM[r][0], f'{m} · {SAM[r][1].split(" · ")[1]}', SAM[r][2], SAM[r][3])
                     for r, m in SHARED)
    rows = "".join(nrow(r, *SAM[r]) for r in range(2, 7))
    body = (who("Sam Okafor", "samokafor", "karaoke", '31 nights · <b>5 badges</b></div><div style="display:flex;margin-top:8px"><div class="btn2">Following</div>')
            + gap(32) + '<div class="label acc">Sam\'s #1 night</div>' + gap(8)
            + f'<div class="pad">{card(SCARD.format(1))}</div>'
            + gap(32) + head("You &amp; Sam", "3 nights together") + gap(8) + shared
            + gap(32) + head("Sam's nights", "31", "Best first") + gap(8) + rows + gap(32))
    dim = "#BDBDC2" if theme == "light" else "#2a2624"
    return page(theme, f'''<div class="abs" style="inset:0;background:#000"></div>
<div class="abs" style="left:10px;right:10px;top:50px;height:30px;border-radius:12px 12px 0 0;background:{dim}"></div>
{status().replace('class="status"', 'class="status" style="color:#fff"')}
<div class="abs" style="left:0;right:0;top:62px;bottom:0;background:var(--bg);border-radius:12px 12px 0 0;overflow:hidden">{grab}{nav}
<div class="abs" style="left:0;right:0;top:56px;bottom:0;overflow:hidden"><div style="position:relative;top:{-top}px">{body}</div></div></div>
<div class="home"></div>''')


# ---------------------------------------------------------------- feed
FEED = [("Sam", "#3E6B5C", "with Kemi", "9h", "Karaoke for Kemi", 9.2, "karaoke", "Noodle Bar → Song Room", 2, 0),
        ("Nia", "#7A5A2E", "", "16h", "Wrong bar, best night", 8.9, "neon", "Attaboy → Ray's", 3, 1),
        ("Jess", "#5B4A7A", "with Lena", "23h", "Oysters, then a secret disco", 5.8, "highline", "Grand Banks → Le Bain", 4, 0)]


def feed_card(a, bg, w, t, title, score, photo, route, likes, comments):
    wl = f' <span class="t2">{w}</span>' if w else ""
    return f'''<div class="pad">
<div class="row" style="gap:8px"><div class="row" style="width:28px;height:28px;border-radius:50%;background:{bg};color:#fff;font-size:13px;font-weight:600;justify-content:center">{a[0]}</div>
<div style="flex:1;font-size:15px;font-weight:600">{a}{wl.replace('<span class="t2">', '<span class="t2" style="font-weight:400">')}</div><span class="t2" style="font-size:13px">{t}</span></div>
<div class="ph" style="height:232px;margin-top:16px;background-image:url({PH}/{photo}.jpg)"></div>
<div class="row" style="margin-top:16px;align-items:baseline"><div class="serif" style="flex:1;font-size:20px">{title}</div><div style="font-size:20px;font-weight:600" class="num">{score:.1f}</div></div>
<div class="t2" style="font-size:13px;margin-top:4px">{route}</div>
<div class="row t2" style="margin-top:16px;gap:24px;font-size:15px"><span class="row" style="gap:6px">{ic("heart",20,"currentColor",1.8)}{likes}</span>
<span class="row" style="gap:6px">{ic("comment",20,"currentColor",1.8)}{comments}</span><span style="flex:1"></span>{ic("dots",22,"currentColor",2)}</div></div>'''


def feed(theme, menu=False):
    inner = gap(16) + (gap(40)).join(feed_card(*f) for f in FEED)
    html = screen(theme, inner, "feed")
    if menu:
        html = html.replace('<div class="home"></div>', menu_overlay(theme, [("Try this night", "bookmark"), ("Share", "share"), None, ("Report", None)],
                                                                     left=118, top=372) + '<div class="home"></div>')
    return html


def menu_overlay(theme, items, left, top):
    rows = ""
    for it in items:
        if it is None:
            rows += '<div class="gap"></div>'
            continue
        t, i = it
        red = ' class="red"' if t in ("Report", "Leave this night") else ""
        rows += f'<div class="i"><span{red}>{t}</span>{ic(i,19,"currentColor",1.8) if i else ""}</div>'
    return (f'<div class="abs" style="inset:0;background:rgba(0,0,0,{.18 if theme=="light" else .4});backdrop-filter:blur(3px);z-index:70"></div>'
            f'<div class="menuc" style="left:{left}px;top:{top}px">{rows}</div>')


# ---------------------------------------------------------------- night page
STOPS = [("Lucien", "7:30 PM · Dinner"), ("Dante", "10 PM · Drinks"), ("Insa", "11:45 PM · Club · the highlight"), ("Joe's Pizza", "2:30 AM · Dinner")]
PPL = [("You", "#C23B56"), ("Sam", "#3E6B5C"), ("Ben", "#2E5A7A"), ("Maya", "#6B4A2E")]


def night(theme, menu=False, top=0):
    stack = "".join(f'<div style="width:32px;height:32px;border-radius:50%;background:{c};border:2px solid var(--bg);margin-left:{0 if i==0 else -10}px;'
                    f'color:#fff;font-size:13px;font-weight:600;display:flex;align-items:center;justify-content:center">{n[0]}</div>' for i, (n, c) in enumerate(PPL))
    stops = "".join(f'<div style="padding:8px {M}px"><div style="font-size:17px;font-weight:600">{n}</div><div class="t2" style="font-size:13px;margin-top:2px">{m}</div></div>'
                    for n, m in STOPS)
    photos = "".join(f'<div class="ph" style="width:{(393-2*M-16)//3}px;height:{(393-2*M-16)//3}px;border-radius:10px;background-image:url({PH}/{p}.jpg)"></div>'
                     for p in ("neon", "candles", "lucien", "dante", "pisellino", "wine"))
    body = (f'<div class="pad"><div class="ph" style="height:280px;background-image:url({PH}/karaoke.jpg)"></div></div>' + gap(24)
            + f'<div class="pad"><div class="name">Last call at Smalls</div><div class="meta">Sat, Oct 31 · 4 stops · '
              f'<span style="color:var(--accent);font-weight:600">your #1 of 24</span></div></div>'
            + gap(24) + f'<div class="pad row" style="gap:16px"><div class="row">{stack}</div><div><div style="font-size:15px;font-weight:600">You, Sam, Ben and Maya</div>'
              f'<div class="t2" style="font-size:13px">Top 3 for all four of you</div></div></div>'
            + gap(32) + head("The route") + gap(8) + stops
            + gap(32) + head("Photos", "14") + gap(16) + f'<div class="pad" style="display:flex;flex-wrap:wrap;gap:8px">{photos}</div>' + gap(120))
    nav = (f'<div class="bar" style="height:100px"><div class="abs row" style="left:16px;top:60px;color:var(--text)">{ic("chevleft",28,"currentColor",2)}</div>'
           f'<div class="abs" style="right:{M}px;top:62px;color:var(--text)">{ic("dots",24,"currentColor",2)}</div></div>')
    share = (f'<div class="abs" style="left:0;right:0;bottom:0;height:108px;background:linear-gradient(180deg,transparent,var(--bg) 30%);z-index:30;padding:24px {M}px 0">'
             f'<div class="primary">{ic("share",19,"currentColor",2)}Share</div></div>')
    html = page(theme, f'{status()}{nav}<div class="abs" style="left:0;right:0;top:100px;bottom:0;overflow:hidden"><div style="position:relative;top:{-top}px">{body}</div></div>{share}<div class="home"></div>')
    if menu:
        html = html.replace('<div class="home"></div>', menu_overlay(theme, [("Add a stop", "plus"), ("Add photos", "image"), ("Set cover", "star"),
                                                                            ("Re-rank", "rank"), ("Edit details", "pencil"), None, ("Leave this night", None)],
                                                                     left=393 - M - 250, top=96) + '<div class="home"></div>')
    return html


def jobs():
    J = []
    for t in ("light", "dark"):
        J += [(f"own-{t}", own(t)), (f"own-scrolled-{t}", own(t, 560)), (f"friend-{t}", friend(t)), (f"friend-scrolled-{t}", friend(t, 600)),
              (f"feed-{t}", feed(t)), (f"night-{t}", night(t)), (f"night-scrolled-{t}", night(t, top=420))]
    J += [("feed-menu-light", feed("light", True)), ("night-menu-light", night("light", True)), ("night-menu-dark", night("dark", True))]
    return J


if __name__ == "__main__":
    out = sys.argv[1]
    only = sys.argv[2:]
    render([j for j in jobs() if not only or any(j[0].startswith(o) for o in only)], out, w=393, h=852, scale=3)
