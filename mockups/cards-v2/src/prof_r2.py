import sys; sys.path.insert(0, "/home/claude/lorework"); sys.path.insert(0, "/home/claude/cardwork")
from profile_cards import *
from render2 import render

def top(dark, stats=True):
    st = f'<div class="pad" style="margin-top:12px">{stats_strip(stats_cells())}</div>' if stats else ""
    return own_profile_row() + st

def opt_A(theme):
    dark = theme == "dark"
    cells = "".join(f'<div><div class="v num">{v}</div><div class="l">{l}</div></div>' for v, l in stats_cells())
    block = f'''<div class="pad row" style="gap:18px;align-items:flex-start;margin-top:18px">
  <div style="position:relative;transform:rotate(-2deg);margin:4px 0 0 4px">{poster(1, 186, chip=False, radius=10)}
    <div class="tape2" style="left:64px;top:-7px;width:58px;transform:rotate(-3deg)"></div></div>
  <div style="flex:1;padding-top:6px">
    <div class="row" style="gap:6px;color:var(--accent)">{ic("trophyfill",16,"var(--accent)",1.6)}<span class="body sb">#1 night</span><span class="cap t2">of 24</span></div>
    <div class="st2" style="margin-top:16px">{cells}</div>
    <div class="sbtn" style="margin-top:22px">{ic("share",16,"currentColor",2.2)}Share</div>
  </div></div>'''
    inner = f'''{top(dark, stats=False)}{block}
<div style="margin-top:18px">{badges_strip(dark)}</div><div style="margin-top:6px">{seg("Nights", OWN_SEG)}</div>
{listmeta("Your #1 is up top · 23 more")}<div class="pad">{night_card(2, NIGHTS[2])}</div>'''
    return frame(theme, inner)

def opt_B(theme):
    dark = theme == "dark"
    w = (361 - 9) / 2
    grid = "".join(poster(r, w, radius=10) for r in range(1, 7))
    inner = f'''{top(dark)}<div style="margin-top:14px">{badges_strip(dark)}</div><div style="margin-top:6px">{seg("Nights", OWN_SEG)}</div>
{listmeta("Your #1 is up top · 23 more")}
<div class="pad" style="display:flex;flex-wrap:wrap;gap:9px">{grid}</div>'''
    return frame(theme, inner)

def opt_C(theme):
    dark = theme == "dark"
    g = 6; s = (361 - 2 * g) / 3; big = 2 * s + g; sh = s * 1.5; bh = 2 * sh + g
    wall = f'''<div class="pad"><div style="display:flex;gap:{g}px">{poster(1, big, bh, chip_size=28, radius=10)}
<div style="display:flex;flex-direction:column;gap:{g}px">{poster(2, s, radius=8, chip_size=22)}{poster(3, s, radius=8, chip_size=22)}</div></div>
<div style="display:flex;gap:{g}px;margin-top:{g}px">{poster(4, s, radius=8, chip_size=22)}{poster(5, s, radius=8, chip_size=22)}{poster(6, s, radius=8, chip_size=22)}</div></div>'''
    inner = f'''{top(dark)}<div style="margin-top:14px">{badges_strip(dark)}</div><div style="margin-top:6px">{seg("Nights", OWN_SEG)}</div>
{listmeta("Your #1 is up top · 23 more")}{wall}'''
    return frame(theme, inner)

OPTS = (("A", opt_A), ("B", opt_B), ("C", opt_C))
if __name__ == "__main__":
    out = sys.argv[1] if len(sys.argv) > 1 else "/home/claude/cards-v2/p2"
    render([(f"{nm}-{t}", f(t)) for nm, f in OPTS for t in ("light", "dark")], out, w=393, h=852, scale=3)
