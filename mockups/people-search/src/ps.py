"""People search + Fire tab mockups (Lore). Built on the round 3 generator (p3base: #214 look).

One left edge (24), serif only for names and headlines, at most one accent action per screen.
Run: python3 ps.py OUTDIR [prefix ...]
"""
import sys, os
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from p3base import *          # noqa: F401,F403  (page, status, ic, gap, head, nrow, M, SERIF, PH, ...)
import p3base as B
sys.path.insert(0, HERE)
import p3_screens as R3
from render2 import render

P["flamefill"] = B.P["flame"]
P["x"] = '<path d="M18 6 6 18"/><path d="m6 6 12 12"/>'
P["clockr"] = '<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>'
P["contact"] = '<rect x="3" y="4" width="18" height="16" rx="2"/><circle cx="12" cy="10" r="3"/><path d="M7 17c1-2 3-3 5-3s4 1 5 3"/>'
P["send2"] = '<path d="m22 2-7 20-4-9-9-4Z"/><path d="M22 2 11 13"/>'
P["arrowup"] = '<path d="m5 12 7-7 7 7"/><path d="M12 19V5"/>'
P["mappin"] = '<path d="M20 10c0 6-8 12-8 12s-8-6-8-12a8 8 0 0 1 16 0Z"/><circle cx="12" cy="10" r="3"/>'

EXTRA = """
.field{white-space:nowrap;position:absolute;left:%(M)spx;right:96px;top:58px;height:40px;border-radius:12px;background:var(--fill);display:flex;align-items:center;gap:8px;padding:0 12px;font-size:17px;color:var(--text2)}
.field .q{color:var(--text)}
.field .caret{display:inline-block;width:2px;height:20px;background:var(--accent);margin-left:1px;vertical-align:-4px}
.cancel{position:absolute;right:%(M)spx;top:68px;font-size:17px;color:var(--text)}
.sbody{position:absolute;left:0;right:0;top:110px;bottom:0;overflow:hidden}
.pr{display:flex;align-items:center;gap:16px;padding:8px %(M)spx;position:relative}
.pr .nm{font-family:%(SERIF)s;font-weight:600;font-size:17px;line-height:1.25;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.pr .sub{font-size:13px;color:var(--text2);margin-top:2px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.pr .sub b{font-weight:600;color:var(--text)}
.ini{border-radius:50%%;display:flex;align-items:center;justify-content:center;color:#fff;font-weight:600;flex:none;background-size:cover;background-position:center}
.pill{height:30px;padding:0 14px;border-radius:15px;background:var(--fill);font-size:15px;font-weight:600;display:flex;align-items:center;flex:none}
.pill.t2{color:var(--text2);background:transparent;padding:0}
.pill.acc{background:var(--accent);color:var(--onAccent)}
.qrow{display:flex;align-items:center;gap:16px;padding:12px %(M)spx;font-size:17px}
.qrow .g{width:44px;height:44px;border-radius:50%%;background:var(--fill);display:flex;align-items:center;justify-content:center;color:var(--text2);flex:none}
.qrow .tx{flex:1}
.qrow .tx .s{font-size:13px;color:var(--text2);margin-top:2px}
.lbl{font-size:13px;font-weight:600;color:var(--text2);padding:0 %(M)spx}
.hl{color:var(--text);font-weight:600}
.door{position:absolute;border:2px dashed var(--accent);border-radius:14px;z-index:40;pointer-events:none}
.tip{position:absolute;z-index:41;font-size:12px;font-weight:600;padding:5px 10px;border-radius:12px;white-space:nowrap;box-shadow:0 4px 14px rgba(0,0,0,.18)}
.light .tip{background:#1A1614;color:#fff}
.dark .tip{background:#F3EEE6;color:#1A1614}
.src{position:absolute;z-index:41;font-size:11.5px;font-weight:600;padding:4px 9px;border-radius:10px;white-space:nowrap;background:#2E5A7A;color:#fff;box-shadow:0 3px 10px rgba(0,0,0,.2)}
.src.ben{background:#B7791F}
.pcard{position:relative;flex:none;border-radius:16px;overflow:hidden;background-size:cover;background-position:center}
.pcard .scr{position:absolute;inset:0;background:linear-gradient(180deg,rgba(12,7,6,0) 40%%,rgba(12,7,6,.82) 100%%)}
.pcard .tx{position:absolute;left:12px;right:12px;bottom:12px;color:#fff}
.pcard .tx .n{font-family:%(SERIF)s;font-weight:600;font-size:17px;line-height:1.15}
.pcard .tx .a{font-size:12px;opacity:.85;margin-top:2px}
.strip{display:flex;gap:12px;padding:0 %(M)spx;overflow:hidden}
.drawn{background:linear-gradient(165deg,#EFE8F7,#DDD1EF);color:#3B2A63}
.dark .drawn{background:linear-gradient(165deg,#30264A,#1F1931);color:#DCCFF4}
.drawn .tx{color:inherit}
.drawn .fr{position:absolute;inset:6px;border:1px solid currentColor;opacity:.25;border-radius:11px}
.trend{padding:8px %(M)spx}
.trend .t{font-size:17px;font-weight:600;line-height:1.3}
.trend .s{font-size:13px;color:var(--text2);margin-top:2px}
.idea{margin:0 %(M)spx;border-radius:16px;background:var(--fill);overflow:hidden}
.idea .in{padding:16px}
.ttl{font-family:%(SERIF)s;font-weight:600;font-size:28px;line-height:1.1;letter-spacing:-.015em}
.seg{display:flex;gap:8px;padding:0 %(M)spx}
.seg span{height:32px;padding:0 14px;border-radius:16px;background:var(--fill);font-size:15px;font-weight:600;display:flex;align-items:center}
.seg span.on{background:var(--text);color:var(--bg)}
.box{margin:0 %(M)spx;border-radius:16px;border:1px solid var(--line);padding:16px}
.slot{margin:0 %(M)spx;border-radius:16px;border:2px dashed #B7791F;padding:16px;color:#B7791F;font-size:13px;font-weight:600}
.badge{display:inline-flex;align-items:center;gap:4px;font-size:12px;font-weight:700;padding:3px 8px;border-radius:10px;background:var(--accent);color:var(--onAccent)}
.sheetgrab{position:absolute;left:50%%;top:8px;width:36px;height:5px;margin-left:-18px;border-radius:3px;background:var(--line)}
""" % dict(M=M, SERIF=SERIF)

_page = B.page


def page(theme, body):
    return _page(theme, f"<style>{EXTRA}</style>" + body)


# ----------------------------------------------------------------- people
# key: (display name, handle, colour or None, photo or None)
PPL = {
    "sam": ("Sam Okafor", "samokafor", "#3E6B5C", "karaoke"),
    "jess": ("Jess Rivera", "jessr", "#5B4A7A", None),
    "priya": ("Nia Brooks", "niabrooks", "#7A5A2E", None),
    "theo": ("Theo Marsh", "theom", "#7A3E4E", None),
    "kemi": ("Kemi Adeyemi", "kemi", "#2E5A7A", None),
    "ben": ("Ben Wilson", "benw", "#2E5A7A", None),
    "maya": ("Maya Chen", "mayachen", "#6B4A2E", None),
    "samira": ("Samira Haddad", "samira.h", "#8A4F6B", None),
    "samlee": ("Sam Lee", "samlee", "#4F6B8A", None),
    "jeremy": ("Jérémy Okafor", "jbot", "#6B6B2E", None),
    "dev": ("Dev Patel", "devp", "#5A7A3E", None),
    "lena": ("Lena Park", "lenap", "#7A5A6B", None),
    "jordan": ("Jordan Reyes-Castillo", "jordan_r", "#C23B56", None),
    "ade": ("Ade Bello", "adeb", "#8A5A2E", None),
    "you": ("Riley Park", "rileypark", None, "wine"),
}


def face(k, d=44):
    n, h, c, ph = PPL[k]
    if ph:
        return f'<div class="ini" style="width:{d}px;height:{d}px;background-image:url({PH}/{ph}.jpg)"></div>'
    return f'<div class="ini" style="width:{d}px;height:{d}px;background:{c};font-size:{int(d*.42)}px">{n[0]}</div>'


def prow(k, sub, right="", name=None, hl=None):
    n = name or PPL[k][0]
    if hl:
        n = n.replace(hl, f'<u style="text-decoration:none;color:var(--accent)">{hl}</u>')
    return (f'<div class="pr">{face(k)}<div style="flex:1;min-width:0"><div class="nm">{n}</div>'
            f'<div class="sub">{sub}</div></div>{right}</div>')


def pill(t, cls=""):
    return f'<div class="pill {cls}">{t}</div>'


def qrow(icon, title, sub=None, right=None, acc=False):
    s = f'<div class="s">{sub}</div>' if sub else ""
    r = right if right is not None else f'<span class="t2">{ic("chevright",18,"currentColor",2)}</span>'
    g = f'<div class="g" style="{"background:var(--accent);color:var(--onAccent)" if acc else ""}">{ic(icon,20,"currentColor",1.8)}</div>'
    return f'<div class="qrow">{g}<div class="tx">{title}{s}</div>{r}</div>'


def thumbrow(title, meta, score, cover, rank=""):
    return nrow(rank, title, meta, score, cover) if rank != "" else nrow("", title, meta, score, cover).replace('<div class="rk"></div>', "")


def search_shell(theme, q, body, typing=True):
    if q:
        f = f'{ic("search",17,"currentColor",2)}<span class="q">{q}</span><span class="caret"></span>'
        f += f'<span style="flex:1"></span><span class="t2">{ic("x",15,"currentColor",2.4)}</span>'
    else:
        f = f'{ic("search",17,"currentColor",2)}<span>People, nights, places</span>'.replace("<span>Search", '<span class="caret" style="margin-right:-6px"></span><span>Search') if typing else \
            f'{ic("search",17,"currentColor",2)}<span>People, nights, places</span>'
    return page(theme, f'{status()}<div class="field">{f}</div><div class="cancel">Cancel</div>'
                       f'<div class="sbody">{body}</div><div class="home"></div>')


# ================================================================= SEARCH (final, round 3)
PYMK = [("samira", "4 mutual friends"), ("dev", "Out with Sam and Jess 2×"), ("lena", "Tagged you on <b>Oysters, then a secret disco</b>"),
        ("ade", "1 mutual friend")]


def s_empty(theme):
    rec = (prow("sam", "@samokafor")
           + f'<div class="qrow" style="padding:8px {M}px"><div class="g">{ic("search",18,"currentColor",2)}</div><div class="tx">rooftop</div></div>'
           + f'<div class="qrow" style="padding:8px {M}px"><div class="g" style="border-radius:10px;background:url({PH}/pisellino.jpg) center/cover"></div><div class="tx">Bar Pisellino<div class="s">Place · West Village</div></div></div>')
    pymk = "".join(prow(k, s, pill("Follow")) for k, s in PYMK)
    body = (gap(8) + '<div class="row" style="padding:0 24px"><span class="lbl" style="padding:0;flex:1">Recent</span><span class="t2" style="font-size:13px">Clear</span></div>' + gap(4) + rec
            + gap(24) + '<div class="lbl">People you may know</div>' + gap(4) + pymk
            + gap(16) + qrow("contact", "Friends from your contacts", "Matched privately, never posted"))
    return search_shell(theme, "", body)


def s_results(theme):
    ppl = (prow("sam", "@samokafor · Following", hl="Sam")
           + prow("samira", "@samira.h · 4 mutual friends", pill("Follow"), hl="Sam")
           + prow("samlee", "@samlee · Out with Jess 2×", pill("Follow"), hl="Sam"))
    nights = (R3.nrow("", "Rooftop till sunrise", "with <span class='hl'>Sam</span> · Dec 6", 8.8, "highline")
              + R3.nrow("", "Karaoke for Kemi", "with <span class='hl'>Sam</span>, Kemi · Dec 5", 9.2, "karaoke")).replace('<div class="rk"></div>', "")
    places = (f'<div class="qrow" style="padding:8px {M}px"><div class="g" style="border-radius:10px;background:url({PH}/lucien.jpg) center/cover"></div>'
              f'<div class="tx"><span class="serif">Sampan</span><div class="s">Dinner · East Village · you went Oct 3</div></div></div>')
    body = (gap(8) + '<div class="lbl">People</div>' + gap(4) + ppl
            + f'<div style="padding:4px {M}px 0 84px;font-size:15px;color:var(--text2)">See all 6 people</div>'
            + gap(24) + '<div class="lbl">Your nights</div>' + gap(4) + nights
            + gap(24) + '<div class="lbl">Places</div>' + gap(4) + places)
    return search_shell(theme, "sam", body)


def s_realname(theme):
    ppl = (prow("jeremy", "@jbot · 2 mutual friends", pill("Follow"), hl="Okafor")
           + prow("sam", "@samokafor · Following", hl="Okafor"))
    note = (f'<div class="tip" style="left:{M}px;top:250px;white-space:normal;width:300px;line-height:1.4">'
            f'Mockup note: real names match too. Jérémy\'s handle is @jbot, so '
            f'today\'s username-only search can\'t find him.</div>')
    body = gap(8) + '<div class="lbl">People</div>' + gap(4) + ppl + gap(24) + '<div class="lbl">Your nights</div>' + \
        f'<div style="padding:8px {M}px;font-size:15px;color:var(--text2)">No nights match</div>' + note
    return search_shell(theme, "okafor", body)


def s_none(theme):
    body = (gap(48) + f'<div style="padding:0 {M}px"><div class="serif" style="font-size:22px">No one called “Maddie” on Lore yet</div>'
            f'<div class="t2" style="font-size:15px;margin-top:8px">Nothing in your nights or places either.</div></div>'
            + gap(24) + qrow("send2", "Invite Maddie to Lore", "Sends your invite link") + qrow("contact", "Friends from your contacts", "Matched privately, never posted"))
    return search_shell(theme, "maddie", body)


def s_contacts(theme):
    on = "".join(prow(k, s, pill("Follow")) for k, s in [("theo", "Theo in your contacts"), ("maya", "Maya in your contacts · 3 mutual friends")])
    on += prow("kemi", "Kemi in your contacts · Following")
    off = "".join(f'<div class="pr"><div class="ini" style="width:44px;height:44px;background:var(--fill);color:var(--text2);font-size:17px">{i}</div>'
                  f'<div style="flex:1"><div class="nm" style="font-family:{SERIF}">{n}</div><div class="sub">Not on Lore yet</div></div>'
                  f'<span style="font-size:15px;font-weight:600;color:var(--text2)">Invite</span></div>'
                  for i, n in [("J", "Jenna Park"), ("A", "Alex Jensen"), ("M", "Marco Diaz")])
    body = (gap(8) + '<div class="row" style="padding:0 24px"><span class="lbl" style="padding:0;flex:1">From your contacts · on Lore</span></div>' + gap(4) + on
            + gap(24) + '<div class="lbl">Not on Lore yet</div>' + gap(4) + off
            + f'<div style="padding:16px {M}px;font-size:13px;color:var(--text2)">Matched privately. Lore never posts or keeps your contacts.</div>')
    return search_shell(theme, "", body, typing=False).replace("People, nights, places", "People, nights, places")


def s_cold(theme):
    body = (gap(40) + f'<div style="padding:0 {M}px"><div class="serif" style="font-size:28px;line-height:1.15">Find the people<br>you go out with</div>'
            f'<div class="t2" style="font-size:15px;margin-top:8px">Search a name or @username, or check your contacts.</div></div>'
            + gap(24) + f'<div style="padding:0 {M}px"><div class="primary">{ic("contact",19,"currentColor",2)}Check my contacts</div></div>'
            + f'<div style="padding:8px {M}px;font-size:13px;color:var(--text2);text-align:center">Matched privately, never posted</div>'
            + gap(24) + qrow("send2", "Invite friends to Lore", "Anyone you tag gets the night when they join"))
    return search_shell(theme, "", body)


# ================================================================= DOORS
def door(x, y, w, h, tip=None, tx=None, ty=None, r=14):
    t = f'<div class="tip" style="left:{tx}px;top:{ty}px">{tip}</div>' if tip else ""
    return f'<div class="door" style="left:{x}px;top:{y}px;width:{w}px;height:{h}px;border-radius:{r}px"></div>{t}'


def feed_header_search():
    return f'<span style="color:var(--text2)">{ic("search",23,"currentColor",2)}</span>'


def tabs4(sel):
    items = [("feed", "Feed", "news"), ("fire", "Fire", "flame"), ("plus", "", ""), ("profile", "Profile", "user")]
    out, w = "", 393 / 4
    for i, (k, lab, icn) in enumerate(items):
        cx = w * i + w / 2
        if k == "plus":
            out += f'<div class="plus" style="left:{cx}px">{ic("plus",24,"currentColor",2.4)}</div>'
            continue
        on = " on" if sel == k else ""
        glyph = icn if not (on and k == "profile") else "userfill"
        fill = ' style="fill:currentColor"' if on and k == "fire" else ""
        g = ic(glyph, 22, "currentColor", 1.8)
        if on and k == "fire":
            g = g.replace('fill="none"', 'fill="currentColor"', 1)
        out += f'<div class="tab{on}" style="left:{cx-55}px">{g}{lab}</div>'
    return f'<div class="tabs">{out}</div>'


def screen4(theme, inner, sel, right=None, top=0, bar=True):
    tb = B.topbar(right) if bar else ""
    return page(theme, f'{status()}{tb}<div class="sc"><div style="position:relative;top:{-top}px">{inner}</div></div>{tabs4(sel)}<div class="home"></div>')


def d_feed(theme, annotate=True):
    inner = gap(16) + gap(40).join(R3.feed_card(*f) for f in R3.FEED)
    html = screen4(theme, inner, "feed", feed_header_search())
    if annotate:
        ann = (door(16, 115, 78, 38, "Sam → Sam's profile", 24, 170)
               + door(96, 117, 70, 34, "Kemi → Kemi's profile", 200, 170, r=10)
               + door(337, 51, 48, 48, "One search", 238, 64, r=24))
        html = html.replace('<div class="home"></div>', ann + '<div class="home"></div>')
    return html


def d_night(theme):
    html = R3.night(theme).replace("</head>", f"<style>{EXTRA}</style></head>", 1)
    ann = (door(16, 468, 361, 50, "Tap → Who was there", 150, 530))
    return html.replace('<div class="home"></div>', ann + '<div class="home"></div>')


def sheet_frame(theme, body, title="", done="Done", dimtop=True):
    dim = "#BDBDC2" if theme == "light" else "#2a2624"
    nav = (f'<div class="abs row" style="left:{M}px;right:{M}px;top:22px;z-index:5"><span style="font-size:17px;font-weight:600;flex:1">{title}</span>'
           f'<span style="font-size:17px;font-weight:600">{done}</span></div>')
    return page(theme, f'''<div class="abs" style="inset:0;background:#000"></div>
<div class="abs" style="left:10px;right:10px;top:50px;height:30px;border-radius:12px 12px 0 0;background:{dim}"></div>
{status().replace('class="status"', 'class="status" style="color:#fff"')}
<div class="abs" style="left:0;right:0;top:62px;bottom:0;background:var(--bg);border-radius:12px 12px 0 0;overflow:hidden"><div class="sheetgrab"></div>{nav}
<div class="abs" style="left:0;right:0;top:64px;bottom:0;overflow:hidden">{body}</div></div><div class="home"></div>''')


def d_who(theme):
    rows = (prow("you", "You ranked it #1") .replace('<div class="nm">Riley Park</div>', '<div class="nm">You</div>')
            + prow("sam", "@samokafor · ranked it #2", pill("Following"))
            + prow("ben", "@benw · ranked it #3", pill("Follow"))
            + prow("maya", "@mayachen · hasn't ranked it yet", pill("Follow"))
            + prow("jordan", f'@jordan_r · {ic("lock",11,"currentColor",2)} Private', pill("Follow")))
    body = (f'<div style="padding:8px {M}px 0"><div class="serif" style="font-size:28px">Who was there</div>'
            f'<div class="t2" style="font-size:15px;margin-top:4px">Last call at Smalls · Sat, Oct 31</div></div>' + gap(16) + rows
            + f'<div style="padding:16px {M}px;font-size:13px;color:var(--text2)">Tap anyone to see their profile.</div>')
    html = sheet_frame(theme, body)
    ann = door(16, 62 + 64 + 8 + 70 + 16 + 60 - 4, 361, 60, "Row → Sam's profile", 214, 62 + 64 + 8 + 70 + 16 + 60 - 40)
    return html.replace('<div class="home"></div>', ann + '<div class="home"></div>')


def d_private(theme, requested=False):
    pv = f'<div class="ini" style="width:72px;height:72px;background:#C23B56;font-size:30px">J</div>'
    act = pill("Requested") if requested else pill("Follow", "acc")
    lock = (f'<div style="margin:0 {M}px;border-radius:16px;overflow:hidden;position:relative;height:300px;'
            f'background:radial-gradient(circle at 30% 25%,#7A2E44,#2A1418 70%)">'
            f'<div class="abs" style="inset:0;backdrop-filter:blur(2px);background:url({B.LB.GRAIN});opacity:.25;mix-blend-mode:overlay"></div>'
            f'<div class="abs" style="left:0;right:0;top:56px;display:flex;flex-direction:column;align-items:center;color:#fff;text-align:center;padding:0 32px">'
            f'<div style="width:54px;height:54px;border-radius:50%;background:rgba(255,255,255,.16);display:flex;align-items:center;justify-content:center">{ic("lock",24,"#fff",2)}</div>'
            f'<div class="serif" style="font-size:24px;margin-top:16px;line-height:1.2">Jordan’s nights are private</div>'
            f'<div style="font-size:15px;opacity:.88;margin-top:8px;line-height:1.4">'
            f'{"Request sent. Their #1 night and the rest show up here once they accept." if requested else "Follow to ask. Their #1 night and the rest show up here once they accept."}</div></div>'
            f'<div class="abs" style="right:14px;top:14px;width:74px;height:92px;border-radius:8px;background:#C23B56;color:#fff;transform:rotate(5deg);'
            f'display:flex;flex-direction:column;align-items:center;justify-content:center;box-shadow:0 6px 16px rgba(0,0,0,.35)">'
            f'<div style="font-size:9px;font-weight:600;opacity:.85">Night score</div><div class="serif" style="font-size:28px">?.?</div>'
            f'<div style="font-size:9px;opacity:.85">#1 night</div></div></div>')
    body = (f'<div class="who" style="padding-top:8px">{pv}<div style="flex:1;min-width:0"><div class="name">Jordan Reyes-Castillo</div>'
            f'<div class="meta">@jordan_r</div><div class="meta row" style="gap:4px;margin-top:2px">{ic("lock",13,"currentColor",2)}Private account</div>'
            f'<div style="display:flex;margin-top:8px">{act}</div></div></div>'
            + gap(32) + lock
            + gap(24) + f'<div style="padding:0 {M}px;font-size:13px;color:var(--text2);line-height:1.45">You were both on <span class="hl">Oysters, then a secret disco</span>. '
                       f'That night stays on your profile either way.</div>')
    grab = '<div class="sheetgrab"></div>'
    dim = "#BDBDC2" if theme == "light" else "#2a2624"
    nav = (f'<div class="abs row" style="left:{M}px;right:{M}px;top:22px;z-index:5"><span class="t2">{ic("dots",24,"currentColor",2)}</span>'
           f'<span style="flex:1"></span><span style="font-size:17px;font-weight:600">Done</span></div>')
    return page(theme, f'''<div class="abs" style="inset:0;background:#000"></div>
<div class="abs" style="left:10px;right:10px;top:50px;height:30px;border-radius:12px 12px 0 0;background:{dim}"></div>
{status().replace('class="status"', 'class="status" style="color:#fff"')}
<div class="abs" style="left:0;right:0;top:62px;bottom:0;background:var(--bg);border-radius:12px 12px 0 0;overflow:hidden">{grab}{nav}
<div class="abs" style="left:0;right:0;top:56px;bottom:0;overflow:hidden">{body}</div></div><div class="home"></div>''')


# ================================================================= FIRE (final, round 3)
def pcard(name, area, photo, w=150, h=196, drawn=False):
    if drawn:
        return (f'<div class="pcard drawn" style="width:{w}px;height:{h}px"><div class="fr"></div>'
                f'<div class="abs" style="left:14px;top:18px">{ic("music",40,"currentColor",1.2)}</div>'
                f'<div class="tx"><div class="n">{name}</div><div class="a">{area}</div></div></div>')
    return (f'<div class="pcard" style="width:{w}px;height:{h}px;background-image:url({PH}/{photo}.jpg)"><div class="scr"></div>'
            f'<div class="tx"><div class="n">{name}</div><div class="a">{area}</div></div></div>')


HOT = [("Westlight", "Williamsburg", "rooftop", False), ("Bar Pisellino", "West Village", "pisellino", False),
       ("Insa", "Gowanus", None, True)]
PICKS = [("Smalls Jazz Club", "West Village", "jazz", False), ("Lucien", "East Village", "lucien", False),
         ("Dante", "West Village", "dante", False)]


def fire_head(city="New York", sub="This week"):
    return (f'<div style="padding:8px {M}px 0"><div class="ttl">Hot this week</div>'
            f'<div class="t2 row" style="font-size:15px;margin-top:4px;gap:4px">{city} {ic("chevdown",14,"currentColor",2)}</div></div>')


def hot_nights(network=True, city=True):
    out = ""
    if network:
        out += ('<div class="lbl">From your people</div>' + gap(4)
                + R3.nrow("", "Karaoke for Kemi", "Sam · Thu · Noodle Bar → Song Room", 9.2, "karaoke")
                + R3.nrow("", "Wrong bar, best night", "Nia · Wed · Attaboy → Ray's", 8.9, "neon"))
    if city:
        out += (gap(16) + '<div class="lbl">Around New York</div>' + gap(4)
                + R3.nrow("", "Oysters, then a secret disco", "Lena Park · Fri · Grand Banks → Le Bain", 8.7, "highline")
                + R3.nrow("", "Jazz till two", "Maya Chen · Sat · Smalls → Joe's Pizza", 8.4, "jazz"))
    return out.replace('<div class="rk"></div>', "")


def idea_card(title="A West Village Thursday", route="Lucien → Dante → Smalls", times="7:30 dinner · 10 drinks · 11:45 jazz", photo="dante", note="An idea, not a plan"):
    return (f'<div class="idea"><div style="height:120px;background:url({PH}/{photo}.jpg) center/cover"></div><div class="in">'
            f'<div class="t2" style="font-size:13px;font-weight:600">Try this night · {note}</div>'
            f'<div class="serif" style="font-size:22px;margin-top:4px">{title}</div>'
            f'<div style="font-size:15px;margin-top:4px">{route}</div><div class="t2" style="font-size:13px;margin-top:2px">{times}</div>'
            f'<div class="primary" style="margin-top:16px;height:46px">{ic("send2",18,"currentColor",2)}Send to the group chat</div></div></div>')


def trends():
    return (f'<div class="trend"><div class="t">Rooftops are up this week</div><div class="s">More rooftop stops than last week in New York</div></div>'
            f'<div class="trend"><div class="t">Thursday is the new Friday</div><div class="s">More nights logged on Thursdays this month</div></div>')


def fire_body(cold=None):
    if cold is None:
        return (fire_head() + gap(24) + head("Hot right now") + f'<div class="t2" style="font-size:13px;padding:2px {M}px 0">Most logged in the last 3 days</div>' + gap(12)
                + f'<div class="strip">{"".join(pcard(n, a, p, drawn=d) for n, a, p, d in HOT)}</div>'
                + gap(32) + head("Hot nights") + gap(8) + hot_nights()
                + gap(32) + head("Trends") + gap(4) + trends()
                + gap(32) + idea_card() + gap(120))
    if cold == "today":
        return (fire_head() + gap(24) + head("Hot nights") + gap(8) + hot_nights(True, False)
                + gap(32) + head("Lore picks") + f'<div class="t2" style="font-size:13px;padding:2px {M}px 0">Picked by us while New York warms up</div>' + gap(12)
                + f'<div class="strip">{"".join(pcard(n, a, p, drawn=d) for n, a, p, d in PICKS)}</div>'
                + gap(24) + f'<div style="padding:0 {M}px;font-size:13px;color:var(--text2);line-height:1.45">Hot places and trends show up once enough people log nights here.</div>'
                + gap(32) + idea_card("Jazz, then a late plate", "Smalls → Lucien", "9 jazz · 11:30 dinner", "jazz", "a Lore pick") + gap(120))
    # brand new: 0 follows, no city data
    return (fire_head() + gap(24) + head("Lore picks") + f'<div class="t2" style="font-size:13px;padding:2px {M}px 0">Picked by us while New York warms up</div>' + gap(12)
            + f'<div class="strip">{"".join(pcard(n, a, p, drawn=d) for n, a, p, d in PICKS)}</div>'
            + gap(16) + qrow("users", "Find your friends", "Their best nights show up here first")
            + gap(16) + idea_card("Jazz, then a late plate", "Smalls → Lucien", "9 jazz · 11:30 dinner", "jazz", "a Lore pick") + gap(120))


def fire(theme, top=0, cold=None):
    return screen4(theme, fire_body(cold), "fire", feed_header_search(), top)


def fire_map(theme):
    html = fire("light" if theme == "light" else theme, 0)
    y0 = 104
    ann = (f'<div class="src ben" style="left:150px;top:{y0+104}px">Ben: popular_spots + 72 h window</div>'
           f'<div class="door" style="left:14px;top:{y0+96}px;width:365px;height:270px;border-color:#B7791F"></div>'
           f'<div class="src" style="left:150px;top:{y0+386}px">hot_nights (new RPC)</div>'
           f'<div class="door" style="left:14px;top:{y0+378}px;width:365px;height:300px;border-color:#2E5A7A"></div>')
    return html.replace('<div class="home"></div>', ann + '<div class="home"></div>')


def fire_map2(theme):
    html = fire(theme, 620)
    ann = (f'<div class="src" style="left:150px;top:{104+ (1030-620) - 300}px">trend_lines (weekly job)</div>')
    return html


# ================================================================= LADDER (info frame)
def ladder(theme):
    rows = [("Hot right now", "popular_spots(lat, lng, since := now() − 72 h)", "≥ 5 different people per place, public nights on public accounts",
             "Lore picks (hand-picked per city)"),
            ("Hot nights", "hot_nights(): your people first, then 25 km", "Your people: what you can already read. Around you: public account, public night, ≥ 3 likes from ≥ 3 people",
             "Your people only, then hidden"),
            ("Trends", "trend_lines(): weekly job, category and weekday counts", "≥ 20 people and ≥ 40 nights in the city in both weeks compared; no place names",
             "Hidden, with one honest line"),
            ("Try this night", "A route from a hot public night (≥ 5 people per stop) or a pick", "Same as Hot right now for every stop",
             "Lore pick route")]
    body = ""
    for t, d, th, fb in rows:
        body += (f'<div style="padding:12px {M}px;border-top:1px solid var(--line)"><div style="font-size:17px;font-weight:600">{t}</div>'
                 f'<div style="font-size:13px;margin-top:4px"><span class="t2">Data </span>{d}</div>'
                 f'<div style="font-size:13px;margin-top:2px"><span class="t2">Shows when </span>{th}</div>'
                 f'<div style="font-size:13px;margin-top:2px"><span class="t2">Else </span>{fb}</div></div>')
    return page(theme, f'{status()}<div style="position:absolute;top:70px;left:0;right:0">'
                       f'<div style="padding:0 {M}px 16px"><div class="ttl">How Fire fills</div>'
                       f'<div class="t2" style="font-size:15px;margin-top:6px">Your people → your city → Lore picks. Aggregates only, public nights only, private accounts never.</div></div>'
                       f'{body}<div style="padding:16px {M}px;font-size:13px;color:var(--text2)">Live today: 8 users, 5 nights, 0 places at 5 people. Fire opens on Lore picks + your people\'s nights.</div></div><div class="home"></div>')


# ================================================================= ROUNDS
def r1_search(theme):
    seg = '<div class="seg"><span class="on">People</span><span>Nights</span><span>Places</span></div>'
    card = (f'<div class="box"><div style="font-size:17px;font-weight:600">Find friends</div>'
            f'<div class="t2" style="font-size:13px;margin-top:2px">Sync contacts or invite people</div>'
            f'<div class="row" style="gap:8px;margin-top:12px">{pill("Sync contacts","acc")}{pill("Invite","acc")}{pill("Share code")}</div></div>')
    pymk = "".join(prow(k, s, f'<div class="row" style="gap:10px">{pill("Follow","acc")}<span class="t2">{ic("x",15,"currentColor",2.2)}</span></div>') for k, s in PYMK[:3])
    nights = f'<div class="strip">{pcard("Karaoke for Kemi","Sam · 9.2","karaoke",140,150)}{pcard("Jazz till two","Maya · 8.4","jazz",140,150)}{pcard("Oysters","Lena · 8.7","highline",140,150)}</div>'
    body = (gap(4) + seg + gap(16) + card + gap(24) + '<div class="lbl">People you may know</div>' + gap(4) + pymk
            + gap(24) + '<div class="lbl">Top nights from friends</div>' + gap(8) + nights
            + gap(24) + '<div class="slot">Popular spots (Ben)</div>')
    return search_shell(theme, "", body, typing=False)


def r2_search(theme):
    pymk = "".join(prow(k, s, pill("Follow")) for k, s in PYMK[:3])
    nights = (R3.nrow("", "Karaoke for Kemi", "Sam · Thu", 9.2, "karaoke") + R3.nrow("", "Jazz till two", "Maya Chen · friend of Sam", 8.4, "jazz")).replace('<div class="rk"></div>', "")
    body = (gap(8) + qrow("contact", "Friends from your contacts", "Matched privately", pill("Sync")) + qrow("send2", "Invite friends", None)
            + gap(16) + '<div class="lbl">People you may know</div>' + gap(4) + pymk
            + gap(24) + '<div class="lbl">Top nights from your circle</div>' + gap(4) + nights
            + gap(16) + '<div class="slot">Popular spots near you (Ben)</div>')
    return search_shell(theme, "", body, typing=False)


def r1_fire(theme):
    chips = '<div class="seg"><span class="on">Tonight</span><span>This week</span><span>Month</span></div>'
    mp = (f'<div style="margin:0 {M}px;height:120px;border-radius:16px;background:var(--fill);position:relative;overflow:hidden">'
          + "".join(f'<div class="abs" style="left:{x}px;top:{y}px;width:{r}px;height:{r}px;border-radius:50%;background:radial-gradient(circle,rgba(194,59,86,.7),rgba(194,59,86,0) 70%)"></div>'
                    for x, y, r in ((40, 20, 70), (150, 40, 90), (240, 10, 60), (280, 60, 50)))
          + f'<div class="abs" style="right:10px;bottom:10px">{pill("Open map")}</div></div>')
    grid = "".join(f'<div style="position:relative">{pcard(n, a, p, 165, 120, d)}<div class="abs" style="left:8px;top:8px"><span class="badge">{ic("flame",11,"currentColor",2.4)} {c} logs</span></div>'
                   f'<div class="abs" style="right:8px;top:8px;color:#fff">{ic("bookmark",18,"#fff",2)}</div></div>'
                   for (n, a, p, d), c in zip(HOT + PICKS[:1], (23, 17, 12, 9)))
    tr = (f'<div class="box row" style="gap:12px"><span class="badge">+38%</span><div style="flex:1;font-weight:600">Rooftops {ic("arrowup",14,"currentColor",2.4)}</div>{ic("share",18,"var(--text2)",2)}</div>')
    body = (gap(8) + chips + gap(16) + mp + gap(24) + f'<div class="h"><span class="t">{ic("flame",18,"var(--accent)",2)} Hot right now</span><span class="sp"></span><span class="menu">See all</span></div>' + gap(12)
            + f'<div style="display:grid;grid-template-columns:1fr 1fr;gap:12px;padding:0 {M}px">{grid}</div>' + gap(24) + tr)
    return screen4(theme, body, "fire", f'<span class="row" style="gap:16px;color:var(--text2)">{ic("mappin",22,"currentColor",1.9)}{ic("search",22,"currentColor",2)}{ic("gear",22,"currentColor",1.8)}</span>')


def r2_fire(theme):
    hot = "".join(pcard(n, a + " · 12 people", p, drawn=d) for n, a, p, d in HOT)
    tr = (f'<div class="trend row" style="gap:12px"><div style="flex:1"><div class="t">{ic("flame",15,"var(--accent)",2)} Rooftops are up</div><div class="s">+38% vs last week</div></div></div>'
          f'<div class="trend row"><div style="flex:1"><div class="t">{ic("flame",15,"var(--accent)",2)} Thursday is the new Friday</div><div class="s">+22% Thursday nights</div></div></div>')
    idea = (f'<div class="idea"><div class="in"><div class="serif" style="font-size:22px">A West Village Thursday</div><div style="font-size:15px;margin-top:4px">Lucien → Dante → Smalls</div>'
            f'<div class="row" style="gap:8px;margin-top:12px">{pill("Save")}{pill("Send","acc")}{pill("Plan it","acc")}</div></div></div>')
    body = (fire_head() + gap(24) + f'<div class="h"><span class="t">{ic("flame",18,"var(--accent)",2)} Hot right now</span></div>' + gap(12) + f'<div class="strip">{hot}</div>'
            + gap(24) + f'<div class="h"><span class="t">{ic("flame",18,"var(--accent)",2)} Trends</span></div>' + gap(4) + tr + gap(24) + idea)
    return screen4(theme, body, "fire", feed_header_search())


def jobs():
    J = []
    for t in ("light", "dark"):
        J += [(f"s01-search-empty-{t}", s_empty(t)), (f"s02-search-sam-{t}", s_results(t)), (f"s03-search-realname-{t}", s_realname(t)),
              (f"s04-search-none-{t}", s_none(t)), (f"s05-search-contacts-{t}", s_contacts(t)), (f"s06-search-cold-{t}", s_cold(t)),
              (f"d01-feed-doors-{t}", d_feed(t)), (f"d02-night-doors-{t}", d_night(t)), (f"d03-who-was-there-{t}", d_who(t)),
              (f"d04-profile-{t}", R3.friend(t)), (f"d05-private-{t}", d_private(t)), (f"d06-private-requested-{t}", d_private(t, True)),
              (f"f01-fire-{t}", fire(t)), (f"f02-fire-scrolled-{t}", fire(t, 600)), (f"f03-fire-sources-{t}", fire_map(t)),
              (f"c01-fire-today-{t}", fire(t, cold="today")), (f"c02-fire-new-{t}", fire(t, cold="new")), (f"c03-fire-ladder-{t}", ladder(t))]
    J += [("r1-search-light", r1_search("light")), ("r2-search-light", r2_search("light")),
          ("r1-fire-light", r1_fire("light")), ("r2-fire-light", r2_fire("light"))]
    return J


if __name__ == "__main__":
    out = sys.argv[1]
    only = sys.argv[2:]
    render([j for j in jobs() if not only or any(j[0].startswith(o) for o in only)], out, w=393, h=852, scale=3)
