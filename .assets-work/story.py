"""Share cards: crop the clean 1080x1920 card from a simulator screenshot, then build the
Instagram Story mockup (cream background, card at 66%, text sticker, link-sticker placeholder).

usage: python3 story.py <raw_screenshot.png> <n> <out_dir>
"""
import sys
from PIL import Image, ImageDraw, ImageFilter, ImageFont

CREAM = (0xF3, 0xEE, 0xE6)
INK = (0x1A, 0x16, 0x14)
ACCENT = (0xC0, 0x3A, 0x55)
SS = 3

STICKERS = {
    1: ("Logging tonight on Lore.\nLet's see if it beats last year.", "My code: [CODE]"),
    2: ("Ranked #2 of my nights out.", "It's invite-only in NYC.\nMy code: [CODE]"),
    3: ("Every night out, ranked.", "My code: [CODE]"),
}
NAMES = {1: "scatter-light-nye", 2: "column-light-tacos", 3: "stack-dark-birthday"}


def sf(px, wght):
    f = ImageFont.truetype("/System/Library/Fonts/SFNS.ttf", px)
    f.set_variation_by_axes([100, 28, 400, wght])
    return f


def wrap(d, text, font, max_w):
    if "\n" in text:
        return [ln for part in text.split("\n") for ln in wrap(d, part, font, max_w)]
    lines, cur = [], ""
    for w in text.split():
        t = (cur + " " + w).strip()
        if d.textlength(t, font=font) <= max_w or not cur:
            cur = t
        else:
            lines.append(cur)
            cur = w
    return lines + ([cur] if cur else [])


def shadowed(canvas, box, radius, fill, blur=14, alpha=45, dy=6):
    x0, y0, x1, y1 = box
    sh = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    ImageDraw.Draw(sh).rounded_rectangle([x0, y0 + dy, x1, y1 + dy], radius=radius, fill=(0, 0, 0, alpha))
    canvas.alpha_composite(sh.filter(ImageFilter.GaussianBlur(blur)))
    ImageDraw.Draw(canvas).rounded_rectangle(box, radius=radius, fill=fill)


def main():
    raw, n, out = sys.argv[1], int(sys.argv[2]), sys.argv[3]
    shot = Image.open(raw).convert("RGB")
    assert shot.size == (1320, 2868), shot.size
    card = shot.crop((120, 474, 1200, 2394))
    assert card.size == (1080, 1920)
    clean = f"{out}/share-card-{n}-{NAMES[n]}.png"
    card.save(clean, optimize=True)

    W, H = 1080 * SS, 1920 * SS
    c = Image.new("RGBA", (W, H), CREAM + (255,))
    small = card.resize((713 * SS, 1267 * SS), Image.LANCZOS)
    # card with rounded corners and a soft shadow, at x=184..896, y=270..1536
    mask = Image.new("L", small.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, small.width - 1, small.height - 1], radius=28 * SS, fill=255)
    shadowed(c, (184 * SS, 270 * SS, (184 + 713) * SS, (270 + 1267) * SS), 28 * SS, CREAM + (255,),
             blur=30 * SS, alpha=60, dy=10 * SS)
    c.paste(small, (184 * SS, 270 * SS), mask)

    d = ImageDraw.Draw(c)
    line, code = STICKERS[n]
    f1, f2 = sf(40 * SS, 600), sf(36 * SS, 700)
    maxw = 640 * SS
    l1 = wrap(d, line, f1, maxw)
    l2 = wrap(d, code, f2, maxw)
    lh1, lh2 = 50 * SS, 46 * SS
    tw = max([d.textlength(t, font=f1) for t in l1] + [d.textlength(t, font=f2) for t in l2])
    pw, ph = tw + 2 * 34 * SS, len(l1) * lh1 + 10 * SS + len(l2) * lh2 + 2 * 24 * SS
    cy = 1290 * SS
    box = ((W - pw) / 2, cy - ph / 2, (W + pw) / 2, cy + ph / 2)
    shadowed(c, box, 22 * SS, (255, 255, 255, 255))
    d = ImageDraw.Draw(c)
    y = box[1] + 24 * SS
    for t in l1:
        d.text((W / 2, y + lh1 / 2), t, font=f1, fill=INK, anchor="mm")
        y += lh1
    y += 10 * SS
    for t in l2:
        d.text((W / 2, y + lh2 / 2), t, font=f2, fill=ACCENT, anchor="mm")
        y += lh2
    text_bottom = box[3] / SS

    # link sticker placeholder: white pill, chain icon, "JOIN LORE"
    fl = sf(36 * SS, 700)
    label = "JOIN LORE"
    lw = d.textlength(label, font=fl)
    icon = 40 * SS
    pw2, ph2 = lw + icon + 14 * SS + 2 * 30 * SS, 76 * SS
    # Centered on the card's bottom edge (y=1537): clear of the card's Lore wordmark and
    # tagline, and above the bottom 340px. The spec's "about y=1430" lands on the wordmark.
    cy2 = 1537 * SS
    cx2 = W / 2
    box2 = (cx2 - pw2 / 2, cy2 - ph2 / 2, cx2 + pw2 / 2, cy2 + ph2 / 2)
    shadowed(c, box2, ph2 / 2, (255, 255, 255, 255))
    d = ImageDraw.Draw(c)
    ix, iy = box2[0] + 30 * SS, cy2
    # two interlocking rounded links, tilted look via offset
    for dx, dy in ((-7, 5), (7, -5)):
        d.rounded_rectangle([ix + (dx + 6) * SS, iy + (dy - 9) * SS, ix + (dx + 34) * SS, iy + (dy + 9) * SS],
                            radius=9 * SS, outline=ACCENT, width=5 * SS)
    d.text((ix + icon + 14 * SS, cy2), label, font=fl, fill=ACCENT, anchor="lm")

    story = c.convert("RGB").resize((1080, 1920), Image.LANCZOS)
    path = f"{out}/share-card-{n}-{NAMES[n]}-story.png"
    story.save(path, optimize=True)
    print(clean, card.size, "|", path, story.size, "| text sticker", round(box[1] / SS), "-",
          round(text_bottom), "| link", round(box2[1] / SS), "-", round(box2[3] / SS))
    assert box[1] / SS >= 250 and box2[3] / SS <= 1920 - 340


main()
