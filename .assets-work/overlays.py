"""Full-frame RGBA overlays for the App Preview edit (text pills and tap dots).

usage: python3 overlays.py <out_dir> <W> <H> <mode fill|fit> <spec.json>
spec.json: {"pills": [{"name", "text", "small"?, "cy"}],   cy = pill center as a fraction of H
            "taps":  [{"name", "sx", "sy"}]}                 sx, sy = source pixels (1320x2868)
"""
import json
import sys
from PIL import Image, ImageDraw, ImageFont

CREAM = (0xF3, 0xEE, 0xE6, 255)
INK = (0x1A, 0x16, 0x14, 255)
SUBC = (0x6F, 0x67, 0x5F, 255)
SRC_W, SRC_H = 1320, 2868
SS = 3


def ny(px):
    f = ImageFont.truetype("/System/Library/Fonts/NewYork.ttf", px)
    f.set_variation_by_axes([min(256, max(12, px / 3)), 600, 0])
    return f


def sf(px):
    f = ImageFont.truetype("/System/Library/Fonts/SFNS.ttf", px)
    f.set_variation_by_axes([100, 19, 400, 500])
    return f


def pill(W, H, text, small, cy):
    big = Image.new("RGBA", (W * SS, H * SS), (0, 0, 0, 0))
    d = ImageDraw.Draw(big)
    hf, sfnt = ny(54 * SS), sf(30 * SS)
    tw = d.textlength(text, font=hf)
    asc, desc = hf.getmetrics()
    th = 54 * SS * 1.1
    sw = d.textlength(small, font=sfnt) if small else 0
    sh = 30 * SS * 1.3 + 8 * SS if small else 0
    pw = max(tw, sw) + 2 * 36 * SS
    ph = th + sh + 2 * 20 * SS
    x0 = (W * SS - pw) / 2
    y0 = cy * H * SS - ph / 2
    # soft shadow
    shadow = Image.new("RGBA", big.size, (0, 0, 0, 0))
    ImageDraw.Draw(shadow).rounded_rectangle([x0, y0 + 6 * SS, x0 + pw, y0 + ph + 6 * SS], radius=24 * SS,
                                             fill=(0, 0, 0, 38))
    from PIL import ImageFilter
    shadow = shadow.filter(ImageFilter.GaussianBlur(10 * SS))
    big = Image.alpha_composite(big, shadow)
    d = ImageDraw.Draw(big)
    d.rounded_rectangle([x0, y0, x0 + pw, y0 + ph], radius=24 * SS, fill=CREAM)
    d.text((W * SS / 2, y0 + 20 * SS + th / 2), text, font=hf, fill=INK, anchor="mm")
    if small:
        d.text((W * SS / 2, y0 + 20 * SS + th + 8 * SS + 30 * SS * 1.3 / 2), small, font=sfnt, fill=SUBC,
               anchor="mm")
    img = big.resize((W, H), Image.LANCZOS)
    top, bottom = y0 / SS, (y0 + ph) / SS
    return img, top, bottom


def tap(W, H, mode, sx, sy):
    if mode == "fill":
        s = max(W / SRC_W, H / SRC_H)
    else:
        s = min(W / SRC_W, H / SRC_H)
    ox, oy = (W - SRC_W * s) / 2, (H - SRC_H * s) / 2
    x, y = ox + sx * s, oy + sy * s
    r = 44
    big = Image.new("RGBA", (W * SS, H * SS), (0, 0, 0, 0))
    d = ImageDraw.Draw(big)
    d.ellipse([(x - r) * SS, (y - r) * SS, (x + r) * SS, (y + r) * SS], fill=(40, 36, 34, 90),
              outline=(255, 255, 255, 220), width=4 * SS)
    return big.resize((W, H), Image.LANCZOS)


def main():
    out, W, H, mode, spec = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), sys.argv[4], sys.argv[5]
    spec = json.load(open(spec))
    for p in spec.get("pills", []):
        img, top, bottom = pill(W, H, p["text"], p.get("small"), p["cy"])
        assert top >= 150 and bottom <= H - 200, (p, top, bottom)
        img.save(f"{out}/{p['name']}.png")
        print(p["name"], "top", round(top), "bottom", round(bottom))
    for t in spec.get("taps", []):
        tap(W, H, mode, t["sx"], t["sy"]).save(f"{out}/{t['name']}.png")
        print(t["name"])


main()
