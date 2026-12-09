"""Compose App Store screenshots: cream background, headline + subline, device frame.

usage: python3 compose.py <kind> <raw_dir> <out_dir>
kind: iphone69 (1320x2868), iphone63 (1206x2622), ipad13 (2064x2752)
Raw captures are <raw_dir>/1.png .. 6.png (simulator screenshots).
"""
import sys
from PIL import Image, ImageDraw, ImageFont

BG = (0xF3, 0xEE, 0xE6)
HEAD = (0x1A, 0x16, 0x14)
SUB = (0x6F, 0x67, 0x5F)
NY = "/System/Library/Fonts/NewYork.ttf"
SF = "/System/Library/Fonts/SFNS.ttf"

SHOTS = [
    ("Every night out, ranked.", "Log your nights and see where each one lands."),
    ("Log every stop.", "Dinner, drinks, the late one."),
    ("Which was better?", "No stars. You just pick."),
    ("See where it landed.", "Your list sorts itself."),
    ("See where your friends go.", "Their nights show up in your feed."),
    ("Invite-only in NYC.", "Got a code from a friend? You're in."),
]

SS = 4  # supersampling for shape edges


def font_ny(px):
    f = ImageFont.truetype(NY, px)
    # axes: Optical Size, Weight, GRAD
    f.set_variation_by_axes([min(256, max(12, px / 3)), 600, 0])
    return f


def font_sf(px):
    f = ImageFont.truetype(SF, px)
    # axes: Width, Optical Size, GRAD, Weight. "Text" optical size, medium weight.
    f.set_variation_by_axes([100, 19, 400, 500])
    return f


def wrap(draw, text, font, max_w):
    words = text.split()
    lines, cur = [], ""
    for w in words:
        t = (cur + " " + w).strip()
        if draw.textlength(t, font=font) <= max_w or not cur:
            cur = t
        else:
            lines.append(cur)
            cur = w
    if cur:
        lines.append(cur)
    return lines


def balanced(draw, text, font, max_w):
    """Wrap, then rebalance a 2-line result so the lines are close in length."""
    lines = wrap(draw, text, font, max_w)
    if len(lines) != 2:
        return lines
    words = text.split()
    best, best_d = lines, None
    for i in range(1, len(words)):
        a, b = " ".join(words[:i]), " ".join(words[i:])
        wa, wb = draw.textlength(a, font=font), draw.textlength(b, font=font)
        if max(wa, wb) > max_w:
            continue
        d = abs(wa - wb)
        if best_d is None or d < best_d:
            best, best_d = [a, b], d
    return best


def rr_mask(w, h, r):
    """Anti-aliased rounded-rect mask of size (w, h)."""
    big = Image.new("L", (w * SS, h * SS), 0)
    ImageDraw.Draw(big).rounded_rectangle([0, 0, w * SS - 1, h * SS - 1], radius=r * SS, fill=255)
    return big.resize((w, h), Image.LANCZOS)


def paste_rr(canvas, x, y, w, h, r, color):
    layer = Image.new("RGB", (w, h), color)
    canvas.paste(layer, (x, y), rr_mask(w, h, r))


def draw_text(canvas, head, sub, cfg):
    d = ImageDraw.Draw(canvas)
    W = canvas.width
    hf = font_ny(cfg["head_px"])
    sf = font_sf(cfg["sub_px"])
    max_w = W - 2 * cfg["margin"]
    y = cfg["top"]
    lines = balanced(d, head, hf, max_w)
    assert len(lines) <= 2, (head, lines)
    lh = round(cfg["head_px"] * 1.05)
    for ln in lines:
        d.text((W / 2, y), ln, font=hf, fill=HEAD, anchor="ma")
        y += lh
    y += cfg["gap"]
    slines = balanced(d, sub, sf, max_w)
    slh = round(cfg["sub_px"] * 1.25)
    for ln in slines:
        d.text((W / 2, y), ln, font=sf, fill=SUB, anchor="ma")
        y += slh
    return y


def iphone(canvas, shot, s, frame_top):
    W = canvas.width
    SW = round(1000 * s)
    SH = round(SW * shot.height / shot.width)
    bez = round(17 * s)    # black glass border
    rim = round(11 * s)    # titanium band
    R = round(128 * s)     # screen corner radius
    fw, fh = SW + 2 * (bez + rim), SH + 2 * (bez + rim)
    fx = (W - fw) // 2
    fy = frame_top
    # side buttons (behind the frame): left action + volume, right side button
    btn = (0x2E, 0x2D, 0x2C)
    bw = round(7 * s)
    for (top, ln) in [(0.185, 0.045), (0.255, 0.075), (0.345, 0.075)]:
        paste_rr(canvas, fx - bw + 2, fy + round(fh * top), bw + 6, round(fh * ln), round(3 * s), btn)
    for (top, ln) in [(0.27, 0.115), (0.56, 0.07)]:
        paste_rr(canvas, fx + fw - 8, fy + round(fh * top), bw + 6, round(fh * ln), round(3 * s), btn)
    # titanium: light outer edge, darker band
    paste_rr(canvas, fx, fy, fw, fh, R + bez + rim, (0x5C, 0x59, 0x56))
    e = max(2, round(3 * s))
    paste_rr(canvas, fx + e, fy + e, fw - 2 * e, fh - 2 * e, R + bez + rim - e, (0x34, 0x32, 0x30))
    # black glass
    paste_rr(canvas, fx + rim, fy + rim, fw - 2 * rim, fh - 2 * rim, R + bez, (0x07, 0x07, 0x08))
    # screen
    scr = shot.convert("RGB").resize((SW, SH), Image.LANCZOS)
    canvas.paste(scr, (fx + rim + bez, fy + rim + bez), rr_mask(SW, SH, R))
    return fy + fh


def ipad(canvas, shot, screen_w, frame_top):
    W = canvas.width
    SW = screen_w
    SH = round(SW * shot.height / shot.width)
    bez = 46
    rim = 10
    R = 34
    fw, fh = SW + 2 * (bez + rim), SH + 2 * (bez + rim)
    fx = (W - fw) // 2
    fy = frame_top
    btn = (0x2E, 0x2D, 0x2C)
    # top button (right end of the top edge) and volume buttons on the right edge
    paste_rr(canvas, fx + fw - 330, fy - 7, 150, 14, 5, btn)
    paste_rr(canvas, fx + fw - 7, fy + 230, 14, 120, 5, btn)
    paste_rr(canvas, fx + fw - 7, fy + 370, 14, 120, 5, btn)
    paste_rr(canvas, fx, fy, fw, fh, R + bez + rim, (0x5C, 0x59, 0x56))
    paste_rr(canvas, fx + 3, fy + 3, fw - 6, fh - 6, R + bez + rim - 3, (0x34, 0x32, 0x30))
    paste_rr(canvas, fx + rim, fy + rim, fw - 2 * rim, fh - 2 * rim, R + bez, (0x07, 0x07, 0x08))
    scr = shot.convert("RGB").resize((SW, SH), Image.LANCZOS)
    canvas.paste(scr, (fx + rim + bez, fy + rim + bez), rr_mask(SW, SH, R))
    return fy + fh


def main():
    kind, raw, out = sys.argv[1], sys.argv[2], sys.argv[3]
    only = set(sys.argv[4].split(",")) if len(sys.argv) > 4 else None
    for i, (head, sub) in enumerate(SHOTS, start=1):
        if only and str(i) not in only:
            continue
        shot = Image.open(f"{raw}/{i}.png")
        if kind in ("iphone69", "iphone63"):
            W, H = (1320, 2868) if kind == "iphone69" else (1206, 2622)
            s = W / 1320
            canvas = Image.new("RGB", (W, H), BG)
            cfg = dict(head_px=round(120 * s), sub_px=round(52 * s), top=round(150 * s),
                       margin=round(80 * s), gap=round(28 * s))
            text_bottom = draw_text(canvas, head, sub, cfg)
            bottom = iphone(canvas, shot, s, round(640 * s))
        else:
            W, H = 2064, 2752
            canvas = Image.new("RGB", (W, H), BG)
            cfg = dict(head_px=136, sub_px=60, top=150, margin=120, gap=32)
            text_bottom = draw_text(canvas, head, sub, cfg)
            bottom = ipad(canvas, shot, 1500, 600)
        name = f"{out}/{i:02d}-{['nights','stops','compare','reveal','feed','signup'][i-1]}.png"
        canvas.save(name, optimize=True)
        print(name, canvas.size, canvas.mode, "text_bottom", text_bottom, "frame_bottom", bottom)


main()
