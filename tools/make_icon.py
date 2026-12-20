"""Generates the 1024x1024 app icon (EasyCleaner/Assets.xcassets/AppIcon.appiconset/icon.png)."""
import math
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

S = 1024
out = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("icon.png")

# Diagonal gradient background (blue -> violet).
bg = Image.new("RGB", (S, S))
px = bg.load()
c1, c2 = (70, 110, 255), (176, 84, 255)
for y in range(S):
    for x in range(S):
        t = (x + y) / (2 * S)
        px[x, y] = tuple(int(c1[i] + (c2[i] - c1[i]) * t) for i in range(3))

layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))

# Back photo card (tilted).
back = Image.new("RGBA", (S, S), (0, 0, 0, 0))
bd = ImageDraw.Draw(back)
bd.rounded_rectangle((300, 250, 760, 690), radius=60, fill=(255, 255, 255, 110))
back = back.rotate(12, center=(530, 470), resample=Image.BICUBIC)
layer = Image.alpha_composite(layer, back)
d = ImageDraw.Draw(layer)

# Front photo card.
d.rounded_rectangle((250, 330, 720, 790), radius=64, fill=(255, 255, 255, 255))
# Mountains + sun inside the card.
d.polygon([(300, 740), (430, 560), (520, 670), (580, 600), (680, 740)], fill=(120, 110, 255, 255))
d.ellipse((560, 400, 640, 480), fill=(255, 190, 80, 255))


def sparkle(cx, cy, r, color):
    pts = []
    for i in range(8):
        ang = math.pi / 4 * i - math.pi / 2
        rr = r if i % 2 == 0 else r * 0.28
        pts.append((cx + rr * math.cos(ang), cy + rr * math.sin(ang)))
    d.polygon(pts, fill=color)


sparkle(770, 300, 110, (255, 255, 255, 255))
sparkle(830, 520, 55, (255, 255, 255, 230))
sparkle(220, 250, 60, (255, 255, 255, 220))

shadow = layer.split()[3].filter(ImageFilter.GaussianBlur(18))
shadow_img = Image.new("RGBA", (S, S), (20, 10, 60, 0))
shadow_img.putalpha(shadow.point(lambda a: int(a * 0.35)))

result = bg.convert("RGBA")
result = Image.alpha_composite(result, shadow_img.transform((S, S), Image.AFFINE, (1, 0, -6, 0, 1, -14)))
result = Image.alpha_composite(result, layer)
result.convert("RGB").save(out, "PNG")
print("saved", out)
