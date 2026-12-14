"""Name-only people ("Theo" with no profile): mockups at 393x852 @3x, light and dark.

Example people follow mockups/EXAMPLES.md. Theo is the person with no Lore account and no
contact card yet; Theo Lam is the card that turns up later. Gelasio stands in for New York,
Inter for SF. Run: python3 nop.py <outdir>
"""
import asyncio, os, sys
from playwright.async_api import async_playwright

SERIF = "'Gelasio','New York',Georgia,serif"
SANS = "'Inter',-apple-system,'SF Pro Text',Helvetica,sans-serif"
M = 20

CSS = """
*{box-sizing:border-box;margin:0;padding:0}
html,body{width:393px;height:852px;overflow:hidden}
body{font-family:%(SANS)s;-webkit-font-smoothing:antialiased;background:var(--bg);color:var(--text);font-size:15px;line-height:1.35;position:relative}
.light{--bg:#FFFFFF;--surface:#F5F5F7;--border:#DCDCE0;--field:#C9C9CF;--text:#1A1614;--text2:#6F675F;--accent:#C23B56;--onAccent:#FFF8F6;--wash:#FBEEF1;--statusink:#000;--dim:rgba(0,0,0,.32);--sheet:#F2F2F4}
.dark{--bg:#12100E;--surface:#1C1916;--border:#322C28;--field:#4A423D;--text:#F3EEE6;--text2:#A69C92;--accent:#F2A8B4;--onAccent:#1A1614;--wash:#3C242A;--statusink:#fff;--dim:rgba(0,0,0,.55);--sheet:#1E1C1B}
.status{position:absolute;left:0;right:0;top:0;height:54px;z-index:50;color:var(--statusink)}
.status .time{position:absolute;left:51px;top:18px;font-size:17px;font-weight:600}
.status .icons{position:absolute;right:28px;top:20px;display:flex;gap:6px;align-items:center}
.home{position:absolute;left:50%%;bottom:8px;width:134px;height:5px;margin-left:-67px;border-radius:3px;background:var(--text);z-index:60}
.wrap{position:absolute;left:%(M)spx;right:%(M)spx;top:64px;bottom:0}
h1{font-family:%(SERIF)s;font-weight:700;font-size:30px;line-height:1.15;letter-spacing:-.01em;margin-top:44px}
.sub{font-size:13px;color:var(--text2);margin-top:5px;line-height:1.35}
.field{margin-top:24px;height:44px;border:1px solid var(--field);border-radius:12px;background:var(--surface);display:flex;align-items:center;gap:8px;padding:0 12px;font-size:17px}
.field .ph{color:var(--text2)}
.field .x{margin-left:auto;width:18px;height:18px;border-radius:50%%;background:var(--text2);color:var(--bg);display:flex;align-items:center;justify-content:center;font-size:11px;font-weight:700}
.caret{display:inline-block;width:2px;height:20px;background:var(--accent);margin-left:1px;vertical-align:-4px}
.gt{font-size:13px;font-weight:600;color:var(--text2);margin-top:24px}
.gn{font-size:13px;color:var(--text2);margin-top:2px}
.r{display:flex;align-items:center;gap:12px;min-height:52px;margin-top:4px}
.r .tx{flex:1;min-width:0}
.r .t{font-size:17px;font-weight:600}
.r .d{font-size:13px;color:var(--text2);margin-top:1px}
.r .pl{width:26px;height:26px;border-radius:50%%;border:1.5px solid var(--text2);color:var(--text2);display:flex;align-items:center;justify-content:center;font-size:17px;line-height:1}
.c{border-radius:50%%;display:flex;align-items:center;justify-content:center;font-family:%(SERIF)s;font-weight:600;flex:none;position:relative}
.c.lore{background:var(--wash);color:var(--accent)}
.c.name{background:var(--surface);color:var(--text);border:1.5px dashed var(--field)}
.c.photo{background-size:cover;background-position:center}
.c .xb{position:absolute;right:-3px;top:-3px;width:18px;height:18px;border-radius:50%%;background:var(--text2);color:var(--bg);font-family:%(SANS)s;font-size:10px;font-weight:700;display:flex;align-items:center;justify-content:center;border:2px solid var(--bg)}
.faces{display:flex;gap:18px;margin-top:20px}
.face{width:52px;text-align:center}
.face .n{font-size:13px;margin-top:6px;white-space:nowrap}
.addname{display:flex;align-items:center;gap:8px;margin-top:16px;font-size:15px;color:var(--text2);min-height:44px}
.addname .p{width:22px;height:22px;border-radius:50%%;border:1.5px dashed var(--text2);display:flex;align-items:center;justify-content:center;font-size:14px}
.act{display:flex;align-items:center;gap:12px;min-height:48px;margin-top:12px;font-size:17px;font-weight:600}
.act .ic{width:36px;height:36px;border-radius:50%%;background:var(--surface);display:flex;align-items:center;justify-content:center;color:var(--text)}
.bottom{position:absolute;left:0;right:0;bottom:34px}
.primary{height:52px;border-radius:14px;background:var(--accent);color:var(--onAccent);font-size:17px;font-weight:600;display:flex;align-items:center;justify-content:center}
.primary.off{background:var(--surface);color:var(--text2)}
.skip{height:44px;display:flex;align-items:center;justify-content:center;font-size:17px;font-weight:600;color:var(--text2);margin-top:6px}
.card{margin-top:16px;border-radius:14px;background:var(--surface);padding:14px 14px 12px}
.card .t{font-size:15px;font-weight:600}
.card .d{font-size:13px;color:var(--text2);margin-top:2px}
.card .btns{display:flex;gap:8px;margin-top:12px}
.b1{height:34px;padding:0 16px;border-radius:17px;border:1.5px solid var(--text);font-size:15px;font-weight:600;display:flex;align-items:center}
.b2{height:34px;padding:0 12px;font-size:15px;font-weight:600;color:var(--text2);display:flex;align-items:center}
.line{display:flex;align-items:center;gap:6px;margin-top:10px;font-size:13px;color:var(--text2)}
.line u{color:var(--text);font-weight:600}
.link{font-size:13px;font-weight:600;color:var(--text);text-decoration:underline;margin-top:4px;display:inline-block}
.tag{font-size:11px;font-weight:700;letter-spacing:.06em;text-transform:uppercase;color:var(--accent)}
.dimmed{position:absolute;inset:0;background:var(--dim);z-index:70}
.share{position:absolute;left:0;right:0;bottom:0;height:500px;background:var(--sheet);border-radius:14px 14px 0 0;z-index:80;padding:16px}
.share .msg{background:var(--bg);border-radius:12px;padding:12px;font-size:15px;line-height:1.4}
.share .apps{display:flex;gap:18px;margin-top:22px}
.share .app{width:62px;text-align:center;font-size:11px}
.share .app .i{width:62px;height:62px;border-radius:15px;margin-bottom:6px}
.share .ppl{display:flex;gap:16px;margin-top:18px}
.share .pp{width:66px;text-align:center;font-size:11px}
.bar{position:absolute;left:0;right:0;top:0;height:104px;z-index:30;background:var(--bg)}
.bar .word{position:absolute;left:%(M)spx;top:60px;font-family:%(SERIF)s;font-style:italic;font-weight:600;font-size:28px;line-height:1}
.tabs{position:absolute;left:0;right:0;bottom:0;height:84px;background:var(--bg);border-top:.5px solid var(--border);z-index:30}
.tab{position:absolute;top:10px;width:110px;display:flex;flex-direction:column;align-items:center;gap:4px;font-size:11px;font-weight:600;color:var(--text2)}
.tab.on{color:var(--text)}
.plus{position:absolute;left:50%%;top:6px;margin-left:-24px;width:48px;height:48px;border-radius:50%%;background:var(--accent);color:var(--onAccent);display:flex;align-items:center;justify-content:center;font-size:28px}
.post{margin-top:16px;border-radius:16px;overflow:hidden;background:var(--surface)}
.post .img{height:300px;background:linear-gradient(160deg,#3b2433,#c2566b 55%%,#f0a868)}
.post .meta{padding:12px 14px}
.note{position:absolute;left:0;right:0;bottom:0;padding:10px 14px;font-size:12px;color:#fff;background:rgba(0,0,0,.72);z-index:90;font-family:%(SANS)s}
""" % dict(SANS=SANS, SERIF=SERIF, M=M)

STATUS = '''<div class="status"><div class="time">9:41</div><div class="icons">
<svg width="18" height="12" viewBox="0 0 18 12" fill="currentColor"><rect x="0" y="8" width="3" height="4" rx="1"/><rect x="5" y="5.5" width="3" height="6.5" rx="1"/><rect x="10" y="3" width="3" height="9" rx="1"/><rect x="15" y="0" width="3" height="12" rx="1"/></svg>
<svg width="27" height="13" viewBox="0 0 27 13"><rect x=".5" y=".5" width="23" height="12" rx="3.5" fill="none" stroke="currentColor" opacity=".4"/><rect x="2" y="2" width="20" height="9" rx="2" fill="currentColor"/></svg>
</div></div>'''

SEARCH = '<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" style="color:var(--text2)"><circle cx="11" cy="11" r="7"/><path d="m21 21-4.3-4.3"/></svg>'
CONTACTS = '<svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><circle cx="10" cy="8" r="4"/><path d="M3 21v-1a6 6 0 0 1 9-5.2"/><path d="M18 14v6"/><path d="M15 17h6"/></svg>'
CLOCK = '<svg width="10" height="10" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="3"><circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/></svg>'


def page(theme, body, note=None):
    n = f'<div class="note">{note}</div>' if note else ""
    return (f'<!doctype html><html><head><meta charset="utf-8"><style>{CSS}</style></head>'
            f'<body class="{theme}">{STATUS}{body}<div class="home"></div>{n}</body></html>')


def initials(name):
    w = [x for x in name.split() if x]
    return (w[0][0] + w[-1][0]).upper() if len(w) > 1 else w[0][0].upper()


def circ(name, kind="lore", d=40, x=False, badge=None):
    fs = d * 0.4
    xb = '<div class="xb">✕</div>' if x else ""
    bd = ""
    if badge:
        bd = (f'<div style="position:absolute;right:-2px;bottom:-2px;width:16px;height:16px;border-radius:50%;'
              f'background:var(--bg);display:flex;align-items:center;justify-content:center;color:var(--text2)">{badge}</div>')
    return f'<div class="c {kind}" style="width:{d}px;height:{d}px;font-size:{fs:.0f}px">{initials(name)}{xb}{bd}</div>'


def row(name, detail, kind="lore", plus=True):
    p = '<div class="pl">+</div>' if plus else ""
    return f'<div class="r">{circ(name, kind)}<div class="tx"><div class="t">{name}</div><div class="d">{detail}</div></div>{p}</div>'


def field(text=None, ph="Search friends or type a name"):
    if text is None:
        return f'<div class="field">{SEARCH}<span class="ph">{ph}</span></div>'
    return f'<div class="field">{SEARCH}<span>{text}<span class="caret"></span></span><div class="x">✕</div></div>'


def header(title="Who was there?", sub="Optional. Anyone not on Lore yet gets the night when they join."):
    return f'<h1>{title}</h1><div class="sub">{sub}</div>'


def face_row(people):
    out = ""
    for n, k in people:
        out += f'<div class="face">{circ(n, k, 52, x=True)}<div class="n">{n.split()[0]}</div></div>'
    return f'<div class="faces">{out}</div>'


def bottom(save_on=True, label="Save"):
    cls = "primary" if save_on else "primary off"
    return f'<div class="bottom"><div class="{cls}">{label}</div><div class="skip">Skip</div></div>'


def who(inner, save_on=False, label="Save"):
    return f'<div class="wrap">{header()}{inner}{bottom(save_on, label)}</div>'


def from_contacts():
    return f'<div class="act"><div class="ic">{CONTACTS}</div>From Contacts</div>'


def add_small(name):
    return f'<div class="addname"><div class="p">+</div>Add “{name}” as just a name</div>'


# ------------------------------------------------------------------ final frames (round 3)

def s1_search(theme):
    """Typing "Theo": your contacts, then your own Theo from past nights. He's reused, so there's
    no "just a name" row: one Theo per name in your nights."""
    inner = (field("Theo")
             + '<div class="gt">Your contacts</div><div class="gn">Not on Lore yet? They get the night when they join.</div>'
             + row("Theo Lam", "(555) 201-0144", "name")
             + '<div class="gt">From your nights</div>'
             + row("Theo", "On 3 of your nights", "name"))
    return page(theme, who(inner))


def s2_reuse(theme):
    """The first time: no Theo on your nights yet. The card comes first; "just a name" is the
    last, smaller row."""
    inner = (field("Theo")
             + '<div class="gt">Your contacts</div><div class="gn">Not on Lore yet? They get the night when they join.</div>'
             + row("Theo Lam", "(555) 201-0144", "name")
             + add_small("Theo"))
    return page(theme, who(inner))


def s3_link(theme):
    """Theo Lam picked from contacts: one tap links the Theo on your other nights."""
    inner = (face_row([("Sam", "lore"), ("Nia", "lore"), ("Theo Lam", "name")])
             + '<div class="card"><div class="t">Link Theo on 3 other nights?</div>'
               '<div class="d">Karaoke for Kemi, Rooftop till sunrise and 1 more.</div>'
               '<div class="btns"><div class="b1">Link</div><div class="b2">Someone else</div></div></div>'
             + field(None) + from_contacts())
    return page(theme, who(inner, save_on=True))


def s4_linked(theme):
    inner = (face_row([("Sam", "lore"), ("Nia", "lore"), ("Theo Lam", "name")])
             + '<div class="line">Theo is Theo Lam on 3 more nights. <u>Undo</u></div>'
             + field(None) + from_contacts())
    return page(theme, who(inner, save_on=True))


def s5_send(theme):
    """After saving: Theo has no number, so his row offers one quiet ask, to Sam who was there."""
    body = (f'<div class="wrap">{header("Send the night to Kemi and Theo", "They aren’t on Lore yet. Each gets their own link, so the night is waiting for them when they join.")}'
            f'<div class="r" style="margin-top:22px">{circ("Kemi Adeyemi", "name", 44, badge=CLOCK)}<div class="tx"><div class="t">Kemi Adeyemi</div><div class="d">(555) 201-0019</div></div></div>'
            f'<div class="r" style="align-items:flex-start;margin-top:10px">{circ("Theo", "name", 44, badge=CLOCK)}<div class="tx"><div class="t">Theo</div><div class="d">Gets a link to share</div>'
            f'<div class="link">Ask Sam for Theo’s number</div></div></div>'
            f'{bottom(True, "Send the night to Kemi and Theo")}</div>')
    return page(theme, body)


def s6_ask(theme):
    """The share sheet with the short message. Nothing is checked on a server."""
    base = s5_send(theme).split("<body")[1].split(">", 1)[1].rsplit("</body>", 1)[0]
    sheet = ('<div class="dimmed"></div><div class="share">'
             '<div style="font-size:13px;color:var(--text2);margin-bottom:8px">Message</div>'
             '<div class="msg">Hey Sam, do you have Theo’s number? I logged our night on Lore and want to send it to Theo.</div>'
             '<div class="ppl">'
             + "".join(f'<div class="pp">{circ(n, "lore", 58)}<div style="margin-top:6px">{n}</div></div>' for n in ["Sam Okafor", "Nia Brooks", "Jess Rivera", "Dev Patel"])
             + '</div><div class="apps">'
             + "".join(f'<div class="app"><div class="i" style="background:{c}"></div>{n}</div>' for n, c in [("Messages", "#34C759"), ("WhatsApp", "#25D366"), ("Mail", "#1E88FF"), ("Copy", "#8E8E93")])
             + '</div></div>')
    return f'<!doctype html><html><head><meta charset="utf-8"><style>{CSS}</style></head><body class="{theme}">{base}{sheet}</body></html>'


def s7_joined(theme):
    """Theo opened his link and joined. Only you see this, and only you decide."""
    body = ('<div class="bar"><div class="word">lore.</div></div>'
            '<div class="wrap" style="top:104px">'
            f'<div class="card" style="margin-top:8px"><div style="display:flex;gap:12px;align-items:center">{circ("Theo Lam", "lore", 40)}'
            '<div><div class="t">Theo Lam joined from Karaoke for Kemi</div>'
            '<div class="d">Is this the Theo from your other 2 nights?</div></div></div>'
            '<div class="btns" style="margin-left:52px"><div class="b1">Link</div><div class="b2">Someone else</div></div></div>'
            f'<div class="post"><div class="img"></div><div class="meta"><div style="font-family:{SERIF};font-weight:700;font-size:20px">Last call at Smalls</div>'
            '<div class="d" style="font-size:13px;color:var(--text2);margin-top:2px">Nia Brooks · with Sam and Dev</div></div></div></div>'
            '<div class="tabs"><div class="tab on" style="left:28px">Feed</div><div class="plus">+</div><div class="tab" style="right:28px">Profile</div></div>')
    return page(theme, body)


# ------------------------------------------------------------------ rounds 1 and 2 (for the rounds sheet)

def r1_search(theme):
    """Round 1: everything at once. Big "+ Add" row on top, a status line per row, a duplicate warning."""
    inner = (field("Theo")
             + f'<div class="act" style="margin-top:16px"><div class="ic">+</div>Add “Theo”</div>'
             + '<div class="gt">Your contacts</div><div class="gn">Not on Lore yet? They get the night when they join.</div>'
             + row("Theo Lam", "(555) 201-0144 · not on Lore · tap to add with number", "name")
             + '<div class="gt">Recent</div>'
             + row("Theo", "On 3 of your nights · no profile yet · last Fri", "name")
             + '<div class="card"><div class="t">⚠︎ You already have a Theo</div><div class="d">Adding “Theo” again makes a second person. Pick the one above, or add a contact.</div></div>')
    return page(theme, who(inner), note="Round 1: add-first, 3 lines per row, a warning card")


def r1_link(theme):
    inner = (face_row([("Sam", "lore"), ("Nia", "lore"), ("Theo Lam", "name")])
             + '<div class="card"><div class="tag">Possible match</div><div class="t" style="margin-top:4px">Theo Lam might be the Theo on these nights</div>'
               + "".join(f'<div class="line">☐ {t}</div>' for t in ["Karaoke for Kemi · Nov 21", "Rooftop till sunrise · Oct 4", "Jazz at midnight, pizza at 3 · Sep 12"])
               + '<div class="btns"><div class="b1">Link selected</div><div class="b2">Review</div><div class="b2">Dismiss</div></div></div>'
             + field(None))
    return page(theme, who(inner, save_on=True), note="Round 1: checklist of nights, 3 buttons")


def r1_joined(theme):
    body = ('<div class="bar"><div class="word">lore.</div></div><div class="wrap" style="top:104px">'
            '<div class="card" style="margin-top:8px"><div class="tag">Theo joined Lore 🎉</div>'
            '<div class="t" style="margin-top:4px">Theo Lam claimed your night Karaoke for Kemi</div>'
            '<div class="d">We found 2 more nights with a Theo. Sam and Nia may also know him. Link all and tell Sam?</div>'
            '<div class="btns"><div class="b1">Link all</div><div class="b1">Review nights</div><div class="b2">Later</div></div></div></div>'
            '<div class="tabs"><div class="tab on" style="left:28px">Feed</div><div class="plus">+</div><div class="tab" style="right:28px">Profile</div></div>')
    return page(theme, body, note="Round 1: banner, emoji, “we found”, tells friends")


def r2_search(theme):
    inner = (field("Theo")
             + '<div class="gt">Your contacts</div>' + row("Theo Lam", "(555) 201-0144", "name")
             + '<div class="gt">Recent</div>' + row("Theo", "On 3 of your nights · no profile", "name")
             + f'<div class="act"><div class="ic">+</div>Add “Theo”</div>')
    return page(theme, who(inner), note="Round 2: add moves last, but still full size")


def r2_link(theme):
    inner = (face_row([("Sam", "lore"), ("Nia", "lore"), ("Theo Lam", "name")])
             + '<div class="card"><div class="t">Is Theo Lam the Theo on 3 of your other nights?</div>'
               '<div class="d">Karaoke for Kemi, Rooftop till sunrise, Jazz at midnight, pizza at 3</div>'
               '<div class="btns"><div class="b1">Yes, link all 3</div><div class="b2">Choose</div><div class="b2">No</div></div></div>'
             + field(None))
    return page(theme, who(inner, save_on=True), note="Round 2: one question, still 3 buttons")


FRAMES = {
    "s1-search-theo": s1_search, "s2-search-first-time": s2_reuse, "s3-link-offer": s3_link, "s4-linked": s4_linked,
    "s5-send-ask": s5_send, "s6-ask-share": s6_ask, "s7-joined-confirm": s7_joined,
    "r1-search": r1_search, "r1-link": r1_link, "r1-joined": r1_joined, "r2-search": r2_search, "r2-link": r2_link,
}


async def main(out):
    os.makedirs(out, exist_ok=True)
    async with async_playwright() as p:
        b = await p.chromium.launch()
        pg = await b.new_page(viewport={"width": 393, "height": 852}, device_scale_factor=3)
        for name, fn in FRAMES.items():
            themes = ["light", "dark"] if name.startswith("s") else ["light"]
            for th in themes:
                await pg.set_content(fn(th))
                await pg.wait_for_timeout(60)
                await pg.screenshot(path=f"{out}/{name}-{th}.jpg", type="jpeg", quality=88)
        await b.close()


if __name__ == "__main__":
    asyncio.run(main(sys.argv[1] if len(sys.argv) > 1 else "screens"))
