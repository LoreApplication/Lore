import sys
sys.path.insert(0, "/home/claude/lorework"); sys.path.insert(0, "/home/claude/cardwork")
from profile2 import *
from render2 import render

THEMES = ("light", "dark")
HERO_W = 220


# ---------------------------------------------------------------- own profile
def own_top_A2(theme, b2=False, xl=False):
    who = own_who(b2, xl)
    badges = "" if b2 else badge_row(xl)
    cst = ("Four-stop night", "map") if b2 else None
    inner = (who + badges + hero(CARD_APP.format(1), "Your #1 night of 8", w=HERO_W, cstamp=cst)
             + people_row(xl=xl) + nights_head() + f'<div class="rows">{own_rows([2, 3, 4], b2)}</div>')
    return frame(theme, inner, xl)


def own_scrolled_A2(theme, b2=False, xl=False, top=None):
    who = own_who(b2, xl)
    badges = "" if b2 else badge_row(xl)
    cst = ("Four-stop night", "map") if b2 else None
    inner = (who + badges + hero(CARD_APP.format(1), "Your #1 night of 8", w=HERO_W, cstamp=cst)
             + people_row(xl=xl) + nights_head() + f'<div class="rows">{own_rows(range(2, 9), b2)}</div>' + places_locked()
             + '<div style="height:40px"></div>')
    return frame(theme, inner, xl, top=top if top is not None else 700)


def wall(app=CARD_APP, ranks=(1, 2, 3, 4, 5, 6), g=6, top3_only=False):
    s = (361 - 2 * g) / 3; big = 2 * s + g; sh = s * 1.5; bh = 2 * sh + g

    def t(r, w, h, d):
        return (f'<div style="position:relative;flex:none">{card_img(app.format(r), w, h, radius=10 if w > 200 else 8)}'
                f'<div class="badge-n" style="width:{d}px;height:{d}px;font-size:{round(d*.5)}px">{r}</div></div>')
    top = (f'<div style="display:flex;gap:{g}px">{t(ranks[0], big, bh, 28)}<div style="display:flex;flex-direction:column;gap:{g}px">'
           f'{t(ranks[1], s, None, 22)}{t(ranks[2], s, None, 22)}</div></div>')
    if top3_only:
        return f'<div class="wall">{top}</div>'
    rest = "".join(t(r, s, None, 22) for r in ranks[3:])
    return f'<div class="wall">{top}<div style="display:flex;flex-wrap:wrap;gap:{g}px;margin-top:{g}px">{rest}</div></div>'


def own_top_C2(theme, xl=False):
    inner = (own_who(False, xl) + badge_row(xl) + nights_head("Your nights", "8") + wall(top3_only=True)
             + people_row(xl=xl))
    return frame(theme, inner, xl)


def own_scrolled_C2(theme):
    s = (361 - 12) / 3
    rest = "".join(f'<div style="position:relative;flex:none">{card_img(CARD_APP.format(r), s, None, radius=8)}'
                   f'<div class="badge-n" style="width:22px;height:22px;font-size:11px">{r}</div></div>' for r in (4, 5, 6, 7, 8))
    inner = (own_who() + badge_row() + nights_head("Your nights", "8") + wall(top3_only=True)
             + people_row() + f'<div class="sech"><span class="t">More nights</span><span class="k">5</span></div>'
             + f'<div class="wall" style="display:flex;flex-wrap:wrap;gap:6px">{rest}</div>' + places_locked() + '<div style="height:40px"></div>')
    return frame(theme, inner, top=470)


# ---------------------------------------------------------------- badge sheet
def badge_sheet(theme):
    def cell(n, i, where, off=False):
        return (f'<div style="width:108px;display:flex;flex-direction:column;align-items:center;text-align:center">{stamp(i, 58, off)}'
                f'<div style="font-size:13px;font-weight:600;margin-top:7px;line-height:1.2;{"color:var(--text2)" if off else ""}">{n}</div>'
                f'<div class="cap t2" style="margin-top:2px;line-height:1.25">{where}</div></div>')
    earned = "".join(cell(n, i, w) for n, i, w, _ in BADGES)
    locked = "".join(cell(n, i, w, True) for n, i, w in LOCKED)
    body = f'''<div class="dim" style="opacity:.4"></div>
<div class="abs" style="left:10px;right:10px;top:50px;height:30px;border-radius:12px 12px 0 0;background:{'#2a2624' if theme=='dark' else '#BDBDC2'}"></div>
{status('#fff')}<div class="sheet"><div class="nav"><div class="abs" style="left:50%;top:6px;width:36px;height:5px;margin-left:-18px;border-radius:3px;background:var(--border)"></div>
<div class="abs body sb acc" style="right:16px;top:14px">Done</div></div>
<div class="pad" style="padding-top:4px"><div class="display" style="font-size:30px">Badges</div><div class="cap t2" style="margin-top:4px;font-size:13px">6 earned. Each one comes from a night you logged.</div></div>
<div style="display:flex;flex-wrap:wrap;gap:18px 8px;padding:20px 12px 0;justify-content:space-between">{earned}</div>
<div class="over pad" style="margin-top:26px">Still to earn</div>
<div style="display:flex;flex-wrap:wrap;gap:18px 8px;padding:14px 12px 0">{locked}</div></div><div class="home"></div>'''
    return page(theme, body)


# ---------------------------------------------------------------- long-press: hide from my people
def hide_frame(theme):
    base_inner = (own_who() + badge_row() + hero(CARD_APP.format(1), "Your #1 night of 8", w=HERO_W)
                  + people_row(lift="Theo") + nights_head() + f'<div class="rows">{own_rows(range(2, 6))}</div>')
    menu_bg = "rgba(250,250,250,.94)" if theme == "light" else "rgba(44,40,38,.95)"
    ink = "#1A1614" if theme == "light" else "#F3EEE6"
    sep = "rgba(0,0,0,.12)" if theme == "light" else "rgba(255,255,255,.12)"
    lifted = (f'<div id="lift" class="abs" style="z-index:70;display:flex;flex-direction:column;align-items:center;width:72px;transform:scale(1.12)">'
              f'<div style="border-radius:50%;box-shadow:0 10px 30px rgba(0,0,0,.35)">{face("Theo", "#7A3E4E", 58)}</div>'
              f'<div style="font-size:13px;font-weight:600;margin-top:6px;color:#fff;text-shadow:0 1px 4px rgba(0,0,0,.5)">Theo</div></div>')
    menu = f'''<div id="menu" class="abs" style="width:250px;border-radius:14px;background:{menu_bg};backdrop-filter:blur(20px);z-index:70;
 box-shadow:0 12px 40px rgba(0,0,0,.3);overflow:hidden;color:{ink}">
 <div class="row" style="padding:13px 16px;border-bottom:1px solid {sep};font-size:16px">Nights with Theo<span style="flex:1"></span>{ic("moon",17,ink,2)}</div>
 <div class="row" style="padding:13px 16px;font-size:16px">Hide from my people<span style="flex:1"></span>{ic("lock",17,ink,2)}</div>
 <div style="padding:9px 16px 12px;border-top:6px solid {sep};font-size:12px;line-height:1.35;color:{'#6F675F' if theme=='light' else '#A69C92'}">Theo won't be told. Undo it in Settings → Privacy.</div></div>'''
    js = """<script>document.fonts.ready.then(()=>{const t=[...document.querySelectorAll('.ppl .p')][3].getBoundingClientRect();
const l=document.getElementById('lift');l.style.left=t.left+'px';l.style.top=t.top+'px';
const m=document.getElementById('menu');m.style.left=Math.min(t.left-60,393-266)+'px';m.style.top=(t.top+112)+'px';});</script>"""
    body = (f'{status()}{app_header()}<div class="sc"><div style="position:relative;top:-{HIDE_SCROLL}px">{base_inner}</div></div>{tabbar()}'
            f'<div class="abs" style="inset:0;background:rgba(0,0,0,.28);backdrop-filter:blur(7px);z-index:60"></div>{lifted}{menu}<div class="home"></div>{js}')
    return page(theme, body)


HIDE_SCROLL = 330


# ---------------------------------------------------------------- friend profile
def you_and(friend="Sam", n=3, nights=(3, 2, 5)):
    rows = ""
    for r in nights:
        x = SAM_N[r]
        rows += night_row(r, x["title"], f'You ranked it <b>{x["you"][0]}</b> · {x["date"]}', x["score"], x["cover"],
                          rank_label=f"#{r}")
    return f'''<div class="pad" style="margin-top:22px"><div style="background:var(--wash);border-radius:18px;padding:14px 14px 4px">
<div class="row" style="gap:12px"><div class="row" style="flex:none">{photo_av("wine", 34, False)}<div style="margin-left:-10px;border:2px solid var(--wash);border-radius:50%">{face(friend, "#3E6B5C", 34)}</div></div>
<div style="flex:1"><div class="title" style="font-size:19px">You &amp; {friend}</div><div class="cap" style="font-size:13px;color:var(--text)">{n} nights together</div></div></div>
<div style="margin-top:6px">{rows.replace('border-bottom:1px solid var(--border)', '')}</div></div></div>'''


def friend_frame(theme, scrolled=False):
    right = '<div class="pill" style="background:var(--border);color:var(--text)">Following</div>'
    who = who_block("Sam Okafor", "samokafor", "karaoke", ['<span>31 nights</span>', '<span>5 badges</span>'], right)
    rows = "".join(night_row(r, SAM_N[r]["title"], (f'with <b>{SAM_N[r]["who"]}</b> · ' if SAM_N[r]["who"] else "") + SAM_N[r]["date"],
                             SAM_N[r]["score"], SAM_N[r]["cover"]) for r in range(2, 7))
    inner = (who + hero(SCARD_APP.format(1), "Sam's #1 night of 31", w=HERO_W, share=False) + you_and()
             + nights_head("Sam's nights", "31") + f'<div class="rows">{rows}</div><div style="height:30px"></div>')
    top = 520 if scrolled else 0
    body = (f'{LB.sheet_open(theme)}<div style="position:absolute;left:0;right:0;top:46px;bottom:0;overflow:hidden">'
            f'<div style="position:relative;top:-{top}px">{inner}</div></div></div><div class="home"></div>')
    return page(theme, body)


# ---------------------------------------------------------------- full-screen viewers
def avatar_viewer():
    body = f'''<div class="abs" style="inset:0;background:#000"></div>{status('#fff')}
<div class="abs" style="left:16px;top:58px;width:36px;height:36px;border-radius:50%;background:rgba(255,255,255,.14);display:flex;align-items:center;justify-content:center;color:#fff;font-size:18px">✕</div>
<div class="abs" style="left:0;top:210px;width:393px;height:393px;background:url({PH}/wine.jpg) center/cover"></div>
<div class="abs" style="left:0;right:0;top:622px;text-align:center;color:#fff"><div class="title">Riley Park</div><div class="cap" style="opacity:.7;margin-top:2px">@rileypark</div></div>
<div class="abs" style="left:16px;right:16px;bottom:44px;display:flex;gap:10px">
<div style="flex:1;height:50px;border-radius:25px;background:#fff;color:#1A1614;display:flex;align-items:center;justify-content:center;gap:7px;font-size:16px;font-weight:600">{ic("image",18,"#1A1614",2)}Change photo</div>
<div style="flex:1;height:50px;border-radius:25px;background:rgba(255,255,255,.14);color:#fff;display:flex;align-items:center;justify-content:center;gap:7px;font-size:16px;font-weight:600">{ic("pencil",16,"#fff",2)}Edit profile</div></div>
<div class="home" style="background:#fff"></div>'''
    return page("dark", body)


def cover_pager(idx, photo, is_cover):
    dots = "".join(f'<span style="width:7px;height:7px;border-radius:50%;background:{"#fff" if k == idx else "rgba(255,255,255,.35)"}"></span>' for k in range(4))
    if is_cover:
        btn = (f'<div style="height:50px;padding:0 24px;border-radius:25px;background:{ROSE};color:#FFF8F6;display:flex;align-items:center;gap:8px;font-size:16px;font-weight:600">'
               f'Cover {ic("star",17,"#FFF8F6",0)}</div>')
    else:
        btn = ('<div style="height:50px;padding:0 24px;border-radius:25px;background:#fff;color:#1A1614;display:flex;align-items:center;gap:8px;font-size:16px;font-weight:600">'
               '<svg width="17" height="17" viewBox="0 0 24 24" fill="none" stroke="#1A1614" stroke-width="2.2" stroke-linejoin="round"><path d="M12 2l3.09 6.26L22 9.27l-5 4.87 1.18 6.88L12 17.77l-6.18 3.25L7 14.14 2 9.27l6.91-1.01L12 2z"/></svg>Set as cover</div>')
    stop = {"tacos": "Los Tacos No. 1 · 7:40 PM", "highline": "High Line · 9:15 PM", "dante": "Dante · 10:30 PM"}[photo]
    body = f'''<div class="abs" style="inset:0;background:#000"></div>{status('#fff')}
<div class="abs" style="left:16px;top:58px;width:36px;height:36px;border-radius:50%;background:rgba(255,255,255,.14);display:flex;align-items:center;justify-content:center;color:#fff;font-size:18px">✕</div>
<div class="abs" style="left:0;right:0;top:60px;text-align:center;color:#fff"><div style="font-size:15px;font-weight:600">{idx+1} of 4</div><div class="cap" style="opacity:.7">Tacos and a long walk</div></div>
<div class="abs" style="left:0;top:130px;width:393px;height:480px;background:url({PH}/{photo}.jpg) center/cover"></div>
<div class="abs" style="left:0;right:0;top:626px;display:flex;justify-content:center;gap:7px">{dots}</div>
<div class="abs" style="left:20px;right:20px;top:652px;color:#fff;font-size:13px;opacity:.75;text-align:center">{stop}</div>
<div class="abs" style="left:0;right:0;bottom:84px;display:flex;justify-content:center">{btn}</div>
<div class="abs" style="left:30px;right:30px;bottom:40px;color:rgba(255,255,255,.6);font-size:12px;text-align:center">The cover is the big photo on your share card and in your list.</div>
<div class="home" style="background:#fff"></div>'''
    return page("dark", body)


def all_jobs():
    J = []
    for t in THEMES:
        J += [(f"own-A2-B1-{t}", own_top_A2(t)), (f"own-A2-B2-{t}", own_top_A2(t, b2=True)),
              (f"own-C2-B1-{t}", own_top_C2(t)),
              (f"own-A2-B1-scrolled-{t}", own_scrolled_A2(t)), (f"own-A2-B2-scrolled-{t}", own_scrolled_A2(t, b2=True)),
              (f"own-C2-scrolled-{t}", own_scrolled_C2(t)),
              (f"badges-sheet-{t}", badge_sheet(t)), (f"hide-person-{t}", hide_frame(t)),
              (f"friend-{t}", friend_frame(t)), (f"friend-scrolled-{t}", friend_frame(t, True)),
              (f"own-A2-B1-XL-{t}", own_top_A2(t, xl=True)), (f"own-A2-B1-XL-people-{t}", own_scrolled_A2(t, xl=True, top=470))]
    J += [("avatar-viewer", avatar_viewer()), ("cover-set", cover_pager(1, "highline", False)),
          ("cover-is-cover", cover_pager(0, "tacos", True))]
    return J


if __name__ == "__main__":
    out = sys.argv[1]
    only = sys.argv[2:]
    jobs = [j for j in all_jobs() if not only or any(j[0].startswith(o) for o in only)]
    render(jobs, out, w=393, h=852, scale=3)
