"""Rank-fun mockups: capped, fun spot ranking inside logging + first-run seed.

Built on /home/claude/lorework (base.py, lw.py, build_engagement.py): same tokens, Gelasio = New York
stand-in, Inter = SF stand-in, white light mode (#FFFFFF page, #F5F5F7 cards) and the dark mode.
"""
import sys
sys.path.insert(0, "/home/claude/lorework")
from lw import P_, ic, confetti, sparkle_path, _svg, P
from base import status, PH, SERIF, GRAIN
from build_engagement import home

P.update({
    "arrowup": '<path d="m5 12 7-7 7 7"/><path d="M12 19V5"/>',
    "undo": '<path d="M9 14 4 9l5-5"/><path d="M4 9h10.5a5.5 5.5 0 0 1 0 11H11"/>',
    "nav": '<polygon points="3 11 22 2 13 21 11 13 3 11"/>',
})

CSS = """<style>
.light .dc-Club{--t1:#EFE8F7;--t2:#DDD1EF;--ti:#3B2A63}
.light .dc-Dinner{--t1:#F9ECE3;--t2:#F1D8C8;--ti:#6A2F17}
.light .dc-Drinks{--t1:#F9E6EB;--t2:#F1CFD8;--ti:#6B1E31}
.light .dc-Activity{--t1:#E3F1EF;--t2:#CCE5E1;--ti:#1F4F4B}
.dark .dc-Club{--t1:#30264A;--t2:#1F1931;--ti:#DCCFF4}
.dark .dc-Dinner{--t1:#3B271D;--t2:#261912;--ti:#F2CDB8}
.dark .dc-Drinks{--t1:#41222B;--t2:#29151B;--ti:#F4C3CF}
.dark .dc-Activity{--t1:#1F3633;--t2:#132321;--ti:#BFE3DE}
.dcard{position:relative;overflow:hidden;background:linear-gradient(165deg,var(--t1),var(--t2));color:var(--ti)}
.dcard::after{content:"";position:absolute;inset:0;background:url(%s);mix-blend-mode:multiply;opacity:.18}
.dark .dcard::after{mix-blend-mode:overlay;opacity:.4}
.dcard .frame{position:absolute;border:1px solid var(--ti);opacity:.22}
.pc{position:relative;overflow:hidden;background-size:cover;background-position:center}
.pc::after{content:"";position:absolute;inset:0;background:url(%s);mix-blend-mode:overlay;opacity:.5}
.pc .scr{position:absolute;inset:0;background:linear-gradient(180deg,rgba(12,7,6,0) 45%%,rgba(12,7,6,.82) 100%%)}
.choice{display:flex;align-items:center;gap:12px;height:58px;border-radius:16px;background:var(--surface);border:1px solid var(--border);padding:0 18px;font-size:17px;font-weight:600}
.choice i{width:12px;height:12px;border-radius:50%%;flex:none}
.acts{display:flex;gap:22px;font-size:15px;font-weight:600;color:var(--text2)}
.acts span{display:flex;align-items:center;gap:6px}
.vs{position:absolute;width:46px;height:46px;border-radius:50%%;background:var(--bg);border:1px solid var(--border);display:flex;align-items:center;justify-content:center;font-family:%s;font-weight:600;font-size:16px;font-style:italic;color:var(--text);z-index:6;box-shadow:0 4px 14px rgba(0,0,0,.12)}
.lrow{display:flex;align-items:center;gap:12px;padding:9px 12px;border-radius:14px}
.lrow .rk{width:30px;text-align:center;font-family:%s;font-weight:600;font-size:18px;color:var(--text2);font-variant-numeric:tabular-nums}
.lrow.hl{background:var(--wash)}
.lrow.hl .rk{color:var(--accent)}
.chipa{display:inline-flex;align-items:center;gap:5px;font-size:12px;font-weight:700;padding:4px 9px;border-radius:12px;background:var(--accent);color:var(--onAccent);white-space:nowrap}
.livechip{display:inline-flex;align-items:center;gap:7px;font-size:13px;font-weight:600;padding:7px 12px;border-radius:16px;background:var(--wash);color:var(--accent)}
.dots{display:flex;gap:6px}.dots i{width:7px;height:7px;border-radius:50%%;background:var(--border)}.dots i.on{background:var(--accent)}
.grid{display:grid;grid-template-columns:repeat(3,1fr);gap:9px}
.sel{position:absolute;top:7px;right:7px;width:24px;height:24px;border-radius:50%%;z-index:4;display:flex;align-items:center;justify-content:center}
.sel.off{border:1.5px solid var(--ti);opacity:.45}
.sel.on{background:var(--accent);color:var(--onAccent)}
.field{display:flex;align-items:center;gap:10px;height:44px;border-radius:12px;background:var(--surface);padding:0 12px;color:var(--text2);font-size:17px}
.crow{display:flex;align-items:center;gap:12px;height:54px;border-bottom:1px solid var(--border);font-size:17px}
</style>""" % (GRAIN, GRAIN, SERIF, SERIF)

CAT_ICON = {"Dinner": "fork", "Drinks": "wine", "Club": "music", "Activity": "ticket"}

S = {
    "Lucien": dict(name="Lucien", cat="Dinner", hood="East Village", photo="lucien", t="7:30 PM"),
    "Dante": dict(name="Dante", cat="Drinks", hood="West Village", photo="dante", t="10 PM"),
    "Insa": dict(name="Insa", cat="Club", hood="Gowanus", photo=None, t="11:45 PM"),
    "Pis": dict(name="Bar Pisellino", cat="Drinks", hood="West Village", photo="pisellino", when="Nov 21"),
    "Tacos": dict(name="Los Tacos No. 1", cat="Dinner", hood="Chelsea Market", photo="tacos", when="Dec 6"),
    "Smalls": dict(name="Smalls Jazz Club", cat="Activity", hood="West Village", photo="jazz", when="Oct 17"),
    "Joes": dict(name="Joe's Pizza", cat="Dinner", hood="Greenwich Village", photo=None, when="Sep 13"),
    "HL": dict(name="High Line", cat="Activity", hood="Chelsea", photo="highline", when="Dec 6"),
    "Nom": dict(name="Nom Wah", cat="Dinner", hood="Chinatown", photo=None, when="Sep 25"),
}
BANDS = {"loved": "Loved it", "fine": "Good", "meh": "Meh"}


def page(theme, body):
    return P_(theme, CSS + status() + body + home())


def topbar(label, frac=None, close=True):
    x = (f'<div class="abs" style="right:16px;top:60px;width:30px;height:30px;border-radius:50%;background:var(--surface);'
         f'display:flex;align-items:center;justify-content:center">{ic("x",15,"var(--text2)",2.3)}</div>') if close else ""
    bar = ""
    if frac is not None:
        bar = (f'<div class="abs" style="left:16px;right:16px;top:100px;height:2px;background:var(--border);border-radius:1px">'
               f'<div style="height:2px;width:{frac*100:.0f}%;background:var(--accent);border-radius:1px"></div></div>')
    return f'<div class="abs sb t2" style="left:16px;top:66px;font-size:13px">{label}</div>{x}{bar}'


def drawn(s, w, h, r=20, big=True, extra="", inner=""):
    """Drawn place card for a spot with no photo: category tint, matchbook frame, ink icon, serif name."""
    isz = int(min(w, h) * (.34 if big else .30))
    name_sz = 22 if big and w > 150 else (15 if w < 130 else 18)
    meta = f'<div class="cap" style="opacity:.75;margin-top:2px">{s["cat"]} · {s["hood"]}</div>' if big else \
        f'<div style="font-size:11px;font-weight:500;opacity:.72;margin-top:2px;line-height:1.25">{s["hood"]}</div>'
    pad = 14 if big else 10
    return f'''<div class="dcard dc-{s["cat"]}" style="width:{w}px;height:{h}px;border-radius:{r}px;{extra}">
<div class="frame" style="inset:{7 if big else 5}px;border-radius:{max(r-6,6)}px"></div>
{_mark(s, w, h, isz, pad, big)}
<div class="abs" style="left:{pad}px;right:{pad}px;bottom:{pad+2}px;z-index:2"><div style="font-family:{SERIF};font-weight:600;font-size:{name_sz}px;line-height:1.12">{s["name"]}</div>{meta}</div>{inner}</div>'''


def _mark(s, w, h, isz, pad, big):
    if big and h > 200:
        cx, cy, z = w / 2, h * .40, int(w * .40)
        rings = "".join(f'<circle cx="{cx}" cy="{cy}" r="{r}" stroke="var(--ti)" stroke-width="1" opacity="{o}"/>'
                        for r, o in ((w*.30, .16), (w*.42, .11), (w*.56, .07), (w*.72, .05)))
        return (f'<svg class="abs" style="left:0;top:0;z-index:1" width="{w}" height="{h}" fill="none">{rings}</svg>'
                f'<div class="abs" style="left:{cx-z/2}px;top:{cy-z/2}px;z-index:2">{ic(CAT_ICON[s["cat"]], z, "var(--ti)", 1.1)}</div>')
    return f'<div class="abs" style="left:{pad}px;top:{pad+4}px;z-index:2">{ic(CAT_ICON[s["cat"]], isz, "var(--ti)", 1.25)}</div>'


def photo(s, w, h, r=20, extra="", sub=None, inner=""):
    if not s.get("photo"):
        return drawn(s, w, h, r, True, extra, inner)
    sub = sub or f'{s["cat"]} · {s["hood"]}'
    return f'''<div class="pc" style="width:{w}px;height:{h}px;border-radius:{r}px;background-image:url({PH}/{s["photo"]}.jpg);{extra}"><div class="scr"></div>
<div class="abs" style="left:14px;right:14px;bottom:16px;color:#fff;z-index:2"><div style="font-family:{SERIF};font-weight:600;font-size:22px;line-height:1.12">{s["name"]}</div>
<div class="cap" style="opacity:.85;margin-top:2px">{sub}</div></div>{inner}</div>'''


def thumb(s, size=44):
    if s.get("photo"):
        return f'<div style="width:{size}px;height:{size}px;border-radius:10px;flex:none;background:url({PH}/{s["photo"]}.jpg) center/cover"></div>'
    return (f'<div class="dcard dc-{s["cat"]}" style="width:{size}px;height:{size}px;border-radius:10px;flex:none;display:flex;align-items:center;justify-content:center">'
            f'{ic(CAT_ICON[s["cat"]], int(size*.48), "var(--ti)", 1.6)}</div>')


def lrow(rank, key, band, hl=False, note=None, chip=None):
    s = S[key]
    nt = f'<div class="cap t2" style="margin-top:2px">{note}</div>' if note else \
        f'<div class="cap sb" style="margin-top:2px;color:var(--{band})">{BANDS[band]}</div>'
    ch = f'<span class="chipa">{chip}</span>' if chip else ""
    return f'''<div class="lrow{' hl' if hl else ''}"><div class="rk">{rank}</div>{thumb(s)}
<div style="flex:1;min-width:0"><div style="font-family:{SERIF};font-weight:600;font-size:17px;line-height:1.2">{s["name"]}</div>{nt}</div>{ch}</div>'''


# ------------------------------------------------------------------ final flow (round 3)
def gut(theme, key, n, first=False, copy=BANDS):
    s = S[key]
    hint = ('<div class="cap t2" style="position:absolute;left:16px;top:772px;font-size:13px">Quick gut take. Then a couple of face-offs.</div>'
            if first else "")
    ch = "".join(f'<div class="choice" style="margin-bottom:10px"><i style="background:var(--{b})"></i>{copy[b]}</div>' for b in ("loved", "fine", "meh"))
    return page(theme, f'''{topbar(f"Stop {n} of 3", n/3)}
<div class="abs" style="left:16px;right:16px;top:122px"><div class="display">How was {s["name"]}?</div>
<div class="cap t2" style="margin-top:6px;font-size:13px">{s["t"]} · {s["cat"]} · {s["hood"]}</div></div>
<div class="abs" style="left:16px;top:200px">{photo(s, 361, 340, 22)}</div>
<div class="abs" style="left:16px;right:16px;top:562px">{ch}</div>{hint}''')


def win_inner():
    return (f'<div class="abs" style="inset:0;border-radius:inherit;box-shadow:inset 0 0 0 3px var(--accent);z-index:5"></div>'
            f'<div class="abs" style="left:12px;top:12px;z-index:6"><span class="chipa" style="font-size:13px;padding:6px 11px">'
            f'<svg width="12" height="12" viewBox="-10 -10 20 20"><path d="{sparkle_path(0,0,9)}" fill="currentColor"/></svg>Insa takes it</span></div>')


def showdown(theme, tapped=False):
    a, b = S["Dante"], S["Insa"]
    da = "opacity:.42;transform:scale(.96);" if tapped else ""
    db = "transform:scale(1.03);box-shadow:0 14px 30px rgba(107,79,160,.28);" if tapped else ""
    spark = ""
    if tapped:
        spark = f'<div class="abs" style="left:300px;top:212px;z-index:8">{confetti(80, 38, seed=11, density=.25, rose=True)}</div>'
    return page(theme, f'''{topbar("Tonight's spots", 3/3)}
<div class="abs" style="left:16px;right:16px;top:124px"><div class="over" style="color:var(--accent)">Tonight's showdown</div>
<div class="display" style="margin-top:6px">Dante vs Insa</div>
<div class="body t2" style="margin-top:6px;font-size:15px">Both great. Which was better?</div></div>
<div class="abs" style="left:16px;top:252px">{photo(a, 174, 380, 20, da)}</div>
<div class="abs" style="left:203px;top:252px">{photo(b, 174, 380, 20, db, inner=win_inner() if tapped else "")}</div>
<div class="vs" style="left:173px;top:419px;{'opacity:0;' if tapped else ''}">vs</div>{spark}
<div class="abs acts" style="left:16px;top:664px"><span>Too tough</span><span>Skip</span></div>''')


def compare(theme):
    a, b = S["Dante"], S["Tacos"]
    return page(theme, f'''{topbar("Stop 2 of 3", 2/3)}
<div class="abs" style="left:16px;right:16px;top:124px"><div class="display">Which was better?</div>
<div style="margin-top:12px"><span class="livechip">{ic("arrowup",14,"var(--accent)",2.4)}Dante · top 3 so far</span></div></div>
<div class="abs" style="left:16px;top:236px">{photo(a, 174, 380, 20, sub="Tonight · Drinks")}</div>
<div class="abs" style="left:203px;top:236px">{photo(b, 174, 380, 20, sub="Your #2 · Dec 6")}</div>
<div class="vs" style="left:173px;top:403px">vs</div>
<div class="abs acts" style="left:16px;top:648px"><span>Too tough</span><span>Skip</span><span>{ic("undo",15,"var(--text2)",2)}Undo</span></div>''')


def climb_dante(theme):
    rows = (lrow(1, "Pis", "loved") + lrow(2, "Dante", "loved", True, "Beat Los Tacos No. 1 and Smalls", "Top 3") +
            lrow(3, "Tacos", "loved") + lrow(4, "Smalls", "loved") + lrow(5, "Lucien", "fine", note='<span style="color:var(--fine)" class="sb">Good</span> · tonight'))
    return page(theme, f'''{topbar("Stop 2 of 3", 2/3)}
<div class="abs" style="left:16px;right:16px;top:128px"><div class="display">Dante lands <span style="color:var(--accent)">#2</span></div>
<div class="body t2" style="margin-top:6px;font-size:15px">of your 8 spots</div></div>
<div class="abs" style="left:8px;right:8px;top:232px">{rows}</div>
{next_line("Next: Insa")}''')


def next_line(t):
    return (f'<div class="abs" style="left:16px;right:16px;top:752px"><div class="sb t2" style="font-size:13px">{t}</div>'
            f'<div style="margin-top:9px;height:2px;background:var(--border);border-radius:1px"><div style="width:58%;height:2px;background:var(--text2);border-radius:1px;opacity:.6"></div></div>'
            f'<div class="cap t2" style="margin-top:7px">Moves on by itself. Tap anywhere to skip.</div></div>')


def climb_insa(theme, reduce=False):
    rows = (lrow(1, "Insa", "loved", True, "Beat Bar Pisellino and Dante", "New #1") + lrow(2, "Pis", "loved") +
            lrow(3, "Dante", "loved") + lrow(4, "Tacos", "loved") + lrow(5, "Smalls", "loved"))
    conf = "" if reduce else f'<div class="abs" style="left:16px;top:96px;z-index:1">{confetti(361, 150, seed=5, density=1.0, skip_center=(0, 38, 250, 118))}</div>'
    rm = ('<div class="abs cap t2" style="left:16px;top:704px">Reduce Motion: no confetti or slide. The row is simply highlighted.</div>' if reduce else "")
    return page(theme, f'''{topbar("Stop 3 of 3", 1)}{conf}
<div class="abs" style="left:16px;right:16px;top:128px;z-index:2"><div class="display" style="font-size:44px;color:var(--accent)">New #1!</div>
<div class="body t2" style="margin-top:6px;font-size:15px">Insa tops your 9 spots.</div></div>
<div class="abs" style="left:8px;right:8px;top:232px;z-index:2">{rows}</div>{rm}
{next_line("Next: the night")}''')


def night_faceoff(theme):
    tonight = dict(name="Late one at Insa", cat="Club", hood="", photo="lucien")
    other = dict(name="Rooftop till sunrise", cat="Drinks", hood="", photo="rooftop")
    return page(theme, f'''{topbar("The night", 1)}
<div class="abs" style="left:16px;right:16px;top:124px"><div class="display">Which night was better?</div>
<div class="row" style="margin-top:12px;gap:8px"><span class="livechip" style="color:var(--loved);background:color-mix(in srgb,var(--loved) 12%,transparent)">Great night</span>
<span class="cap t2" style="font-size:13px">from your spots · tap to change</span></div></div>
<div class="abs" style="left:16px;top:270px">{photo(tonight, 174, 360, 20, sub="Tonight · 3 stops")}</div>
<div class="abs" style="left:203px;top:270px">{photo(other, 174, 360, 20, sub="Your #2 · Dec 6")}</div>
<div class="vs" style="left:173px;top:427px">vs</div>
<div class="abs acts" style="left:16px;top:662px"><span>Too tough</span><span>Skip</span><span>{ic("undo",15,"var(--text2)",2)}Undo</span></div>''')


def saved(theme):
    rows = (lrow(1, "Insa", "loved", True, "of 9 spots", "New #1") + lrow(3, "Dante", "loved", note="#3 of 9 spots · Loved it") +
            lrow(6, "Lucien", "fine", note="#6 of 9 spots · Good"))
    return page(theme, f'''{topbar("Saved", None)}
<div class="abs" style="left:16px;right:16px;top:118px"><div class="cap t2 sb" style="font-size:13px">Sat, Dec 12 · 3 stops</div>
<div class="display" style="margin-top:6px">Late one at Insa</div>
<div class="row" style="margin-top:14px;gap:12px;align-items:flex-end"><div style="font-family:{SERIF};font-weight:600;font-size:56px;line-height:.9;color:var(--accent)">#2</div>
<div class="body t2" style="font-size:15px;padding-bottom:3px">of your nights<br><span style="color:var(--loved)" class="sb">Great night</span><span class="num"> · 9.1</span></div></div>
<div class="row" style="margin-top:16px;gap:8px"><span class="livechip" style="white-space:nowrap">{ic("flame",15,"var(--accent)",2)}3-week streak</span><span class="cap t2" style="font-size:13px">A night logged every week</span></div></div>
<div class="abs" style="left:16px;top:342px" ><div class="over">Tonight's spots</div></div>
<div class="abs" style="left:8px;right:8px;top:368px">{rows}</div>
<div class="abs cap t2" style="left:16px;right:16px;top:590px;font-size:13px;line-height:1.45">11 taps. Your spots list climbs as you log.</div>
<div class="abs primary" style="left:16px;right:16px;bottom:44px">Done</div>''')


def band_board(theme):
    sets = [("Today (app)", "Loved it", "It was fine", "Not great", "Close to Beli. Same words for nights and spots."),
            ("A · mirrors nights", "Great spot", "Good spot", "Meh", "Parallel to Great night / Good night / Meh, but “spot” repeats the question."),
            ("B · pick", "Loved it", "Good", "Meh", "Answers “How was Dante?” like a friend would. Short enough for big buttons.")]
    rows = ""
    for name, a, b, c, note in sets:
        pick = '<span class="chipa" style="margin-left:8px">Pick</span>' if name.startswith("B") else ""
        chips = "".join(f'<span class="row sb" style="gap:6px;font-size:15px"><i style="width:10px;height:10px;border-radius:50%;background:var(--{k});display:block"></i>{t}</span>'
                        for k, t in (("loved", a), ("fine", b), ("meh", c)))
        rows += f'''<div class="card" style="padding:14px 16px;margin-bottom:12px"><div class="row"><span class="sb" style="font-size:15px">{name}</span>{pick}</div>
<div class="row" style="gap:18px;margin-top:10px">{chips}</div><div class="cap t2" style="margin-top:9px;font-size:13px;line-height:1.4">{note}</div></div>'''
    return page(theme, f'''<div class="abs" style="left:16px;right:16px;top:92px"><div class="display">Spot ratings</div>
<div class="body t2" style="margin:6px 0 18px;font-size:15px;line-height:1.4">Nights use Great night / Good night / Meh (Ben). Same three colors and thresholds; copy only.</div>{rows}</div>''')


def cap_variant(theme):
    rows = (f'<div class="lrow"><div class="rk">11</div>{thumb(S["Smalls"])}<div style="flex:1"><div style="font-family:{SERIF};font-weight:600;font-size:17px">Smalls Jazz Club</div><div class="cap sb" style="color:var(--loved);margin-top:2px">Loved it</div></div></div>' +
            lrow(12, "Dante", "loved", True, "Placed after 3 face-offs", "~#12") +
            f'<div class="lrow"><div class="rk">13</div>{thumb(S["Pis"])}<div style="flex:1"><div style="font-family:{SERIF};font-weight:600;font-size:17px">Bar Pisellino</div><div class="cap sb" style="color:var(--loved);margin-top:2px">Loved it</div></div></div>')
    return page(theme, f'''{topbar("Stop 2 of 3", 2/3)}
<div class="abs" style="left:16px;right:16px;top:128px"><div class="display">Dante lands <span style="color:var(--accent)">#12</span></div>
<div class="body t2" style="margin-top:6px;font-size:15px">of your 61 spots</div></div>
<div class="abs" style="left:8px;right:8px;top:232px">{rows}</div>
<div class="abs row t2" style="left:16px;right:16px;top:450px;gap:8px;font-size:14px">{ic("sparkle",15,"var(--text2)",1.8)}We'll sharpen this as you log more</div>
{next_line("Next: Insa")}''')


# ------------------------------------------------------------------ first run
SEED = [dict(name="Lilia", cat="Dinner", hood="Williamsburg"), dict(name="Westlight", cat="Drinks", hood="Williamsburg"),
        dict(name="House of Yes", cat="Club", hood="Bushwick"), dict(name="Joe's Pizza", cat="Dinner", hood="Greenwich Village"),
        dict(name="Attaboy", cat="Drinks", hood="Lower East Side"), dict(name="Good Room", cat="Club", hood="Greenpoint"),
        dict(name="Katz's", cat="Dinner", hood="Lower East Side"), dict(name="Smalls", cat="Activity", hood="West Village"),
        dict(name="Bar Pisellino", cat="Drinks", hood="West Village"), dict(name="Nowadays", cat="Club", hood="Ridgewood"),
        dict(name="Los Tacos No. 1", cat="Dinner", hood="Chelsea Market"), dict(name="Comedy Cellar", cat="Activity", hood="Greenwich Village")]
PICKED = {0, 1, 3, 5, 8}


def fr_grid(theme):
    cells = ""
    for i, s in enumerate(SEED):
        on = i in PICKED
        sel = (f'<div class="sel on">{ic("check",14,"currentColor",3)}</div>' if on else '<div class="sel off"></div>')
        ring = '<div class="abs" style="inset:0;border-radius:inherit;box-shadow:inset 0 0 0 2.5px var(--accent);z-index:3"></div>' if on else ""
        cells += drawn(s, 114, 124, 14, big=False, inner=sel + ring)
    return page(theme, f'''<div class="abs sb acc" style="right:16px;top:64px;font-size:17px;color:var(--text2)">Skip</div>
<div class="abs" style="left:16px;right:16px;top:104px"><div class="display">Been to any of these?</div>
<div class="row t2" style="margin-top:8px;gap:6px;font-size:14px">{ic("pin",14,"var(--text2)",2)}Popular near you · <span class="sb" style="color:var(--text)">Brooklyn</span>{ic("chevdown",14,"var(--text2)",2)}</div></div>
<div class="abs grid" style="left:16px;right:16px;top:212px">{cells}</div>
<div class="abs cap t2" style="left:16px;top:750px;font-size:13px">Tap all you've been to. 5 picked.</div>
<div class="abs primary" style="left:16px;right:16px;bottom:30px;height:50px">Rank these 5</div>''')


def fr_face(theme):
    a, b = SEED[0], SEED[1]
    return page(theme, f'''{topbar("Quick face-off 1 of 3", 1/3)}
<div class="abs" style="left:16px;right:16px;top:124px"><div class="display">Lilia or Westlight?</div>
<div class="body t2" style="margin-top:6px;font-size:15px">Go with your gut.</div></div>
<div class="abs" style="left:16px;top:236px">{drawn(a, 174, 380, 20)}</div>
<div class="abs" style="left:203px;top:236px">{drawn(b, 174, 380, 20)}</div>
<div class="vs" style="left:173px;top:403px">vs</div>
<div class="abs acts" style="left:16px;top:648px"><span>Too tough</span><span>Skip</span></div>''')


def fr_top3(theme):
    def r(n, s, sub):
        return (f'<div class="lrow{" hl" if n == 1 else ""}" style="padding:11px 12px"><div class="rk" style="font-size:24px;{"color:var(--accent)" if n == 1 else ""}">{n}</div>'
                f'{drawn(s, 52, 52, 11, big=False).replace("font-size:15px", "font-size:0px").replace("font-size:11px", "font-size:0px")}'
                f'<div style="flex:1"><div style="font-family:{SERIF};font-weight:600;font-size:19px">{s["name"]}</div><div class="cap t2" style="margin-top:2px">{sub}</div></div></div>')
    rows = r(1, SEED[1], "Drinks · Williamsburg") + r(2, SEED[0], "Dinner · Williamsburg") + r(3, SEED[5], "Club · Greenpoint")
    return page(theme, f'''<div class="abs" style="left:16px;top:84px;z-index:1">{confetti(361, 140, seed=8, density=.9, skip_center=(0, 22, 300, 140))}</div>
<div class="abs" style="left:16px;right:16px;top:124px;z-index:2"><div class="over" style="color:var(--accent)">About 30 seconds</div>
<div class="display" style="margin-top:6px;font-size:40px">Your top 3</div>
<div class="body t2" style="margin-top:6px;font-size:15px">From 5 spots you've been to.</div></div>
<div class="abs" style="left:8px;right:8px;top:268px">{rows}</div>
<div class="abs row t2" style="left:16px;right:16px;top:528px;gap:8px;font-size:14px">{ic("sparkle",15,"var(--text2)",1.8)}We'll sharpen this as you log more</div>
<div class="abs cap t2" style="left:16px;right:16px;top:690px;font-size:13px;line-height:1.45">Your next night's spots climb against these.</div>
<div class="abs primary" style="left:16px;right:16px;bottom:30px;height:50px">Log a night</div>''')


def fr_city(theme):
    cities = ["New York", "Los Angeles", "Chicago", "London", "San Francisco", "Miami", "Austin"]
    rows = "".join(f'<div class="crow"><span style="flex:1">{c}</span>{ic("chevright",16,"var(--text2)",2)}</div>' for c in cities)
    return page(theme, f'''<div class="abs sb" style="right:16px;top:64px;font-size:17px;color:var(--text2)">Skip</div>
<div class="abs" style="left:16px;right:16px;top:104px"><div class="display">Where do you go out?</div>
<div class="body t2" style="margin-top:6px;font-size:15px">We'll show popular spots there. No location needed.</div></div>
<div class="abs" style="left:16px;right:16px;top:220px"><div class="field">{ic("search",17,"var(--text2)",2)}Search a city</div>
<div class="crow acc sb" style="margin-top:8px;gap:10px">{ic("nav",17,"var(--accent)",2)}<span style="flex:1">Use my location instead</span></div>{rows}</div>''')


# ------------------------------------------------------------------ rounds 1 and 2
CUR = {"loved": "Loved it", "fine": "It was fine", "meh": "Not great"}


def r1_gut(theme):
    s = S["Dante"]
    ch = "".join(f'<div class="choice" style="margin-bottom:10px;justify-content:center"><i style="background:var(--{b})"></i>{CUR[b]}</div>' for b in ("loved", "fine", "meh"))
    return page(theme, f'''<div class="abs" style="left:16px;top:66px"><div class="dots"><i class="on"></i><i class="on"></i><i></i><i></i><i></i><i></i><i></i><i></i></div></div>
<div class="abs" style="right:16px;top:60px;color:var(--text2)">{ic("x",20,"var(--text2)",2)}</div>
<div class="abs" style="left:16px;right:16px;top:150px;text-align:center"><div class="title" style="font-size:26px">Dante</div>
<div class="cap t2" style="margin-top:4px;font-size:13px">10 PM · Drinks · West Village</div>
<div class="body" style="margin-top:28px">How was it?</div></div>
<div class="abs" style="left:16px;right:16px;top:300px">{ch}</div>
<div class="abs primary" style="left:16px;right:16px;bottom:34px">Next</div>''')


def r1_compare(theme):
    def tc(s, sub):
        return (f'<div class="card" style="height:150px;padding:18px;display:flex;flex-direction:column;justify-content:flex-end;margin-bottom:12px">'
                f'<div class="title">{s["name"]}</div><div class="cap t2" style="margin-top:3px">{sub}</div></div>')
    return page(theme, f'''<div class="abs" style="left:16px;top:66px"><div class="dots"><i class="on"></i><i class="on"></i><i class="on"></i><i></i><i></i><i></i><i></i><i></i></div></div>
<div class="abs" style="right:16px;top:60px">{ic("x",20,"var(--text2)",2)}</div>
<div class="abs" style="left:16px;right:16px;top:130px"><div class="title" style="font-size:26px">Which was better?</div>
<div class="cap t2" style="margin-top:4px;font-size:13px">Question 1 of up to 3</div></div>
<div class="abs" style="left:16px;right:16px;top:220px">{tc(S["Dante"], "Tonight · Drinks · West Village")}<div class="cap t2" style="text-align:center;margin:-2px 0 10px">or</div>{tc(S["Tacos"], "Dinner · Chelsea Market · Dec 6")}</div>
<div class="abs acts" style="left:16px;top:640px"><span>Too tough</span><span>Skip</span></div>''')


def r2_showdown(theme):
    a, b = S["Dante"], S["Insa"]
    return page(theme, f'''<div class="abs" style="left:16px;top:66px"><div class="dots"><i class="on"></i><i class="on"></i><i class="on"></i><i class="on"></i><i></i><i></i><i></i></div></div>
<div class="abs" style="right:16px;top:60px">{ic("x",20,"var(--text2)",2)}</div>
<div class="abs" style="left:16px;right:16px;top:118px"><div class="over" style="color:var(--accent)">Tonight's showdown</div>
<div class="display" style="margin-top:6px">Dante vs Insa</div></div>
<div class="abs" style="left:16px;top:216px">{photo(a, 174, 340, 20)}</div>
<div class="abs" style="left:203px;top:216px">{photo(b, 174, 340, 20)}</div>
<div class="vs" style="left:173px;top:363px">vs</div>
<div class="abs acts" style="left:16px;top:584px"><span>Too tough</span><span>Skip</span></div>
<div class="abs primary" style="left:16px;right:16px;bottom:34px;opacity:.45">Next</div>''')


def r2_climb(theme):
    rows = lrow(1, "Insa", "loved", True, None, "New #1") + lrow(2, "Pis", "loved") + lrow(3, "Dante", "loved") + lrow(4, "Tacos", "loved")
    return page(theme, f'''<div class="abs" style="left:16px;top:66px"><div class="dots"><i class="on"></i><i class="on"></i><i class="on"></i><i class="on"></i><i class="on"></i><i class="on"></i><i></i></div></div>
<div class="abs" style="left:0;top:80px">{confetti(393, 260, seed=2, density=1.6, skip_center=(16, 90, 300, 180))}</div>
<div class="abs" style="left:16px;right:16px;top:180px;z-index:2"><div class="display" style="font-size:40px;color:var(--accent)">New #1!</div>
<div class="body t2" style="margin-top:4px;font-size:15px">Insa · #1 of 9</div></div>
<div class="abs" style="left:8px;right:8px;top:340px;z-index:2">{rows}</div>
<div class="abs primary" style="left:16px;right:16px;bottom:34px">Continue</div>''')


SCREENS = {
    "f01-gut-lucien": lambda: gut("light", "Lucien", 1, True),
    "f02-gut-insa": lambda: gut("light", "Insa", 3),
    "f03-showdown": lambda: showdown("light"),
    "f04-showdown-won": lambda: showdown("light", True),
    "f05-compare": lambda: compare("light"),
    "f06-climb-dante": lambda: climb_dante("light"),
    "f07-climb-new1": lambda: climb_insa("light"),
    "f08-night": lambda: night_faceoff("light"),
    "f09-saved": lambda: saved("light"),
    "s01-cap-estimate": lambda: cap_variant("light"),
    "s02-new1-reduce-motion": lambda: climb_insa("light", True),
    "d01-gut-lucien": lambda: gut("dark", "Lucien", 1, True),
    "d02-showdown": lambda: showdown("dark"),
    "d03-showdown-won": lambda: showdown("dark", True),
    "d04-climb-new1": lambda: climb_insa("dark"),
    "d05-first-run-grid": lambda: fr_grid("dark"),
    "fr1-grid": lambda: fr_grid("light"),
    "fr2-faceoff": lambda: fr_face("light"),
    "fr3-top3": lambda: fr_top3("light"),
    "fr4-city": lambda: fr_city("light"),
    "b01-band-copy": lambda: band_board("light"),
    "r1a-gut": lambda: r1_gut("light"),
    "r1b-compare": lambda: r1_compare("light"),
    "r2a-showdown": lambda: r2_showdown("light"),
    "r2b-climb": lambda: r2_climb("light"),
}
