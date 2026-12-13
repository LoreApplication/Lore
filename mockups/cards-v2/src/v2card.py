"""Share card v2 (bigger photos): one renderer for the current #185 layout and the new layouts.

Reuses build.py's CSS, tape, sparkle, wordmark, blurred background and palette, and draws the
header, ticket, route and receipt the way PR #185's ShareCard.swift does (positions in 1080x1920
mockup pixels).
"""
import sys
sys.path.insert(0, "/home/claude/cardwork")
import build as B
from build import L, D, SERIF, SANS, WORK, ACCENT_RGB, TAPE, TAPE_R, tape, spark, wordmark

# Stops as the #185 CI fixtures have them (Lucien has no time).
STOPS4 = [("Los Tacos No. 1", "7:40 PM"), ("High Line", "9:15 PM"), ("Dante", "10:30 PM"), ("Lucien", None)]
STOPS7 = STOPS4 + [("Smalls Jazz Club", "11:45 PM"), ("Joe's Pizza", "1:10 AM"), ("Washington Sq", "2:00 AM")]
SHORT = "Tacos and a long walk"
LONG = "The night we tried every bar on Bleecker Street and still ended up at the diner"

CSS = f"""
.ticket-wrap{{position:absolute;filter:drop-shadow(0 18px 26px rgba(0,0,0,.6)) drop-shadow(0 2px 2px rgba(0,0,0,.4));z-index:40}}
.ticket{{width:270px;height:420px;background:{L['accent']};color:{L['onAccent']};position:relative;border-radius:10px;
  -webkit-mask:radial-gradient(circle at 0 300px,transparent 20px,#000 21px) left/51% 100% no-repeat,radial-gradient(circle at 100% 300px,transparent 20px,#000 21px) right/51% 100% no-repeat;
  background-image:linear-gradient(160deg,rgba(255,255,255,.10),rgba(0,0,0,.12)),url(file://{WORK}/grain.png);background-blend-mode:normal,overlay}}
.ticket .perf{{position:absolute;left:26px;right:26px;top:299px;border-top:4px dotted rgba(255,248,246,.55)}}
.hdr{{position:absolute;left:70px;top:186px;width:690px;display:flex;flex-direction:column;z-index:30}}
.route{{position:absolute;left:70px;width:960px;z-index:30}}
.trail{{display:flex;flex-wrap:wrap;column-gap:12px;row-gap:0;align-items:baseline}}
.trail .it{{white-space:nowrap;display:inline-flex;align-items:baseline}}
.trail .t{{font-family:{SANS};font-weight:600;font-size:26px;color:{D['accent']};font-variant-numeric:tabular-nums;position:relative;top:-4px;margin-right:10px}}
.trail .nm{{font-family:{SERIF};font-style:italic;font-weight:500;font-size:46px;line-height:1.4;color:{D['text']}}}
.trail .arr{{color:{D['accent']};margin-left:12px;font-size:40px}}
"""

FIT_JS = """
<script>
function fit(){
  // header: the title shrinks (down to half) until the header fits its box, like minimumScaleFactor(0.5)
  const h=document.querySelector('.hdr'); const t=document.querySelector('.hdr .ttl');
  if(h&&t){ const max=+h.dataset.max; let s=+t.dataset.size;
    while((h.scrollHeight>max || t.offsetHeight>s*1.02*3.2) && s>t.dataset.size*0.5){ s-=2; t.style.fontSize=s+'px'; } }
  // route: as many stops as fit (6, 4, 3, 2), the rest become "+N more"
  const r=document.querySelector('.route');
  if(r){ const max=+r.dataset.max; const its=[...r.querySelectorAll('.trail .it')]; const more=r.querySelector('.more');
    const total=+r.dataset.total;
    for(const n of [6,4,3,2]){
      its.forEach((e,i)=>{e.style.display=i<n?'inline-flex':'none'; const a=e.querySelector('.arr'); if(a) a.style.display=(i<Math.min(n,total)-1||total>n)?'inline':'none';});
      if(more){ more.style.display = total>n ? 'inline' : 'none'; more.textContent='+'+(total-n)+' more'; }
      if(r.offsetHeight<=max) break; }
  }
}
document.fonts.ready.then(fit);
</script>"""


def pol(photo_url, name, time, x, y, pw, ph, rot, cap=46, tapes=(), led=False, z=1, show_time=True, shadow=None, led_style='', ph_pos='center', cap_center=False, led_text="12 06 '26"):
    shadow = shadow or "0 2px 3px rgba(0,0,0,.35),0 26px 44px rgba(0,0,0,.55)"
    bottom = int(cap * 1.9)
    ledtxt = f'<div class="led" style="{led_style}">{led_text}</div>' if led else ""
    tm = (f'<span class="cap num" style="font-size:{int(cap*.5)}px;color:{L["textSecondary"]}">{time}</span>'
          if (show_time and time) else "")
    return f'''<div class="pol" style="left:{x}px;top:{y}px;width:{pw+40}px;height:{ph+20+bottom}px;transform:rotate({rot}deg);box-shadow:{shadow};z-index:{z}">
  <div class="ph" style="width:{pw}px;height:{ph}px;background-image:url({photo_url});background-position:{ph_pos}">{ledtxt}</div>
  <div class="pc" style="{'justify-content:center' if cap_center else ''}"><span class="it" style="font-size:{cap}px;line-height:1;overflow:hidden;text-overflow:ellipsis">{name}</span>{tm}</div>{''.join(tapes)}</div>'''


def ticket(score="9.4", left=772, top=250, rot=6, scale=1.0, admit='Dec 6, 2026'):
    if score[0].isdigit():
        mid = (f'<div class="serif abs num" style="top:78px;width:100%;text-align:center;font-size:146px;line-height:1">{score}</div>'
               f'<div class="cap abs" style="top:236px;width:100%;text-align:center;font-size:26px;opacity:.9">out of 10</div>')
    else:
        mid = f'<div class="serif abs" style="top:120px;width:100%;text-align:center;font-size:64px;line-height:1.05;white-space:nowrap">{score}</div>'
    return f'''<div class="ticket-wrap" style="left:{left}px;top:{top}px;transform:rotate({rot}deg) scale({scale});transform-origin:top left"><div class="ticket">
      <div class="cap abs" style="top:36px;width:100%;text-align:center;font-size:24px;font-weight:600;opacity:.9">Night score</div>{mid}
      <div class="perf"></div>
      <div class="cap abs" style="top:326px;width:100%;text-align:center;font-size:22px;line-height:1.5;font-weight:600">Admit two<br><span style="opacity:.75;font-weight:500">{admit}</span></div>
    </div></div>'''


def header(title, max_h=550, size=100, top=186, width=690, date='Sun, Dec 6, 2026', who='Sam', show_wordmark=True):
    return f'''<div class="hdr" data-max="{max_h}" style="top:{top}px;width:{width}px;max-height:none">
  <div style="visibility:{'visible' if show_wordmark else 'hidden'}">{wordmark(D["text"], 68)}</div>
  <div class="cap" style="font-size:28px;color:{D["textSecondary"]};margin-top:9px">{date}</div>
  <div class="serif ttl" data-size="{size}" style="font-size:{size}px;line-height:1.02;letter-spacing:-.01em;color:{D["text"]};margin-top:12px">{title}</div>
  {f'<div class="it" style="font-size:62px;line-height:1.2;color:{D["accent"]};white-space:nowrap">with {who}</div>' if who else ''}</div>'''


def route(stops, top, max_h=340, label=True):
    items = "".join(
        f'<span class="it">{f"<span class=t>{t}</span>" if t else ""}<span class="nm">{nm}</span><span class="arr">→</span></span>'
        for nm, t in stops)
    lab = (f'<div class="cap" style="font-size:24px;font-weight:600;color:{D["textSecondary"]};margin-bottom:6px">The route</div>'
           if label else "")
    return f'''<div class="route" data-max="{max_h}" data-total="{len(stops)}" style="top:{top}px">{lab}
      <div class="trail">{items}<span class="nm more" style="color:{D['textSecondary']};font-family:{SERIF};font-style:italic;font-size:46px;line-height:1.4;display:none"></span></div></div>'''


def background(main_idx):
    if main_idx is None:
        return ("", f"background:{D['background']};background-image:radial-gradient(ellipse 900px 700px at 10% 8%,rgba({ACCENT_RGB},.22),transparent 70%),"
                f"radial-gradient(ellipse 800px 900px at 100% 70%,rgba({ACCENT_RGB},.30),transparent 70%),"
                f"radial-gradient(ellipse 700px 500px at 30% 100%,rgba(242,168,180,.10),transparent 70%)")
    b = [B.blurred_bg(main_idx),
         '<div class="abs" style="inset:0;background:radial-gradient(ellipse 120% 90% at 50% 55%,transparent 40%,rgba(8,5,4,.65) 100%)"></div>',
         '<div class="abs" style="inset:0;background:linear-gradient(180deg,rgba(10,6,5,.55) 0%,rgba(10,6,5,.15) 36%,rgba(10,6,5,0) 60%,rgba(10,6,5,.55) 88%)"></div>']
    return "".join(b), f"background:{B.PAL[main_idx]['dark'][2]}"


def card(picks, layout, title=SHORT, stops=STOPS4, score="9.4", ticket_pos=None, header_max=550,
         route_top=1530, route_max=340, extra="", date='Sun, Dec 6, 2026', who='Sam', admit='Dec 6, 2026', show_wordmark=True):
    """picks: photo indices (B.URL keys), main first. layout(picks, stops) -> html of the photos."""
    bg_html, bgstyle = background(picks[0] if picks else None)
    tp = ticket_pos or dict(left=772, top=250, rot=6)
    body = [bg_html, header(title, header_max, date=date, who=who, show_wordmark=show_wordmark), ticket(score, admit=admit, **tp), spark(1000, 210, 40, D["accent"], 41)]
    body.append(layout(picks, stops))
    if picks:
        body.append(route(stops, route_top, route_max))
    body.append(extra)
    body.append('<div class="grain" style="opacity:.32"></div>')
    return B.page(CSS, "".join(body) + FIT_JS, bgstyle)


def stop_of(i, stops):
    return stops[i] if i < len(stops) else ("", None)


# ---------------------------------------------------------------- the current (#185) layout, from ShareCard.swift
def layout_185(picks, stops):
    U = B.URL
    n = len(picks)
    out = []

    def P(k, x, y, pw, ph, rot, cap, tapes, main=False, z=1):
        i = picks[k]
        nm, t = stop_of(i, stops)
        out.append(pol(U[i], nm, t, x, y, pw, ph, rot, cap, tapes, led=main, z=z, show_time=main))

    if n == 1:
        P(0, 190, 770, 600, 610, -2.5, 52, [tape(230, -26, 180, -3), tape(-36, 560, 120, -40, TAPE_R)], True, 5)
        out.append(spark(80, 900, 44, D["accent"], 30))
    elif n == 2:
        P(1, 696, 1000, 270, 280, 8, 36, [tape(100, -22, 110, 6, TAPE_R)], z=2)
        P(0, 70, 760, 560, 600, -3, 50, [tape(210, -26, 170, -3)], True, 5)
        out.append(spark(820, 860, 44, D["accent"], 30))
    elif n >= 3:
        sides = [(68, 780, -8, [tape(70, -22, 110, -6)]), (774, 830, 7, [tape(70, -22, 110, 5, TAPE_R)]),
                 (64, 1140, 5, [tape(-24, 30, 90, -45)])]
        if n == 3:
            sides = [(68, 930, -7, [tape(70, -22, 110, -6)]), (774, 830, 7, [tape(70, -22, 110, 5, TAPE_R)])]
        for k in range(1, n):
            x, y, r, tp = sides[k - 1]
            P(k, x, y, 200, 200, r, 32, tp, z=2)
        P(0, 270, 760, 460, 540, -2.5, 48, [tape(180, -26, 160, -3), tape(-34, 470, 110, 50, TAPE_R)], True, 5)
        out.append(spark(880, 1300, 40, D["accent"], 30))
    return "".join(out)


def layout_receipt(picks, stops):
    """The 0-photo receipt, unchanged from #185."""
    rows = "".join(
        f'<div style="display:flex;margin:14px 0"><span style="color:{L["textSecondary"]};width:170px">{t or ""}</span><span>{nm}</span></div>'
        for nm, t in stops[:6])
    zig = ",".join(f"{100-j*2.5:.1f}% {96 + (2 if j % 2 else 0):.0f}%" for j in range(41))
    hr = f'<div style="border-top:3px dashed {L["fieldBorder"]};margin:26px 0 14px"></div>'
    words = ["One", "Two", "Three", "Four", "Five", "Six", "Seven"]
    return f'''<div class="abs" style="left:150px;top:720px;width:780px;transform:rotate(-2.5deg);filter:drop-shadow(0 26px 36px rgba(0,0,0,.6));z-index:5">
      <div class="cap num" style="background:{L['surface']} url(file://{WORK}/paper.png);background-blend-mode:multiply;padding:52px 54px 90px;font-size:30px;color:{L['text']};clip-path:polygon(0 0,100% 0,100% 96%,{zig},0 96%)">
        <div style="display:flex;justify-content:center">{wordmark(L['text'], 56)}</div>
        <div style="text-align:center;font-size:24px;color:{L['textSecondary']};margin-top:10px">Night receipt · Sun, Dec 6, 2026</div>
        {hr}{rows}{hr}
        <div style="display:flex;justify-content:space-between"><span>Stops</span><span>{len(stops)}</span></div>
        <div style="display:flex;justify-content:space-between;margin-top:14px"><span>With</span><span>Sam</span></div>
        <div style="display:flex;justify-content:space-between;align-items:baseline;margin-top:18px"><span class="serif" style="font-size:40px">Night score</span>
          <span class="serif" style="font-size:52px;color:{L['accent']};position:relative">9.4<svg style="position:absolute;left:-34px;top:-14px" width="150" height="96" viewBox="0 0 150 96"><path d="M80 10 C130 8 146 40 136 60 C124 84 60 92 28 80 C4 70 4 40 26 24 C46 10 90 4 120 16" stroke="{L['accent']}" stroke-width="4" fill="none" stroke-linecap="round"/></svg></span></div>
        <div style="text-align:center;margin-top:34px;font-size:22px;color:{L['textSecondary']}">Thank you. Come again.</div>
      </div>{tape(300, -30, 190, -2)}</div>
      <div class="abs it" style="left:70px;top:1560px;width:940px;text-align:center;font-size:44px;color:{D["textSecondary"]};z-index:30">{words[len(stops)-1]} stop{"s" if len(stops) > 1 else ""}, one night</div>
      {spark(960, 900, 40, D["accent"], 30)}'''
