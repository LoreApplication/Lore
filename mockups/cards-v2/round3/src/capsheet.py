"""Before/after sheet with a caption over each frame: python3 capsheet.py out.png 'title|line2|path' ..."""
import sys
from PIL import Image, ImageDraw, ImageFont
W, CAP, G = 380, 74, 12
F1 = ImageFont.truetype("/usr/share/fonts/opentype/inter/Inter-SemiBold.otf", 20)
F2 = ImageFont.truetype("/usr/share/fonts/opentype/inter/Inter-Regular.otf", 16)
out, items = sys.argv[1], [a.split("|") for a in sys.argv[2:]]
ims = []
for t, l, p in items:
    im = Image.open(p).convert("RGB"); w, h = im.size
    if h / w > 2.3:  # tall full-page shot: keep the first phone screen
        im = im.crop((0, 0, w, int(w * 852 / 393)))
    w, h = im.size
    ims.append((t, l, im.resize((W, int(h * W / w)), Image.LANCZOS)))
H = max(i.size[1] for _, _, i in ims) + CAP
s = Image.new("RGB", (W * len(ims) + G * (len(ims) - 1), H), "white")
d = ImageDraw.Draw(s)
for j, (t, l, im) in enumerate(ims):
    x = j * (W + G)
    d.text((x + 6, 10), t, font=F1, fill="#1A1614")
    d.text((x + 6, 42), l, font=F2, fill="#6F675F")
    s.paste(im, (x, CAP))
s.save(out); print(out, s.size)
